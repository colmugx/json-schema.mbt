///|
/// ```mbt check
/// test {
///   assert_true(@json-schema.format_valid("date", "2020-02-29"))
///   assert_false(@json-schema.format_valid("date", "2021-02-29"))
///   assert_true(@json-schema.format_valid("unknown", "anything"))
/// }
/// ```
pub fn format_valid(name : String, value : String) -> Bool {
  match name {
    "date-time" => format_date_time(value)
    "date" => format_date(value)
    "time" => format_time(value)
    "duration" => format_duration(value)
    "email" => format_email(value)
    "idn-email" => format_idn_email(value)
    "hostname" => format_hostname(value)
    "idn-hostname" => format_idn_hostname(value)
    "ipv4" => format_ipv4(value)
    "ipv6" => format_ipv6(value)
    "uri" => format_uri(value)
    "uri-reference" => format_uri_reference(value)
    "iri" => format_iri(value)
    "iri-reference" => format_iri_reference(value)
    "uri-template" => format_uri_template(value)
    "json-pointer" => format_json_pointer(value)
    "relative-json-pointer" => format_relative_json_pointer(value)
    "regex" => format_regex(value)
    "uuid" => format_uuid(value)
    _ => true
  }
}

///|
fn format_is_digit(ch : Char) -> Bool {
  ch is ('0'..<='9')
}

///|
fn format_is_alnum(ch : Char) -> Bool {
  ch is ('0'..<='9' | 'a'..<='z' | 'A'..<='Z')
}

///|
fn format_is_hex(ch : Char) -> Bool {
  ch is ('0'..<='9' | 'a'..<='f' | 'A'..<='F')
}

///|
fn format_uint(text : StringView) -> Int32? {
  if text.is_empty() {
    return None
  }
  let mut value = 0
  for i in 0..<text.length() {
    guard text.get_char(i) is Some(ch) && format_is_digit(ch) else {
      return None
    }
    if value <= 1_000_000_000 {
      value = value * 10 + ch.to_int() - 48
    }
  }
  Some(value)
}

///|
fn format_all_digits(text : StringView) -> Bool {
  if text.is_empty() {
    return false
  }
  for i in 0..<text.length() {
    guard text.get_char(i) is Some(ch) && format_is_digit(ch) else {
      return false
    }
  }
  true
}

///|
fn format_two_digits(text : StringView, start : Int32) -> Int32? {
  guard text.get_char(start) is Some(h) &&
    format_is_digit(h) &&
    text.get_char(start + 1) is Some(l) &&
    format_is_digit(l) else {
    return None
  }
  Some((h.to_int() - 48) * 10 + (l.to_int() - 48))
}
