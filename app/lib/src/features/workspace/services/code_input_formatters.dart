import 'package:flutter/services.dart';

/// Normalizes typographic "smart punctuation" produced by iOS/iPadOS virtual
/// keyboards (and rich-text clipboards) into plain ASCII syntax characters so
/// SQL, JSON, MongoDB, Redis, and DDL expressions never fail due to curly
/// quotes (`‘’`, `“”`) or em-dashes (`—`).
class CodeSmartPunctuationFormatter extends TextInputFormatter {
  const CodeSmartPunctuationFormatter({this.normalizeSmartDashes = true});

  /// When true, converts em-dash (`—`, U+2014) — which iOS Smart Dashes inserts
  /// when typing `--` for SQL comments — back into `--`.
  final bool normalizeSmartDashes;

  static const Set<int> _singleQuoteRunes = {
    0x2018, // ‘ LEFT SINGLE QUOTATION MARK
    0x2019, // ’ RIGHT SINGLE QUOTATION MARK
    0x201A, // ‚ SINGLE LOW-9 QUOTATION MARK
    0x201B, // ‛ SINGLE HIGH-REVERSED-9 QUOTATION MARK
    0x2032, // ′ PRIME
  };

  static const Set<int> _doubleQuoteRunes = {
    0x201C, // “ LEFT DOUBLE QUOTATION MARK
    0x201D, // ” RIGHT DOUBLE QUOTATION MARK
    0x201E, // „ DOUBLE LOW-9 QUOTATION MARK
    0x201F, // ‟ DOUBLE HIGH-REVERSED-9 QUOTATION MARK
    0x2033, // ″ DOUBLE PRIME
  };

  static const int _emDashRune = 0x2014; // — EM DASH

  /// Pure string normalization helper.
  static String normalize(String input, {bool normalizeSmartDashes = true}) {
    if (!_containsSmartPunctuation(
      input,
      normalizeSmartDashes: normalizeSmartDashes,
    )) {
      return input;
    }

    final buffer = StringBuffer();
    for (var i = 0; i < input.length; i++) {
      final codeUnit = input.codeUnitAt(i);
      if (_singleQuoteRunes.contains(codeUnit)) {
        buffer.write("'");
      } else if (_doubleQuoteRunes.contains(codeUnit)) {
        buffer.write('"');
      } else if (normalizeSmartDashes && codeUnit == _emDashRune) {
        buffer.write('--');
      } else {
        buffer.writeCharCode(codeUnit);
      }
    }
    return buffer.toString();
  }

  static bool _containsSmartPunctuation(
    String text, {
    required bool normalizeSmartDashes,
  }) {
    for (var i = 0; i < text.length; i++) {
      final codeUnit = text.codeUnitAt(i);
      if (_singleQuoteRunes.contains(codeUnit) ||
          _doubleQuoteRunes.contains(codeUnit) ||
          (normalizeSmartDashes && codeUnit == _emDashRune)) {
        return true;
      }
    }
    return false;
  }

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final raw = newValue.text;
    if (!_containsSmartPunctuation(
      raw,
      normalizeSmartDashes: normalizeSmartDashes,
    )) {
      return newValue;
    }

    final buffer = StringBuffer();
    var baseDelta = 0;
    var extentDelta = 0;
    final origBase = newValue.selection.baseOffset;
    final origExtent = newValue.selection.extentOffset;

    for (var i = 0; i < raw.length; i++) {
      final codeUnit = raw.codeUnitAt(i);
      if (_singleQuoteRunes.contains(codeUnit)) {
        buffer.write("'");
      } else if (_doubleQuoteRunes.contains(codeUnit)) {
        buffer.write('"');
      } else if (normalizeSmartDashes && codeUnit == _emDashRune) {
        buffer.write('--');
        if (origBase > i) baseDelta += 1;
        if (origExtent > i) extentDelta += 1;
      } else {
        buffer.writeCharCode(codeUnit);
      }
    }

    final normalized = buffer.toString();
    final TextSelection nextSelection;
    if (!newValue.selection.isValid) {
      nextSelection = newValue.selection;
    } else {
      final nextBase = (origBase + baseDelta).clamp(0, normalized.length);
      final nextExtent = (origExtent + extentDelta).clamp(0, normalized.length);
      nextSelection = newValue.selection.copyWith(
        baseOffset: nextBase,
        extentOffset: nextExtent,
      );
    }

    return TextEditingValue(
      text: normalized,
      selection: nextSelection,
      composing: TextRange.empty,
    );
  }
}
