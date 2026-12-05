import 'package:material_ui/material_ui.dart';

class SyntaxHighlightingRule(
  final RegExp pattern,
  final TextStyle lightMode,
  final TextStyle darkMode, [
  final List<SyntaxHighlightingRule>? nestedRules,
]) {
  TextStyle textStyle(Brightness brightness) => switch (brightness) {
    .light => lightMode,
    .dark => darkMode,
  };

  static final lineCommentRegExp = RegExp(r'//.*');

  static final rules = <SyntaxHighlightingRule>[
    // Block Comments
    SyntaxHighlightingRule(
      RegExp(r'/\*[^]*?(?:\*/|$)'),
      const TextStyle(color: Colors.green),
      const TextStyle(color: Colors.green),
    ),

    // Data literals.
    SyntaxHighlightingRule(
      RegExp(r'(?<!\[)\[\[(?!\[).*?\]\]', dotAll: true),
      const TextStyle(color: Color(0xFF4527A0)), // purple800
      const TextStyle(color: Color(0xFFB39DDB)), // purple200
      [
        SyntaxHighlightingRule(
          lineCommentRegExp,
          const TextStyle(color: Colors.green),
          const TextStyle(color: Colors.green),
        ),
      ],
    ),

    // Comments
    SyntaxHighlightingRule(
      lineCommentRegExp,
      const TextStyle(color: Colors.green),
      const TextStyle(color: Colors.green),
    ),

    // String literals.
    SyntaxHighlightingRule(
      RegExp(r'"(?:\\.|[^\\"\n])*"?'),
      const TextStyle(color: Color(0xFF4527A0)), // purple800
      const TextStyle(color: Color(0xFFB39DDB)), // purple200
    ),

    // Keywords
    SyntaxHighlightingRule(
      RegExp(
        r'\b(?:func|for|const|var|final|return|if|else|while|do|static)\b|#\w+',
      ),
      const TextStyle(color: Color(0xFFAD1457)), // pink800
      const TextStyle(color: Color(0xFFF48FB1)), // pink200
    ),

    // Operator
    SyntaxHighlightingRule(
      RegExp(r'(?:\[[<{]|[>}]\]|[!@*/%+=^&|?:;<>\[\],-])+'),
      const TextStyle(color: Colors.blueGrey),
      const TextStyle(color: Color(0xFF80DEEA)), // Colors.cyan[200],
    ),

    // Brackets
    SyntaxHighlightingRule(
      RegExp(r'[{}()][{}()\s]*'),
      const TextStyle(color: Colors.brown),
      const TextStyle(color: Color(0xFFFBC02D)), // Colors.yellow[700]
    ),

    // Numbers
    SyntaxHighlightingRule(
      RegExp(r"'\\?.'|\b(?:0x[0-9a-f]+|[0-9]+)\b"),
      const TextStyle(color: Color(0xFFAA00FF)), // purpleAccent700
      const TextStyle(color: Color(0xFFEA80FC)), // purpleAccent100
    ),
  ];

  static bool isAllWhitespace(String s, int start, int end) {
    for (var i = start; i < end; ++i) {
      switch (s.codeUnitAt(i)) {
        case 9: // tab
        case 0xa: // '\n'
        case 0xd: // '\r'
        case 0x20: // space
          break;
        default:
          return false;
      }
    }
    return true;
  }

  static Iterable<TextSpan> _colorSpanWithRules({
    required String text,
    required List<SyntaxHighlightingRule> rules,
    required int ruleIndex,
    required Brightness brightness,
    TextStyle? style,
  }) sync* {
    if (ruleIndex >= rules.length) {
      yield TextSpan(text: text, style: style);
      return;
    }

    var offset = 0;
    final rule = rules[ruleIndex];
    for (final match in rule.pattern.allMatches(text)) {
      if (match.start != offset) {
        if (!isAllWhitespace(text, offset, match.start)) {
          yield* _colorSpanWithRules(
            text: text.substring(offset, match.start),
            rules: rules,
            ruleIndex: ruleIndex + 1,
            brightness: brightness,
            style: style,
          );
          offset = match.start;
        }
      }
      final nestedRules = rule.nestedRules;
      final subMatch = text.substring(offset, match.end);
      if (nestedRules != null) {
        yield* _colorSpanWithRules(
          text: subMatch,
          rules: nestedRules,
          ruleIndex: 0,
          brightness: brightness,
          style: rule.textStyle(brightness),
        );
      } else {
        yield TextSpan(text: subMatch, style: rule.textStyle(brightness));
      }

      offset = match.end;
    }
    if (offset != text.length) {
      yield* _colorSpanWithRules(
        text: text.substring(offset),
        rules: rules,
        ruleIndex: ruleIndex + 1,
        brightness: brightness,
        style: style,
      );
    }
  }

  static TextSpan buildSpans({
    required String text,
    required Brightness brightness,
    TextStyle? style,
  }) {
    final defaultTextColor = switch (brightness) {
      .light => Colors.black,
      .dark => Colors.white,
    };

    return TextSpan(
      style:
          style?.copyWith(color: defaultTextColor) ??
          TextStyle(color: defaultTextColor),
      children: _colorSpanWithRules(
        brightness: brightness,
        text: text,
        rules: SyntaxHighlightingRule.rules,
        ruleIndex: 0,
      ).toList(),
    );
  }
}
