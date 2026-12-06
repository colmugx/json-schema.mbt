///|
fn format_date(value : String) -> Bool {
  format_full_date(value[:])
}

///|
fn format_full_date(text : StringView) -> Bool {
  guard text.length() == 10 &&
    text.get_char(4) == Some('-') &&
    text.get_char(7) == Some('-') &&
    format_uint(text[:4]) is Some(y) &&
    format_two_digits(text, 5) is Some(m) &&
    format_two_digits(text, 8) is Some(d) else {
    return false
  }
  if m < 1 || m > 12 || d < 1 {
    return false
  }
  let limit = match m {
    1 | 3 | 5 | 7 | 8 | 10 | 12 => 31
    4 | 6 | 9 | 11 => 30
    _ => if y % 4 == 0 && (y % 100 != 0 || y % 400 == 0) { 29 } else { 28 }
  }
  d <= limit
}

///|
fn format_time(value : String) -> Bool {
  format_full_time(value[:])
}

///|
fn format_full_time(text : StringView) -> Bool {
  guard text.length() >= 9 &&
    text.get_char(2) == Some(':') &&
    text.get_char(5) == Some(':') &&
    format_two_digits(text, 0) is Some(hour) &&
    format_two_digits(text, 3) is Some(minute) &&
    format_two_digits(text, 6) is Some(second) else {
    return false
  }
  let mut index = 8
  if text.get_char(index) == Some('.') {
    index += 1
    let fs = index
    while index < text.length() &&
          text.get_char(index) is Some(ch) &&
          format_is_digit(ch) {
      index += 1
    }
    if index == fs {
      return false
    }
  }
  let mut offset = 0
  let marker = text.get_char(index)
  if marker is Some('Z' | 'z') {
    index += 1
  } else if marker is Some('+' | '-' as ch) {
    guard format_two_digits(text, index + 1) is Some(oh) &&
      text.get_char(index + 3) == Some(':') &&
      format_two_digits(text, index + 4) is Some(om) &&
      oh <= 23 &&
      om <= 59 else {
      return false
    }
    let mag = oh * 60 + om
    offset = if ch == '+' { mag } else { -mag }
    index += 6
  } else {
    return false
  }
  if index != text.length() || hour > 23 || minute > 59 || second > 60 {
    return false
  }
  if second == 60 {
    let mut utc = (hour * 60 + minute - offset) % 1440
    if utc < 0 {
      utc += 1440
    }
    utc == 23 * 60 + 59
  } else {
    true
  }
}

///|
fn format_date_time(value : String) -> Bool {
  let mut split = -1
  for i in 0..<value.length() {
    match value.get_char(i) {
      Some('T' | 't') => {
        if split >= 0 {
          return false
        }
        split = i
      }
      Some(_) => ()
      None => return false
    }
  }
  split == 10 && format_full_date(value[:10]) && format_full_time(value[11:])
}
