///|
fn format_ipv4(value : String) -> Bool {
  valid_ipv4(value[:])
}

///|
fn format_ipv6(value : String) -> Bool {
  !value.contains_char('[') &&
  !value.contains_char(']') &&
  valid_ip_literal("[" + value + "]")
}
