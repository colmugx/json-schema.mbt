///|
pub(all) enum OutputFormat {
  Flag
  Basic
  Detailed
  Verbose
}

///|
pub(all) struct OutputUnit {
  valid : Bool
  keyword_location : String
  absolute_keyword_location : String?
  instance_location : String
  error : String?
  annotation : Json?
  errors : Array[OutputUnit]
  annotations : Array[OutputUnit]
}

///|
pub fn OutputUnit::to_json(self : OutputUnit) -> Json {
  let m : Map[String, Json] = Map([])
  m.set("valid", Json::boolean(self.valid))
  m.set("keywordLocation", Json::string(self.keyword_location))
  m.set("instanceLocation", Json::string(self.instance_location))
  if self.absolute_keyword_location is Some(loc) {
    m.set("absoluteKeywordLocation", Json::string(loc))
  }
  if self.error is Some(msg) {
    m.set("error", Json::string(msg))
  }
  if self.annotation is Some(v) {
    m.set("annotation", v)
  }
  if !self.errors.is_empty() {
    m.set("errors", Json::array(self.errors.map(u => u.to_json())))
  }
  if !self.annotations.is_empty() {
    m.set("annotations", Json::array(self.annotations.map(u => u.to_json())))
  }
  Json::object(m)
}

///|
pub impl Show for OutputUnit with fn output(self, logger) {
  logger.write_string(self.to_json().stringify())
}

///|
pub extend OutputUnit with Show::{to_string, output}

///|
pub fn Schema::output(
  self : Schema,
  value : Json,
  format~ : OutputFormat = Basic,
  max_depth~ : Int32 = 128,
) -> OutputUnit raise {
  check_instance(value, 0, max_depth)
  match format {
    Flag =>
      if evaluate(self.plan, self.plan.nodes[0], value, "", None, 0, max_depth) {
        output_unit(self.plan, 0, "", "", true)
      } else {
        output_unit(
          self.plan,
          0,
          "",
          "",
          false,
          error="schema does not validate the instance",
        )
      }
    Basic => basic_output(collect_tree(self.plan, value, max_depth))
    Detailed => detailed_output(collect_tree(self.plan, value, max_depth))
    Verbose => collect_tree(self.plan, value, max_depth)
  }
}

///|
fn collect_tree(
  program : Program,
  value : Json,
  limit : Int32,
) -> OutputUnit raise {
  collect_node(program, 0, "", program.nodes[0], value, "", 0, limit, [], None)
}

///|
fn absolute_keyword_location(
  program : Program,
  resource : Int32,
  location : String,
) -> String? {
  let meta = program.resources[resource]
  let base = match meta.uri {
    Some(u) => Some(u)
    None => meta.document_uri
  }
  match base {
    Some(b) => {
      let rel = if location.has_prefix(meta.root_pointer) {
        location[meta.root_pointer.length():].to_owned()
      } else {
        location
      }
      Some(if rel == "" { b } else { b + "#" + rel })
    }
    None => None
  }
}

///|
fn output_unit(
  program : Program,
  resource : Int32,
  keyword_location : String,
  instance_location : String,
  valid : Bool,
  error? : String,
  annotation? : Json,
  errors~ : Array[OutputUnit] = [],
  annotations~ : Array[OutputUnit] = [],
) -> OutputUnit {
  {
    valid,
    keyword_location,
    absolute_keyword_location: absolute_keyword_location(
      program, resource, keyword_location,
    ),
    instance_location,
    error,
    annotation,
    errors,
    annotations,
  }
}

///|
priv struct RuleOutput {
  valid : Bool
  errors : Array[OutputUnit]
  annotations : Array[OutputUnit]
}

///|
fn rule_output(
  valid : Bool,
  errors~ : Array[OutputUnit] = [],
  annotations~ : Array[OutputUnit] = [],
) -> RuleOutput {
  { valid, errors, annotations, }
}

///|
fn rule_check(
  program : Program,
  resource : Int32,
  location : String,
  instance_path : String,
  ok : Bool,
  msg : String,
) -> RuleOutput {
  if ok {
    rule_output(true)
  } else {
    rule_output(false, errors=[
      output_unit(program, resource, location, instance_path, false, error=msg),
    ])
  }
}

///|
fn append_units(into : Array[OutputUnit], source : Array[OutputUnit]) -> Unit {
  for u in source {
    into.push(u)
  }
}

///|
fn collect_node(
  program : Program,
  resource : Int32,
  node_path : String,
  plan : Plan,
  value : Json,
  instance_path : String,
  depth : Int32,
  limit : Int32,
  scope : Array[Int32],
  evaluated : EvaluationMarks?,
) -> OutputUnit raise {
  if depth > limit {
    raise EvaluationError::DepthLimit(limit)
  }
  match plan {
    Pending => abort("uncompiled schema arena slot")
    Located(next_res, next_path, inner) => {
      let next_scope = if !program.track_dynamic_scope ||
        scope.last() == Some(next_res) {
        scope
      } else {
        let next = scope.copy()
        next.push(next_res)
        next
      }
      collect_node(
        program, next_res, next_path, inner, value, instance_path, depth, limit,
        next_scope, evaluated,
      )
    }
    Accept => output_unit(program, resource, node_path, instance_path, true)
    Reject(loc) =>
      output_unit(
        program,
        resource,
        loc,
        instance_path,
        false,
        error="boolean schema rejects every instance",
      )
    Rules(rules) => {
      let marks = fresh_marks(
        program.collect_evaluated && value is (Object(_) | Array(_)),
      )
      let errors : Array[OutputUnit] = []
      let annotations : Array[OutputUnit] = []
      let metadata : Array[OutputUnit] = []
      let mut valid = true
      for rule in rules {
        match rule {
          Annotations(items) =>
            for item in items {
              metadata.push(
                output_unit(
                  program,
                  resource,
                  item.location,
                  instance_path,
                  true,
                  annotation=item.value,
                ),
              )
            }
          UnevaluatedProperties(_, _) | UnevaluatedItems(_, _) => ()
          _ => {
            let res = collect_rule(
              program, resource, rule, value, instance_path, depth, limit, scope,
              marks,
            )
            if res.valid {
              append_units(annotations, res.annotations)
            } else {
              valid = false
              append_units(errors, res.errors)
            }
          }
        }
      }
      if program.collect_evaluated {
        for rule in rules {
          if rule is (UnevaluatedProperties(_, _) | UnevaluatedItems(_, _)) {
            let res = collect_rule(
              program, resource, rule, value, instance_path, depth, limit, scope,
              marks,
            )
            if res.valid {
              append_units(annotations, res.annotations)
            } else {
              valid = false
              append_units(errors, res.errors)
            }
          }
        }
      }
      if valid {
        merge_marks(evaluated, marks)
        append_units(metadata, annotations)
        output_unit(
          program,
          resource,
          node_path,
          instance_path,
          true,
          annotations=metadata,
        )
      } else {
        output_unit(program, resource, node_path, instance_path, false, errors~)
      }
    }
  }
}

///|
fn collect_rule(
  program : Program,
  resource : Int32,
  rule : Rule,
  value : Json,
  instance_path : String,
  depth : Int32,
  limit : Int32,
  scope : Array[Int32],
  evaluated : EvaluationMarks?,
) -> RuleOutput raise {
  match rule {
    Annotations(_) => rule_output(true)
    Types(types, loc) =>
      rule_check(
        program,
        resource,
        loc,
        instance_path,
        types.any(k => matches_type(k, value, instance_path)),
        "instance has none of the permitted types",
      )
    Constant(expected, loc) =>
      rule_check(
        program,
        resource,
        loc,
        instance_path,
        schema_equal(value, expected),
        "instance differs from the constant",
      )
    Enumeration(values, loc) =>
      rule_check(
        program,
        resource,
        loc,
        instance_path,
        values.any(e => schema_equal(value, e)),
        "instance is not an enumerated value",
      )
    Lower(bound, ex, loc) => {
      guard value is Number(_, ..) else { return rule_output(true) }
      let ord = numeric_value(value, instance_path).compare(bound)
      rule_check(
        program,
        resource,
        loc,
        instance_path,
        if ex {
          ord > 0
        } else {
          ord >= 0
        },
        "number is below its lower bound",
      )
    }
    Upper(bound, ex, loc) => {
      guard value is Number(_, ..) else { return rule_output(true) }
      let ord = numeric_value(value, instance_path).compare(bound)
      rule_check(
        program,
        resource,
        loc,
        instance_path,
        if ex {
          ord < 0
        } else {
          ord <= 0
        },
        "number exceeds its upper bound",
      )
    }
    Multiple(divisor, loc) => {
      guard value is Number(_, ..) else { return rule_output(true) }
      rule_check(
        program,
        resource,
        loc,
        instance_path,
        check_multiple(value, divisor, instance_path),
        "number is not an exact multiple",
      )
    }
    StringLength(min, max, loc) => {
      guard value is String(text) else { return rule_output(true) }
      let len = text.char_length()
      let errors : Array[OutputUnit] = []
      if min is Some(b) && b.above(len) {
        errors.push(
          output_unit(
            program,
            resource,
            pointer_step(loc, "minLength"),
            instance_path,
            false,
            error="string has too few Unicode code points",
          ),
        )
      }
      if max is Some(b) && b.below(len) {
        errors.push(
          output_unit(
            program,
            resource,
            pointer_step(loc, "maxLength"),
            instance_path,
            false,
            error="string has too many Unicode code points",
          ),
        )
      }
      rule_output(errors.is_empty(), errors~)
    }
    Pattern(pattern, loc) => {
      guard value is String(text) else { return rule_output(true) }
      rule_check(
        program,
        resource,
        loc,
        instance_path,
        pattern_matches(pattern, text),
        "string does not match the pattern",
      )
    }
    Objects(plan) =>
      collect_object(
        program, resource, plan, value, instance_path, depth, limit, scope, evaluated,
      )
    Arrays(plan) =>
      collect_array(
        program, resource, plan, value, instance_path, depth, limit, scope, evaluated,
      )
    All(branches, loc) => {
      let marks = fresh_marks(evaluated is Some(_))
      let b_err : Array[OutputUnit] = []
      let b_ann : Array[OutputUnit] = []
      let mut valid = true
      for b in branches {
        let node = collect_node(
          program,
          resource,
          "",
          b,
          value,
          instance_path,
          depth + 1,
          limit,
          scope,
          marks,
        )
        if node.valid {
          append_units(b_ann, node.annotations)
        } else {
          valid = false
          b_err.push(node)
        }
      }
      if valid {
        merge_marks(evaluated, marks)
        rule_output(true, annotations=b_ann)
      } else {
        rule_output(false, errors=[
          output_unit(
            program,
            resource,
            loc,
            instance_path,
            false,
            errors=b_err,
          ),
        ])
      }
    }
    Any(branches, loc) => {
      let marks = fresh_marks(evaluated is Some(_))
      let b_ann : Array[OutputUnit] = []
      let mut matched = false
      for b in branches {
        let node = collect_node(
          program,
          resource,
          "",
          b,
          value,
          instance_path,
          depth + 1,
          limit,
          scope,
          marks,
        )
        if node.valid {
          matched = true
          append_units(b_ann, node.annotations)
        }
      }
      if matched {
        merge_marks(evaluated, marks)
        rule_output(true, annotations=b_ann)
      } else {
        rule_output(false, errors=[
          output_unit(
            program,
            resource,
            loc,
            instance_path,
            false,
            error="no branch matched",
          ),
        ])
      }
    }
    One(branches, loc) => {
      let marks = fresh_marks(evaluated is Some(_))
      let matching : Array[OutputUnit] = []
      for b in branches {
        let node = collect_node(
          program,
          resource,
          "",
          b,
          value,
          instance_path,
          depth + 1,
          limit,
          scope,
          marks,
        )
        if node.valid {
          matching.push(node)
          if matching.length() > 1 {
            break
          }
        }
      }
      if matching.length() == 1 {
        merge_marks(evaluated, marks)
        rule_output(true, annotations=matching[0].annotations)
      } else {
        rule_output(false, errors=[
          output_unit(
            program,
            resource,
            loc,
            instance_path,
            false,
            error="expected exactly one matching branch",
          ),
        ])
      }
    }
    Negate(branch, loc) => {
      let node = collect_node(
        program,
        resource,
        "",
        branch,
        value,
        instance_path,
        depth + 1,
        limit,
        scope,
        None,
      )
      rule_check(
        program,
        resource,
        loc,
        instance_path,
        !node.valid,
        "negated schema matched",
      )
    }
    Conditional(pred, cons, alt) => {
      let p_marks = fresh_marks(evaluated is Some(_))
      let cond = collect_node(
        program,
        resource,
        "",
        pred,
        value,
        instance_path,
        depth + 1,
        limit,
        scope,
        p_marks,
      )
      if cond.valid {
        merge_marks(evaluated, p_marks)
      }
      match (if cond.valid { cons } else { alt }) {
        Some(b) => {
          let node = collect_node(
            program,
            resource,
            "",
            b,
            value,
            instance_path,
            depth + 1,
            limit,
            scope,
            evaluated,
          )
          if node.valid {
            rule_output(true, annotations=node.annotations)
          } else {
            rule_output(false, errors=[node])
          }
        }
        None => rule_output(true)
      }
    }
    Ref(target) =>
      collect_reference(
        program, target, value, instance_path, depth, limit, scope, evaluated,
      )
    DynamicRef(initial, name) => {
      let mut target = initial
      if name is Some(name) {
        for res in scope {
          if program.resources[res].dynamic_anchors.get(name) is Some(slot) {
            target = slot
            break
          }
        }
      }
      collect_reference(
        program, target, value, instance_path, depth, limit, scope, evaluated,
      )
    }
    UnevaluatedProperties(schema, loc) =>
      collect_unevaluated_properties(
        program, resource, schema, loc, value, instance_path, depth, limit, scope,
        evaluated,
      )
    UnevaluatedItems(schema, loc) =>
      collect_unevaluated_items(
        program, resource, schema, loc, value, instance_path, depth, limit, scope,
        evaluated,
      )
  }
}

///|
fn collect_reference(
  program : Program,
  target : Int32,
  value : Json,
  instance_path : String,
  depth : Int32,
  limit : Int32,
  scope : Array[Int32],
  evaluated : EvaluationMarks?,
) -> RuleOutput raise {
  let node = collect_node(
    program,
    0,
    "",
    program.nodes[target],
    value,
    instance_path,
    depth + 1,
    limit,
    scope,
    evaluated,
  )
  if node.valid {
    rule_output(true, annotations=node.annotations)
  } else {
    rule_output(false, errors=[node])
  }
}

///|
fn collect_unevaluated_properties(
  program : Program,
  resource : Int32,
  schema : Plan,
  location : String,
  value : Json,
  instance_path : String,
  depth : Int32,
  limit : Int32,
  scope : Array[Int32],
  evaluated : EvaluationMarks?,
) -> RuleOutput raise {
  guard value is Object(fields) else { return rule_output(true) }
  let errors : Array[OutputUnit] = []
  let annotations : Array[OutputUnit] = []
  let applied : Array[String] = []
  let mut valid = true
  for name, child in fields {
    if evaluated is Some(marks) && marks.properties.contains(name) {
      continue
    }
    applied.push(name)
    let node = collect_node(
      program,
      resource,
      "",
      schema,
      child,
      pointer_step(instance_path, name),
      depth + 1,
      limit,
      scope,
      None,
    )
    if node.valid {
      append_units(annotations, node.annotations)
    } else {
      valid = false
      errors.push(node)
    }
  }
  if valid {
    if evaluated is Some(marks) {
      for name in applied {
        marks.properties.insert(name)
      }
    }
    let ann = Json::array(applied.map(n => Json::string(n)))
    rule_output(true, annotations=[
      output_unit(
        program,
        resource,
        location,
        instance_path,
        true,
        annotation=ann,
        annotations~,
      ),
    ])
  } else {
    rule_output(false, errors=[
      output_unit(program, resource, location, instance_path, false, errors~),
    ])
  }
}

///|
fn collect_unevaluated_items(
  program : Program,
  resource : Int32,
  schema : Plan,
  location : String,
  value : Json,
  instance_path : String,
  depth : Int32,
  limit : Int32,
  scope : Array[Int32],
  evaluated : EvaluationMarks?,
) -> RuleOutput raise {
  guard value is Array(values) else { return rule_output(true) }
  let errors : Array[OutputUnit] = []
  let annotations : Array[OutputUnit] = []
  let mut valid = true
  for index, child in values {
    if evaluated is Some(marks) && marks.items.contains(index) {
      continue
    }
    let node = collect_node(
      program,
      resource,
      "",
      schema,
      child,
      pointer_step(instance_path, index.to_string()),
      depth + 1,
      limit,
      scope,
      None,
    )
    if node.valid {
      append_units(annotations, node.annotations)
    } else {
      valid = false
      errors.push(node)
    }
  }
  if valid {
    if evaluated is Some(marks) {
      for index in 0..<values.length() {
        marks.items.insert(index)
      }
    }
    rule_output(true, annotations=[
      output_unit(
        program,
        resource,
        location,
        instance_path,
        true,
        annotation=Json::boolean(true),
        annotations~,
      ),
    ])
  } else {
    rule_output(false, errors=[
      output_unit(program, resource, location, instance_path, false, errors~),
    ])
  }
}

///|
fn collect_object(
  program : Program,
  resource : Int32,
  plan : ObjectPlan,
  value : Json,
  instance_path : String,
  depth : Int32,
  limit : Int32,
  scope : Array[Int32],
  evaluated : EvaluationMarks?,
) -> RuleOutput raise {
  guard value is Object(fields) else { return rule_output(true) }
  let errors : Array[OutputUnit] = []
  let annotations : Array[OutputUnit] = []
  let mut valid = true
  if plan.minimum is Some(b) && b.above(fields.length()) {
    valid = false
    errors.push(
      output_unit(
        program,
        resource,
        pointer_step(plan.path, "minProperties"),
        instance_path,
        false,
        error="object has too few properties",
      ),
    )
  }
  if plan.maximum is Some(b) && b.below(fields.length()) {
    valid = false
    errors.push(
      output_unit(
        program,
        resource,
        pointer_step(plan.path, "maxProperties"),
        instance_path,
        false,
        error="object has too many properties",
      ),
    )
  }
  for name in plan.required {
    if !fields.contains(name) {
      valid = false
      errors.push(
        output_unit(
          program,
          resource,
          pointer_step(plan.path, "required"),
          instance_path,
          false,
          error="missing required property: " + name,
        ),
      )
    }
  }
  let has_eval = evaluated is Some(_)
  let p_marks = fresh_marks(has_eval)
  let pat_marks = fresh_marks(has_eval)
  let add_marks = fresh_marks(has_eval)
  let p_err : Array[OutputUnit] = []
  let p_ann : Array[OutputUnit] = []
  let p_names : Array[String] = []
  let pat_err : Array[OutputUnit] = []
  let pat_ann : Array[OutputUnit] = []
  let pat_names : Array[String] = []
  let add_err : Array[OutputUnit] = []
  let add_ann : Array[OutputUnit] = []
  let add_names : Array[String] = []
  let names_err : Array[OutputUnit] = []
  let mut p_valid = true
  let mut pat_valid = true
  let mut add_valid = true
  let mut names_valid = true
  for name, child in fields {
    let cp = pointer_step(instance_path, name)
    let mut covered = false
    if plan.properties.get(name) is Some(schema) {
      covered = true
      p_names.push(name)
      let node = collect_node(
        program,
        resource,
        "",
        schema,
        child,
        cp,
        depth + 1,
        limit,
        scope,
        None,
      )
      if node.valid {
        append_units(p_ann, node.annotations)
      } else {
        p_valid = false
        p_err.push(node)
      }
      if p_marks is Some(m) {
        m.properties.insert(name)
      }
    }
    for entry in plan.patterns {
      let (pat, schema) = entry
      if pattern_matches(pat, name) {
        covered = true
        pat_names.push(name)
        let node = collect_node(
          program,
          resource,
          "",
          schema,
          child,
          cp,
          depth + 1,
          limit,
          scope,
          None,
        )
        if node.valid {
          append_units(pat_ann, node.annotations)
        } else {
          pat_valid = false
          pat_err.push(node)
        }
        if pat_marks is Some(m) {
          m.properties.insert(name)
        }
      }
    }
    if !covered && plan.additional is Some(schema) {
      add_names.push(name)
      let node = collect_node(
        program,
        resource,
        "",
        schema,
        child,
        cp,
        depth + 1,
        limit,
        scope,
        None,
      )
      if node.valid {
        append_units(add_ann, node.annotations)
      } else {
        add_valid = false
        add_err.push(node)
      }
      if add_marks is Some(m) {
        m.properties.insert(name)
      }
    }
    if plan.names is Some(schema) {
      let node = collect_node(
        program,
        resource,
        "",
        schema,
        Json::string(name),
        cp,
        depth + 1,
        limit,
        scope,
        None,
      )
      if !node.valid {
        names_valid = false
        names_err.push(node)
      }
    }
  }
  if !plan.properties.is_empty() {
    if p_valid {
      annotations.push(
        output_unit(
          program,
          resource,
          pointer_step(plan.path, "properties"),
          instance_path,
          true,
          annotation=Json::array(p_names.map(n => Json::string(n))),
          annotations=p_ann,
        ),
      )
    } else {
      valid = false
      errors.push(
        output_unit(
          program,
          resource,
          pointer_step(plan.path, "properties"),
          instance_path,
          false,
          errors=p_err,
        ),
      )
    }
  }
  if p_valid {
    merge_marks(evaluated, p_marks)
  }
  if !plan.patterns.is_empty() {
    if pat_valid {
      annotations.push(
        output_unit(
          program,
          resource,
          pointer_step(plan.path, "patternProperties"),
          instance_path,
          true,
          annotation=Json::array(pat_names.map(n => Json::string(n))),
          annotations=pat_ann,
        ),
      )
    } else {
      valid = false
      errors.push(
        output_unit(
          program,
          resource,
          pointer_step(plan.path, "patternProperties"),
          instance_path,
          false,
          errors=pat_err,
        ),
      )
    }
  }
  if pat_valid {
    merge_marks(evaluated, pat_marks)
  }
  if plan.additional is Some(_) {
    if add_valid {
      annotations.push(
        output_unit(
          program,
          resource,
          pointer_step(plan.path, "additionalProperties"),
          instance_path,
          true,
          annotation=Json::array(add_names.map(n => Json::string(n))),
          annotations=add_ann,
        ),
      )
    } else {
      valid = false
      errors.push(
        output_unit(
          program,
          resource,
          pointer_step(plan.path, "additionalProperties"),
          instance_path,
          false,
          errors=add_err,
        ),
      )
    }
  }
  if add_valid {
    merge_marks(evaluated, add_marks)
  }
  if plan.names is Some(_) && !names_valid {
    valid = false
    errors.push(
      output_unit(
        program,
        resource,
        pointer_step(plan.path, "propertyNames"),
        instance_path,
        false,
        errors=names_err,
      ),
    )
  }
  for entry in plan.dependent_required {
    let (trigger, names) = entry
    if fields.contains(trigger) {
      for name in names {
        if !fields.contains(name) {
          valid = false
          errors.push(
            output_unit(
              program,
              resource,
              pointer_step(
                pointer_step(plan.path, "dependentRequired"),
                trigger,
              ),
              instance_path,
              false,
              error="missing dependent property: " + name,
            ),
          )
        }
      }
    }
  }
  let dep_marks = fresh_marks(has_eval)
  let dep_err : Array[OutputUnit] = []
  let dep_ann : Array[OutputUnit] = []
  let mut dep_valid = true
  for entry in plan.dependent_schemas {
    let (trigger, schema) = entry
    if fields.contains(trigger) {
      let node = collect_node(
        program,
        resource,
        "",
        schema,
        value,
        instance_path,
        depth + 1,
        limit,
        scope,
        dep_marks,
      )
      if node.valid {
        append_units(dep_ann, node.annotations)
      } else {
        dep_valid = false
        dep_err.push(node)
      }
    }
  }
  if dep_valid {
    merge_marks(evaluated, dep_marks)
    append_units(annotations, dep_ann)
  } else {
    valid = false
    errors.push(
      output_unit(
        program,
        resource,
        pointer_step(plan.path, "dependentSchemas"),
        instance_path,
        false,
        errors=dep_err,
      ),
    )
  }
  if valid {
    rule_output(true, annotations~)
  } else {
    rule_output(false, errors~)
  }
}

///|
fn collect_array(
  program : Program,
  resource : Int32,
  plan : ArrayPlan,
  value : Json,
  instance_path : String,
  depth : Int32,
  limit : Int32,
  scope : Array[Int32],
  evaluated : EvaluationMarks?,
) -> RuleOutput raise {
  guard value is Array(values) else { return rule_output(true) }
  let errors : Array[OutputUnit] = []
  let annotations : Array[OutputUnit] = []
  let mut valid = true
  if plan.minimum is Some(b) && b.above(values.length()) {
    valid = false
    errors.push(
      output_unit(
        program,
        resource,
        pointer_step(plan.path, "minItems"),
        instance_path,
        false,
        error="array has too few items",
      ),
    )
  }
  if plan.maximum is Some(b) && b.below(values.length()) {
    valid = false
    errors.push(
      output_unit(
        program,
        resource,
        pointer_step(plan.path, "maxItems"),
        instance_path,
        false,
        error="array has too many items",
      ),
    )
  }
  let pfx_err : Array[OutputUnit] = []
  let pfx_ann : Array[OutputUnit] = []
  let itm_err : Array[OutputUnit] = []
  let itm_ann : Array[OutputUnit] = []
  let mut pfx_valid = true
  let mut itm_valid = true
  let mut matches = 0
  let cnt_ann : Array[OutputUnit] = []
  let cnt_idx : Array[Int32] = []
  for index, child in values {
    let cp = pointer_step(instance_path, index.to_string())
    if index < plan.prefix.length() {
      let node = collect_node(
        program,
        resource,
        "",
        plan.prefix[index],
        child,
        cp,
        depth + 1,
        limit,
        scope,
        None,
      )
      if node.valid {
        append_units(pfx_ann, node.annotations)
      } else {
        pfx_valid = false
        pfx_err.push(node)
      }
    } else if plan.items is Some(schema) {
      let node = collect_node(
        program,
        resource,
        "",
        schema,
        child,
        cp,
        depth + 1,
        limit,
        scope,
        None,
      )
      if node.valid {
        append_units(itm_ann, node.annotations)
      } else {
        itm_valid = false
        itm_err.push(node)
      }
    }
    if plan.contains is Some(schema) {
      let node = collect_node(
        program,
        resource,
        "",
        schema,
        child,
        cp,
        depth + 1,
        limit,
        scope,
        None,
      )
      if node.valid {
        matches += 1
        cnt_idx.push(index)
        append_units(cnt_ann, node.annotations)
      }
    }
    if plan.unique {
      let mut dup = false
      for prev in 0..<index {
        if schema_equal(values[prev], child) {
          dup = true
          break
        }
      }
      if dup {
        valid = false
        errors.push(
          output_unit(
            program,
            resource,
            pointer_step(plan.path, "uniqueItems"),
            cp,
            false,
            error="array contains equal items",
          ),
        )
      }
    }
  }
  if pfx_valid && evaluated is Some(m) {
    for index in 0..<values.length().min(plan.prefix.length()) {
      m.items.insert(index)
    }
  }
  if itm_valid && plan.items is Some(_) && evaluated is Some(m) {
    for index in plan.prefix.length()..<values.length() {
      m.items.insert(index)
    }
  }
  if !plan.prefix.is_empty() {
    if pfx_valid {
      let applied = values.length().min(plan.prefix.length())
      let annotation = if applied > 0 {
        Some(Json::number((applied - 1).to_double()))
      } else {
        None
      }
      annotations.push(
        output_unit(
          program,
          resource,
          pointer_step(plan.path, "prefixItems"),
          instance_path,
          true,
          annotation?,
          annotations=pfx_ann,
        ),
      )
    } else {
      valid = false
      errors.push(
        output_unit(
          program,
          resource,
          pointer_step(plan.path, "prefixItems"),
          instance_path,
          false,
          errors=pfx_err,
        ),
      )
    }
  }
  if plan.items is Some(_) {
    if itm_valid {
      annotations.push(
        output_unit(
          program,
          resource,
          pointer_step(plan.path, "items"),
          instance_path,
          true,
          annotation=Json::boolean(true),
          annotations=itm_ann,
        ),
      )
    } else {
      valid = false
      errors.push(
        output_unit(
          program,
          resource,
          pointer_step(plan.path, "items"),
          instance_path,
          false,
          errors=itm_err,
        ),
      )
    }
  }
  if plan.contains is Some(_) {
    let mut cnt_valid = true
    if plan.min_contains.above(matches) {
      valid = false
      cnt_valid = false
      errors.push(
        output_unit(
          program,
          resource,
          pointer_step(plan.path, "contains"),
          instance_path,
          false,
          error="too few items matched contains",
        ),
      )
    }
    if plan.max_contains is Some(b) && b.below(matches) {
      valid = false
      cnt_valid = false
      errors.push(
        output_unit(
          program,
          resource,
          pointer_step(plan.path, "maxContains"),
          instance_path,
          false,
          error="too many items matched contains",
        ),
      )
    }
    if cnt_valid {
      if evaluated is Some(m) {
        for i in cnt_idx {
          m.items.insert(i)
        }
      }
      let ann = Json::array(cnt_idx.map(i => Json::number(i.to_double())))
      annotations.push(
        output_unit(
          program,
          resource,
          pointer_step(plan.path, "contains"),
          instance_path,
          true,
          annotation=ann,
          annotations=cnt_ann,
        ),
      )
    }
  }
  if valid {
    rule_output(true, annotations~)
  } else {
    rule_output(false, errors~)
  }
}

///|
fn basic_output(tree : OutputUnit) -> OutputUnit {
  let errors : Array[OutputUnit] = []
  let annotations : Array[OutputUnit] = []
  flatten_errors(tree, errors)
  flatten_annotations(tree, annotations)
  {
    valid: tree.valid,
    keyword_location: tree.keyword_location,
    absolute_keyword_location: tree.absolute_keyword_location,
    instance_location: tree.instance_location,
    error: None,
    annotation: None,
    errors,
    annotations,
  }
}

///|
fn flatten_errors(unit : OutputUnit, into : Array[OutputUnit]) -> Unit {
  if unit.error is Some(_) {
    into.push({
      valid: false,
      keyword_location: unit.keyword_location,
      absolute_keyword_location: unit.absolute_keyword_location,
      instance_location: unit.instance_location,
      error: unit.error,
      annotation: None,
      errors: [],
      annotations: [],
    })
    return
  }
  for c in unit.errors {
    flatten_errors(c, into)
  }
}

///|
fn flatten_annotations(unit : OutputUnit, into : Array[OutputUnit]) -> Unit {
  if unit.annotation is Some(_) {
    into.push({
      valid: true,
      keyword_location: unit.keyword_location,
      absolute_keyword_location: unit.absolute_keyword_location,
      instance_location: unit.instance_location,
      error: None,
      annotation: unit.annotation,
      errors: [],
      annotations: [],
    })
  }
  for c in unit.annotations {
    flatten_annotations(c, into)
  }
}

///|
fn detailed_output(tree : OutputUnit) -> OutputUnit {
  {
    valid: tree.valid,
    keyword_location: tree.keyword_location,
    absolute_keyword_location: tree.absolute_keyword_location,
    instance_location: tree.instance_location,
    error: tree.error,
    annotation: tree.annotation,
    errors: if tree.errors.is_empty() {
      []
    } else {
      [detailed_output(tree.errors[0])]
    },
    annotations: tree.annotations.map(u => detailed_output(u)),
  }
}
