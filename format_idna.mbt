///|
priv enum FormatIdnaProperty {
  Allowed
  ContextO
  Disallowed
}

///|
fn format_idna2008_label(label : StringView) -> Bool {
  if label.is_empty() {
    return false
  }
  let chars = label.to_array()
  let mut arabic = false
  let mut ext_arabic = false
  let mut kana_han = false
  for ch in chars {
    match format_idna_property(ch) {
      Disallowed => return false
      Allowed | ContextO => ()
    }
    if ch is ('\u{0660}'..<='\u{0669}') {
      arabic = true
    }
    if ch is ('\u{06F0}'..<='\u{06F9}') {
      ext_arabic = true
    }
    if format_idna_kana_or_han(ch) {
      kana_han = true
    }
  }
  if arabic && ext_arabic {
    return false
  }
  for i in 0..<chars.length() {
    if format_idna_property(chars[i]) is ContextO &&
      !format_idna_context(chars, i, kana_or_han=kana_han) {
      return false
    }
  }
  true
}

///|
fn format_idna_property(ch : Char) -> FormatIdnaProperty {
  match ch.to_int() {
    0x00DF | 0x03C2 | 0x06FD | 0x06FE | 0x0F0B | 0x3007 => return Allowed
    0x00B7
    | 0x0375
    | 0x05F3
    | 0x05F4
    | 0x0660..<=0x0669
    | 0x06F0..<=0x06F9
    | 0x30FB => return ContextO
    0x0640 | 0x07FA | 0x302E | 0x302F | 0x3031..<=0x3035 | 0x303B =>
      return Disallowed
    _ => ()
  }
  if ch is ('-' | '0'..<='9' | 'a'..<='z' | '\u{200C}' | '\u{200D}') {
    return Allowed
  }
  let code = ch.to_int()
  if @ucd.is_default_ignorable_code_point(ch) ||
    @ucd.is_white_space(ch) ||
    (code >= 0xFDD0 && code <= 0xFDEF) ||
    (code & 0xFFFE) == 0xFFFE ||
    ch
    is ('\u{20D0}'..<='\u{20FF}'
    | '\u{1D100}'..<='\u{1D1FF}'
    | '\u{1D200}'..<='\u{1D24F}') ||
    @ucd.hangul_syllable_type(ch) is (LeadingJamo | VowelJamo | TrailingJamo) {
    return Disallowed
  }
  if @ucd.general_category(ch) is (Ll | Lu | Lo | Nd | Lm | Mn | Mc) {
    Allowed
  } else {
    Disallowed
  }
}

///|
fn format_idna_context(
  chars : Array[Char],
  index : Int32,
  kana_or_han~ : Bool,
) -> Bool {
  match chars[index] {
    '\u{00B7}' =>
      index > 0 &&
      index + 1 < chars.length() &&
      chars[index - 1] == 'l' &&
      chars[index + 1] == 'l'
    '\u{0375}' =>
      index + 1 < chars.length() &&
      chars[index + 1] is ('\u{0370}'..<='\u{03FF}' | '\u{1F00}'..<='\u{1FFF}')
    '\u{05F3}' | '\u{05F4}' =>
      index > 0 &&
      chars[index - 1] is ('\u{0590}'..<='\u{05FF}' | '\u{FB1D}'..<='\u{FB4F}')
    '\u{30FB}' => kana_or_han
    _ => true
  }
}

///|
fn format_idna_kana_or_han(ch : Char) -> Bool {
  ch
  is ('\u{3040}'..<='\u{309F}'
  | '\u{30A0}'..<='\u{30FA}'
  | '\u{30FC}'..<='\u{30FF}'
  | '\u{31F0}'..<='\u{31FF}'
  | '\u{3400}'..<='\u{4DBF}'
  | '\u{4E00}'..<='\u{9FFF}'
  | '\u{F900}'..<='\u{FAFF}'
  | '\u{FF66}'..<='\u{FF9D}'
  | '\u{20000}'..<='\u{2FA1F}')
}
