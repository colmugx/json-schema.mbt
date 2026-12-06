///|
fn format_json_pointer(value : String) -> Bool {
  if value.is_empty() {
    return true
  }
  if !value.has_prefix("/") {
    return false
  }
  let text = value[:]
  let mut index = 0
  while index < text.length() {
    match text.get_char(index) {
      Some('~') => {
        guard text.get_char(index + 1) is Some('0' | '1') else { return false }
        index += 2
      }
      Some(ch) => index += char_width(ch)
      None => return false
    }
  }
  true
}

///|
fn format_relative_json_pointer(value : String) -> Bool {
  let text = value[:]
  guard !text.is_empty() &&
    text.get_char(0) is Some(first) &&
    format_is_digit(first) else {
    return false
  }
  let mut index = 1
  if first != '0' {
    while index < text.length() &&
          text.get_char(index) is Some(ch) &&
          format_is_digit(ch) {
      index += 1
    }
  }
  if index == text.length() {
    return true
  }
  if text.get_char(index) == Some('#') {
    return index + 1 == text.length()
  }
  text.get_char(index) == Some('/') &&
  format_json_pointer(text[index:].to_owned())
}
