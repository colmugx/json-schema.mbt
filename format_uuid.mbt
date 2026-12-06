///|
fn format_uuid(value : String) -> Bool {
  if value.length() != 36 {
    return false
  }
  for i in 0..<36 {
    let dash = i == 8 || i == 13 || i == 18 || i == 23
    guard value.get_char(i) is Some(ch) &&
      (if dash { ch == '-' } else { format_is_hex(ch) }) else {
      return false
    }
  }
  true
}
