///|
fn format_uri_template(value : String) -> Bool {
  let text = value[:]
  let mut index = 0
  while index < text.length() {
    match text.get_char(index) {
      Some('{') => {
        guard format_template_expression(text[index:]) is Some(consumed) else {
          return false
        }
        index += consumed
      }
      Some('}') | None => return false
      Some('%') => {
        guard index + 2 < text.length() &&
          text.get_char(index + 1) is Some(h) &&
          format_is_hex(h) &&
          text.get_char(index + 2) is Some(l) &&
          format_is_hex(l) else {
          return false
        }
        index += 3
      }
      Some(ch) => {
        let ok = is_unreserved_byte(ch.to_int()) ||
          uri_subdelimiter(ch) ||
          ch is (':' | '/' | '?' | '#' | '[' | ']' | '@') ||
          (
            ch.to_int() > 0x7F &&
            (format_is_ucschar(ch) || format_is_iprivate(ch))
          )
        if !ok {
          return false
        }
        index += char_width(ch)
      }
    }
  }
  true
}

///|
fn format_template_expression(text : StringView) -> Int32? {
  guard text.has_prefix("{") else { return None }
  let mut index = 1
  if index < text.length() &&
    text.get_char(index) is Some('+' | '#' | '.' | '/' | ';' | '?' | '&') {
    index += 1
  }
  let mut varspecs = 0
  while index < text.length() {
    match text.get_char(index) {
      Some('}') => return if varspecs == 0 { None } else { Some(index + 1) }
      Some(',') => if varspecs == 0 { return None } else { index += 1 }
      _ => {
        guard format_template_varspec(text, index) is Some(end) else {
          return None
        }
        index = end
        varspecs += 1
      }
    }
  }
  None
}

///|
fn format_scan_varchar(text : StringView, start : Int32) -> Int32? {
  let mut index = start
  while index < text.length() {
    match text.get_char(index) {
      Some('%') => {
        guard index + 2 < text.length() &&
          text.get_char(index + 1) is Some(h) &&
          format_is_hex(h) &&
          text.get_char(index + 2) is Some(l) &&
          format_is_hex(l) else {
          return None
        }
        index += 3
      }
      Some(ch) if format_is_alnum(ch) || ch == '_' => index += 1
      _ => break
    }
  }
  if index == start {
    None
  } else {
    Some(index)
  }
}

///|
fn format_template_varspec(text : StringView, start : Int32) -> Int32? {
  guard format_scan_varchar(text, start) is Some(first_end) else { return None }
  let mut index = first_end
  while index < text.length() && text.get_char(index) == Some('.') {
    guard format_scan_varchar(text, index + 1) is Some(next_end) else {
      return None
    }
    index = next_end
  }
  if text.get_char(index) == Some(':') {
    index += 1
    guard text.get_char(index) is Some('1'..<='9') else { return None }
    index += 1
    let mut digits = 1
    while digits < 4 && text.get_char(index) is Some(ch) && format_is_digit(ch) {
      index += 1
      digits += 1
    }
    if text.get_char(index) is Some(ch) && format_is_digit(ch) {
      return None
    }
    return Some(index)
  }
  if text.get_char(index) == Some('*') {
    Some(index + 1)
  } else {
    Some(index)
  }
}
