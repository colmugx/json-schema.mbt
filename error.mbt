///|
#derive(Debug)
pub(all) suberror CompileError {
  InvalidKeyword(path~ : String, reason~ : String)
  UnknownDialect(String)
  UnsupportedVocabulary(dialect~ : String, vocabulary~ : String)
  UnsupportedKeyword(path~ : String, keyword~ : String)
  UnsupportedPattern(path~ : String, pattern~ : String, reason~ : String)
  DepthLimit(Int32)
  NumericBudget(path~ : String)
}

///|
#derive(Debug)
pub(all) suberror EvaluationError {
  DepthLimit(Int32)
  InvalidNumber(path~ : String)
}

///|
#derive(Debug, Eq)
pub(all) struct Fault {
  instance_path : String
  schema_path : String
  keyword : String
  message : String
  schema_uri : String?
}

///|
pub extend CompileError with @debug.Debug::{to_repr}

///|
pub extend EvaluationError with @debug.Debug::{to_repr}

///|
pub extend Fault with @debug.Debug::{to_repr}

///|
pub extend Fault with Eq::{equal, not_equal}
