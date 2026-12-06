///|
fn format_duration(value : String) -> Bool {
  let text = value[:]
  if text.length() < 2 || !text.has_prefix("P") {
    return false
  }
  let mut index = 1
  let mut date_rank = 0
  let mut time_rank = 0
  let mut in_time = false
  let mut saw = false
  while index < text.length() {
    if !in_time && text.get_char(index) == Some('T') {
      in_time = true
      index += 1
      continue
    }
    let ds = index
    while index < text.length() &&
          text.get_char(index) is Some(ch) &&
          format_is_digit(ch) {
      index += 1
    }
    if index == ds || index >= text.length() {
      return false
    }
    let unit = text.get_char(index)
    index += 1
    if in_time {
      let rank = match unit {
        Some('H') => 1
        Some('M') => 2
        Some('S') => 3
        _ => return false
      }
      if !(time_rank == 0 ||
        (rank == 2 && time_rank == 1) ||
        (rank == 3 && time_rank == 2)) {
        return false
      }
      time_rank = rank
    } else if unit == Some('W') {
      return !saw && index == text.length()
    } else {
      let rank = match unit {
        Some('Y') => 1
        Some('M') => 2
        Some('D') => 3
        _ => return false
      }
      if !((date_rank == 0 && rank == 1) ||
        (rank == 2 && (date_rank == 0 || date_rank == 1)) ||
        (rank == 3 && (date_rank == 0 || date_rank == 2))) {
        return false
      }
      date_rank = rank
    }
    saw = true
  }
  saw && !(in_time && time_rank == 0)
}
