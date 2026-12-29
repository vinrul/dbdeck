import 'dart:convert';

import '../models/workspace_models.dart';

/// Lightweight, dialect-aware formatter for SQL, MongoDB shell JSON, and Redis commands.
/// Preserves string literals, quoted identifiers, and SQL comments without external deps.
class SqlFormatter {
  SqlFormatter._();

  static const Set<String> _majorClauses = {
    'SELECT',
    'FROM',
    'WHERE',
    'GROUP BY',
    'ORDER BY',
    'HAVING',
    'LIMIT',
    'OFFSET',
    'FETCH',
    'VALUES',
    'SET',
    'INSERT INTO',
    'UPDATE',
    'DELETE FROM',
    'RETURNING',
    'UNION',
    'UNION ALL',
    'INTERSECT',
    'EXCEPT',
    'LEFT JOIN',
    'RIGHT JOIN',
    'INNER JOIN',
    'FULL JOIN',
    'FULL OUTER JOIN',
    'LEFT OUTER JOIN',
    'RIGHT OUTER JOIN',
    'CROSS JOIN',
    'JOIN',
    'ON',
    'WITH',
    'CREATE TABLE',
    'ALTER TABLE',
    'DROP TABLE',
  };

  static const Set<String> _uppercaseKeywords = {
    'SELECT',
    'DISTINCT',
    'FROM',
    'WHERE',
    'AND',
    'OR',
    'NOT',
    'IN',
    'IS',
    'NULL',
    'TRUE',
    'FALSE',
    'AS',
    'ON',
    'USING',
    'JOIN',
    'INNER',
    'LEFT',
    'RIGHT',
    'FULL',
    'OUTER',
    'CROSS',
    'GROUP',
    'BY',
    'ORDER',
    'ASC',
    'DESC',
    'NULLS',
    'FIRST',
    'LAST',
    'HAVING',
    'LIMIT',
    'OFFSET',
    'FETCH',
    'INSERT',
    'INTO',
    'VALUES',
    'UPDATE',
    'SET',
    'DELETE',
    'RETURNING',
    'CREATE',
    'ALTER',
    'DROP',
    'TABLE',
    'VIEW',
    'INDEX',
    'PRIMARY',
    'KEY',
    'FOREIGN',
    'REFERENCES',
    'CONSTRAINT',
    'DEFAULT',
    'CASE',
    'WHEN',
    'THEN',
    'ELSE',
    'END',
    'CAST',
    'UNION',
    'ALL',
    'INTERSECT',
    'EXCEPT',
    'WITH',
    'RECURSIVE',
    'LIKE',
    'ILIKE',
    'BETWEEN',
    'EXISTS',
    'COALESCE',
    'COUNT',
    'SUM',
    'AVG',
    'MIN',
    'MAX',
    'OVER',
    'PARTITION',
    'BEGIN',
    'COMMIT',
    'ROLLBACK',
    'EXPLAIN',
    'ANALYZE',
  };

  /// Formats a query according to the active engine dialect.
  static String format(String input, {DbEngineKind engine = DbEngineKind.postgres}) {
    final trimmed = input.trim();
    if (trimmed.isEmpty) return trimmed;

    if (engine == DbEngineKind.mongoDb) {
      return _formatMongo(trimmed);
    }
    if (engine == DbEngineKind.redis) {
      return _formatRedis(trimmed);
    }
    return formatSql(trimmed);
  }

  static String _formatRedis(String input) {
    final lines =
        input
            .split('\n')
            .map((line) => line.trim())
            .where((line) => line.isNotEmpty)
            .map((line) {
              final parts = line.split(RegExp(r'\s+'));
              if (parts.isEmpty) return line;
              // Uppercase the Redis command verb, leave keys/values intact.
              final cmd = parts.first.toUpperCase();
              final rest = line.substring(parts.first.length);
              return '$cmd$rest';
            })
            .toList();
    return lines.join('\n');
  }

  static String _formatMongo(String input) {
    // Pretty-print pure JSON documents or embedded JSON argument in db.col.find({...})
    try {
      final decoded = jsonDecode(input);
      return const JsonEncoder.withIndent('  ').convert(decoded);
    } catch (_) {
      // Check db.<collection>.<method>(<json>) pattern
      final openIdx = input.indexOf('(');
      final closeIdx = input.lastIndexOf(')');
      if (openIdx > 0 && closeIdx > openIdx) {
        final prefix = input.substring(0, openIdx + 1);
        final inner = input.substring(openIdx + 1, closeIdx).trim();
        final suffix = input.substring(closeIdx);
        if (inner.isEmpty) return '$prefix$suffix';
        try {
          final decoded = jsonDecode(inner);
          final pretty = const JsonEncoder.withIndent('  ').convert(decoded);
          return '$prefix\n$pretty\n$suffix';
        } catch (_) {
          return input;
        }
      }
      return input;
    }
  }

  static String formatSql(String sql) {
    final tokens = _tokenize(sql);
    if (tokens.isEmpty) return sql.trim();

    final out = StringBuffer();
    var indent = 0;
    var atLineStart = true;
    var prevWasSelect = false;
    var inSelectList = false;

    void writeNewline({int extraIndent = 0}) {
      // Trim trailing spaces on current line
      final current = out.toString();
      if (current.endsWith(' ')) {
        final trimmed = current.trimRight();
        out
          ..clear()
          ..write(trimmed);
      }
      if (out.isNotEmpty) {
        out.write('\n');
      }
      final spaces = (indent + extraIndent).clamp(0, 12) * 2;
      if (spaces > 0) out.write(' ' * spaces);
      atLineStart = true;
    }

    void writeToken(String text, {bool spaceBefore = true}) {
      if (!atLineStart && spaceBefore && text != ',' && text != ';' && text != ')' && text != '.') {
        final s = out.toString();
        if (s.isNotEmpty &&
            !s.endsWith(' ') &&
            !s.endsWith('(') &&
            !s.endsWith('.') &&
            !s.endsWith('\n')) {
          out.write(' ');
        }
      }
      out.write(text);
      atLineStart = false;
    }

    var i = 0;
    while (i < tokens.length) {
      final tok = tokens[i];

      if (tok.kind == _TokKind.comment) {
        if (!atLineStart) writeNewline();
        writeToken(tok.text, spaceBefore: false);
        writeNewline();
        i++;
        continue;
      }

      if (tok.kind == _TokKind.semicolon) {
        writeToken(';', spaceBefore: false);
        inSelectList = false;
        prevWasSelect = false;
        if (i + 1 < tokens.length) {
          out.write('\n\n');
          atLineStart = true;
        }
        i++;
        continue;
      }

      if (tok.kind == _TokKind.word) {
        // Check 3-word and 2-word compound clauses first
        final compound3 = _peekWords(tokens, i, 3);
        final compound2 = _peekWords(tokens, i, 2);
        final upper1 = tok.text.toUpperCase();

        String? matchedClause;
        var consumed = 1;
        if (compound3 != null && _majorClauses.contains(compound3)) {
          matchedClause = compound3;
          consumed = 3;
        } else if (compound2 != null && _majorClauses.contains(compound2)) {
          matchedClause = compound2;
          consumed = 2;
        } else if (_majorClauses.contains(upper1)) {
          matchedClause = upper1;
          consumed = 1;
        }

        if (matchedClause != null) {
          if (matchedClause == 'SELECT') {
            if (!atLineStart) writeNewline();
            writeToken('SELECT', spaceBefore: false);
            inSelectList = true;
            prevWasSelect = true;
          } else if (matchedClause == 'ON') {
            writeNewline(extraIndent: 1);
            writeToken('ON', spaceBefore: false);
            inSelectList = false;
          } else {
            if (!atLineStart) writeNewline();
            writeToken(matchedClause, spaceBefore: false);
            inSelectList = false;
            prevWasSelect = false;
          }
          i += consumed;
          continue;
        }

        if ((upper1 == 'AND' || upper1 == 'OR') && !inSelectList && indent == 0) {
          writeNewline(extraIndent: 1);
          writeToken(upper1, spaceBefore: false);
          i++;
          continue;
        }

        final formattedWord =
            _uppercaseKeywords.contains(upper1) ? upper1 : tok.text;
        if (prevWasSelect && upper1 == 'DISTINCT') {
          writeToken('DISTINCT');
        } else {
          writeToken(formattedWord);
        }
        prevWasSelect = false;
        i++;
        continue;
      }

      if (tok.kind == _TokKind.comma) {
        writeToken(',', spaceBefore: false);
        if (inSelectList && indent == 0) {
          writeNewline(extraIndent: 1);
        } else {
          out.write(' ');
          atLineStart = false;
        }
        i++;
        continue;
      }

      if (tok.kind == _TokKind.lparen) {
        // Keep function call parentheses tight (`COUNT(id)`), add space before subquery `IN (SELECT ...)`
        final prev = i > 0 ? tokens[i - 1] : null;
        final isFuncCall =
            prev != null &&
            prev.kind == _TokKind.word &&
            !_uppercaseKeywords.contains(prev.text.toUpperCase()) ||
            (prev != null &&
                prev.kind == _TokKind.word &&
                const {
                  'COUNT',
                  'SUM',
                  'AVG',
                  'MIN',
                  'MAX',
                  'COALESCE',
                  'CAST',
                }.contains(prev.text.toUpperCase()));
        writeToken('(', spaceBefore: !isFuncCall);
        indent++;
        i++;
        continue;
      }

      if (tok.kind == _TokKind.rparen) {
        indent = (indent - 1).clamp(0, 12);
        writeToken(')', spaceBefore: false);
        i++;
        continue;
      }

      if (tok.kind == _TokKind.dot) {
        writeToken('.', spaceBefore: false);
        i++;
        continue;
      }

      writeToken(tok.text);
      i++;
    }

    return out.toString().trim();
  }

  static String? _peekWords(List<_Token> tokens, int start, int count) {
    if (start + count > tokens.length) return null;
    final parts = <String>[];
    for (var k = 0; k < count; k++) {
      final t = tokens[start + k];
      if (t.kind != _TokKind.word) return null;
      parts.add(t.text.toUpperCase());
    }
    return parts.join(' ');
  }

  static List<_Token> _tokenize(String sql) {
    final tokens = <_Token>[];
    final len = sql.length;
    var i = 0;

    while (i < len) {
      final ch = sql[i];

      // Whitespace
      if (ch == ' ' || ch == '\t' || ch == '\r' || ch == '\n') {
        i++;
        continue;
      }

      // Line comment --
      if (ch == '-' && i + 1 < len && sql[i + 1] == '-') {
        final start = i;
        while (i < len && sql[i] != '\n') {
          i++;
        }
        tokens.add(_Token(_TokKind.comment, sql.substring(start, i).trimRight()));
        continue;
      }

      // Block comment /* ... */
      if (ch == '/' && i + 1 < len && sql[i + 1] == '*') {
        final start = i;
        i += 2;
        while (i + 1 < len && !(sql[i] == '*' && sql[i + 1] == '/')) {
          i++;
        }
        i = (i + 2).clamp(0, len);
        tokens.add(_Token(_TokKind.comment, sql.substring(start, i)));
        continue;
      }

      // Quoted string / identifier ('...', "...", `...`)
      if (ch == "'" || ch == '"' || ch == '`') {
        final quote = ch;
        final start = i;
        i++;
        while (i < len) {
          if (sql[i] == quote) {
            if (i + 1 < len && sql[i + 1] == quote) {
              i += 2; // escaped doubled quote
              continue;
            }
            i++;
            break;
          }
          if (sql[i] == '\\' && i + 1 < len) {
            i += 2;
            continue;
          }
          i++;
        }
        tokens.add(_Token(_TokKind.literal, sql.substring(start, i)));
        continue;
      }

      // Named parameter (:param)
      if (ch == ':' && i + 1 < len && _isWordChar(sql[i + 1])) {
        final start = i;
        i++;
        while (i < len && _isWordChar(sql[i])) {
          i++;
        }
        tokens.add(_Token(_TokKind.literal, sql.substring(start, i)));
        continue;
      }

      // Single-char punctuation
      if (ch == ',') {
        tokens.add(const _Token(_TokKind.comma, ','));
        i++;
        continue;
      }
      if (ch == ';') {
        tokens.add(const _Token(_TokKind.semicolon, ';'));
        i++;
        continue;
      }
      if (ch == '(') {
        tokens.add(const _Token(_TokKind.lparen, '('));
        i++;
        continue;
      }
      if (ch == ')') {
        tokens.add(const _Token(_TokKind.rparen, ')'));
        i++;
        continue;
      }
      if (ch == '.') {
        tokens.add(const _Token(_TokKind.dot, '.'));
        i++;
        continue;
      }

      // Multi-char operators (!=, <>, <=, >=, ::, ||, ->, ->>)
      if (i + 1 < len) {
        final two = sql.substring(i, i + 2);
        if (two == '!=' ||
            two == '<>' ||
            two == '<=' ||
            two == '>=' ||
            two == '::' ||
            two == '||' ||
            two == '->') {
          if (two == '->' && i + 2 < len && sql[i + 2] == '>') {
            tokens.add(const _Token(_TokKind.operatorTok, '->>'));
            i += 3;
          } else {
            tokens.add(_Token(_TokKind.operatorTok, two));
            i += 2;
          }
          continue;
        }
      }

      // Words / identifiers / numbers
      if (_isWordChar(ch)) {
        final start = i;
        while (i < len && _isWordChar(sql[i])) {
          i++;
        }
        tokens.add(_Token(_TokKind.word, sql.substring(start, i)));
        continue;
      }

      // Any other operator (=, <, >, +, -, *, /)
      tokens.add(_Token(_TokKind.operatorTok, ch));
      i++;
    }

    return tokens;
  }

  static bool _isWordChar(String ch) {
    final code = ch.codeUnitAt(0);
    return (code >= 65 && code <= 90) || // A-Z
        (code >= 97 && code <= 122) || // a-z
        (code >= 48 && code <= 57) || // 0-9
        code == 95 || // _
        code == 36; // $
  }
}

enum _TokKind { word, literal, comment, comma, semicolon, lparen, rparen, dot, operatorTok }

class _Token {
  const _Token(this.kind, this.text);

  final _TokKind kind;
  final String text;
}
