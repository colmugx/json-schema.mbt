///|
priv enum FormatPart {
  UserInfo
  Host
  Path
  Query
  Fragment
}

///|
fn format_uri(value : String) -> Bool {
  format_uri_like(value, false, true)
}

///|
fn format_uri_reference(value : String) -> Bool {
  format_uri_like(value, false, false)
}

///|
fn format_iri(value : String) -> Bool {
  format_uri_like(value, true, true)
}

///|
fn format_iri_reference(value : String) -> Bool {
  format_uri_like(value, true, false)
}

///|
fn format_uri_like(value : String, iri : Bool, absolute : Bool) -> Bool {
  let parsed = Uri::parse(value)
  if absolute && parsed.scheme is None {
    return false
  }
  if parsed.authority is Some(auth) && !format_authority(auth, iri) {
    return false
  }
  if !format_part_valid(parsed.path[:], Path, iri) {
    return false
  }
  if parsed.query is Some(q) && !format_part_valid(q[:], Query, iri) {
    return false
  }
  if parsed.fragment is Some(f) && !format_part_valid(f[:], Fragment, iri) {
    return false
  }
  if parsed.scheme is None && parsed.authority is None {
    let p = parsed.path
    if p != "" && !p.has_prefix("/") {
      let mut i = 0
      while i < p.length() {
        match p.get_char(i) {
          Some('/') => break
          Some(':') | None => return false
          Some(ch) => i += char_width(ch)
        }
      }
    }
  }
  true
}

///|
fn format_authority(authority : String, iri : Bool) -> Bool {
  let (userinfo, hostport) = match split_at_first(authority, '@') {
    (info, Some(tail)) => (Some(info), tail)
    (rest, None) => (None, rest)
  }
  if hostport.contains_char('@') {
    return false
  }
  if userinfo is Some(info) && !format_part_valid(info[:], UserInfo, iri) {
    return false
  }
  let (host, port) = split_host_port(hostport)
  if port is Some(digits) && !digits.is_empty() && !format_all_digits(digits[:]) {
    return false
  }
  if host.is_empty() {
    return true
  }
  if host.has_prefix("[") {
    valid_ip_literal(host)
  } else {
    format_part_valid(host[:], Host, iri)
  }
}

///|
fn format_part_valid(text : StringView, part : FormatPart, iri : Bool) -> Bool {
  let mut index = 0
  while index < text.length() {
    match text.get_char(index) {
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
        if !format_component_char(ch, part, iri) {
          return false
        }
        index += char_width(ch)
      }
      None => return false
    }
  }
  true
}

///|
fn format_component_char(ch : Char, part : FormatPart, iri : Bool) -> Bool {
  if is_unreserved_byte(ch.to_int()) || uri_subdelimiter(ch) {
    return true
  }
  if ch.to_int() > 0x7F {
    if !iri {
      return false
    }
    return match part {
      Query => format_is_ucschar(ch) || format_is_iprivate(ch)
      _ => format_is_ucschar(ch)
    }
  }
  match part {
    UserInfo => ch == ':'
    Path => ch == ':' || ch == '@' || ch == '/'
    Query | Fragment => ch == ':' || ch == '@' || ch == '/' || ch == '?'
    Host => false
  }
}

///|
fn format_is_ucschar(ch : Char) -> Bool {
  let c = ch.to_int()
  if c < 0xA0 {
    false
  } else if c <= 0xD7FF ||
    (c >= 0xF900 && c <= 0xFDCF) ||
    (c >= 0xFDF0 && c <= 0xFFEF) {
    true
  } else if c >= 0x10000 && c <= 0xEFFFD {
    let low = c & 0xFFFF
    if c >= 0xE0000 {
      low >= 0x1000
    } else {
      low <= 0xFFFD
    }
  } else {
    false
  }
}

///|
fn format_is_iprivate(ch : Char) -> Bool {
  let c = ch.to_int()
  (c >= 0xE000 && c <= 0xF8FF) ||
  (c >= 0xF0000 && c <= 0xFFFFD) ||
  (c >= 0x100000 && c <= 0x10FFFD)
}
