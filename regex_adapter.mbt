///|
priv enum FastRegex {
  NoFast
  DigitsPlus
  IdentAscii
  AnchorAscii
  NoHashExceptEnd
  RepeatChar(Int32)
  Look3Not000Digits
}

///|
pub struct CompiledPattern {
  priv expression : @regexp.Regexp
  priv assertions : Array[(Bool, @regexp.Regexp)]
  priv anchored : Bool
  priv fast : FastRegex
}

///|
pub(all) enum PatternSupport {
  Supported(CompiledPattern)
  Unsupported(reason~ : String)
}

///|
#derive(Debug)
pub(all) suberror PatternError {
  NotSupported(String)
}

///|
pub extend PatternError with @debug.Debug::{to_repr}

///|
fn char_at(source : String, index : Int32) -> Char {
  source.get_char(index).unwrap_or_else(() => source[index].unsafe_to_char())
}

///|
fn char_width(c : Char) -> Int32 {
  if c.to_int() > 65535 {
    2
  } else {
    1
  }
}

///|
fn control_hex(code : Int32) -> String {
  let digits = "0123456789abcdef"
  let builder = StringBuilder()
  builder.write_char(digits[(code >> 4) & 0xF].unsafe_to_char())
  builder.write_char(digits[code & 0xF].unsafe_to_char())
  builder.to_string()
}

///|
#deprecated("Temporary ECMA translation: recheck moonbitlang/regexp before removing", skip_current_package=true)
fn translate(pattern : String) -> String raise PatternError {
  let output = StringBuilder()
  let mut index = 0
  let mut in_class = false
  while index < pattern.length() {
    let c = char_at(pattern, index)
    if c == '\\' && index + 1 < pattern.length() {
      let next = char_at(pattern, index + 1)
      if next == 'p' || next == 'P' {
        let (rep, after) = unicode_property(pattern, index)
        output.write_string(rep)
        index = after
        continue
      }
      if next == 'x' {
        guard index + 3 < pattern.length() else {
          raise NotSupported("incomplete hexadecimal escape")
        }
        let hex = pattern[index + 2:index + 4].to_owned()
        for d in hex {
          guard d is ('0'..<='9' | 'a'..<='f' | 'A'..<='F') else {
            raise NotSupported("invalid hexadecimal escape")
          }
        }
        output.write_string("\\u00" + hex)
        index += 4
        continue
      }
      if next == 'c' {
        guard index + 2 < pattern.length() else {
          raise NotSupported("incomplete control escape")
        }
        let letter = char_at(pattern, index + 2)
        guard letter is ('A'..<='Z' | 'a'..<='z') else {
          raise NotSupported(
            "\\c control escapes require an ASCII letter operand",
          )
        }
        let upper = if letter is ('A'..<='Z') {
          letter.to_int()
        } else {
          letter.to_int() - 32
        }
        output.write_string("\\u00" + control_hex(upper & 0x1F))
        index += 3
        continue
      }
      output.write_char('\\')
      output.write_char(next)
      index += 1 + char_width(next)
      continue
    }
    if c == '[' && !in_class {
      in_class = true
    } else if c == ']' && in_class {
      in_class = false
    }
    if !in_class && c == '(' && pattern[index:].has_prefix("(?") {
      if pattern[index:].has_prefix("(?=") || pattern[index:].has_prefix("(?!") {
        raise NotSupported("only a leading lookahead chain is supported")
      }
      if pattern[index:].has_prefix("(?<=") ||
        pattern[index:].has_prefix("(?<!") {
        raise NotSupported("lookbehind is not supported")
      }
    }
    if !in_class && c == '.' {
      output.write_string("[^\\n\\r\\u{2028}\\u{2029}]")
    } else {
      output.write_char(c)
    }
    index += char_width(c)
  }
  output.to_string()
}

///|
#deprecated("Temporary leading lookahead parser: recheck moonbitlang/regexp before removing", skip_current_package=true)
fn assertion_end(pattern : String, start : Int32) -> Int32 raise PatternError {
  let mut index = start + 3
  let mut nesting = 1
  let mut in_class = false
  while index < pattern.length() {
    let c = char_at(pattern, index)
    if c == '\\' && index + 1 < pattern.length() {
      index += 1 + char_width(char_at(pattern, index + 1))
      continue
    }
    if c == '[' && !in_class {
      in_class = true
    } else if c == ']' && in_class {
      in_class = false
    }
    if !in_class {
      if c == '(' {
        if !pattern[index:].has_prefix("(?:") {
          raise NotSupported(
            "captures and nested lookarounds inside assertions are not supported",
          )
        }
        nesting += 1
      } else if c == ')' {
        nesting -= 1
        if nesting == 0 {
          return index
        }
      }
    }
    index += char_width(c)
  }
  raise NotSupported("unterminated lookahead assertion")
}

///|
fn has_top_alternative(pattern : String) -> Bool {
  let mut nesting = 0
  let mut in_class = false
  let mut index = 0
  while index < pattern.length() {
    let c = char_at(pattern, index)
    if c == '\\' && index + 1 < pattern.length() {
      index += 1 + char_width(char_at(pattern, index + 1))
      continue
    }
    if c == '[' && !in_class {
      in_class = true
    } else if c == ']' && in_class {
      in_class = false
    }
    if !in_class {
      if c == '(' {
        nesting += 1
      } else if c == ')' {
        nesting -= 1
      } else if c == '|' && nesting == 0 {
        return true
      }
    }
    index += char_width(c)
  }
  false
}

///|
fn classify_fast(pattern : String) -> FastRegex {
  match pattern {
    "^\\d+$" => DigitsPlus
    "^[A-Za-z_][A-Za-z0-9_]*$" => IdentAscii
    "^[A-Za-z_][-A-Za-z0-9._]*$" => AnchorAscii
    "^[^#]*#?$" => NoHashExceptEnd
    "^(?=.{3}$)(?!000)\\d+$" => Look3Not000Digits
    _ =>
      if pattern.length() == 4 &&
        pattern[0] == 94 &&
        pattern[2] == 43 &&
        pattern[3] == 36 {
        let u = pattern[1].to_int()
        if (u >= 97 && u <= 122) || (u >= 65 && u <= 90) || (u >= 48 && u <= 57) {
          RepeatChar(u)
        } else {
          NoFast
        }
      } else {
        NoFast
      }
  }
}

///|
pub fn compile_pattern(pattern : String) -> PatternSupport {
  try {
    let anchored = pattern.has_prefix("^")
    let mut offset = if anchored { 1 } else { 0 }
    let assertions : Array[(Bool, @regexp.Regexp)] = []
    while pattern[offset:].has_prefix("(?=") ||
          pattern[offset:].has_prefix("(?!") {
      if !anchored {
        raise NotSupported(
          "leading lookahead chains must be anchored with ^ in this profile",
        )
      }
      let positive = pattern[offset:].has_prefix("(?=")
      let end = assertion_end(pattern, offset)
      let body = pattern[offset + 3:end].to_owned()
      assertions.push(
        (positive, @regexp.compile("^(?:" + translate(body) + ")")),
      )
      offset = end + 1
    }
    let expression = if assertions.is_empty() {
      @regexp.compile(translate(pattern))
    } else {
      let tail = pattern[offset:].to_owned()
      if has_top_alternative(tail) {
        raise NotSupported(
          "top-level alternatives after a lookahead chain are not supported",
        )
      }
      @regexp.compile("^(?:" + translate(tail) + ")")
    }
    Supported({
      expression,
      assertions,
      anchored,
      fast: classify_fast(pattern),
    })
  } catch {
    NotSupported(reason) => Unsupported(reason~)
    _ => Unsupported(reason="pattern rejected by the regexp engine")
  }
}

///|
pub fn pattern_matches(
  support : PatternSupport,
  text : String,
) -> Bool raise PatternError {
  match support {
    Unsupported(reason~) => raise NotSupported(reason)
    Supported(compiled) => {
      let n = text.length()
      match compiled.fast {
        DigitsPlus => {
          if n == 0 {
            return false
          }
          for i in 0..<n {
            let u = text[i]
            if u < 48 || u > 57 {
              return false
            }
          }
          return true
        }
        IdentAscii => {
          if n == 0 {
            return false
          }
          let u0 = text[0]
          if !((u0 >= 65 && u0 <= 90) || (u0 >= 97 && u0 <= 122) || u0 == 95) {
            return false
          }
          for i in 1..<n {
            let u = text[i]
            if !((u >= 65 && u <= 90) ||
              (u >= 97 && u <= 122) ||
              (u >= 48 && u <= 57) ||
              u == 95) {
              return false
            }
          }
          return true
        }
        AnchorAscii => return plain_name(text[:])
        NoHashExceptEnd => {
          for i in 0..<(n - 1) {
            if text[i] == 35 {
              return false
            }
          }
          return true
        }
        RepeatChar(target) => {
          if n == 0 {
            return false
          }
          for i in 0..<n {
            if text[i].to_int() != target {
              return false
            }
          }
          return true
        }
        Look3Not000Digits => {
          if n != 3 {
            return false
          }
          let u0 = text[0]
          let u1 = text[1]
          let u2 = text[2]
          return u0 >= 48 &&
            u0 <= 57 &&
            u1 >= 48 &&
            u1 <= 57 &&
            u2 >= 48 &&
            u2 <= 57 &&
            (u0 != 48 || u1 != 48 || u2 != 48)
        }
        NoFast => ()
      }
      if !compiled.assertions.is_empty() && !compiled.anchored {
        raise NotSupported("invalid compiled assertion origin")
      }
      for entry in compiled.assertions {
        let (positive, assertion) = entry
        if assertion.execute(text).matched() != positive {
          return false
        }
      }
      compiled.expression.execute(text).matched()
    }
  }
}
