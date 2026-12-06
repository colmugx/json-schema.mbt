///|
fn format_email(value : String) -> Bool {
  format_mailbox(value[:].to_array(), ascii_only=true)
}

///|
fn format_idn_email(value : String) -> Bool {
  format_mailbox(value[:].to_array(), ascii_only=false)
}

///|
fn format_mailbox(chars : Array[Char], ascii_only~ : Bool) -> Bool {
  guard format_mailbox_separator(chars) is Some(sep) &&
    sep > 0 &&
    sep < chars.length() - 1 &&
    format_octets(chars, 0, sep) <= 64 &&
    format_local_part(chars, 0, sep, ascii_only~) else {
    return false
  }
  format_mailbox_domain(chars, sep + 1, chars.length(), ascii_only~)
}

///|
fn format_mailbox_separator(chars : Array[Char]) -> Int32? {
  let mut sep : Int32? = None
  let mut quoted = false
  let mut escaped = false
  for i in 0..<chars.length() {
    let ch = chars[i]
    if escaped {
      escaped = false
    } else if quoted && ch == '\\' {
      escaped = true
    } else if ch == '"' {
      quoted = !quoted
    } else if ch == '@' && !quoted {
      if sep is Some(_) {
        return None
      }
      sep = Some(i)
    }
  }
  if quoted || escaped {
    None
  } else {
    sep
  }
}

///|
fn format_local_part(
  chars : Array[Char],
  start : Int32,
  end : Int32,
  ascii_only~ : Bool,
) -> Bool {
  if chars[start] == '"' {
    if end - start < 2 {
      return false
    }
    let mut index = start + 1
    while index < end {
      let ch = chars[index]
      if ch == '"' {
        return index == end - 1
      }
      if ch == '\\' {
        if index + 1 >= end {
          return false
        }
        let nxt = chars[index + 1]
        if !(nxt is (' '..<='~') || (!ascii_only && nxt.to_int() >= 0x80)) {
          return false
        }
        index += 2
      } else if ch is (' '..<='!' | '#'..<='[' | ']'..<='~') ||
        (!ascii_only && ch.to_int() >= 0x80) {
        index += 1
      } else {
        return false
      }
    }
    false
  } else {
    let mut expect_atext = true
    for i in start..<end {
      let ch = chars[i]
      if ch == '.' {
        if expect_atext {
          return false
        }
        expect_atext = true
      } else {
        if !format_atext(ch, ascii_only~) {
          return false
        }
        expect_atext = false
      }
    }
    !expect_atext
  }
}

///|
fn format_atext(ch : Char, ascii_only~ : Bool) -> Bool {
  format_is_alnum(ch) ||
  (!ascii_only && ch.to_int() >= 0x80) ||
  ch
  is ('!'
  | '#'
  | '$'
  | '%'
  | '&'
  | '\''
  | '*'
  | '+'
  | '-'
  | '/'
  | '='
  | '?'
  | '^'
  | '_'
  | '`'
  | '{'
  | '|'
  | '}'
  | '~')
}

///|
fn format_mailbox_domain(
  chars : Array[Char],
  start : Int32,
  end : Int32,
  ascii_only~ : Bool,
) -> Bool {
  if end <= start {
    return false
  }
  if chars[start] == '[' {
    if end - start < 4 || chars[end - 1] != ']' {
      return false
    }
    let out : Array[Char] = []
    for i in (start + 1)..<(end - 1) {
      out.push(chars[i])
    }
    let text = String::from_array(out)
    if text[:5].to_lower() == "ipv6:" {
      format_ipv6(text[5:].to_owned())
    } else {
      format_ipv4(text)
    }
  } else {
    format_domain_labels(chars, start, end, ascii_only~)
  }
}

///|
fn format_octets(chars : Array[Char], start : Int32, end : Int32) -> Int32 {
  let mut octets = 0
  for i in start..<end {
    let c = chars[i].to_int()
    octets += if c < 0x80 {
      1
    } else if c < 0x800 {
      2
    } else if c < 0x10000 {
      3
    } else {
      4
    }
  }
  octets
}
