///|
pub(all) struct AnnotationState {
  prop_evaluated : Bool
  all_props : Bool
  prefix_count : Int32
  all_items : Bool
}

///|
pub(all) struct CanonicalDecimal {
  sign : Int32
  mantissa : Int32
  scale : Int32
}

///|
/// Invariant I1 & I2: Failed subschemas drop annotations; successful subschemas merge monotonically.
pub fn merge_subschema_annotations(
  parent : AnnotationState,
  child : AnnotationState,
  child_valid : Bool,
) -> AnnotationState where {
  proof_require: ann_inv(parent) && ann_inv(child),
  proof_ensure: result => {
    ann_inv(result) &&
    ann_le(parent, result) &&
    (child_valid || ann_preserved(parent, result)) &&
    (!child_valid || ann_le(child, result))
  },
} {
  if !child_valid {
    parent
  } else {
    let max_prefix = if parent.prefix_count >= child.prefix_count {
      parent.prefix_count
    } else {
      child.prefix_count
    }
    {
      prop_evaluated: parent.prop_evaluated || child.prop_evaluated,
      all_props: parent.all_props || child.all_props,
      prefix_count: max_prefix,
      all_items: parent.all_items || child.all_items,
    }
  }
}

///|
/// Invariant I2: Unevaluated properties/items visibility after applicator merge.
pub fn is_item_evaluated(
  ann : AnnotationState,
  index : Int32,
) -> Bool where {
  proof_require: ann_inv(ann) && index >= 0,
  proof_ensure: result => {
    result == (ann.all_items || index < ann.prefix_count)
  },
} {
  ann.all_items || index < ann.prefix_count
}

///|
/// Invariant I3: $dynamicRef resolution falls back to lexical target unless initial target has dynamicAnchor
/// and an outer dynamic scope defines that anchor.
pub fn resolve_dynamic_ref_target(
  lexical_target : Int32,
  lexical_has_dynamic_anchor : Bool,
  outermost_dynamic_target : Int32?,
) -> Int32 where {
  proof_ensure: result => {
    dynamic_ref_post(
      lexical_target,
      lexical_has_dynamic_anchor,
      outermost_dynamic_target,
      result,
    )
  },
} {
  if !lexical_has_dynamic_anchor {
    lexical_target
  } else {
    match outermost_dynamic_target {
      Some(dyn_t) => dyn_t
      None => lexical_target
    }
  }
}

///|
/// Invariant I4: Canonical decimal zero & sign normalization (-0.0 == 0.0 == 0).
pub fn canonicalize_decimal(
  raw_neg : Bool,
  mantissa : Int32,
  scale : Int32,
) -> CanonicalDecimal where {
  proof_require: mantissa >= 0,
  proof_ensure: result => {
    decimal_canonical_inv(result) &&
    (mantissa != 0 || (result.sign == 0 && result.mantissa == 0 && result.scale == 0))
  },
} {
  if mantissa == 0 {
    { sign: 0, mantissa: 0, scale: 0 }
  } else {
    let s = if raw_neg { -1 } else { 1 }
    { sign: s, mantissa, scale }
  }
}

///|
/// Invariant I5: Pre-resolved $ref node index bounds & cycle guard check.
pub fn verify_ref_step(
  target_idx : Int32,
  node_count : Int32,
  already_active_on_instance : Bool,
) -> Bool where {
  proof_require: valid_node_index(target_idx, node_count),
  proof_ensure: result => {
    valid_node_index(target_idx, node_count) &&
    result == !already_active_on_instance
  },
} {
  !already_active_on_instance
}
