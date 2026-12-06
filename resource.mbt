///|
priv struct Doc {
  root : Json
  identity : String?
  slots : Map[String, Int32]
}

///|
fn index_walk(
  index : RefIndex,
  doc : Int32,
  value : Json,
  pointer : String,
  depth : Int32,
  limit : Int32,
) -> Unit raise CompileError {
  if depth > limit {
    raise CompileError::DepthLimit(limit)
  }
  if value is (Object(_) | True | False) {
    let slot = index.nodes.length()
    index.docs[doc].slots[pointer] = slot
    index.paths.push(pointer)
    index.targets.push(value)
    index.visited.push(false)
    index.doc_of.push(doc)
    index.resource_of.push(-1)
    index.nodes.push(Pending)
  }
  match value {
    Object(fields) =>
      for name, c in fields {
        index_walk(index, doc, c, pointer_step(pointer, name), depth + 1, limit)
      }
    Array(values) =>
      for pos, c in values {
        index_walk(
          index,
          doc,
          c,
          pointer_step(pointer, pos.to_string()),
          depth + 1,
          limit,
        )
      }
    _ => ()
  }
}

///|
fn add_document(
  index : RefIndex,
  value : Json,
  identity : String?,
  limit : Int32,
) -> Int32 raise CompileError {
  let doc = index.docs.length()
  index.docs.push({ root: value, identity, slots: Map([]), })
  index_walk(index, doc, value, "", 0, limit)
  doc
}

///|
fn index_program(
  document : Json,
  base_uri : String?,
  resources : Map[String, Json]?,
  limit : Int32,
) -> RefIndex raise CompileError {
  let index : RefIndex = {
    docs: [],
    paths: [],
    targets: [],
    visited: [],
    doc_of: [],
    resource_of: [],
    reference_depth: 0,
    nodes: [],
    resources: [],
    sites: [],
    registry: Map([]),
    anchors: Map([]),
    collect_evaluated: false,
    track_dynamic_scope: false,
    dialects: Map([]),
    resolving_dialects: Set([]),
  }
  if base_uri is Some(uri) {
    validate_document_uri(uri, "base_uri")
  }
  let doc = add_document(
    index,
    document,
    base_uri.map(canonical_document_uri),
    limit,
  )
  if resources is Some(entries) {
    let seen : Set[String] = Set([])
    for key, entry in entries {
      validate_document_uri(key, "resources")
      let identity = canonical_document_uri(key)
      if seen.contains(identity) ||
        builtin_metaschema_uri(identity) ||
        base_uri.map(canonical_document_uri) == Some(identity) {
        invalid_keyword("resources", "duplicate retrieval URI: " + identity)
      }
      seen.insert(identity)
      ignore(add_document(index, entry, Some(identity), limit))
    }
  }
  let supplied = index.docs.length()
  scan_resource(index, doc, document, "", 0, true, 0, limit)
  for d in 1..<supplied {
    if index.docs[d].identity is Some(identity) &&
      index.registry.get(identity) is Some(res) {
      let (owner, _) = index.sites[res]
      if owner != d {
        invalid_keyword("resources", "duplicate retrieval URI: " + identity)
      }
    }
  }
  index
}

///|
fn scan_resource(
  index : RefIndex,
  doc : Int32,
  value : Json,
  pointer : String,
  resource : Int32,
  root_position : Bool,
  depth : Int32,
  limit : Int32,
) -> Unit raise CompileError {
  if depth > limit {
    raise CompileError::DepthLimit(limit)
  }
  let inherited = if root_position {
    standard_dialect()
  } else {
    index.resources[resource].dialect
  }
  let dialect = if value is Object(fields) &&
    fields.get("$schema") is Some(decl) {
    if !root_position && !fields.contains("$id") {
      invalid_keyword(
        pointer_step(pointer, "$schema"),
        "$schema is only allowed at a resource root",
      )
    }
    guard decl is String(uri) else {
      invalid_keyword(
        pointer_step(pointer, "$schema"),
        "expected a dialect URI",
      )
      return
    }
    resolve_dialect(index, uri, pointer_step(pointer, "$schema"), limit)
  } else {
    inherited
  }
  let current = match value {
    Object(fields) =>
      match fields.get("$id") {
        Some(id_val) =>
          claim_id_resource(
            index,
            doc,
            pointer,
            if root_position {
              index.docs[doc].identity
            } else {
              index.resources[resource].uri
            },
            id_val,
            dialect,
          )
        None =>
          if root_position {
            make_resource(
              index,
              doc,
              pointer,
              index.docs[doc].identity,
              [],
              pointer_step(pointer, "$id"),
              dialect,
            )
          } else {
            resource
          }
      }
    _ =>
      if root_position {
        make_resource(
          index,
          doc,
          pointer,
          index.docs[doc].identity,
          [],
          pointer_step(pointer, "$id"),
          dialect,
        )
      } else {
        resource
      }
  }
  if value is (True | False) {
    assign_resource_slot(index, doc, pointer, current)
    return
  }
  guard value is Object(fields) else { return }
  assign_resource_slot(index, doc, pointer, current)
  if fields.get("$anchor") is Some(name) {
    register_anchor(
      index,
      current,
      name,
      false,
      doc,
      pointer,
      pointer_step(pointer, "$anchor"),
    )
  }
  if fields.get("$dynamicAnchor") is Some(name) {
    register_anchor(
      index,
      current,
      name,
      true,
      doc,
      pointer,
      pointer_step(pointer, "$dynamicAnchor"),
    )
  }
  for entry in schema_children(dialect_fields(fields, dialect), pointer) {
    let (loc, child) = entry
    scan_resource(index, doc, child, loc, current, false, depth + 1, limit)
  }
}

///|
fn claim_id_resource(
  index : RefIndex,
  doc : Int32,
  pointer : String,
  base : String?,
  id_value : Json,
  dialect : Dialect,
) -> Int32 raise CompileError {
  let loc = pointer_step(pointer, "$id")
  guard id_value is String(text) else {
    invalid_keyword(loc, "expected a URI-reference string")
    return 0
  }
  validate_uri_reference(text, loc)
  match split_at_first(text, '#') {
    (_, Some(f)) if f != "" => {
      invalid_keyword(loc, "$id must not contain a non-empty fragment")
      return 0
    }
    _ => ()
  }
  let identity = canonical_uri(base, text)
  if Uri::parse(identity).scheme is None {
    invalid_keyword(loc, "relative $id requires an absolute base URI")
  }
  let aliases : Array[String] = []
  if pointer == "" && base is Some(key) && key != identity {
    aliases.push(key)
  }
  if builtin_metaschema(identity) is Some(expected) &&
    index.docs[doc].root != expected {
    invalid_keyword(loc, "reserved built-in metaschema identity: " + identity)
  }
  make_resource(index, doc, pointer, Some(identity), aliases, loc, dialect)
}

///|
fn make_resource(
  index : RefIndex,
  doc : Int32,
  pointer : String,
  uri : String?,
  aliases : Array[String],
  location : String,
  dialect : Dialect,
) -> Int32 raise CompileError {
  if uri is Some(identity) && index.registry.contains(identity) {
    invalid_keyword(location, "duplicate resource identity: " + identity)
  }
  for retrieval in aliases {
    if index.registry.contains(retrieval) {
      invalid_keyword(location, "duplicate resource identity: " + retrieval)
    }
  }
  let resource = index.resources.length()
  let doc_uri = match index.docs[doc].identity {
    Some(id) => Some(id)
    None =>
      if pointer == "" {
        uri
      } else {
        index.resources[index.resource_of[index.docs[doc].slots[""]]].document_uri
      }
  }
  index.resources.push({
    uri,
    document_uri: doc_uri,
    root_pointer: pointer,
    dynamic_anchors: Map([]),
    dialect,
  })
  index.sites.push((doc, pointer))
  if uri is Some(identity) {
    index.registry[identity] = resource
  }
  for retrieval in aliases {
    index.registry[retrieval] = resource
  }
  resource
}

///|
fn ensure_slot_resource(
  index : RefIndex,
  slot : Int32,
  limit : Int32,
) -> Int32 raise CompileError {
  if index.resource_of[slot] >= 0 {
    return index.resource_of[slot]
  }
  let doc = index.doc_of[slot]
  let pointer = index.paths[slot]
  let mut inherited = 0
  let mut nearest = -1
  for ancestor, candidate in index.docs[doc].slots {
    if index.resource_of[candidate] >= 0 &&
      ancestor.length() > nearest &&
      (ancestor == "" || pointer.has_prefix(ancestor + "/")) {
      nearest = ancestor.length()
      inherited = index.resource_of[candidate]
    }
  }
  scan_resource(
    index,
    doc,
    index.targets[slot],
    pointer,
    inherited,
    false,
    0,
    limit,
  )
  index.resource_of[slot]
}

///|
fn assign_resource_slot(
  index : RefIndex,
  doc : Int32,
  pointer : String,
  resource : Int32,
) -> Unit {
  if index.docs[doc].slots.get(pointer) is Some(slot) {
    index.resource_of[slot] = resource
  }
}

///|
fn register_anchor(
  index : RefIndex,
  resource : Int32,
  value : Json,
  dynamic : Bool,
  doc : Int32,
  pointer : String,
  location : String,
) -> Unit raise CompileError {
  guard value is String(text) else {
    invalid_keyword(location, "expected a plain-name fragment string")
    return
  }
  if !plain_name(text) {
    invalid_keyword(
      location, "fragment name must start with a letter or underscore and contain only letters, digits, '-', '_' or '.'",
    )
  }
  let dynamic_anchors = index.resources[resource].dynamic_anchors
  let static_anchors = match index.anchors.get(resource) {
    Some(existing) => existing
    None => {
      let fresh : Map[String, Int32] = Map([])
      index.anchors[resource] = fresh
      fresh
    }
  }
  if static_anchors.contains(text) || dynamic_anchors.contains(text) {
    invalid_keyword(location, "duplicate fragment name in resource: " + text)
  }
  let slot = index.docs[doc].slots.get(pointer).unwrap_or(0)
  if dynamic {
    dynamic_anchors[text] = slot
  } else {
    static_anchors[text] = slot
  }
}
