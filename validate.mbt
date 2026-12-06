///|
pub fn Schema::valid(
  self : Schema,
  value : Json,
  max_depth~ : Int32 = 128,
) -> Bool raise {
  check_instance(value, 0, max_depth)
  evaluate(self.plan, self.plan.nodes[0], value, "", None, 0, max_depth)
}

///|
pub fn Schema::faults(
  self : Schema,
  value : Json,
  max_depth~ : Int32 = 128,
) -> Array[Fault] raise {
  check_instance(value, 0, max_depth)
  let failures : Array[Fault] = []
  ignore(
    evaluate(
      self.plan,
      self.plan.nodes[0],
      value,
      "",
      Some(failures),
      0,
      max_depth,
    ),
  )
  failures
}

///|
fn check_instance(
  value : Json,
  depth : Int32,
  limit : Int32,
) -> Unit raise EvaluationError {
  if !fast_check_instance(value, depth, limit) {
    if invalid_number_path(value, depth, limit) is Some(path) {
      raise InvalidNumber(path~)
    }
  }
}

///|
fn fast_check_instance(
  value : Json,
  depth : Int32,
  limit : Int32,
) -> Bool raise EvaluationError {
  if limit < 1 || depth > limit {
    raise EvaluationError::DepthLimit(limit)
  }
  match value {
    Number(d, repr=None) => f64_is_finite(d)
    Number(d, repr=Some(t)) => valid_repr_number(d, t)
    Object(fields) => {
      if fields.is_empty() {
        return true
      }
      if depth + 1 > limit {
        raise EvaluationError::DepthLimit(limit)
      }
      let mut ok = true
      fields.each((_, child) => {
        if ok {
          match child {
            Number(d, repr=None) => if !f64_is_finite(d) { ok = false }
            Number(d, repr=Some(t)) =>
              if !valid_repr_number(d, t) {
                ok = false
              }
            Object(_) | Array(_) =>
              if !fast_check_instance(child, depth + 1, limit) {
                ok = false
              }
            _ => ()
          }
        }
      })
      ok
    }
    Array(values) => {
      let n = values.length()
      if n == 0 {
        return true
      }
      if depth + 1 > limit {
        raise EvaluationError::DepthLimit(limit)
      }
      for i in 0..<n {
        match values.unsafe_get(i) {
          Number(d, repr=None) => if !f64_is_finite(d) { return false }
          Number(d, repr=Some(t)) =>
            if !valid_repr_number(d, t) {
              return false
            }
          Object(_) | Array(_) as child =>
            if !fast_check_instance(child, depth + 1, limit) {
              return false
            }
          _ => ()
        }
      }
      true
    }
    _ => true
  }
}

///|
fn invalid_number_path(
  value : Json,
  depth : Int32,
  limit : Int32,
) -> String? raise EvaluationError {
  if limit < 1 || depth > limit {
    raise EvaluationError::DepthLimit(limit)
  }
  match value {
    Number(d, repr=None) => if !f64_is_finite(d) { Some("") } else { None }
    Number(d, repr=Some(t)) =>
      if valid_repr_number(d, t) {
        None
      } else {
        Some("")
      }
    Object(fields) => {
      for name, child in fields {
        if invalid_number_path(child, depth + 1, limit) is Some(tail) {
          return Some(pointer_step("", name) + tail)
        }
      }
      None
    }
    Array(values) => {
      for index, child in values {
        if invalid_number_path(child, depth + 1, limit) is Some(tail) {
          return Some("/" + index.to_string() + tail)
        }
      }
      None
    }
    _ => None
  }
}

///|
fn numeric_value(
  value : Json,
  path : String,
) -> ExactNumber raise EvaluationError {
  match ExactNumber::of_json(value) {
    Some(n) => n
    None => raise InvalidNumber(path~)
  }
}

///|
fn number_has_repr(value : Json) -> Bool {
  match value {
    Number(_, repr~) => repr is Some(_)
    _ => false
  }
}

///|
fn schema_equal(left : Json, right : Json) -> Bool raise NumericError {
  match (left, right) {
    (Number(a, ..), Number(b, ..)) =>
      if !number_has_repr(left) && !number_has_repr(right) {
        a == b
      } else {
        match (ExactNumber::of_json(left), ExactNumber::of_json(right)) {
          (Some(a), Some(b)) => a.equal(b)
          _ => false
        }
      }
    (Object(a), Object(b)) => {
      if a.length() != b.length() {
        return false
      }
      for k, v in a {
        match b.get(k) {
          Some(o) => if !schema_equal(v, o) { return false }
          None => return false
        }
      }
      true
    }
    (Array(a), Array(b)) => {
      if a.length() != b.length() {
        return false
      }
      for i, v in a {
        if !schema_equal(v, b.unsafe_get(i)) {
          return false
        }
      }
      true
    }
    _ => left == right
  }
}

///|
fn fail(
  failures : Array[Fault]?,
  instance_path : String,
  schema_path : String,
  keyword : String,
  message : String,
) -> Bool {
  if failures is Some(entries) {
    entries.push({
      instance_path,
      schema_path,
      schema_uri: None,
      keyword,
      message,
    })
  }
  false
}

///|
fn matches_type(kind : ValueType, value : Json, _path : String) -> Bool {
  match (kind, value) {
    (NullType, Null)
    | (BooleanType, True)
    | (BooleanType, False)
    | (NumberType, Number(_, ..))
    | (StringType, String(_))
    | (ArrayType, Array(_))
    | (ObjectType, Object(_)) => true
    (IntegerType, Number(d, repr=None)) => fast_f64_is_int(d)
    (IntegerType, Number(_, repr=Some(t))) => repr_is_multiple_pow10(t, 0)
    _ => false
  }
}

///|
fn check_multiple(
  value : Json,
  divisor : ExactNumber,
  path : String,
) -> Bool raise {
  match (value, divisor) {
    (Number(_, repr=Some(t)), Repr(coeff~, scale~)) if coeff == big_one =>
      repr_is_multiple_pow10(t, scale)
    (Number(d, repr=None), Repr(coeff~, scale~)) if coeff == big_one &&
      scale <= 0 =>
      if scale == 0 {
        fast_f64_is_int(d)
      } else {
        numeric_value(value, path).multiple_of(divisor)
      }
    (Number(d, repr=None), Repr(coeff~, scale~)) if scale == 0 &&
      coeff == @bigint.BigInt::from_int(2) => fast_f64_is_int(d / 2.0)
    (Number(d, repr=Some(t)), Repr(coeff~, scale~)) if scale == 0 &&
      coeff == @bigint.BigInt::from_int(2) =>
      repr_is_multiple_pow10(t, 0) &&
      fast_f64_is_int(d / 2.0) &&
      d <= 9007199254740992.0 &&
      d >= -9007199254740992.0
    _ => numeric_value(value, path).multiple_of(divisor)
  }
}

///|
fn evaluate_rule(
  program : Program,
  rule : Rule,
  value : Json,
  path : String,
  failures : Array[Fault]?,
  depth : Int32,
  limit : Int32,
  scope~ : Array[Int32],
  evaluated~ : EvaluationMarks?,
) -> Bool raise {
  match rule {
    Types(types, location) => {
      for kind in types {
        if matches_type(kind, value, path) {
          return true
        }
      }
      fail(
        failures, path, location, "type", "instance has none of the permitted types",
      )
    }
    Constant(expected, location) =>
      schema_equal(value, expected) ||
      fail(
        failures, path, location, "const", "instance differs from the constant",
      )
    Enumeration(values, location) =>
      values.any(expected => schema_equal(value, expected)) ||
      fail(
        failures, path, location, "enum", "instance is not an enumerated value",
      )
    Lower(bound, exclusive, location) => {
      guard value is Number(_, ..) else { return true }
      let ordering = match (value, bound) {
        (Number(d, repr=None), Repr(coeff~, ..)) if coeff.is_zero() =>
          if d < 0.0 {
            -1
          } else if d > 0.0 {
            1
          } else {
            0
          }
        _ => numeric_value(value, path).compare(bound)
      }
      (if exclusive { ordering > 0 } else { ordering >= 0 }) ||
      fail(
        failures,
        path,
        location,
        if exclusive {
          "exclusiveMinimum"
        } else {
          "minimum"
        },
        "number is below its lower bound",
      )
    }
    Upper(bound, exclusive, location) => {
      guard value is Number(_, ..) else { return true }
      let ordering = match (value, bound) {
        (Number(d, repr=None), Repr(coeff~, ..)) if coeff.is_zero() =>
          if d < 0.0 {
            -1
          } else if d > 0.0 {
            1
          } else {
            0
          }
        _ => numeric_value(value, path).compare(bound)
      }
      (if exclusive { ordering < 0 } else { ordering <= 0 }) ||
      fail(
        failures,
        path,
        location,
        if exclusive {
          "exclusiveMaximum"
        } else {
          "maximum"
        },
        "number exceeds its upper bound",
      )
    }
    Multiple(divisor, location) => {
      guard value is Number(_, ..) else { return true }
      check_multiple(value, divisor, path) ||
      fail(
        failures, path, location, "multipleOf", "number is not an exact multiple",
      )
    }
    StringLength(minimum, maximum, location) => {
      guard value is String(text) else { return true }
      let length = text.char_length()
      let mut valid = true
      if minimum is Some(bound) && bound.above(length) {
        valid = fail(
          failures,
          path,
          pointer_step(location, "minLength"),
          "minLength",
          "string has too few Unicode code points",
        )
        if failures is None {
          return false
        }
      }
      if maximum is Some(bound) && bound.below(length) {
        valid = fail(
          failures,
          path,
          pointer_step(location, "maxLength"),
          "maxLength",
          "string has too many Unicode code points",
        )
      }
      valid
    }
    Pattern(pattern, location) => {
      guard value is String(text) else { return true }
      pattern_matches(pattern, text) ||
      fail(
        failures, path, location, "pattern", "string does not match the pattern",
      )
    }
    _ =>
      evaluate_applicator(
        program, rule, value, path, failures, depth, limit, scope, evaluated,
      )
  }
}
