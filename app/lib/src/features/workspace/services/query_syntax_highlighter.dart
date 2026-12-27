import 'package:flutter/material.dart';

import '../models/workspace_models.dart';

enum QuerySyntaxMode {
  sql,
  redis,
  mongoShell,
  mongoJson,
  json,
}

enum QueryTokenKind {
  plain,
  keyword,
  table,
  column,
  function,
  string,
  number,
  parameter,
  comment,
  punctuation,
}

class QuerySyntaxToken {
  const QuerySyntaxToken({
    required this.start,
    required this.end,
    required this.kind,
  });

  final int start;
  final int end;
  final QueryTokenKind kind;
}

class QuerySyntaxMetadata {
  const QuerySyntaxMetadata({
    this.tables = const {},
    this.schemas = const {},
    this.columns = const {},
  });

  final Set<String> tables;
  final Set<String> schemas;
  final Set<String> columns;

  factory QuerySyntaxMetadata.fromWorkspace({
    required List<SchemaNodeModel> schemaTree,
    required Map<String, List<TableColumnModel>> tableColumnsCache,
    String? activeTableName,
  }) {
    final schemas = <String>{};
    final tables = <String>{};
    final columns = <String>{};

    for (final root in schemaTree) {
      if ((root.kind == 'schema' || root.kind == 'database') &&
          root.name.isNotEmpty) {
        schemas.add(root.name.toLowerCase());
      }
      for (final child in root.children) {
        if ((child.kind == 'table' ||
                child.kind == 'view' ||
                child.kind == 'materialized_view' ||
                child.kind == 'collection') &&
            child.name.isNotEmpty) {
          tables.add(child.name.toLowerCase());
        }
      }
    }
    if (activeTableName != null && activeTableName.isNotEmpty) {
      tables.add(activeTableName.toLowerCase());
    }
    for (final cols in tableColumnsCache.values) {
      for (final col in cols) {
        if (col.name.isNotEmpty) {
          columns.add(col.name.toLowerCase());
        }
      }
    }

    return QuerySyntaxMetadata(
      tables: tables,
      schemas: schemas,
      columns: columns,
    );
  }
}

@immutable
class QuerySyntaxPalette {
  const QuerySyntaxPalette({
    required this.plain,
    required this.keyword,
    required this.table,
    required this.column,
    required this.function,
    required this.string,
    required this.number,
    required this.parameter,
    required this.comment,
    required this.punctuation,
  });

  final Color plain;
  final Color keyword;
  final Color table;
  final Color column;
  final Color function;
  final Color string;
  final Color number;
  final Color parameter;
  final Color comment;
  final Color punctuation;

  static const light = QuerySyntaxPalette(
    plain: Color(0xFF14171F),
    keyword: Color(0xFF1D4ED8),
    table: Color(0xFF15803D),
    column: Color(0xFF7C3AED),
    function: Color(0xFF0E7490),
    string: Color(0xFFB45309),
    number: Color(0xFFC2410C),
    parameter: Color(0xFFBE185D),
    comment: Color(0xFF6B7280),
    punctuation: Color(0xFF64748B),
  );

  static const dark = QuerySyntaxPalette(
    plain: Color(0xFFF3F4F6),
    keyword: Color(0xFF60A5FA),
    table: Color(0xFF4ADE80),
    column: Color(0xFFC084FC),
    function: Color(0xFF22D3EE),
    string: Color(0xFFFBBF24),
    number: Color(0xFFFB923C),
    parameter: Color(0xFFF472B6),
    comment: Color(0xFF6B7280),
    punctuation: Color(0xFF94A3B8),
  );

  static QuerySyntaxPalette forBrightness(Brightness brightness) =>
      brightness == Brightness.dark ? dark : light;

  static QuerySyntaxPalette of(BuildContext context) =>
      forBrightness(Theme.of(context).brightness);

  TextStyle styleFor(QueryTokenKind kind, TextStyle base) {
    return switch (kind) {
      QueryTokenKind.plain => base.copyWith(color: plain),
      QueryTokenKind.keyword => base.copyWith(
        color: keyword,
        fontWeight: FontWeight.w600,
      ),
      QueryTokenKind.table => base.copyWith(
        color: table,
        fontWeight: FontWeight.w600,
      ),
      QueryTokenKind.column => base.copyWith(color: column),
      QueryTokenKind.function => base.copyWith(color: function),
      QueryTokenKind.string => base.copyWith(color: string),
      QueryTokenKind.number => base.copyWith(color: number),
      QueryTokenKind.parameter => base.copyWith(
        color: parameter,
        fontWeight: FontWeight.w600,
      ),
      QueryTokenKind.comment => base.copyWith(
        color: comment,
        fontStyle: FontStyle.italic,
      ),
      QueryTokenKind.punctuation => base.copyWith(color: punctuation),
    };
  }
}

/// Custom [TextEditingController] that applies live syntax highlighting for
/// SQL, Redis commands, MongoDB shell queries, and JSON documents/filters.
class QuerySyntaxTextController extends TextEditingController {
  QuerySyntaxTextController({
    super.text,
    this.mode = QuerySyntaxMode.sql,
    this.metadata = const QuerySyntaxMetadata(),
    this.highlightingEnabled = true,
  });

  QuerySyntaxMode mode;
  QuerySyntaxMetadata metadata;
  bool highlightingEnabled;

  void updateConfig({
    QuerySyntaxMode? mode,
    QuerySyntaxMetadata? metadata,
    bool? highlightingEnabled,
  }) {
    var changed = false;
    if (mode != null && mode != this.mode) {
      this.mode = mode;
      changed = true;
    }
    if (metadata != null) {
      this.metadata = metadata;
      changed = true;
    }
    if (highlightingEnabled != null &&
        highlightingEnabled != this.highlightingEnabled) {
      this.highlightingEnabled = highlightingEnabled;
      changed = true;
    }
    if (changed) {
      notifyListeners();
    }
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    if (!highlightingEnabled || text.isEmpty) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    final palette = QuerySyntaxPalette.of(context);
    final baseStyle = style ?? const TextStyle();
    final composing =
        (withComposing && value.isComposingRangeValid)
            ? value.composing
            : TextRange.empty;
    return buildHighlightedTextSpan(
      text: text,
      mode: mode,
      metadata: metadata,
      palette: palette,
      baseStyle: baseStyle,
      composing: composing,
    );
  }
}

TextSpan buildHighlightedTextSpan({
  required String text,
  required QuerySyntaxMode mode,
  required QuerySyntaxMetadata metadata,
  required QuerySyntaxPalette palette,
  required TextStyle baseStyle,
  TextRange composing = TextRange.empty,
}) {
  if (text.isEmpty) {
    return TextSpan(style: baseStyle, text: '');
  }
  final tokens = tokenizeQuerySyntax(
    text: text,
    mode: mode,
    metadata: metadata,
  );
  if (tokens.isEmpty) {
    return TextSpan(style: baseStyle, text: text);
  }

  final hasComposing =
      composing.isValid &&
      !composing.isCollapsed &&
      composing.start >= 0 &&
      composing.end <= text.length;

  final spans = <InlineSpan>[];
  var cursor = 0;

  void appendRange(int start, int end, TextStyle style) {
    if (end <= start) return;
    if (!hasComposing || end <= composing.start || start >= composing.end) {
      spans.add(TextSpan(text: text.substring(start, end), style: style));
      return;
    }
    if (start < composing.start) {
      spans.add(
        TextSpan(text: text.substring(start, composing.start), style: style),
      );
    }
    final compStart = start > composing.start ? start : composing.start;
    final compEnd = end < composing.end ? end : composing.end;
    if (compEnd > compStart) {
      spans.add(
        TextSpan(
          text: text.substring(compStart, compEnd),
          style: style.copyWith(decoration: TextDecoration.underline),
        ),
      );
    }
    if (end > composing.end) {
      spans.add(
        TextSpan(text: text.substring(composing.end, end), style: style),
      );
    }
  }

  for (final token in tokens) {
    if (token.start > cursor) {
      appendRange(cursor, token.start, palette.styleFor(QueryTokenKind.plain, baseStyle));
    }
    appendRange(
      token.start,
      token.end,
      palette.styleFor(token.kind, baseStyle),
    );
    cursor = token.end;
  }
  if (cursor < text.length) {
    appendRange(cursor, text.length, palette.styleFor(QueryTokenKind.plain, baseStyle));
  }

  return TextSpan(style: baseStyle, children: spans);
}

List<QuerySyntaxToken> tokenizeQuerySyntax({
  required String text,
  required QuerySyntaxMode mode,
  QuerySyntaxMetadata metadata = const QuerySyntaxMetadata(),
}) {
  return switch (mode) {
    QuerySyntaxMode.sql => _tokenizeSql(text, metadata),
    QuerySyntaxMode.redis => _tokenizeRedis(text),
    QuerySyntaxMode.mongoShell => _tokenizeMongoShell(text, metadata),
    QuerySyntaxMode.mongoJson => _tokenizeJsonLike(
      text,
      metadata: metadata,
      highlightMongoOperators: true,
    ),
    QuerySyntaxMode.json => _tokenizeJsonLike(
      text,
      metadata: const QuerySyntaxMetadata(),
      highlightMongoOperators: false,
    ),
  };
}

// ---------------------------------------------------------------------------
// SQL Tokenizer
// ---------------------------------------------------------------------------

const Set<String> _sqlKeywords = {
  'SELECT', 'FROM', 'WHERE', 'INSERT', 'INTO', 'VALUES', 'UPDATE', 'SET',
  'DELETE', 'CREATE', 'ALTER', 'DROP', 'TRUNCATE', 'TABLE', 'VIEW',
  'MATERIALIZED', 'INDEX', 'DATABASE', 'SCHEMA', 'TRIGGER', 'FUNCTION',
  'PROCEDURE', 'SEQUENCE', 'TYPE', 'ENUM', 'EXTENSION', 'PARTITION',
  'JOIN', 'INNER', 'LEFT', 'RIGHT', 'FULL', 'OUTER', 'CROSS', 'NATURAL',
  'ON', 'USING', 'GROUP', 'BY', 'HAVING', 'ORDER', 'ASC', 'DESC', 'NULLS',
  'FIRST', 'LAST', 'LIMIT', 'OFFSET', 'FETCH', 'NEXT', 'ROWS', 'ONLY',
  'DISTINCT', 'ALL', 'AS', 'AND', 'OR', 'NOT', 'IN', 'IS', 'NULL', 'TRUE',
  'FALSE', 'LIKE', 'ILIKE', 'SIMILAR', 'TO', 'BETWEEN', 'EXISTS', 'CASE',
  'WHEN', 'THEN', 'ELSE', 'END', 'UNION', 'INTERSECT', 'EXCEPT', 'WITH',
  'RECURSIVE', 'OVER', 'WINDOW', 'RETURNING', 'CONFLICT', 'DO', 'NOTHING',
  'PRIMARY', 'KEY', 'FOREIGN', 'REFERENCES', 'UNIQUE', 'CHECK', 'DEFAULT',
  'CONSTRAINT', 'CASCADE', 'RESTRICT', 'ADD', 'COLUMN', 'RENAME', 'IF',
  'BEGIN', 'COMMIT', 'ROLLBACK', 'SAVEPOINT', 'RELEASE', 'TRANSACTION',
  'EXPLAIN', 'ANALYZE', 'VACUUM', 'REINDEX', 'SHOW', 'DESCRIBE', 'USE',
  'PRAGMA', 'ATTACH', 'DETACH', 'REPLACE', 'IGNORE', 'TEMPORARY', 'TEMP',
  'LATERAL', 'CAST', 'FILTER', 'TOP', 'PERCENT', 'FOR', 'SHARE', 'LOCK',
  'INT', 'INTEGER', 'BIGINT', 'SMALLINT', 'TINYINT', 'NUMERIC', 'DECIMAL',
  'REAL', 'FLOAT', 'DOUBLE', 'PRECISION', 'BOOLEAN', 'BOOL', 'VARCHAR',
  'CHAR', 'TEXT', 'BLOB', 'BYTEA', 'JSON', 'JSONB', 'UUID', 'DATE', 'TIME',
  'TIMESTAMP', 'TIMESTAMPTZ', 'INTERVAL', 'SERIAL', 'BIGSERIAL', 'AUTO_INCREMENT',
};

const Set<String> _sqlFunctions = {
  'COUNT', 'SUM', 'AVG', 'MIN', 'MAX', 'COALESCE', 'NULLIF', 'IFNULL',
  'NVL', 'LOWER', 'UPPER', 'TRIM', 'LTRIM', 'RTRIM', 'LENGTH', 'CHAR_LENGTH',
  'SUBSTR', 'SUBSTRING', 'CONCAT', 'CONCAT_WS', 'REPLACE', 'SPLIT_PART',
  'REGEXP_REPLACE', 'REGEXP_MATCHES', 'LEFT', 'RIGHT', 'LPAD', 'RPAD',
  'ROUND', 'FLOOR', 'CEIL', 'CEILING', 'ABS', 'MOD', 'POWER', 'SQRT',
  'NOW', 'CURRENT_TIMESTAMP', 'CURRENT_DATE', 'CURRENT_TIME', 'DATE_TRUNC',
  'DATE_PART', 'EXTRACT', 'AGE', 'TO_CHAR', 'TO_DATE', 'TO_TIMESTAMP',
  'STRFTIME', 'DATETIME', 'UNIXEPOCH', 'JSON_EXTRACT', 'JSON_OBJECT',
  'JSON_ARRAY', 'JSON_AGG', 'JSONB_BUILD_OBJECT', 'JSONB_EXTRACT_PATH_TEXT',
  'ARRAY_AGG', 'STRING_AGG', 'GROUP_CONCAT', 'ROW_NUMBER', 'RANK',
  'DENSE_RANK', 'LAG', 'LEAD', 'FIRST_VALUE', 'LAST_VALUE', 'NTILE',
  'GEN_RANDOM_UUID', 'UUID_GENERATE_V4', 'RANDOM', 'MD5', 'SHA256',
  'TYPEOF', 'PG_SIZE_PRETTY', 'PG_TOTAL_RELATION_SIZE', 'VERSION',
};

const Set<String> _tableContextKeywords = {
  'FROM', 'JOIN', 'INTO', 'UPDATE', 'TABLE', 'TRUNCATE', 'DESCRIBE', 'DESC',
};

const Set<String> _columnContextClauses = {
  'SELECT', 'WHERE', 'AND', 'OR', 'ON', 'BY', 'HAVING', 'SET', 'WHEN',
  'THEN', 'ELSE', 'RETURNING', 'DISTINCT',
};

List<QuerySyntaxToken> _tokenizeSql(String text, QuerySyntaxMetadata metadata) {
  final tokens = <QuerySyntaxToken>[];
  final len = text.length;
  var i = 0;

  // Context tracking for professional table & column highlighting even
  // before metadata finishes loading.
  var expectingTable = false;
  var afterDot = false;
  var prevWordWasSchema = false;
  var afterAs = false;
  var activeClause = '';

  bool isIdentStart(int ch) =>
      (ch >= 65 && ch <= 90) ||
      (ch >= 97 && ch <= 122) ||
      ch == 95 ||
      ch == 36;
  bool isIdentPart(int ch) => isIdentStart(ch) || (ch >= 48 && ch <= 57);
  bool isDigit(int ch) => ch >= 48 && ch <= 57;

  bool nextNonSpaceIsParen(int from) {
    var j = from;
    while (j < len && (text.codeUnitAt(j) == 32 || text.codeUnitAt(j) == 9)) {
      j++;
    }
    return j < len && text.codeUnitAt(j) == 40; // '('
  }

  bool nextNonSpaceIsDot(int from) {
    var j = from;
    while (j < len && (text.codeUnitAt(j) == 32 || text.codeUnitAt(j) == 9)) {
      j++;
    }
    return j < len && text.codeUnitAt(j) == 46; // '.'
  }

  while (i < len) {
    final ch = text.codeUnitAt(i);

    // Whitespace
    if (ch == 32 || ch == 9 || ch == 10 || ch == 13) {
      i++;
      continue;
    }

    // Line comment --
    if (ch == 45 && i + 1 < len && text.codeUnitAt(i + 1) == 45) {
      final start = i;
      i += 2;
      while (i < len && text.codeUnitAt(i) != 10) {
        i++;
      }
      tokens.add(QuerySyntaxToken(start: start, end: i, kind: QueryTokenKind.comment));
      continue;
    }

    // Block comment /* ... */
    if (ch == 47 && i + 1 < len && text.codeUnitAt(i + 1) == 42) {
      final start = i;
      i += 2;
      while (i + 1 < len &&
          !(text.codeUnitAt(i) == 42 && text.codeUnitAt(i + 1) == 47)) {
        i++;
      }
      if (i + 1 < len) {
        i += 2;
      } else {
        i = len;
      }
      tokens.add(QuerySyntaxToken(start: start, end: i, kind: QueryTokenKind.comment));
      continue;
    }

    // Single-quoted string literal '...'
    if (ch == 39) {
      final start = i;
      i++;
      while (i < len) {
        if (text.codeUnitAt(i) == 39) {
          i++;
          if (i < len && text.codeUnitAt(i) == 39) {
            i++; // escaped ''
            continue;
          }
          break;
        }
        i++;
      }
      tokens.add(QuerySyntaxToken(start: start, end: i, kind: QueryTokenKind.string));
      afterDot = false;
      afterAs = false;
      continue;
    }

    // Double-quoted or backtick-quoted identifier ("personel" or `personel`)
    if (ch == 34 || ch == 96) {
      final quote = ch;
      final start = i;
      i++;
      while (i < len && text.codeUnitAt(i) != quote) {
        i++;
      }
      if (i < len) i++;
      final rawIdent = text
          .substring(start + 1, i > start + 1 && text.codeUnitAt(i - 1) == quote ? i - 1 : i)
          .toLowerCase();
      final followedByDot = nextNonSpaceIsDot(i);

      final QueryTokenKind kind;
      if (afterDot && prevWordWasSchema) {
        kind = QueryTokenKind.table;
        expectingTable = false;
      } else if (afterDot) {
        kind = QueryTokenKind.column;
      } else if (expectingTable) {
        if (followedByDot) {
          kind = QueryTokenKind.table;
          prevWordWasSchema = true;
        } else {
          kind = QueryTokenKind.table;
          expectingTable = false;
        }
      } else if (metadata.tables.contains(rawIdent) && !metadata.columns.contains(rawIdent)) {
        kind = QueryTokenKind.table;
      } else if (metadata.columns.contains(rawIdent) ||
          _columnContextClauses.contains(activeClause)) {
        kind = QueryTokenKind.column;
      } else {
        kind = QueryTokenKind.plain;
      }

      tokens.add(QuerySyntaxToken(start: start, end: i, kind: kind));
      afterDot = false;
      afterAs = false;
      if (!followedByDot) prevWordWasSchema = false;
      continue;
    }

    // Named parameter :param (skip Postgres ::cast)
    if (ch == 58) {
      if (i + 1 < len && text.codeUnitAt(i + 1) == 58) {
        tokens.add(
          QuerySyntaxToken(start: i, end: i + 2, kind: QueryTokenKind.punctuation),
        );
        i += 2;
        afterDot = false;
        continue;
      }
      if (i + 1 < len && isIdentStart(text.codeUnitAt(i + 1))) {
        final start = i;
        i += 2;
        while (i < len && isIdentPart(text.codeUnitAt(i))) {
          i++;
        }
        tokens.add(
          QuerySyntaxToken(start: start, end: i, kind: QueryTokenKind.parameter),
        );
        afterDot = false;
        afterAs = false;
        continue;
      }
    }

    // Positional parameter $1
    if (ch == 36 && i + 1 < len && isDigit(text.codeUnitAt(i + 1))) {
      final start = i;
      i += 2;
      while (i < len && isDigit(text.codeUnitAt(i))) {
        i++;
      }
      tokens.add(
        QuerySyntaxToken(start: start, end: i, kind: QueryTokenKind.parameter),
      );
      afterDot = false;
      continue;
    }

    // Numbers
    if (isDigit(ch)) {
      final start = i;
      while (i < len && isDigit(text.codeUnitAt(i))) {
        i++;
      }
      if (i + 1 < len &&
          text.codeUnitAt(i) == 46 &&
          isDigit(text.codeUnitAt(i + 1))) {
        i++;
        while (i < len && isDigit(text.codeUnitAt(i))) {
          i++;
        }
      }
      tokens.add(QuerySyntaxToken(start: start, end: i, kind: QueryTokenKind.number));
      afterDot = false;
      afterAs = false;
      continue;
    }

    // Identifiers / Keywords / Tables / Columns / Functions
    if (isIdentStart(ch)) {
      final start = i;
      i++;
      while (i < len && isIdentPart(text.codeUnitAt(i))) {
        i++;
      }
      final word = text.substring(start, i);
      final upper = word.toUpperCase();
      final lower = word.toLowerCase();
      final followedByParen = nextNonSpaceIsParen(i);
      final followedByDot = nextNonSpaceIsDot(i);

      final QueryTokenKind kind;
      if (!afterDot && _sqlFunctions.contains(upper) && followedByParen) {
        kind = QueryTokenKind.function;
      } else if (!afterDot && _sqlKeywords.contains(upper)) {
        kind = QueryTokenKind.keyword;
        if (_tableContextKeywords.contains(upper)) {
          expectingTable = true;
          activeClause = upper;
        } else if (upper == 'AS') {
          afterAs = true;
        } else if (upper == 'SELECT' ||
            upper == 'WHERE' ||
            upper == 'HAVING' ||
            upper == 'SET' ||
            upper == 'ON' ||
            upper == 'BY' ||
            upper == 'RETURNING' ||
            upper == 'LIMIT' ||
            upper == 'OFFSET' ||
            upper == 'VALUES') {
          expectingTable = false;
          activeClause = upper;
        } else if (upper == 'AND' || upper == 'OR') {
          expectingTable = false;
        }
        prevWordWasSchema = false;
      } else if (!afterDot && followedByParen) {
        kind = QueryTokenKind.function;
      } else if (afterDot) {
        if (prevWordWasSchema) {
          kind = QueryTokenKind.table;
          expectingTable = false;
        } else {
          kind = QueryTokenKind.column;
        }
        prevWordWasSchema = false;
      } else if (expectingTable) {
        kind = QueryTokenKind.table;
        if (followedByDot) {
          prevWordWasSchema = true;
        } else {
          expectingTable = false;
          prevWordWasSchema = false;
        }
      } else if (followedByDot) {
        if (metadata.schemas.contains(lower)) {
          kind = QueryTokenKind.table;
          prevWordWasSchema = true;
        } else {
          kind = QueryTokenKind.table;
          prevWordWasSchema = false;
        }
      } else if (afterAs) {
        kind =
            activeClause == 'FROM' || activeClause == 'JOIN'
                ? QueryTokenKind.table
                : QueryTokenKind.column;
        afterAs = false;
      } else if (metadata.tables.contains(lower) &&
          !metadata.columns.contains(lower)) {
        kind = QueryTokenKind.table;
      } else if (metadata.columns.contains(lower) ||
          _columnContextClauses.contains(activeClause)) {
        kind = QueryTokenKind.column;
      } else {
        kind = QueryTokenKind.plain;
      }

      tokens.add(QuerySyntaxToken(start: start, end: i, kind: kind));
      afterDot = false;
      continue;
    }

    // Punctuation & operators
    if (ch == 46) {
      // '.'
      tokens.add(QuerySyntaxToken(start: i, end: i + 1, kind: QueryTokenKind.punctuation));
      afterDot = true;
      i++;
      continue;
    }

    if (ch == 44 && activeClause == 'FROM') {
      // Comma in FROM list -> another table follows
      expectingTable = true;
    }
    if (ch == 59) {
      // Semicolon resets statement context
      expectingTable = false;
      activeClause = '';
      prevWordWasSchema = false;
      afterAs = false;
    }
    if (ch == 63) {
      // '?' positional placeholder
      tokens.add(QuerySyntaxToken(start: i, end: i + 1, kind: QueryTokenKind.parameter));
      afterDot = false;
      i++;
      continue;
    }

    tokens.add(QuerySyntaxToken(start: i, end: i + 1, kind: QueryTokenKind.punctuation));
    afterDot = false;
    i++;
  }

  return tokens;
}

// ---------------------------------------------------------------------------
// Redis Tokenizer
// ---------------------------------------------------------------------------

const Set<String> _redisCommands = {
  'GET', 'SET', 'MGET', 'MSET', 'SETEX', 'PSETEX', 'SETNX', 'GETSET', 'GETDEL',
  'GETEX', 'APPEND', 'STRLEN', 'INCR', 'INCRBY', 'INCRBYFLOAT', 'DECR', 'DECRBY',
  'DEL', 'UNLINK', 'EXISTS', 'EXPIRE', 'PEXPIRE', 'EXPIREAT', 'TTL', 'PTTL',
  'PERSIST', 'TYPE', 'RENAME', 'RENAMENX', 'COPY', 'DUMP', 'KEYS', 'SCAN',
  'RANDOMKEY', 'TOUCH', 'HGET', 'HSET', 'HMGET', 'HMSET', 'HGETALL', 'HDEL',
  'HEXISTS', 'HKEYS', 'HVALS', 'HLEN', 'HINCRBY', 'HSCAN', 'LPUSH', 'RPUSH',
  'LPOP', 'RPOP', 'LRANGE', 'LLEN', 'LINDEX', 'LSET', 'LREM', 'LTRIM', 'SADD',
  'SREM', 'SMEMBERS', 'SISMEMBER', 'SCARD', 'SSCAN', 'SUNION', 'SINTER',
  'SDIFF', 'ZADD', 'ZREM', 'ZRANGE', 'ZREVRANGE', 'ZRANGEBYSCORE', 'ZSCORE',
  'ZRANK', 'ZCARD', 'ZCOUNT', 'ZINCRBY', 'ZSCAN', 'XADD', 'XRANGE', 'XREVRANGE',
  'XLEN', 'XREAD', 'XDEL', 'XTRIM', 'PUBLISH', 'SUBSCRIBE', 'PSUBSCRIBE',
  'SELECT', 'DBSIZE', 'INFO', 'PING', 'ECHO', 'AUTH', 'QUIT', 'FLUSHDB',
  'FLUSHALL', 'MULTI', 'EXEC', 'DISCARD', 'WATCH', 'UNWATCH', 'CONFIG',
  'CLIENT', 'MEMORY', 'SLOWLOG', 'MONITOR', 'ACL', 'CLUSTER', 'MODULE',
};

const Set<String> _redisFlags = {
  'MATCH', 'COUNT', 'TYPE', 'EX', 'PX', 'EXAT', 'PXAT', 'NX', 'XX', 'KEEPTTL',
  'GET', 'CH', 'INCR', 'GT', 'LT', 'WITHSCORES', 'LIMIT', 'REV', 'BYSCORE',
  'BYLEX', 'ASC', 'DESC', 'STORE', 'WEIGHTS', 'AGGREGATE', 'ASYNC', 'SYNC',
  'REPLACE', 'ABSTTL', 'MAXLEN', 'MINID', 'NOMKSTREAM', 'STREAMS', 'BLOCK',
  'LIST', 'USAGE', 'STATS', 'SERVER', 'CLIENTS', 'KEYSPACE', 'REPLICATION',
};

const Set<String> _redisHashFieldCommands = {
  'HGET', 'HSET', 'HMGET', 'HMSET', 'HDEL', 'HEXISTS', 'HINCRBY', 'HINCRBYFLOAT',
};

const Set<String> _redisKeylessCommands = {
  'INFO', 'DBSIZE', 'PING', 'ECHO', 'SELECT', 'FLUSHDB', 'FLUSHALL', 'SCAN',
  'KEYS', 'MULTI', 'EXEC', 'DISCARD', 'CONFIG', 'CLIENT', 'SLOWLOG', 'ACL',
  'AUTH', 'QUIT', 'RANDOMKEY',
};

List<QuerySyntaxToken> _tokenizeRedis(String text) {
  final tokens = <QuerySyntaxToken>[];
  final len = text.length;
  var i = 0;
  var argIndexOnLine = 0;
  var lineCommand = '';

  bool isNumericToken(String s) => RegExp(r'^-?\d+(\.\d+)?$').hasMatch(s);

  while (i < len) {
    final ch = text.codeUnitAt(i);
    if (ch == 10 || ch == 13) {
      argIndexOnLine = 0;
      lineCommand = '';
      i++;
      continue;
    }
    if (ch == 32 || ch == 9) {
      i++;
      continue;
    }

    // Line comment # ...
    if (ch == 35 && argIndexOnLine == 0) {
      final start = i;
      while (i < len && text.codeUnitAt(i) != 10) {
        i++;
      }
      tokens.add(QuerySyntaxToken(start: start, end: i, kind: QueryTokenKind.comment));
      continue;
    }

    // Quoted string argument
    if (ch == 34 || ch == 39) {
      final quote = ch;
      final start = i;
      i++;
      while (i < len && text.codeUnitAt(i) != 10) {
        if (text.codeUnitAt(i) == 92 && i + 1 < len) {
          i += 2;
          continue;
        }
        if (text.codeUnitAt(i) == quote) {
          i++;
          break;
        }
        i++;
      }
      final QueryTokenKind kind;
      if (argIndexOnLine == 1 &&
          lineCommand.isNotEmpty &&
          !_redisKeylessCommands.contains(lineCommand)) {
        kind = QueryTokenKind.table;
      } else if (_redisHashFieldCommands.contains(lineCommand) &&
          argIndexOnLine >= 2 &&
          (lineCommand == 'HGET' ||
              lineCommand == 'HDEL' ||
              lineCommand == 'HEXISTS' ||
              lineCommand == 'HMGET' ||
              argIndexOnLine.isEven)) {
        kind = QueryTokenKind.column;
      } else {
        kind = QueryTokenKind.string;
      }
      tokens.add(QuerySyntaxToken(start: start, end: i, kind: kind));
      argIndexOnLine++;
      continue;
    }

    // Unquoted token
    final start = i;
    while (i < len) {
      final c = text.codeUnitAt(i);
      if (c == 32 || c == 9 || c == 10 || c == 13) break;
      i++;
    }
    final raw = text.substring(start, i);
    final upper = raw.toUpperCase();

    final QueryTokenKind kind;
    if (argIndexOnLine == 0) {
      lineCommand = upper;
      kind =
          _redisCommands.contains(upper)
              ? QueryTokenKind.keyword
              : QueryTokenKind.keyword;
    } else if (_redisFlags.contains(upper) &&
        !(argIndexOnLine == 1 && !_redisKeylessCommands.contains(lineCommand))) {
      kind = QueryTokenKind.function;
    } else if (argIndexOnLine == 1 &&
        !_redisKeylessCommands.contains(lineCommand)) {
      kind = QueryTokenKind.table;
    } else if (_redisHashFieldCommands.contains(lineCommand) &&
        argIndexOnLine >= 2 &&
        (lineCommand == 'HGET' ||
            lineCommand == 'HDEL' ||
            lineCommand == 'HEXISTS' ||
            lineCommand == 'HMGET' ||
            argIndexOnLine.isEven)) {
      kind = QueryTokenKind.column;
    } else if (isNumericToken(raw)) {
      kind = QueryTokenKind.number;
    } else if (raw.contains('*') || raw.contains('?')) {
      kind = QueryTokenKind.parameter;
    } else {
      kind = QueryTokenKind.plain;
    }

    tokens.add(QuerySyntaxToken(start: start, end: i, kind: kind));
    argIndexOnLine++;
  }

  return tokens;
}

// ---------------------------------------------------------------------------
// MongoDB Shell & JSON Tokenizers
// ---------------------------------------------------------------------------

const Set<String> _mongoShellMethods = {
  'find', 'findOne', 'aggregate', 'countDocuments', 'estimatedDocumentCount',
  'distinct', 'insertOne', 'insertMany', 'updateOne', 'updateMany',
  'replaceOne', 'deleteOne', 'deleteMany', 'findOneAndUpdate',
  'findOneAndReplace', 'findOneAndDelete', 'createIndex', 'dropIndex',
  'getIndexes', 'drop', 'stats', 'bulkWrite', 'sort', 'limit', 'skip',
  'projection', 'pretty', 'count', 'getCollectionNames', 'runCommand',
  'createCollection',
};

const Set<String> _mongoHelperFunctions = {
  'ObjectId', 'ISODate', 'Date', 'NumberInt', 'NumberLong', 'NumberDecimal',
  'UUID', 'Binary', 'Timestamp', 'RegExp', 'Code', 'MinKey', 'MaxKey',
};

List<QuerySyntaxToken> _tokenizeMongoShell(
  String text,
  QuerySyntaxMetadata metadata,
) {
  final tokens = <QuerySyntaxToken>[];
  final len = text.length;
  var i = 0;

  var braceDepth = 0;
  var afterDbDot = false;
  var afterCollectionDot = false;
  var afterUse = false;

  bool isIdentStart(int ch) =>
      (ch >= 65 && ch <= 90) ||
      (ch >= 97 && ch <= 122) ||
      ch == 95 ||
      ch == 36;
  bool isIdentPart(int ch) => isIdentStart(ch) || (ch >= 48 && ch <= 57);
  bool isDigit(int ch) => ch >= 48 && ch <= 57;

  bool nextNonSpaceIsColon(int from) {
    var j = from;
    while (j < len &&
        (text.codeUnitAt(j) == 32 ||
            text.codeUnitAt(j) == 9 ||
            text.codeUnitAt(j) == 10 ||
            text.codeUnitAt(j) == 13)) {
      j++;
    }
    return j < len && text.codeUnitAt(j) == 58; // ':'
  }

  while (i < len) {
    final ch = text.codeUnitAt(i);
    if (ch == 32 || ch == 9 || ch == 10 || ch == 13) {
      i++;
      continue;
    }

    // Line comment // ...
    if (ch == 47 && i + 1 < len && text.codeUnitAt(i + 1) == 47) {
      final start = i;
      i += 2;
      while (i < len && text.codeUnitAt(i) != 10) {
        i++;
      }
      tokens.add(QuerySyntaxToken(start: start, end: i, kind: QueryTokenKind.comment));
      continue;
    }

    // Block comment /* ... */
    if (ch == 47 && i + 1 < len && text.codeUnitAt(i + 1) == 42) {
      final start = i;
      i += 2;
      while (i + 1 < len &&
          !(text.codeUnitAt(i) == 42 && text.codeUnitAt(i + 1) == 47)) {
        i++;
      }
      i = i + 1 < len ? i + 2 : len;
      tokens.add(QuerySyntaxToken(start: start, end: i, kind: QueryTokenKind.comment));
      continue;
    }

    // Strings ("..." or '...')
    if (ch == 34 || ch == 39) {
      final quote = ch;
      final start = i;
      i++;
      while (i < len) {
        if (text.codeUnitAt(i) == 92 && i + 1 < len) {
          i += 2;
          continue;
        }
        if (text.codeUnitAt(i) == quote) {
          i++;
          break;
        }
        i++;
      }
      final inner =
          i > start + 1 && text.codeUnitAt(i - 1) == quote
              ? text.substring(start + 1, i - 1)
              : text.substring(start + 1, i);
      final isKey = braceDepth > 0 && nextNonSpaceIsColon(i);

      final QueryTokenKind kind;
      if (isKey) {
        kind =
            inner.startsWith(r'$')
                ? QueryTokenKind.function
                : QueryTokenKind.column;
      } else if (inner.startsWith(r'$')) {
        kind = QueryTokenKind.function;
      } else {
        kind = QueryTokenKind.string;
      }
      tokens.add(QuerySyntaxToken(start: start, end: i, kind: kind));
      continue;
    }

    // Numbers
    if (isDigit(ch) ||
        (ch == 45 && i + 1 < len && isDigit(text.codeUnitAt(i + 1)))) {
      final start = i;
      if (ch == 45) i++;
      while (i < len && isDigit(text.codeUnitAt(i))) {
        i++;
      }
      if (i + 1 < len &&
          text.codeUnitAt(i) == 46 &&
          isDigit(text.codeUnitAt(i + 1))) {
        i++;
        while (i < len && isDigit(text.codeUnitAt(i))) {
          i++;
        }
      }
      tokens.add(QuerySyntaxToken(start: start, end: i, kind: QueryTokenKind.number));
      continue;
    }

    // Identifiers
    if (isIdentStart(ch)) {
      final start = i;
      i++;
      while (i < len && isIdentPart(text.codeUnitAt(i))) {
        i++;
      }
      final word = text.substring(start, i);
      final isKey = braceDepth > 0 && nextNonSpaceIsColon(i);

      final QueryTokenKind kind;
      if (afterUse) {
        kind = QueryTokenKind.table;
        afterUse = false;
      } else if (word == 'use' && braceDepth == 0) {
        kind = QueryTokenKind.keyword;
        afterUse = true;
      } else if (word == 'db' && braceDepth == 0) {
        kind = QueryTokenKind.keyword;
        afterDbDot = false;
        afterCollectionDot = false;
      } else if (afterDbDot) {
        if (_mongoShellMethods.contains(word)) {
          kind = QueryTokenKind.keyword;
          afterDbDot = false;
          afterCollectionDot = false;
        } else {
          kind = QueryTokenKind.table;
          afterDbDot = false;
          afterCollectionDot = true;
        }
      } else if (afterCollectionDot && _mongoShellMethods.contains(word)) {
        kind = QueryTokenKind.keyword;
        afterCollectionDot = false;
      } else if (word == 'true' || word == 'false' || word == 'null') {
        kind = QueryTokenKind.number;
      } else if (word.startsWith(r'$')) {
        kind = QueryTokenKind.function;
      } else if (_mongoHelperFunctions.contains(word)) {
        kind = QueryTokenKind.function;
      } else if (isKey) {
        kind = QueryTokenKind.column;
      } else if (metadata.tables.contains(word.toLowerCase())) {
        kind = QueryTokenKind.table;
      } else if (metadata.columns.contains(word.toLowerCase())) {
        kind = QueryTokenKind.column;
      } else {
        kind = QueryTokenKind.plain;
      }

      tokens.add(QuerySyntaxToken(start: start, end: i, kind: kind));
      continue;
    }

    if (ch == 123) braceDepth++; // '{'
    if (ch == 125 && braceDepth > 0) braceDepth--; // '}'
    if (ch == 46 && braceDepth == 0) {
      // '.'
      if (tokens.isNotEmpty) {
        final prev = text.substring(tokens.last.start, tokens.last.end);
        if (prev == 'db') {
          afterDbDot = true;
        } else if (tokens.last.kind == QueryTokenKind.table) {
          afterCollectionDot = true;
        } else {
          afterCollectionDot = true;
        }
      }
    } else if (ch == 59 || ch == 10) {
      afterDbDot = false;
      afterCollectionDot = false;
      afterUse = false;
    }

    tokens.add(QuerySyntaxToken(start: i, end: i + 1, kind: QueryTokenKind.punctuation));
    i++;
  }

  return tokens;
}

List<QuerySyntaxToken> _tokenizeJsonLike(
  String text, {
  required QuerySyntaxMetadata metadata,
  required bool highlightMongoOperators,
}) {
  final tokens = <QuerySyntaxToken>[];
  final len = text.length;
  var i = 0;

  bool isIdentStart(int ch) =>
      (ch >= 65 && ch <= 90) ||
      (ch >= 97 && ch <= 122) ||
      ch == 95 ||
      ch == 36;
  bool isIdentPart(int ch) => isIdentStart(ch) || (ch >= 48 && ch <= 57);
  bool isDigit(int ch) => ch >= 48 && ch <= 57;

  bool nextNonSpaceIsColon(int from) {
    var j = from;
    while (j < len &&
        (text.codeUnitAt(j) == 32 ||
            text.codeUnitAt(j) == 9 ||
            text.codeUnitAt(j) == 10 ||
            text.codeUnitAt(j) == 13)) {
      j++;
    }
    return j < len && text.codeUnitAt(j) == 58; // ':'
  }

  while (i < len) {
    final ch = text.codeUnitAt(i);
    if (ch == 32 || ch == 9 || ch == 10 || ch == 13) {
      i++;
      continue;
    }

    // String (key or value)
    if (ch == 34 || ch == 39) {
      final quote = ch;
      final start = i;
      i++;
      while (i < len) {
        if (text.codeUnitAt(i) == 92 && i + 1 < len) {
          i += 2;
          continue;
        }
        if (text.codeUnitAt(i) == quote) {
          i++;
          break;
        }
        i++;
      }
      final inner =
          i > start + 1 && text.codeUnitAt(i - 1) == quote
              ? text.substring(start + 1, i - 1)
              : text.substring(start + 1, i);
      final isKey = nextNonSpaceIsColon(i);

      final QueryTokenKind kind;
      if (isKey) {
        kind =
            (highlightMongoOperators && inner.startsWith(r'$'))
                ? QueryTokenKind.function
                : QueryTokenKind.column;
      } else if (highlightMongoOperators && inner.startsWith(r'$')) {
        kind = QueryTokenKind.function;
      } else {
        kind = QueryTokenKind.string;
      }
      tokens.add(QuerySyntaxToken(start: start, end: i, kind: kind));
      continue;
    }

    // Numbers
    if (isDigit(ch) ||
        (ch == 45 && i + 1 < len && isDigit(text.codeUnitAt(i + 1)))) {
      final start = i;
      if (ch == 45) i++;
      while (i < len && isDigit(text.codeUnitAt(i))) {
        i++;
      }
      if (i + 1 < len &&
          text.codeUnitAt(i) == 46 &&
          isDigit(text.codeUnitAt(i + 1))) {
        i++;
        while (i < len && isDigit(text.codeUnitAt(i))) {
          i++;
        }
      }
      if (i < len &&
          (text.codeUnitAt(i) == 101 || text.codeUnitAt(i) == 69)) {
        i++;
        if (i < len &&
            (text.codeUnitAt(i) == 43 || text.codeUnitAt(i) == 45)) {
          i++;
        }
        while (i < len && isDigit(text.codeUnitAt(i))) {
          i++;
        }
      }
      tokens.add(QuerySyntaxToken(start: start, end: i, kind: QueryTokenKind.number));
      continue;
    }

    // Unquoted keys / booleans / null / $operators
    if (isIdentStart(ch)) {
      final start = i;
      i++;
      while (i < len && isIdentPart(text.codeUnitAt(i))) {
        i++;
      }
      final word = text.substring(start, i);
      final isKey = nextNonSpaceIsColon(i);
      final QueryTokenKind kind;
      if (word == 'true' || word == 'false' || word == 'null') {
        kind = QueryTokenKind.number;
      } else if (highlightMongoOperators && word.startsWith(r'$')) {
        kind = QueryTokenKind.function;
      } else if (isKey || metadata.columns.contains(word.toLowerCase())) {
        kind = QueryTokenKind.column;
      } else if (highlightMongoOperators &&
          _mongoHelperFunctions.contains(word)) {
        kind = QueryTokenKind.function;
      } else {
        kind = QueryTokenKind.plain;
      }
      tokens.add(QuerySyntaxToken(start: start, end: i, kind: kind));
      continue;
    }

    tokens.add(QuerySyntaxToken(start: i, end: i + 1, kind: QueryTokenKind.punctuation));
    i++;
  }

  return tokens;
}
