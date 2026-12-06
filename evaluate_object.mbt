///|
fn evaluate_object(
  program : Program,
  plan : ObjectPlan,
  value : Json,
  path : String,
  failures : Array[Fault]?,
  depth : Int32,
  limit : Int32,
  scope : Array[Int32],
  evaluated : EvaluationMarks?,
) -> Bool raise {
  guard value is Object(fields) else { return true }
  let mut valid = true
  if plan.minimum is Some(bound) && bound.above(fields.length()) {
    valid = fail(
      failures,
      path,
      pointer_step(plan.path, "minProperties"),
      "minProperties",
      "object has too few properties",
    )
    if failures is None {
      return false
    }
  }
  if plan.maximum is Some(bound) && bound.below(fields.length()) {
    valid = fail(
      failures,
      path,
      pointer_step(plan.path, "maxProperties"),
      "maxProperties",
      "object has too many properties",
    )
    if failures is None {
      return false
    }
  }
  if failures is None &&
    evaluated is None &&
    plan.patterns.is_empty() &&
    plan.names is None &&
    plan.dependent_required.is_empty() &&
    plan.dependent_schemas.is_empty() {
    let is_closed = match plan.additional {
      Some(Located(_, _, Reject(_)) | Reject(_)) => true
      _ => false
    }
    if is_closed && plan.required.length() == plan.properties.length() {
      if fields.length() != plan.required.length() {
        return false
      }
      let mut all_ok = true
      fields.each((name, child) => {
        if all_ok {
          match plan.properties.get(name) {
            Some(schema) =>
              if !evaluate(
                  program,
                  schema,
                  child,
                  "",
                  None,
                  depth + 1,
                  limit,
                  scope~,
                ) {
                all_ok = false
              }
            None => all_ok = false
          }
        }
      })
      return all_ok
    }
    if is_closed && fields.length() > plan.properties.length() {
      return false
    }
    if fields.length() < plan.required.length() {
      return false
    }
    for name in plan.required {
      if !fields.contains(name) {
        return false
      }
    }
    let mut all_ok = true
    fields.each((name, child) => {
      if all_ok {
        match plan.properties.get(name) {
          Some(schema) =>
            if !evaluate(
                program,
                schema,
                child,
                "",
                None,
                depth + 1,
                limit,
                scope~,
              ) {
              all_ok = false
            }
          None =>
            if plan.additional is Some(schema) &&
              !evaluate(
                program,
                schema,
                child,
                "",
                None,
                depth + 1,
                limit,
                scope~,
              ) {
              all_ok = false
            }
        }
      }
    })
    return all_ok
  }
  for name in plan.required {
    if !fields.contains(name) {
      valid = fail(
        failures,
        path,
        pointer_step(plan.path, "required"),
        "required",
        "missing required property: " + name,
      )
      if failures is None {
        return false
      }
    }
  }
  let has_eval = evaluated is Some(_)
  let properties = fresh_marks(has_eval)
  let patterns = fresh_marks(has_eval)
  let additional = fresh_marks(has_eval)
  let mut properties_valid = true
  let mut patterns_valid = true
  let mut additional_valid = true
  if !plan.properties.is_empty() ||
    !plan.patterns.is_empty() ||
    plan.additional is Some(_) ||
    plan.names is Some(_) {
    for name, child in fields {
      let child_path = if failures is None {
        ""
      } else {
        pointer_step(path, name)
      }
      let mut covered = false
      if plan.properties.get(name) is Some(schema) {
        covered = true
        if !evaluate(
            program,
            schema,
            child,
            child_path,
            failures,
            depth + 1,
            limit,
            scope~,
          ) {
          valid = false
          properties_valid = false
          if failures is None {
            return false
          }
        }
        if properties is Some(marks) {
          marks.properties.insert(name)
        }
      }
      for entry in plan.patterns {
        let (pattern, schema) = entry
        if pattern_matches(pattern, name) {
          covered = true
          if !evaluate(
              program,
              schema,
              child,
              child_path,
              failures,
              depth + 1,
              limit,
              scope~,
            ) {
            valid = false
            patterns_valid = false
            if failures is None {
              return false
            }
          }
          if patterns is Some(marks) {
            marks.properties.insert(name)
          }
        }
      }
      if !covered && plan.additional is Some(schema) {
        if !evaluate(
            program,
            schema,
            child,
            child_path,
            failures,
            depth + 1,
            limit,
            scope~,
          ) {
          valid = false
          additional_valid = false
          if failures is None {
            return false
          }
        }
        if additional is Some(marks) {
          marks.properties.insert(name)
        }
      }
      if plan.names is Some(schema) &&
        !evaluate(
          program,
          schema,
          Json::string(name),
          child_path,
          failures,
          depth + 1,
          limit,
          scope~,
        ) {
        valid = false
        if failures is None {
          return false
        }
      }
    }
  }
  if has_eval {
    if properties_valid {
      merge_marks(evaluated, properties)
    }
    if patterns_valid {
      merge_marks(evaluated, patterns)
    }
    if additional_valid {
      merge_marks(evaluated, additional)
    }
  }
  for entry in plan.dependent_required {
    let (trigger, names) = entry
    if fields.contains(trigger) {
      for name in names {
        if !fields.contains(name) {
          valid = fail(
            failures,
            path,
            pointer_step(pointer_step(plan.path, "dependentRequired"), trigger),
            "dependentRequired",
            "missing dependent property: " + name,
          )
          if failures is None {
            return false
          }
        }
      }
    }
  }
  if !plan.dependent_schemas.is_empty() {
    let dependencies = fresh_marks(has_eval)
    let mut dependencies_valid = true
    for entry in plan.dependent_schemas {
      let (trigger, schema) = entry
      if fields.contains(trigger) &&
        !evaluate(
          program,
          schema,
          value,
          path,
          failures,
          depth + 1,
          limit,
          scope~,
          evaluated=dependencies,
        ) {
        valid = false
        dependencies_valid = false
        if failures is None {
          return false
        }
      }
    }
    if dependencies_valid {
      merge_marks(evaluated, dependencies)
    }
  }
  valid
}
