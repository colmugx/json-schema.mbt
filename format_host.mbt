///|
fn format_hostname(value : String) -> Bool {
  for ch in value[:] {
    if ch.to_int() >= 0x80 {
      return false
    }
  }
  format_idna_domain(value)
}

///|
fn format_idn_hostname(value : String) -> Bool {
  format_idna_domain(value)
}

///|
fn format_idna_domain(value : String) -> Bool {
  let ascii = @idna.to_ascii(value) catch { _ => return false }
  let unicode = @idna.to_unicode(ascii) catch { _ => return false }
  for label in unicode.split(".") {
    if !format_idna2008_label(label) {
      return false
    }
  }
  true
}

///|
fn format_domain_labels(
  chars : Array[Char],
  start : Int32,
  end : Int32,
  ascii_only~ : Bool,
) -> Bool {
  if end <= start {
    return false
  }
  let mut ls = start
  let mut i = start
  while i <= end {
    if i == end || chars[i] == '.' {
      if i <= ls || i - ls > 63 || chars[ls] == '-' || chars[i - 1] == '-' {
        return false
      }
      for j in ls..<i {
        let ch = chars[j]
        if !(!ascii_only && ch.to_int() >= 0x80) &&
          !format_is_alnum(ch) &&
          ch != '-' {
          return false
        }
      }
      ls = i + 1
    }
    i += 1
  }
  format_octets(chars, start, end) <= 253
}
