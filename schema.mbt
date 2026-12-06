///|
priv enum ValueType {
  NullType
  BooleanType
  NumberType
  IntegerType
  StringType
  ArrayType
  ObjectType
}

///|
priv enum Plan {
  Pending
  Accept
  Reject(String)
  Rules(Array[Rule])
  Located(Int32, String, Plan)
}

///|
priv struct Annotation {
  location : String
  value : Json
}

///|
priv enum Rule {
  Annotations(Array[Annotation])
  Types(Array[ValueType], String)
  Constant(Json, String)
  Enumeration(Array[Json], String)
  Lower(ExactNumber, Bool, String)
  Upper(ExactNumber, Bool, String)
  Multiple(ExactNumber, String)
  StringLength(CountBound?, CountBound?, String)
  Pattern(PatternSupport, String)
  Objects(ObjectPlan)
  Arrays(ArrayPlan)
  All(Array[Plan], String)
  Any(Array[Plan], String)
  One(Array[Plan], String)
  Negate(Plan, String)
  Conditional(Plan, Plan?, Plan?)
  Ref(Int32)
  DynamicRef(Int32, String?)
  UnevaluatedProperties(Plan, String)
  UnevaluatedItems(Plan, String)
}

///|
priv struct ObjectPlan {
  path : String
  properties : Map[String, Plan]
  patterns : Array[(PatternSupport, Plan)]
  additional : Plan?
  required : Array[String]
  names : Plan?
  minimum : CountBound?
  maximum : CountBound?
  dependent_required : Array[(String, Array[String])]
  dependent_schemas : Array[(String, Plan)]
}

///|
priv struct ArrayPlan {
  path : String
  prefix : Array[Plan]
  items : Plan?
  contains : Plan?
  min_contains : CountBound
  max_contains : CountBound?
  minimum : CountBound?
  maximum : CountBound?
  unique : Bool
}

///|
priv struct ResourceMeta {
  uri : String?
  document_uri : String?
  root_pointer : String
  dynamic_anchors : Map[String, Int32]
  dialect : Dialect
}

///|
priv struct Program {
  nodes : Array[Plan]
  resources : Array[ResourceMeta]
  collect_evaluated : Bool
  track_dynamic_scope : Bool
}

///|
pub struct Schema {
  priv plan : Program
}

///|
fn pointer_step(path : String, key : String) -> String {
  if key.contains("~") || key.contains("/") {
    path +
    "/" +
    key.replace_all(old="~", new="~0").replace_all(old="/", new="~1")
  } else {
    path + "/" + key
  }
}

///|
fn owned_json(value : Json) -> Json {
  match value {
    Object(members) => {
      let copy : Map[String, Json] = Map([])
      for k, c in members {
        copy.set(k, owned_json(c))
      }
      Json::object(copy)
    }
    Array(values) => Json::array(values.map(owned_json))
    _ => value
  }
}
