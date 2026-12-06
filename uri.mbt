///|
priv struct Uri {
  scheme : String?
  authority : String?
  path : String
  query : String?
  fragment : String?
}

///|
fn find_unit(text : String, mark : Char) -> Int32? {
  for i in 0..<text.length() {
    if text.get_char(i) == Some(mark) {
      return Some(i)
    }
  }
  None
}

///|
fn find_last_unit(text : String, mark : Char) -> Int32? {
  for i = text.length() - 1; i >= 0; i = i - 1 {
    if text.get_char(i) == Some(mark) {
      return Some(i)
    }
  }
  None
}

///|
fn validate_uri_reference(
  text : String,
  path : String,
) -> Unit raise CompileError {
  let mut pos = 0
  let mut frag = false
  while pos < text.length() {
    let u = text[pos]
    if u <= 0x20 ||
      u >= 0x7f ||
      u is ('\\' | '"' | '<' | '>' | '^' | '`' | '{' | '|' | '}') {
      invalid_keyword(path, "invalid character in URI-reference")
    }
    if u is '#' {
      if frag {
        invalid_keyword(path, "multiple fragment delimiters in URI-reference")
      }
      frag = true
    }
    if u is '%' {
      if pos + 2 >= text.length() {
        invalid_keyword(path, "truncated percent-escape in URI-reference")
      }
      for idx in (pos + 1)..<=(pos + 2) {
        if !(text[idx] is ('0'..<='9' | 'a'..<='f' | 'A'..<='F')) {
          invalid_keyword(path, "invalid percent-escape in URI-reference")
        }
      }
      pos += 3
    } else {
      pos += 1
    }
  }
  let parsed = Uri::parse(text)
  for ch in parsed.path {
    if !(is_unreserved_byte(ch.to_int()) ||
      uri_subdelimiter(ch) ||
      ch is ('%' | ':' | '@' | '/')) {
      invalid_keyword(path, "invalid URI path character")
    }
  }
  for comp in [parsed.query, parsed.fragment] {
    if comp is Some(val) {
      for ch in val {
        if !(is_unreserved_byte(ch.to_int()) ||
          uri_subdelimiter(ch) ||
          ch is ('%' | ':' | '@' | '/' | '?')) {
          invalid_keyword(path, "invalid URI query or fragment character")
        }
      }
    }
  }
  if parsed.scheme is None &&
    parsed.authority is None &&
    parsed.path.split("/").next().unwrap_or("").contains(":") {
    invalid_keyword(path, "invalid URI scheme or relative first segment")
  }
  if parsed.authority is Some(authority) {
    let hostport = match split_at_first(authority, '@') {
      (_, Some(r)) => r
      (r, None) => r
    }
    if hostport.contains("@") {
      invalid_keyword(path, "multiple URI userinfo delimiters")
    }
    let (host, port) = split_host_port(hostport)
    if host.has_prefix("[") {
      if !valid_ip_literal(host) {
        invalid_keyword(path, "invalid bracketed URI host")
      }
    } else {
      for ch in host {
        if !(is_unreserved_byte(ch.to_int()) ||
          uri_subdelimiter(ch) ||
          ch == '%') {
          invalid_keyword(path, "invalid URI host")
        }
      }
    }
    if port is Some(p) {
      for u in p {
        if !(u is ('0'..<='9')) {
          invalid_keyword(path, "invalid URI port")
        }
      }
    }
  }
}

///|
fn validate_document_uri(
  text : String,
  path : String,
) -> Unit raise CompileError {
  validate_uri_reference(text, path)
  let uri = Uri::parse(text)
  if uri.scheme is None {
    invalid_keyword(path, "document URI must be absolute")
  }
  if uri.fragment is Some(f) && f != "" {
    invalid_keyword(path, "document URI must not contain a non-empty fragment")
  }
}

///|
fn split_at_first(text : String, mark : Char) -> (String, String?) {
  match find_unit(text, mark) {
    Some(i) => (text[:i].to_owned(), Some(text[i + 1:].to_owned()))
    None => (text, None)
  }
}

///|
fn Uri::parse(text : String) -> Uri {
  let (bf, fragment) = split_at_first(text, '#')
  let (bq, query) = split_at_first(bf, '?')
  let (scheme, after) = split_scheme(bq)
  let (authority, path) = if after.has_prefix("//") {
    match split_at_first(after[2:].to_owned(), '/') {
      (auth, Some(p)) => (Some(auth), "/" + p)
      (auth, None) => (Some(auth), "")
    }
  } else {
    (None, after)
  }
  { scheme, authority, path, query, fragment, }
}

///|
fn split_scheme(text : String) -> (String?, String) {
  let units = text.length()
  guard units > 0 && text.get_char(0) is Some('a'..<='z' | 'A'..<='Z') else {
    return (None, text)
  }
  let mut cursor = 1
  while cursor < units {
    match text.get_char(cursor) {
      Some(':') =>
        return (
          Some(text[:cursor].to_owned().to_lower()),
          text[cursor + 1:].to_owned(),
        )
      Some('a'..<='z' | 'A'..<='Z' | '0'..<='9' | '+' | '-' | '.') =>
        cursor += 1
      _ => return (None, text)
    }
  }
  (None, text)
}

///|
fn Uri::resolve(self : Uri, reference : Uri) -> Uri {
  if reference.scheme is Some(_) {
    return {
      scheme: reference.scheme,
      authority: reference.authority,
      path: remove_dot_segments(reference.path),
      query: reference.query,
      fragment: reference.fragment,
    }
  }
  let authority = match reference.authority {
    Some(_) => reference.authority
    None => self.authority
  }
  let (path, query) = if reference.authority is Some(_) {
    (remove_dot_segments(reference.path), reference.query)
  } else if reference.path is "" {
    (
      self.path,
      match reference.query {
        Some(_) => reference.query
        None => self.query
      },
    )
  } else if reference.path.has_prefix("/") {
    (remove_dot_segments(reference.path), reference.query)
  } else {
    (remove_dot_segments(merge_paths(self, reference.path)), reference.query)
  }
  { scheme: self.scheme, authority, path, query, fragment: reference.fragment, }
}

///|
fn merge_paths(base : Uri, path : String) -> String {
  if base.authority is Some(_) && base.path is "" {
    return "/" + path
  }
  match find_last_unit(base.path, '/') {
    None => path
    Some(last) => base.path[:last + 1].to_owned() + path
  }
}

///|
fn remove_dot_segments(path : String) -> String {
  let mut input : StringView = path[:]
  let output = StringBuilder()
  while input.length() > 0 {
    if input.has_prefix("../") {
      input = input[3:]
    } else if input.has_prefix("./") || input.has_prefix("/./") {
      input = input[2:]
    } else if input == "/." {
      input = "/"[:]
    } else if input.has_prefix("/../") {
      input = input[3:]
      remove_last_segment(output)
    } else if input == "/.." {
      input = "/"[:]
      remove_last_segment(output)
    } else if input == "." || input == ".." {
      input = ""[:]
    } else {
      let mut end = 1
      let len = input.length()
      while end < len && input.get_char(end) != Some('/') {
        end += 1
      }
      output.write_string(input[:end].to_owned())
      input = input[end:]
    }
  }
  output.to_string()
}

///|
fn remove_last_segment(output : StringBuilder) -> Unit {
  let text = output.to_string()
  output.reset()
  match find_last_unit(text, '/') {
    Some(last) => output.write_string(text[:last].to_owned())
    None => ()
  }
}

///|
fn percent_normalize(text : String) -> String {
  let raw = @utf8.encode(text)
  let out : Array[Byte] = []
  let length = raw.length()
  let mut cursor = 0
  while cursor < length {
    if raw[cursor] is b'%' &&
      cursor + 2 < length &&
      hex_digit(raw[cursor + 1]) is Some(high) &&
      hex_digit(raw[cursor + 2]) is Some(low) {
      let value = high * 16 + low
      if is_unreserved_byte(value) {
        out.push(value.to_byte())
      } else {
        out.push(b'%')
        out.push(upper_hex_digit(high))
        out.push(upper_hex_digit(low))
      }
      cursor += 3
    } else {
      out.push(raw[cursor])
      cursor += 1
    }
  }
  @utf8.decode(Bytes::from_array(out[:])) catch {
    _ => abort("URI normalization produced invalid UTF-8")
  }
}

///|
fn is_unreserved_byte(v : Int32) -> Bool {
  (v >= 65 && v <= 90) ||
  (v >= 97 && v <= 122) ||
  (v >= 48 && v <= 57) ||
  v == 45 ||
  v == 46 ||
  v == 95 ||
  v == 126
}

///|
fn upper_hex_digit(v : Int32) -> Byte {
  if v < 10 {
    (48 + v).to_byte()
  } else {
    (65 + v - 10).to_byte()
  }
}

///|
fn normalize_authority(authority : String, scheme : String?) -> String {
  let (userinfo, hostport) = match split_at_first(authority, '@') {
    (info, Some(rest)) => (Some(info), rest)
    (rest, None) => (None, rest)
  }
  let (host, port) = split_host_port(hostport)
  let trimmed = match (scheme, port) {
    (Some("http"), Some(p)) if p == "80" => None
    (Some("https"), Some(p)) if p == "443" => None
    (_, other) => other
  }
  let mut combined = percent_normalize(host).to_lower()
  if trimmed is Some(p) {
    combined = combined + ":" + p
  }
  match userinfo {
    Some(info) => percent_normalize(info) + "@" + combined
    None => combined
  }
}

///|
fn split_host_port(hostport : String) -> (String, String?) {
  if hostport.has_prefix("[") {
    match find_unit(hostport, ']') {
      Some(close) if close + 1 < hostport.length() &&
        hostport.get_char(close + 1) == Some(':') =>
        (hostport[:close + 1].to_owned(), Some(hostport[close + 2:].to_owned()))
      _ => (hostport, None)
    }
  } else {
    split_at_first(hostport, ':')
  }
}

///|
fn Uri::identity(self : Uri) -> String {
  let b = StringBuilder()
  if self.scheme is Some(s) {
    b.write_string(s + ":")
  }
  if self.authority is Some(a) {
    b.write_string("//" + a)
  }
  b.write_string(self.path)
  if self.query is Some(q) {
    b.write_string("?" + q)
  }
  b.to_string()
}

///|
fn Uri::normalize(self : Uri) -> Uri {
  {
    scheme: self.scheme,
    authority: self.authority.map(a => normalize_authority(a, self.scheme)),
    path: remove_dot_segments(percent_normalize(self.path)),
    query: self.query.map(percent_normalize),
    fragment: self.fragment.map(percent_normalize),
  }
}

///|
fn canonical_document_uri(text : String) -> String {
  Uri::parse(text).normalize().identity()
}

///|
fn canonical_uri(base : String?, reference : String) -> String {
  let parsed = Uri::parse(reference)
  let resolved = if parsed.scheme is Some(_) {
    parsed
  } else {
    let base_uri = match base {
      Some(t) => Uri::parse(t)
      None =>
        {
          scheme: None,
          authority: None,
          path: "",
          query: None,
          fragment: None,
        }
    }
    base_uri.resolve(parsed)
  }
  resolved.normalize().identity()
}

///|
fn plain_name(text : StringView) -> Bool {
  let len = text.length()
  guard len > 0 && text.get_char(0) is Some('a'..<='z' | 'A'..<='Z' | '_') else {
    return false
  }
  for i in 1..<len {
    guard text.get_char(i)
      is Some('a'..<='z' | 'A'..<='Z' | '0'..<='9' | '-' | '_' | '.') else {
      return false
    }
  }
  true
}
