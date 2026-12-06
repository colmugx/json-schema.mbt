///|
#deprecated("Temporary General_Category normalization: recheck moonbitlang/regexp before removing", skip_current_package=true)
fn unicode_property(
  pattern : String,
  start : Int32,
) -> (String, Int32) raise PatternError {
  guard start + 2 < pattern.length() && pattern[start + 2] == '{' else {
    raise NotSupported("malformed Unicode property escape")
  }
  let mut end = start + 3
  while end < pattern.length() && pattern[end] != '}' {
    end += 1
  }
  guard end < pattern.length() else {
    raise NotSupported("unterminated Unicode property escape")
  }
  let name = pattern[start + 3:end].to_owned()
  let bare = if name.has_prefix("General_Category=") {
    name[17:].to_owned()
  } else if name.has_prefix("gc=") {
    name[3:].to_owned()
  } else {
    name
  }
  (
    "\\" +
    (if pattern[start + 1] == 'P' { "P" } else { "p" }) +
    "{" +
    bare +
    "}",
    end + 1,
  )
}
