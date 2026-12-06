///|
fn evaluate_array(
  program : Program,
  plan : ArrayPlan,
  value : Json,
  path : String,
  failures : Array[Fault]?,
  depth : Int32,
  limit : Int32,
  scope : Array[Int32],
  evaluated : EvaluationMarks?,
) -> Bool raise {
  guard value is Array(values) else { return true }
  let mut valid = true
  if plan.minimum is Some(bound) && bound.above(values.length()) {
    valid = fail(
      failures,
      path,
      pointer_step(plan.path, "minItems"),
      "minItems",
      "array has too few items",
    )
    if failures is None {
      return false
    }
  }
  if plan.maximum is Some(bound) && bound.below(values.length()) {
    valid = fail(
      failures,
      path,
      pointer_step(plan.path, "maxItems"),
      "maxItems",
      "array has too many items",
    )
    if failures is None {
      return false
    }
  }
  if values.is_empty() && plan.contains is None {
    return valid
  }
  if !plan.unique &&
    plan.prefix.is_empty() &&
    plan.contains is None &&
    failures is None &&
    evaluated is None &&
    !program.track_dynamic_scope &&
    !program.collect_evaluated {
    match plan.items {
      None => return valid
      Some(node) => {
        if depth + 1 > limit {
          raise EvaluationError::DepthLimit(limit)
        }
        let inner = match node {
          Located(_, _, p) => p
          _ => node
        }
        if inner is Rules(item_rules) {
          if item_rules
            is [Types([IntegerType], _), Lower(Repr(coeff~, ..), false, _)] &&
            coeff.is_zero() {
            for i in 0..<values.length() {
              match values.unsafe_get(i) {
                Number(d, repr=None) =>
                  if !fast_f64_nonneg_int(d) {
                    return false
                  }
                Number(d, repr=Some(t)) =>
                  if !(d >= 0.0 && repr_is_multiple_pow10(t, 0)) {
                    return false
                  }
                _ => return false
              }
            }
            return valid
          }
          for rule in item_rules {
            if !(rule is Annotations(_)) {
              for i in 0..<values.length() {
                if !evaluate_rule(
                    program,
                    rule,
                    values.unsafe_get(i),
                    "",
                    None,
                    depth + 1,
                    limit,
                    scope~,
                    evaluated=None,
                  ) {
                  return false
                }
              }
            }
          }
          return valid
        }
      }
    }
  }
  let mut unique_kind = if plan.unique && values.length() >= 16 { 3 } else { 0 }
  if unique_kind != 0 {
    for item in values {
      match item {
        String(_) =>
          if unique_kind == 3 {
            unique_kind = 1
          } else if unique_kind != 1 {
            unique_kind = 0
            break
          }
        Number(_, repr~) => {
          if repr is Some(_) {
            unique_kind = 0
            break
          }
          if unique_kind == 3 {
            unique_kind = 2
          } else if unique_kind != 2 {
            unique_kind = 0
            break
          }
        }
        _ => {
          unique_kind = 0
          break
        }
      }
    }
  }
  if unique_kind == 2 &&
    plan.prefix.is_empty() &&
    plan.items is None &&
    plan.contains is None {
    let mut prev = match values.unsafe_get(0) {
      Number(d, ..) => d
      _ => 0.0
    }
    let mut mono = true
    for i in 1..<values.length() {
      let cur = match values.unsafe_get(i) {
        Number(d, ..) => d
        _ => 0.0
      }
      if cur > prev {
        prev = cur
      } else {
        mono = false
        break
      }
    }
    if mono {
      return valid
    }
  }
  let seen : Set[String]? = if unique_kind == 1 { Some(Set([])) } else { None }
  let seen_numbers : Set[Double]? = if unique_kind == 2 {
    Some(Set([]))
  } else {
    None
  }
  let contains = fresh_marks(evaluated is Some(_))
  let mut prefix_valid = true
  let mut items_valid = true
  let mut matches = 0
  for index, child in values {
    let child_path = if failures is None {
      ""
    } else {
      pointer_step(path, index.to_string())
    }
    let schema = if index < plan.prefix.length() {
      Some(plan.prefix[index])
    } else {
      plan.items
    }
    if schema is Some(node) &&
      !evaluate(
        program,
        node,
        child,
        child_path,
        failures,
        depth + 1,
        limit,
        scope~,
      ) {
      valid = false
      if index < plan.prefix.length() {
        prefix_valid = false
      } else {
        items_valid = false
      }
      if failures is None {
        return false
      }
    }
    if plan.contains is Some(node) &&
      evaluate(program, node, child, child_path, None, depth + 1, limit, scope~) {
      matches += 1
      if contains is Some(marks) {
        marks.items.insert(index)
      }
    }
    if plan.unique {
      let duplicate = if unique_kind == 1 {
        let key = match child {
          String(t) => t
          _ => abort("unique kind")
        }
        !seen.unwrap().insert_and_check(key)
      } else if unique_kind == 2 {
        let number = match child {
          Number(n, ..) => n
          _ => abort("unique kind")
        }
        !seen_numbers.unwrap().insert_and_check(number)
      } else {
        let mut dup = false
        for previous in 0..<index {
          if schema_equal(values.unsafe_get(previous), child) {
            dup = true
            break
          }
        }
        dup
      }
      if duplicate {
        valid = fail(
          failures,
          child_path,
          pointer_step(plan.path, "uniqueItems"),
          "uniqueItems",
          "array contains equal items",
        )
        if failures is None {
          return false
        }
      }
    }
  }
  if evaluated is Some(marks) {
    if prefix_valid {
      for index in 0..<values.length().min(plan.prefix.length()) {
        marks.items.insert(index)
      }
    }
    if items_valid && plan.items is Some(_) {
      for index in plan.prefix.length()..<values.length() {
        marks.items.insert(index)
      }
    }
  }
  if plan.contains is Some(_) {
    let mut contains_valid = true
    if plan.min_contains.above(matches) {
      valid = fail(
        failures,
        path,
        pointer_step(plan.path, "contains"),
        "contains",
        "too few items matched contains",
      )
      contains_valid = false
      if failures is None {
        return false
      }
    }
    if plan.max_contains is Some(bound) && bound.below(matches) {
      valid = fail(
        failures,
        path,
        pointer_step(plan.path, "maxContains"),
        "maxContains",
        "too many items matched contains",
      )
      contains_valid = false
    }
    if contains_valid {
      merge_marks(evaluated, contains)
    }
  }
  valid
}
