///|
pub fn Schema::compile(
  document : Json,
  base_uri? : String,
  resources? : Map[String, Json],
  max_depth~ : Int32 = 128,
) -> Schema raise CompileError {
  if max_depth < 1 {
    raise CompileError::DepthLimit(max_depth)
  }
  check_schema_json(document, "", 0, max_depth)
  if resources is Some(entries) {
    for _, entry in entries {
      check_schema_json(entry, "", 0, max_depth)
    }
  }
  let index = index_program(document, base_uri, resources, max_depth)
  ignore(compile_into(index, 0, 0, document, "", 0, max_depth))
  while true {
    let pending : Array[Int32] = []
    for res in index.resources {
      if res.dialect.meta_slot is Some(slot) && !index.visited[slot] {
        pending.push(slot)
      }
      for _, slot in res.dynamic_anchors {
        if !index.visited[slot] {
          pending.push(slot)
        }
      }
    }
    if pending.is_empty() {
      break
    }
    for slot in pending {
      ensure_compiled(index, slot, max_depth)
    }
  }
  let program : Program = {
    nodes: index.nodes,
    resources: index.resources,
    collect_evaluated: index.collect_evaluated,
    track_dynamic_scope: index.track_dynamic_scope,
  }
  for res, meta in index.resources {
    if meta.dialect.meta_slot is Some(target) {
      let (doc, pointer) = index.sites[res]
      let slot = slot_at(index, doc, pointer, pointer)
      let valid = evaluate(
        program,
        program.nodes[target],
        index.targets[slot],
        "",
        None,
        0,
        max_depth,
      ) catch {
        EvaluationError::DepthLimit(_) =>
          raise CompileError::DepthLimit(max_depth)
        error => {
          invalid_keyword(pointer, "metaschema evaluation failed: \{error}")
          false
        }
      }
      if !valid {
        invalid_keyword(
          pointer,
          "schema does not satisfy metaschema: " + meta.dialect.uri,
        )
      }
    }
  }
  { plan: program, }
}

///|
fn compile_into(
  index : RefIndex,
  doc : Int32,
  resource : Int32,
  document : Json,
  path : String,
  depth : Int32,
  limit : Int32,
) -> Plan raise CompileError {
  let slots = index.docs[doc].slots
  let resource = match slots.get(path) {
    Some(slot) => {
      let actual = ensure_slot_resource(index, slot, limit)
      index.visited[slot] = true
      actual
    }
    None => resource
  }
  let plan = compile_node(index, doc, resource, document, path, depth, limit)
  if slots.get(path) is Some(slot) {
    index.nodes[slot] = Located(resource, path, plan)
    index.visited[slot] = true
  }
  Located(resource, path, plan)
}

///|
fn check_schema_json(
  value : Json,
  path : String,
  depth : Int32,
  limit : Int32,
) -> Unit raise CompileError {
  if invalid_schema_number_path(value, depth, limit) is Some((suffix, budget)) {
    if budget {
      raise NumericBudget(path=path + suffix)
    }
    invalid_keyword(
      path + suffix,
      "invalid JSON number or numeric representation",
    )
  }
}

///|
fn invalid_schema_number_path(
  value : Json,
  depth : Int32,
  limit : Int32,
) -> (String, Bool)? raise CompileError {
  if depth > limit {
    raise CompileError::DepthLimit(limit)
  }
  match value {
    Number(d, repr=None) =>
      if d.is_inf() || d.is_nan() {
        Some(("", false))
      } else {
        None
      }
    Number(d, repr=Some(t)) =>
      if valid_repr_number(d, t) {
        None
      } else {
        Some(("", lex_number(t) is Budget))
      }
    Object(fields) => {
      for name, c in fields {
        if invalid_schema_number_path(c, depth + 1, limit) is Some((tail, b)) {
          return Some((pointer_step("", name) + tail, b))
        }
      }
      None
    }
    Array(values) => {
      for idx, c in values {
        if invalid_schema_number_path(c, depth + 1, limit) is Some((tail, b)) {
          return Some(("/" + idx.to_string() + tail, b))
        }
      }
      None
    }
    _ => None
  }
}

///|
fn invalid_keyword(path : String, reason : String) -> Unit raise CompileError {
  raise InvalidKeyword(path~, reason~)
}

///|
fn compile_number(
  value : Json,
  path : String,
) -> ExactNumber raise CompileError {
  match ExactNumber::of_json(value) {
    Some(n) => n
    None => {
      invalid_keyword(path, "expected a finite JSON number")
      ExactNumber::from_double(0.0)
    }
  }
}

///|
fn compile_count(
  fields : Map[String, Json],
  key : String,
  path : String,
) -> CountBound? raise CompileError {
  match fields.get(key) {
    None => None
    Some(value) => {
      let loc = pointer_step(path, key)
      let number = compile_number(value, loc)
      let is_int = number.is_integer() catch {
        _ =>
          raise InvalidKeyword(
            path=loc,
            reason="invalid numeric representation",
          )
      }
      let sign = number.sign() catch {
        _ =>
          raise InvalidKeyword(
            path=loc,
            reason="invalid numeric representation",
          )
      }
      if !is_int || sign < 0 {
        invalid_keyword(loc, "expected a nonnegative integer")
      }
      Some(
        CountBound::of_exact(number) catch {
          _ =>
            raise InvalidKeyword(
              path=loc,
              reason="invalid numeric representation",
            )
        },
      )
    }
  }
}

///|
fn compile_strings(
  value : Json,
  path : String,
) -> Array[String] raise CompileError {
  guard value is Array(values) else {
    invalid_keyword(path, "expected an array of unique strings")
    return []
  }
  let strings : Array[String] = []
  let seen : Set[String] = Set([])
  for item in values {
    guard item is String(text) else {
      invalid_keyword(path, "expected an array of unique strings")
      continue
    }
    if seen.contains(text) {
      invalid_keyword(path, "duplicate string")
    }
    seen.insert(text)
    strings.push(text)
  }
  strings
}

///|
fn compile_type(value : Json, path : String) -> ValueType raise CompileError {
  match value {
    "null" => NullType
    "boolean" => BooleanType
    "number" => NumberType
    "integer" => IntegerType
    "string" => StringType
    "array" => ArrayType
    "object" => ObjectType
    _ => {
      invalid_keyword(path, "unknown JSON Schema type")
      NullType
    }
  }
}

///|
fn optional_node(
  index : RefIndex,
  doc : Int32,
  resource : Int32,
  fields : Map[String, Json],
  key : String,
  path : String,
  depth : Int32,
  limit : Int32,
) -> Plan? raise CompileError {
  fields
  .get(key)
  .map(v => {
    compile_into(
      index,
      doc,
      resource,
      v,
      pointer_step(path, key),
      depth + 1,
      limit,
    )
  })
}

///|
fn compile_branches(
  index : RefIndex,
  doc : Int32,
  resource : Int32,
  value : Json,
  path : String,
  depth : Int32,
  limit : Int32,
) -> Array[Plan] raise CompileError {
  guard value is Array(branches) && !branches.is_empty() else {
    invalid_keyword(path, "expected a nonempty array of schemas")
    return []
  }
  branches.mapi((pos, s) => {
    compile_into(
      index,
      doc,
      resource,
      s,
      pointer_step(path, pos.to_string()),
      depth + 1,
      limit,
    )
  })
}

///|
fn compile_pattern_at(
  value : Json,
  path : String,
) -> PatternSupport raise CompileError {
  guard value is String(text) else {
    invalid_keyword(path, "expected a pattern string")
    return compile_pattern("")
  }
  let sup = compile_pattern(text)
  match sup {
    Unsupported(reason~) =>
      raise UnsupportedPattern(path~, pattern=text, reason~)
    Supported(_) => sup
  }
}

///|
fn compile_node(
  index : RefIndex,
  doc : Int32,
  resource : Int32,
  document : Json,
  path : String,
  depth : Int32,
  limit : Int32,
) -> Plan raise CompileError {
  if depth > limit {
    raise CompileError::DepthLimit(limit)
  }
  match document {
    True => return Accept
    False => return Reject(path)
    Object(_) => ()
    _ => {
      invalid_keyword(path, "schema must be an object or boolean")
      return Accept
    }
  }
  guard document is Object(original_fields) else { return Accept }
  let fields = dialect_fields(
    original_fields,
    index.resources[resource].dialect,
  )
  let rules : Array[Rule] = []
  let annotations : Array[Annotation] = []
  let mut uneval_props : (Plan, String)? = None
  let mut uneval_items : (Plan, String)? = None
  for key, value in fields {
    let loc = pointer_step(path, key)
    match key {
      "$schema" => {
        guard value is String(uri) else {
          invalid_keyword(loc, "expected a dialect URI")
          continue
        }
        ignore(resolve_dialect(index, uri, loc, limit))
      }
      "$ref" => {
        guard value is String(ref_str) else {
          invalid_keyword(loc, "expected a reference URI string")
          continue
        }
        rules.push(Ref(resolve_ref(index, resource, ref_str, loc, limit)))
      }
      "$dynamicRef" => {
        guard value is String(ref_str) else {
          invalid_keyword(loc, "expected a reference URI string")
          continue
        }
        let (slot, name) = resolve_dynamic_ref(
          index, resource, ref_str, loc, limit,
        )
        if name is Some(_) {
          index.track_dynamic_scope = true
        }
        rules.push(DynamicRef(slot, name))
      }
      "$id" | "$anchor" | "$dynamicAnchor" | "$vocabulary" => ()
      "unevaluatedProperties" => {
        index.collect_evaluated = true
        uneval_props = Some(
          (
            compile_into(index, doc, resource, value, loc, depth + 1, limit),
            loc,
          ),
        )
      }
      "unevaluatedItems" => {
        index.collect_evaluated = true
        uneval_items = Some(
          (
            compile_into(index, doc, resource, value, loc, depth + 1, limit),
            loc,
          ),
        )
      }
      "$defs" => {
        guard value is Object(defs) else {
          invalid_keyword(loc, "expected a map of schemas")
          continue
        }
        for n, s in defs {
          ignore(
            compile_into(
              index,
              doc,
              resource,
              s,
              pointer_step(loc, n),
              depth + 1,
              limit,
            ),
          )
        }
      }
      "type" => {
        let types = match value {
          Array(_) => {
            let names = compile_strings(value, loc)
            if names.is_empty() {
              invalid_keyword(loc, "type array must not be empty")
            }
            names.map(n => compile_type(Json::string(n), loc))
          }
          _ => [compile_type(value, loc)]
        }
        rules.push(Types(types, loc))
      }
      "const" => rules.push(Constant(owned_json(value), loc))
      "enum" => {
        guard value is Array(vals) else {
          invalid_keyword(loc, "expected an array of enum values")
          continue
        }
        rules.push(Enumeration(vals.map(owned_json), loc))
      }
      "minimum" | "exclusiveMinimum" =>
        rules.push(
          Lower(compile_number(value, loc), key == "exclusiveMinimum", loc),
        )
      "maximum" | "exclusiveMaximum" =>
        rules.push(
          Upper(compile_number(value, loc), key == "exclusiveMaximum", loc),
        )
      "multipleOf" => {
        let div = compile_number(value, loc)
        let s = div.sign() catch {
          _ =>
            raise InvalidKeyword(
              path=loc,
              reason="invalid numeric representation",
            )
        }
        if s <= 0 {
          invalid_keyword(loc, "multipleOf must be strictly positive")
        }
        rules.push(Multiple(div, loc))
      }
      "pattern" => rules.push(Pattern(compile_pattern_at(value, loc), loc))
      "allOf" =>
        rules.push(
          All(
            compile_branches(index, doc, resource, value, loc, depth, limit),
            loc,
          ),
        )
      "anyOf" =>
        rules.push(
          Any(
            compile_branches(index, doc, resource, value, loc, depth, limit),
            loc,
          ),
        )
      "oneOf" =>
        rules.push(
          One(
            compile_branches(index, doc, resource, value, loc, depth, limit),
            loc,
          ),
        )
      "not" =>
        rules.push(
          Negate(
            compile_into(index, doc, resource, value, loc, depth + 1, limit),
            loc,
          ),
        )
      "title"
      | "description"
      | "$comment"
      | "format"
      | "contentEncoding"
      | "contentMediaType" => {
        if !(value is String(_)) {
          invalid_keyword(loc, "expected a string annotation")
        }
        if key != "$comment" {
          annotations.push({ location: loc, value: owned_json(value), })
        }
      }
      "default" =>
        annotations.push({ location: loc, value: owned_json(value), })
      "deprecated" | "readOnly" | "writeOnly" => {
        if !(value is (True | False)) {
          invalid_keyword(loc, "expected a boolean annotation")
        }
        annotations.push({ location: loc, value: owned_json(value), })
      }
      "examples" => {
        if !(value is Array(_)) {
          invalid_keyword(loc, "expected an array annotation")
        }
        annotations.push({ location: loc, value: owned_json(value), })
      }
      "contentSchema" => {
        ignore(compile_into(index, doc, resource, value, loc, depth + 1, limit))
        annotations.push({ location: loc, value: owned_json(value), })
      }
      _ => ()
    }
  }
  if !annotations.is_empty() {
    rules.push(Annotations(annotations))
  }
  let min_len = compile_count(fields, "minLength", path)
  let max_len = compile_count(fields, "maxLength", path)
  if min_len is Some(_) || max_len is Some(_) {
    rules.push(StringLength(min_len, max_len, path))
  }
  let cond = optional_node(
    index, doc, resource, fields, "if", path, depth, limit,
  )
  let cons = optional_node(
    index, doc, resource, fields, "then", path, depth, limit,
  )
  let alt = optional_node(
    index, doc, resource, fields, "else", path, depth, limit,
  )
  if cond is Some(pred) {
    rules.push(Conditional(pred, cons, alt))
  }
  let properties : Map[String, Plan] = Map([])
  if fields.get("properties") is Some(v) {
    guard v is Object(schemas) else {
      invalid_keyword(
        pointer_step(path, "properties"),
        "expected a map of schemas",
      )
      return Accept
    }
    let base_p = pointer_step(path, "properties")
    for n, s in schemas {
      properties.set(
        n,
        compile_into(
          index,
          doc,
          resource,
          s,
          pointer_step(base_p, n),
          depth + 1,
          limit,
        ),
      )
    }
  }
  let patterns : Array[(PatternSupport, Plan)] = []
  if fields.get("patternProperties") is Some(v) {
    guard v is Object(schemas) else {
      invalid_keyword(
        pointer_step(path, "patternProperties"),
        "expected a map of schemas",
      )
      return Accept
    }
    let base_p = pointer_step(path, "patternProperties")
    for expr, s in schemas {
      let loc = pointer_step(base_p, expr)
      patterns.push(
        (
          compile_pattern_at(Json::string(expr), loc),
          compile_into(index, doc, resource, s, loc, depth + 1, limit),
        ),
      )
    }
  }
  let required = match fields.get("required") {
    Some(v) => compile_strings(v, pointer_step(path, "required"))
    None => []
  }
  let dependent_required : Array[(String, Array[String])] = []
  if fields.get("dependentRequired") is Some(v) {
    guard v is Object(deps) else {
      invalid_keyword(pointer_step(path, "dependentRequired"), "expected a map")
      return Accept
    }
    let base_p = pointer_step(path, "dependentRequired")
    for n, ns in deps {
      dependent_required.push((n, compile_strings(ns, pointer_step(base_p, n))))
    }
  }
  let dependent_schemas : Array[(String, Plan)] = []
  if fields.get("dependentSchemas") is Some(v) {
    guard v is Object(deps) else {
      invalid_keyword(pointer_step(path, "dependentSchemas"), "expected a map")
      return Accept
    }
    let base_p = pointer_step(path, "dependentSchemas")
    for n, s in deps {
      dependent_schemas.push(
        (
          n,
          compile_into(
            index,
            doc,
            resource,
            s,
            pointer_step(base_p, n),
            depth + 1,
            limit,
          ),
        ),
      )
    }
  }
  let object_plan : ObjectPlan = {
    path,
    properties,
    patterns,
    required,
    dependent_required,
    dependent_schemas,
    additional: optional_node(
      index, doc, resource, fields, "additionalProperties", path, depth, limit,
    ),
    names: optional_node(
      index, doc, resource, fields, "propertyNames", path, depth, limit,
    ),
    minimum: compile_count(fields, "minProperties", path),
    maximum: compile_count(fields, "maxProperties", path),
  }
  if [
      "properties", "patternProperties", "required", "additionalProperties", "propertyNames",
      "minProperties", "maxProperties", "dependentRequired", "dependentSchemas",
    ].any(k => fields.contains(k)) {
    rules.push(Objects(object_plan))
  }
  let prefix = match fields.get("prefixItems") {
    None => []
    Some(v) =>
      compile_branches(
        index,
        doc,
        resource,
        v,
        pointer_step(path, "prefixItems"),
        depth,
        limit,
      )
  }
  let unique = match fields.get("uniqueItems") {
    Some(True) => true
    None | Some(False) => false
    _ => {
      invalid_keyword(pointer_step(path, "uniqueItems"), "expected a boolean")
      false
    }
  }
  let array_plan : ArrayPlan = {
    path,
    prefix,
    unique,
    items: optional_node(
      index, doc, resource, fields, "items", path, depth, limit,
    ),
    contains: optional_node(
      index, doc, resource, fields, "contains", path, depth, limit,
    ),
    min_contains: compile_count(fields, "minContains", path).unwrap_or(
      CountBound::of_int(1),
    ),
    max_contains: compile_count(fields, "maxContains", path),
    minimum: compile_count(fields, "minItems", path),
    maximum: compile_count(fields, "maxItems", path),
  }
  if [
      "prefixItems", "items", "contains", "minContains", "maxContains", "minItems",
      "maxItems", "uniqueItems",
    ].any(k => fields.contains(k)) {
    rules.push(Arrays(array_plan))
  }
  if uneval_props is Some((p, loc)) {
    rules.push(UnevaluatedProperties(p, loc))
  }
  if uneval_items is Some((p, loc)) {
    rules.push(UnevaluatedItems(p, loc))
  }
  Rules(rules)
}
