///|
priv struct RefIndex {
  docs : Array[Doc]
  paths : Array[String]
  targets : Array[Json]
  visited : Array[Bool]
  doc_of : Array[Int32]
  resource_of : Array[Int32]
  mut reference_depth : Int32
  nodes : Array[Plan]
  resources : Array[ResourceMeta]
  sites : Array[(Int32, String)]
  registry : Map[String, Int32]
  anchors : Map[Int32, Map[String, Int32]]
  mut collect_evaluated : Bool
  mut track_dynamic_scope : Bool
  dialects : Map[String, Dialect]
  resolving_dialects : Set[String]
}

///|
fn ensure_compiled(
  index : RefIndex,
  slot : Int32,
  limit : Int32,
) -> Unit raise CompileError {
  if !index.visited[slot] {
    if index.reference_depth >= limit {
      raise CompileError::DepthLimit(limit)
    }
    index.reference_depth += 1
    defer {
      index.reference_depth -= 1
    }
    ignore(
      compile_into(
        index,
        index.doc_of[slot],
        index.resource_of[slot],
        index.targets[slot],
        index.paths[slot],
        0,
        limit,
      ),
    )
  }
}

///|
fn slot_at(
  index : RefIndex,
  doc : Int32,
  pointer : String,
  path : String,
) -> Int32 raise CompileError {
  match index.docs[doc].slots.get(pointer) {
    Some(slot) => slot
    None => {
      invalid_keyword(path, "reference does not resolve to a schema")
      0
    }
  }
}

///|
fn resolve_reference(
  index : RefIndex,
  resource : Int32,
  reference : String,
  path : String,
  limit : Int32,
) -> (Int32, String?) raise CompileError {
  validate_uri_reference(reference, path)
  let (before, fragment) = split_at_first(reference, '#')
  if before == "" {
    (resource, fragment)
  } else {
    (
      load_resource(
        index,
        canonical_uri(index.resources[resource].uri, before),
        path,
        limit,
      ),
      fragment,
    )
  }
}

///|
fn resource_root_slot(
  index : RefIndex,
  doc : Int32,
  root_pointer : String,
  path : String,
) -> Int32 raise CompileError {
  match index.docs[doc].slots.get(root_pointer) {
    Some(slot) => slot
    None => {
      invalid_keyword(path, "reference target is not a schema")
      0
    }
  }
}

///|
fn static_anchor_slot(
  index : RefIndex,
  resource : Int32,
  name : String,
) -> Int32? {
  let ordinary = match index.anchors.get(resource) {
    Some(a) => a.get(name)
    None => None
  }
  match ordinary {
    Some(slot) => Some(slot)
    None => index.resources[resource].dynamic_anchors.get(name)
  }
}

///|
fn resolve_ref(
  index : RefIndex,
  resource : Int32,
  reference : String,
  path : String,
  limit : Int32,
) -> Int32 raise CompileError {
  let (slot, _) = resolve_ref_common(
    index, resource, reference, path, limit, false,
  )
  slot
}

///|
fn resolve_dynamic_ref(
  index : RefIndex,
  resource : Int32,
  reference : String,
  path : String,
  limit : Int32,
) -> (Int32, String?) raise CompileError {
  resolve_ref_common(index, resource, reference, path, limit, true)
}

///|
fn resolve_ref_common(
  index : RefIndex,
  resource : Int32,
  reference : String,
  path : String,
  limit : Int32,
  dynamic : Bool,
) -> (Int32, String?) raise CompileError {
  let (target, fragment) = resolve_reference(
    index, resource, reference, path, limit,
  )
  let (doc, root_pointer) = index.sites[target]
  match fragment {
    None | Some("") => {
      let slot = resource_root_slot(index, doc, root_pointer, path)
      ensure_compiled(index, slot, limit)
      (slot, None)
    }
    Some(raw) => {
      let decoded = percent_decode(raw, path)
      if decoded.get_char(0) == Some('/') {
        let slot = descend_pointer(index, doc, root_pointer, decoded, path)
        ensure_compiled(index, slot, limit)
        (slot, None)
      } else {
        if dynamic {
          if index.resources[target].dynamic_anchors.get(decoded) is Some(slot) {
            ensure_compiled(index, slot, limit)
            return (slot, Some(decoded))
          }
        }
        match static_anchor_slot(index, target, decoded) {
          Some(slot) => {
            ensure_compiled(index, slot, limit)
            (slot, None)
          }
          None => {
            let msg = if dynamic {
              "dynamic reference does not resolve: no \"$dynamicAnchor\" named \"" +
              decoded +
              "\""
            } else {
              "reference does not resolve: unknown anchor \"" + decoded + "\""
            }
            invalid_keyword(path, msg)
            (0, None)
          }
        }
      }
    }
  }
}

///|
fn descend_pointer(
  index : RefIndex,
  doc : Int32,
  root_pointer : String,
  decoded : String,
  path : String,
) -> Int32 raise CompileError {
  let mut current = index.docs[doc].root
  for segment in root_pointer.split("/")[1:] {
    current = pointer_child(current, pointer_unescape(segment, path), path)
  }
  let mut canonical = root_pointer
  for segment in decoded.split("/")[1:] {
    let key = pointer_unescape(segment, path)
    current = pointer_child(current, key, path)
    canonical = pointer_step(canonical, key)
  }
  guard current is (Object(_) | True | False) else {
    invalid_keyword(path, "reference target is not a schema")
    return 0
  }
  slot_at(index, doc, canonical, path)
}

///|
fn pointer_child(
  current : Json,
  key : String,
  path : String,
) -> Json raise CompileError {
  match current {
    Object(fields) =>
      match fields.get(key) {
        Some(c) => c
        None => {
          invalid_keyword(path, "reference does not resolve: missing member")
          Json::null()
        }
      }
    Array(values) =>
      match array_token(key) {
        Some(pos) if pos < values.length() => values[pos]
        Some(_) => {
          invalid_keyword(
            path, "reference does not resolve: array index out of range",
          )
          Json::null()
        }
        None => {
          invalid_keyword(
            path, "reference does not resolve: invalid array index token",
          )
          Json::null()
        }
      }
    _ => {
      invalid_keyword(path, "reference does not resolve through a scalar")
      Json::null()
    }
  }
}

///|
fn percent_decode(text : String, path : String) -> String raise CompileError {
  let raw = @utf8.encode(text)
  let bytes : Array[Byte] = []
  let len = raw.length()
  let mut cursor = 0
  while cursor < len {
    if raw[cursor] is b'%' {
      if cursor + 2 >= len {
        invalid_keyword(path, "truncated percent-escape in reference")
        return ""
      }
      let h = hex_digit(raw[cursor + 1])
      let l = hex_digit(raw[cursor + 2])
      if h is None || l is None {
        invalid_keyword(path, "invalid percent-escape in reference")
        return ""
      }
      bytes.push((h.unwrap() * 16 + l.unwrap()).to_byte())
      cursor += 3
    } else {
      bytes.push(raw[cursor])
      cursor += 1
    }
  }
  @utf8.decode(Bytes::from_array(bytes[:])) catch {
    _ => {
      invalid_keyword(path, "reference fragment is not valid UTF-8")
      ""
    }
  }
}

///|
fn hex_digit(unit : Byte) -> Int32? {
  let v = unit.to_int()
  if v >= 48 && v <= 57 {
    Some(v - 48)
  } else if v >= 97 && v <= 102 {
    Some(v - 87)
  } else if v >= 65 && v <= 70 {
    Some(v - 55)
  } else {
    None
  }
}

///|
fn pointer_unescape(
  segment : StringView,
  path : String,
) -> String raise CompileError {
  let builder = StringBuilder()
  let mut escaped = false
  for ch in segment {
    if escaped {
      match ch {
        '0' => {
          builder.write_char('~')
          escaped = false
        }
        '1' => {
          builder.write_char('/')
          escaped = false
        }
        _ => {
          invalid_keyword(path, "invalid JSON Pointer escape in reference")
          return ""
        }
      }
    } else if ch is '~' {
      escaped = true
    } else {
      builder.write_char(ch)
    }
  }
  if escaped {
    invalid_keyword(path, "invalid JSON Pointer escape in reference")
    return ""
  }
  builder.to_string()
}

///|
fn array_token(segment : String) -> Int32? {
  let len = segment.length()
  if len <= 0 {
    return None
  }
  let first = segment[0].to_int() - 48
  if first < 0 || first > 9 {
    return None
  }
  if len == 1 {
    return Some(first)
  }
  if first == 0 {
    return None
  }
  let mut value = first
  for pos in 1..<len {
    let d = segment[pos].to_int() - 48
    if d < 0 || d > 9 || value > 214748364 || (value == 214748364 && d > 7) {
      return None
    }
    value = value * 10 + d
  }
  Some(value)
}
