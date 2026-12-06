///|
#inline
fn f64_is_finite(d : Double) -> Bool {
  (d.reinterpret_as_uint64() & 0x7FF0_0000_0000_0000UL) !=
  0x7FF0_0000_0000_0000UL
}

///|
#inline
fn fast_f64_is_int(d : Double) -> Bool {
  let u = d.reinterpret_as_uint64()
  let e = ((u >> 52) & 0x7FFUL).to_int() - 1023
  if e < 0 {
    (u & 0x7FFF_FFFF_FFFF_FFFFUL) == 0UL
  } else if e >= 52 {
    e < 1024
  } else {
    (u & ((1UL << (52 - e)) - 1UL)) == 0UL
  }
}

///|
#inline
fn fast_f64_nonneg_int(d : Double) -> Bool {
  let u = d.reinterpret_as_uint64()
  if (u & 0x7FFF_FFFF_FFFF_FFFFUL) == 0UL {
    return true
  }
  if u < 0x3FF0_0000_0000_0000UL || u >= 0x7FF0_0000_0000_0000UL {
    return false
  }
  let e = (u >> 52).to_int() - 1023
  e >= 52 || (u & ((1UL << (52 - e)) - 1UL)) == 0UL
}

///|
pub enum ExactNumber {
  Repr(coeff~ : @bigint.BigInt, scale~ : Int32)
  Double(Double)
}

///|
#derive(Debug)
pub(all) suberror NumericError {
  InvalidNumber
}

///|
pub extend NumericError with @debug.Debug::{to_repr}

///|
priv struct Parts {
  coeff : String
  scale : Int32
  negative : Bool
}

///|
priv enum PartsResult {
  Parsed(Parts)
  MalformedLiteral
  BudgetExceeded
}

///|
#valtype
priv struct LexedNum {
  int_start : Int32
  int_end : Int32
  frac_start : Int32
  frac_end : Int32
  scale : Int32
  negative : Bool
  all_zero : Bool
  fast_f64 : Double?
}

///|
#valtype
priv enum LexResult {
  Ok(LexedNum)
  Malformed
  Budget
}

///|
let big_zero : @bigint.BigInt = @bigint.BigInt::from_int(0)

///|
let big_one : @bigint.BigInt = @bigint.BigInt::from_int(1)

///|
let big_ten : @bigint.BigInt = @bigint.BigInt::from_int(10)

///|
let count_int_max : @bigint.BigInt = @bigint.BigInt::from_int(2147483647)

///|
fn pow10_f64(exp : Int32) -> Double {
  let mut p = 1.0
  for _ in 0..<exp {
    p *= 10.0
  }
  p
}

///|
#inline
fn lex_number(s : String) -> LexResult {
  let n = s.length()
  if n == 0 {
    return Malformed
  }
  let mut i = 0
  let mut negative = false
  if s[0] == 45 {
    negative = true
    i = 1
  } else if s[0] == 43 {
    return Malformed
  }
  let int_start = i
  let mut all_zero = true
  let mut acc : Int64 = 0L
  while i < n && s[i] >= 48 && s[i] <= 57 {
    let d = s[i].to_int() - 48
    if d != 0 {
      all_zero = false
    }
    if i - int_start < 18 {
      acc = acc * 10L + d.to_int64()
    }
    i += 1
  }
  let int_len = i - int_start
  if int_len == 0 || (int_len > 1 && s[int_start] == 48) {
    return Malformed
  }
  let mut frac_start = i
  let mut frac_end = i
  let mut lead_frac_zeros = 0
  let mut seen_nz_frac = false
  if i < n && s[i] == 46 {
    i += 1
    frac_start = i
    while i < n && s[i] >= 48 && s[i] <= 57 {
      let d = s[i].to_int() - 48
      if d != 0 {
        all_zero = false
        seen_nz_frac = true
      } else if !seen_nz_frac {
        lead_frac_zeros += 1
      }
      if int_len + (i - frac_start) < 15 {
        acc = acc * 10L + d.to_int64()
      }
      i += 1
    }
    frac_end = i
    if frac_end == frac_start {
      return Malformed
    }
  }
  let mut exp : Int64 = 0L
  if i < n && (s[i] == 101 || s[i] == 69) {
    i += 1
    let mut exp_neg = false
    if i < n && s[i] == 43 {
      i += 1
    } else if i < n && s[i] == 45 {
      exp_neg = true
      i += 1
    }
    let exp_start = i
    let mut mag : Int64 = 0L
    let mut overflow = false
    while i < n && s[i] >= 48 && s[i] <= 57 {
      if !overflow {
        if mag > 900000000000000000L {
          overflow = true
        } else {
          mag = mag * 10L + (s[i].to_int() - 48).to_int64()
        }
      }
      i += 1
    }
    if i == exp_start {
      return Malformed
    }
    if overflow {
      return Budget
    }
    exp = if exp_neg { -mag } else { mag }
  }
  if i != n {
    return Malformed
  }
  let frac_len = frac_end - frac_start
  let scale64 : Int64 = frac_len.to_int64() - exp
  if scale64 > 100000L || scale64 < -100000L {
    return Budget
  }
  let fast_f64 : Double? = if exp == 0L {
    if frac_len == 0 && int_len <= 18 {
      let d = acc.to_double()
      Some(if negative { if acc == 0L { -0.0 } else { -d } } else { d })
    } else if int_len + frac_len <= 15 && frac_len <= 10 {
      let d = acc.to_double() / pow10_f64(frac_len)
      Some(if negative { if acc == 0L { -0.0 } else { -d } } else { d })
    } else if int_len <= 15 && lead_frac_zeros >= 17 {
      let mut int_acc = 0L
      for k in int_start..<(int_start + int_len) {
        int_acc = int_acc * 10L + (s[k].to_int() - 48).to_int64()
      }
      if int_acc > 0L {
        let d = int_acc.to_double()
        Some(if negative { -d } else { d })
      } else {
        None
      }
    } else {
      None
    }
  } else {
    None
  }
  Ok({
    int_start,
    int_end: int_start + int_len,
    frac_start,
    frac_end,
    scale: scale64.to_int(),
    negative,
    all_zero,
    fast_f64,
  })
}

///|
fn parse_parts(text : String) -> PartsResult {
  match lex_number(text) {
    Malformed => MalformedLiteral
    Budget => BudgetExceeded
    Ok(lx) => {
      if lx.all_zero {
        return Parsed({ coeff: "0", scale: 0, negative: false, })
      }
      let mut f_end = lx.frac_end
      let mut sc = lx.scale
      while f_end > lx.frac_start && sc > 0 && text[f_end - 1] == 48 {
        f_end -= 1
        sc -= 1
      }
      let coeff = if f_end == lx.frac_start {
        text[lx.int_start:lx.int_end].to_owned()
      } else {
        text[lx.int_start:lx.int_end].to_owned() +
        text[lx.frac_start:f_end].to_owned()
      }
      Parsed({ coeff, scale: sc, negative: lx.negative, })
    }
  }
}

///|
#inline
fn literal_double_lexed(text : String, lx : LexedNum) -> Double? {
  if lx.fast_f64 is Some(d) {
    return Some(d)
  }
  Some(@string.parse_double(text)) catch {
    _ => {
      if lx.all_zero {
        return Some(if lx.negative { -0.0 } else { 0.0 })
      }
      let mut lead = 0
      let int_len = lx.int_end - lx.int_start
      let frac_len = lx.frac_end - lx.frac_start
      while lead < int_len && text[lx.int_start + lead] == 48 {
        lead += 1
      }
      if lead == int_len {
        let mut fl = 0
        while fl < frac_len && text[lx.frac_start + fl] == 48 {
          fl += 1
        }
        lead += fl
      }
      if int_len + frac_len - lead - 1 - lx.scale < 308 {
        return None
      }
      let inf = 1.0 / 0.0
      Some(if lx.negative { -inf } else { inf })
    }
  }
}

///|
#inline
fn valid_repr_number(d : Double, text : String) -> Bool {
  if d.is_nan() {
    return false
  }
  match lex_number(text) {
    Ok(lx) =>
      match literal_double_lexed(text, lx) {
        Some(b) => b == d
        None => false
      }
    _ => false
  }
}

///|
#inline
fn repr_is_multiple_pow10(text : String, divisor_scale : Int32) -> Bool {
  match lex_number(text) {
    Ok(lx) => {
      if lx.all_zero {
        return true
      }
      let r = lx.scale - divisor_scale
      if r <= 0 {
        return true
      }
      let int_len = lx.int_end - lx.int_start
      let frac_len = lx.frac_end - lx.frac_start
      if r >= int_len + frac_len {
        return false
      }
      let mut rem = r
      let mut fi = lx.frac_end - 1
      while rem > 0 && fi >= lx.frac_start {
        if text[fi] != 48 {
          return false
        }
        fi -= 1
        rem -= 1
      }
      let mut ii = lx.int_end - 1
      while rem > 0 && ii >= lx.int_start {
        if text[ii] != 48 {
          return false
        }
        ii -= 1
        rem -= 1
      }
      true
    }
    _ => false
  }
}

///|
pub fn ExactNumber::of_json(v : Json) -> ExactNumber? {
  match v {
    Number(d, repr=Some(text)) =>
      if valid_repr_number(d, text) {
        ExactNumber::from_literal(text)
      } else {
        None
      }
    Number(d, repr=None) =>
      if d.is_inf() || d.is_nan() {
        None
      } else {
        Some(Double(d))
      }
    _ => None
  }
}

///|
pub fn ExactNumber::from_double(v : Double) -> ExactNumber {
  Double(v)
}

///|
pub fn ExactNumber::from_literal(text : String) -> ExactNumber? {
  match parse_parts(text) {
    Parsed(parts) => {
      let signed = if parts.negative && parts.coeff != "0" {
        "-" + parts.coeff
      } else {
        parts.coeff
      }
      Some(Repr(coeff=try! @string.parse_bigint(signed), scale=parts.scale))
    }
    MalformedLiteral | BudgetExceeded => None
  }
}

///|
fn ExactNumber::parts(
  self : ExactNumber,
) -> (@bigint.BigInt, Int32) raise NumericError {
  match self {
    Repr(coeff~, scale~) => {
      if scale < -100000 || scale > 100000 {
        raise InvalidNumber
      }
      (coeff, scale)
    }
    Double(value) => {
      if value.is_inf() || value.is_nan() {
        raise InvalidNumber
      }
      match ExactNumber::from_literal(value.to_string()) {
        Some(Repr(coeff~, scale~)) => (coeff, scale)
        _ => raise InvalidNumber
      }
    }
  }
}

///|
fn decimal_power(exponent : Int32) -> @bigint.BigInt {
  big_ten.pow(@bigint.BigInt::from_int(exponent))
}

///|
fn aligned(
  left : ExactNumber,
  right : ExactNumber,
) -> (@bigint.BigInt, @bigint.BigInt) raise NumericError {
  let (a, sa) = left.parts()
  let (b, sb) = right.parts()
  if sa < sb {
    (a * decimal_power(sb - sa), b)
  } else if sa > sb {
    (a, b * decimal_power(sa - sb))
  } else {
    (a, b)
  }
}

///|
pub fn ExactNumber::is_integer(self : ExactNumber) -> Bool raise NumericError {
  match self {
    Double(v) => {
      if v.is_inf() || v.is_nan() {
        raise InvalidNumber
      }
      v.floor() == v
    }
    Repr(..) => {
      let (c, s) = self.parts()
      s <= 0 || c.mod(decimal_power(s)).is_zero()
    }
  }
}

///|
pub fn ExactNumber::equal(
  self : ExactNumber,
  other : ExactNumber,
) -> Bool raise NumericError {
  match (self, other) {
    (Double(a), Double(b)) => {
      if a.is_inf() || a.is_nan() || b.is_inf() || b.is_nan() {
        raise InvalidNumber
      }
      a == b
    }
    _ => {
      let (a, b) = aligned(self, other)
      a == b
    }
  }
}

///|
pub fn ExactNumber::compare(
  self : ExactNumber,
  other : ExactNumber,
) -> Int32 raise NumericError {
  match (self, other) {
    (Double(a), Repr(coeff~, ..)) if coeff.is_zero() => {
      if a.is_inf() || a.is_nan() {
        raise InvalidNumber
      }
      if a < 0.0 {
        -1
      } else if a > 0.0 {
        1
      } else {
        0
      }
    }
    (Repr(coeff~, ..), Double(b)) if coeff.is_zero() => {
      if b.is_inf() || b.is_nan() {
        raise InvalidNumber
      }
      if b < 0.0 {
        1
      } else if b > 0.0 {
        -1
      } else {
        0
      }
    }
    (Double(a), Double(b)) => {
      if a.is_inf() || a.is_nan() || b.is_inf() || b.is_nan() {
        raise InvalidNumber
      }
      if a < b {
        -1
      } else if a > b {
        1
      } else {
        0
      }
    }
    _ => {
      let (a, b) = aligned(self, other)
      if a < b {
        -1
      } else if a > b {
        1
      } else {
        0
      }
    }
  }
}

///|
pub fn ExactNumber::multiple_of(
  self : ExactNumber,
  divisor : ExactNumber,
) -> Bool raise NumericError {
  if divisor.sign() <= 0 {
    return false
  }
  let (a, b) = aligned(self, divisor)
  a.mod(b).is_zero()
}

///|
pub fn ExactNumber::sign(self : ExactNumber) -> Int32 raise NumericError {
  match self {
    Double(v) => {
      if v.is_inf() || v.is_nan() {
        raise InvalidNumber
      }
      if v < 0.0 {
        -1
      } else if v > 0.0 {
        1
      } else {
        0
      }
    }
    Repr(..) => {
      let (c, _) = self.parts()
      if c < big_zero {
        -1
      } else if c > big_zero {
        1
      } else {
        0
      }
    }
  }
}

///|
priv struct CountBound {
  coefficient : @bigint.BigInt
  exponent : Int32
}

///|
fn CountBound::of_exact(number : ExactNumber) -> CountBound raise NumericError {
  let (coeff, scale) = number.parts()
  if coeff.is_zero() {
    return { coefficient: coeff, exponent: 0, }
  }
  if scale <= 0 {
    return { coefficient: coeff, exponent: -scale, }
  }
  let divisor = decimal_power(scale)
  guard coeff.mod(divisor).is_zero() else { raise InvalidNumber }
  { coefficient: coeff.div(divisor), exponent: 0, }
}

///|
fn CountBound::of_int(count : Int32) -> CountBound {
  guard count >= 0 else { abort("count bound must be nonnegative") }
  { coefficient: @bigint.BigInt::from_int(count), exponent: 0, }
}

///|
fn CountBound::compare_int(self : CountBound, n : Int32) -> Int32 {
  if self.coefficient.is_zero() {
    return if n < 0 { 1 } else if n == 0 { 0 } else { -1 }
  }
  if n <= 0 || self.exponent >= 10 || self.coefficient > count_int_max {
    return 1
  }
  let mut p = 1L
  for _ in 0..<self.exponent {
    p *= 10L
  }
  let scaled = self.coefficient.to_int64() * p
  let length = n.to_int64()
  if scaled < length {
    -1
  } else if scaled > length {
    1
  } else {
    0
  }
}

///|
fn CountBound::above(self : CountBound, n : Int32) -> Bool {
  self.compare_int(n) == 1
}

///|
fn CountBound::below(self : CountBound, n : Int32) -> Bool {
  self.compare_int(n) == -1
}
