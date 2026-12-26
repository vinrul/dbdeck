import '../models/workspace_models.dart';

enum CompletionKind {
  keyword,
  table,
  view,
  column,
  function,
  schema,
  operator;

  String get badge => switch (this) {
    CompletionKind.keyword => 'KW',
    CompletionKind.table => 'TBL',
    CompletionKind.view => 'VIEW',
    CompletionKind.column => 'COL',
    CompletionKind.function => 'FN',
    CompletionKind.schema => 'SCH',
    CompletionKind.operator => 'OP',
  };
}

class CompletionItem {
  const CompletionItem({
    required this.label,
    required this.insertText,
    required this.kind,
    this.detail,
    this.score = 0,
    this.isWriteOrDdl = false,
  });

  final String label;
  final String insertText;
  final CompletionKind kind;
  final String? detail;
  final int score;
  final bool isWriteOrDdl;
}

class CompletionContext {
  const CompletionContext({
    required this.text,
    required this.cursorOffset,
    required this.engine,
    required this.accessMode,
    required this.schemaTree,
    this.tableColumnsCache = const {},
    this.activeTableName,
    this.manualTrigger = false,
  });

  final String text;
  final int cursorOffset;
  final DbEngineKind engine;
  final DbAccessMode accessMode;
  final List<SchemaNodeModel> schemaTree;
  final Map<String, List<TableColumnModel>> tableColumnsCache;
  final String? activeTableName;
  final bool manualTrigger;
}

class CompletionResult {
  const CompletionResult({
    required this.items,
    required this.replaceStart,
    required this.replaceEnd,
    required this.prefix,
    this.qualifier,
    this.missingTablesToFetch = const [],
  });

  static const empty = CompletionResult(
    items: [],
    replaceStart: 0,
    replaceEnd: 0,
    prefix: '',
  );

  final List<CompletionItem> items;
  final int replaceStart;
  final int replaceEnd;
  final String prefix;
  final String? qualifier;

  /// Table names referenced in FROM/JOIN whose columns are not yet cached.
  final List<String> missingTablesToFetch;

  bool get isEmpty => items.isEmpty;
  bool get isNotEmpty => items.isNotEmpty;
}

/// Modular completion provider contract so SQL dialects (PostgreSQL, MySQL,
/// MariaDB, SQLite) and future NoSQL engines (MongoDB, Redis) plug in cleanly.
abstract class QueryCompletionProvider {
  CompletionResult complete(CompletionContext ctx);
}

/// Registry / facade used by the editor UI.
class QueryAutocompleteEngine {
  QueryAutocompleteEngine({
    QueryCompletionProvider? sqlProvider,
    NoSqlDialectKeywords? noSqlKeywords,
  }) : _sqlProvider = sqlProvider ?? SqlCompletionProvider(),
       _noSqlKeywords = noSqlKeywords ?? const NoSqlDialectKeywords();

  final QueryCompletionProvider _sqlProvider;
  final NoSqlDialectKeywords _noSqlKeywords;

  CompletionResult complete(CompletionContext ctx) {
    if (ctx.engine == DbEngineKind.mongoDb) {
      return _completeNoSql(ctx, isMongo: true);
    }
    if (ctx.engine == DbEngineKind.redis) {
      return _completeNoSql(ctx, isMongo: false);
    }
    return _sqlProvider.complete(ctx);
  }

  CompletionResult _completeNoSql(
    CompletionContext ctx, {
    required bool isMongo,
  }) {
    final text = ctx.text;
    final offset = ctx.cursorOffset.clamp(0, text.length);
    var tokenStart = offset;
    final tokenRe = RegExp(r'[A-Za-z0-9_\$\.:-]');
    while (tokenStart > 0 && tokenRe.hasMatch(text[tokenStart - 1])) {
      tokenStart--;
    }
    final rawToken = text.substring(tokenStart, offset);
    // For MongoDB dot-chains like `db.users.fi`, replace only after the last dot
    final lastDot = isMongo ? rawToken.lastIndexOf('.') : -1;
    final replaceStart = lastDot >= 0 ? tokenStart + lastDot + 1 : tokenStart;
    final prefix = lastDot >= 0 ? rawToken.substring(lastDot + 1) : rawToken;

    if (prefix.isEmpty && lastDot < 0 && !ctx.manualTrigger) {
      return CompletionResult.empty;
    }

    final pLower = prefix.toLowerCase();
    final items = <CompletionItem>[];

    // Add collections / keyspace prefixes from schemaTree
    void walk(List<SchemaNodeModel> nodes) {
      for (final node in nodes) {
        if (node.kind == 'table') {
          final nLower = node.name.toLowerCase();
          if (pLower.isEmpty ||
              nLower.startsWith(pLower) ||
              nLower.contains(pLower)) {
            items.add(
              CompletionItem(
                label: node.name,
                insertText: isMongo ? node.name : '${node.name} ',
                kind: CompletionKind.table,
                detail: isMongo ? 'collection' : 'keyspace',
                score: (nLower.startsWith(pLower) ? 350 : 200),
              ),
            );
          }
        }
        if (node.children.isNotEmpty) walk(node.children);
      }
    }

    walk(ctx.schemaTree);

    final matched =
        isMongo
            ? _noSqlKeywords.matchMongo(prefix)
            : _noSqlKeywords.matchRedis(prefix);
    for (final m in matched) {
      final isWrite =
          isMongo
              ? const {
                'insertOne',
                'insertMany',
                'updateOne',
                'updateMany',
                'deleteOne',
                'deleteMany',
                r'$set',
                r'$push',
              }.contains(m.label)
              : const {
                'SET',
                'DEL',
                'EXPIRE',
                'HSET',
                'LPUSH',
                'RPUSH',
                'SADD',
                'ZADD',
                'FLUSHDB',
              }.contains(m.label);
      final penalty = (ctx.accessMode == DbAccessMode.read && isWrite) ? -180 : 0;
      items.add(
        CompletionItem(
          label: m.label,
          insertText:
              isMongo
                  ? (m.label.startsWith(r'$') ? m.label : '${m.label}(')
                  : '${m.label} ',
          kind: m.kind,
          detail: m.detail,
          score: m.score + 120 + penalty,
          isWriteOrDdl: isWrite,
        ),
      );
    }

    items.sort((a, b) {
      final cmp = b.score.compareTo(a.score);
      return cmp != 0 ? cmp : a.label.compareTo(b.label);
    });

    return CompletionResult(
      items: items.take(18).toList(),
      replaceStart: replaceStart,
      replaceEnd: offset,
      prefix: prefix,
    );
  }

  /// Exposes built-in NoSQL command catalogs (MongoDB / Redis) for upcoming
  /// NoSQL driver plugins without changing the editor UI.
  NoSqlDialectKeywords get noSqlCatalog => _noSqlKeywords;
}

class _KeywordSpec {
  const _KeywordSpec(
    this.label, {
    String? insertText,
    this.detail = 'SQL keyword',
    this.isWriteOrDdl = false,
    this.boost = 0,
  }) : insertText = insertText ?? '$label ';

  final String label;
  final String insertText;
  final String detail;
  final bool isWriteOrDdl;
  final int boost;
}

class _FunctionSpec {
  const _FunctionSpec(this.name, this.signature, {this.detail = 'Function'});

  final String name;
  final String signature;
  final String detail;
}

/// Context-aware SQL autocomplete provider for PostgreSQL, MySQL, MariaDB & SQLite.
class SqlCompletionProvider implements QueryCompletionProvider {
  static final RegExp _tokenCharRe = RegExp(r'[A-Za-z0-9_\$]');
  static final RegExp _fromJoinRe = RegExp(
    r'\b(?:FROM|JOIN|UPDATE|INTO)\s+(?:["`]?([A-Za-z_][A-Za-z0-9_]*)["`]?\.)?["`]?([A-Za-z_][A-Za-z0-9_]*)["`]?(?:\s+(?:AS\s+)?([A-Za-z_][A-Za-z0-9_]*))?',
    caseSensitive: false,
  );
  static const _aliasStopWords = {
    'WHERE',
    'JOIN',
    'LEFT',
    'RIGHT',
    'INNER',
    'OUTER',
    'CROSS',
    'FULL',
    'ON',
    'SET',
    'ORDER',
    'GROUP',
    'HAVING',
    'LIMIT',
    'OFFSET',
    'UNION',
    'VALUES',
    'SELECT',
    'RETURNING',
    'USING',
    'AS',
  };

  static const List<_KeywordSpec> _coreKeywords = [
    _KeywordSpec('SELECT', detail: 'Query rows', boost: 40),
    _KeywordSpec('SELECT DISTINCT', detail: 'Unique rows', boost: 25),
    _KeywordSpec('FROM', detail: 'Target table', boost: 35),
    _KeywordSpec('WHERE', detail: 'Filter rows', boost: 38),
    _KeywordSpec('AND', detail: 'Logical AND', boost: 26),
    _KeywordSpec('OR', detail: 'Logical OR', boost: 24),
    _KeywordSpec('NOT', detail: 'Logical NOT', boost: 18),
    _KeywordSpec('IN', insertText: 'IN (', detail: 'Set membership', boost: 22),
    _KeywordSpec('NOT IN', insertText: 'NOT IN (', detail: 'Exclude set', boost: 16),
    _KeywordSpec('IS NULL', detail: 'Null check', boost: 22),
    _KeywordSpec('IS NOT NULL', detail: 'Non-null check', boost: 22),
    _KeywordSpec('LIKE', detail: 'Pattern match', boost: 20),
    _KeywordSpec('BETWEEN', detail: 'Range filter', boost: 18),
    _KeywordSpec('EXISTS', insertText: 'EXISTS (', detail: 'Subquery check', boost: 14),
    _KeywordSpec('ORDER BY', detail: 'Sort results', boost: 34),
    _KeywordSpec('GROUP BY', detail: 'Group aggregation', boost: 32),
    _KeywordSpec('HAVING', detail: 'Filter groups', boost: 22),
    _KeywordSpec('LIMIT', detail: 'Limit rows', boost: 32),
    _KeywordSpec('OFFSET', detail: 'Skip rows', boost: 24),
    _KeywordSpec('ASC', detail: 'Ascending sort', boost: 16),
    _KeywordSpec('DESC', detail: 'Descending sort', boost: 18),
    _KeywordSpec('JOIN', detail: 'Inner join', boost: 30),
    _KeywordSpec('LEFT JOIN', detail: 'Left outer join', boost: 30),
    _KeywordSpec('INNER JOIN', detail: 'Inner join', boost: 26),
    _KeywordSpec('RIGHT JOIN', detail: 'Right outer join', boost: 20),
    _KeywordSpec('FULL OUTER JOIN', detail: 'Full outer join', boost: 14),
    _KeywordSpec('CROSS JOIN', detail: 'Cartesian join', boost: 12),
    _KeywordSpec('ON', detail: 'Join condition', boost: 26),
    _KeywordSpec('AS', detail: 'Alias', boost: 24),
    _KeywordSpec('WITH', detail: 'Common Table Expression (CTE)', boost: 24),
    _KeywordSpec('UNION', detail: 'Combine distinct queries', boost: 16),
    _KeywordSpec('UNION ALL', detail: 'Combine all query rows', boost: 18),
    _KeywordSpec('CASE WHEN', detail: 'Conditional expression', boost: 20),
    _KeywordSpec('THEN', detail: 'Case branch', boost: 12),
    _KeywordSpec('ELSE', detail: 'Case fallback', boost: 12),
    _KeywordSpec('END', detail: 'Close CASE block', boost: 12),
    _KeywordSpec('EXPLAIN', detail: 'Inspect query plan', boost: 18),
    _KeywordSpec('CAST', insertText: 'CAST(', detail: 'Type conversion', boost: 14),
    // Write / DML
    _KeywordSpec('INSERT INTO', detail: 'Write · insert rows', isWriteOrDdl: true, boost: 20),
    _KeywordSpec('VALUES', insertText: 'VALUES (', detail: 'Write · row values', isWriteOrDdl: true, boost: 14),
    _KeywordSpec('UPDATE', detail: 'Write · modify rows', isWriteOrDdl: true, boost: 20),
    _KeywordSpec('SET', detail: 'Write · assign column', isWriteOrDdl: true, boost: 18),
    _KeywordSpec('DELETE FROM', detail: 'Write · remove rows', isWriteOrDdl: true, boost: 16),
    // DDL
    _KeywordSpec('CREATE TABLE', detail: 'DDL · new table', isWriteOrDdl: true, boost: 12),
    _KeywordSpec('ALTER TABLE', detail: 'DDL · modify table', isWriteOrDdl: true, boost: 12),
    _KeywordSpec('CREATE INDEX', detail: 'DDL · add index', isWriteOrDdl: true, boost: 10),
    _KeywordSpec('CREATE VIEW', detail: 'DDL · new view', isWriteOrDdl: true, boost: 10),
    _KeywordSpec('DROP TABLE', detail: 'DDL · delete table', isWriteOrDdl: true, boost: 4),
    _KeywordSpec('TRUNCATE TABLE', detail: 'DDL · empty table', isWriteOrDdl: true, boost: 4),
    // Transactions
    _KeywordSpec('BEGIN', detail: 'Start transaction', boost: 10),
    _KeywordSpec('COMMIT', detail: 'Commit transaction', boost: 10),
    _KeywordSpec('ROLLBACK', detail: 'Rollback transaction', boost: 10),
    _KeywordSpec('SAVEPOINT', detail: 'Create savepoint', boost: 8),
  ];

  static const Map<DbEngineKind, List<_KeywordSpec>> _engineKeywords = {
    DbEngineKind.postgres: [
      _KeywordSpec('ILIKE', detail: 'PostgreSQL · case-insensitive LIKE', boost: 26),
      _KeywordSpec('RETURNING', detail: 'PostgreSQL · return affected rows', boost: 20),
      _KeywordSpec('ON CONFLICT', detail: 'PostgreSQL · upsert clause', isWriteOrDdl: true, boost: 16),
      _KeywordSpec('DISTINCT ON', insertText: 'DISTINCT ON (', detail: 'PostgreSQL · first row per group', boost: 16),
      _KeywordSpec('NULLS FIRST', detail: 'PostgreSQL · sort NULLs first', boost: 14),
      _KeywordSpec('NULLS LAST', detail: 'PostgreSQL · sort NULLs last', boost: 14),
      _KeywordSpec('EXPLAIN ANALYZE', detail: 'PostgreSQL · live plan timing', boost: 16),
      _KeywordSpec('REFRESH MATERIALIZED VIEW', detail: 'PostgreSQL · refresh matview', isWriteOrDdl: true, boost: 10),
    ],
    DbEngineKind.mysql: [
      _KeywordSpec('SHOW TABLES', detail: 'MySQL · list tables', boost: 18),
      _KeywordSpec('SHOW PROCESSLIST', detail: 'MySQL · active queries', boost: 14),
      _KeywordSpec('DESCRIBE', detail: 'MySQL · table columns', boost: 16),
      _KeywordSpec('ON DUPLICATE KEY UPDATE', detail: 'MySQL · upsert clause', isWriteOrDdl: true, boost: 14),
      _KeywordSpec('STRAIGHT_JOIN', detail: 'MySQL · join order hint', boost: 8),
    ],
    DbEngineKind.mariaDb: [
      _KeywordSpec('SHOW TABLES', detail: 'MariaDB · list tables', boost: 18),
      _KeywordSpec('SHOW PROCESSLIST', detail: 'MariaDB · active queries', boost: 14),
      _KeywordSpec('DESCRIBE', detail: 'MariaDB · table columns', boost: 16),
      _KeywordSpec('RETURNING', detail: 'MariaDB · return affected rows', boost: 16),
      _KeywordSpec('ON DUPLICATE KEY UPDATE', detail: 'MariaDB · upsert clause', isWriteOrDdl: true, boost: 14),
    ],
    DbEngineKind.sqlite: [
      _KeywordSpec('EXPLAIN QUERY PLAN', detail: 'SQLite · query plan', boost: 18),
      _KeywordSpec('PRAGMA', detail: 'SQLite · engine pragma', boost: 16),
      _KeywordSpec('GLOB', detail: 'SQLite · case-sensitive glob', boost: 12),
      _KeywordSpec('RETURNING', detail: 'SQLite · return affected rows', boost: 14),
      _KeywordSpec('ON CONFLICT', detail: 'SQLite · upsert clause', isWriteOrDdl: true, boost: 12),
      _KeywordSpec('VACUUM', detail: 'SQLite · compact database', isWriteOrDdl: true, boost: 8),
    ],
    DbEngineKind.duckDb: [
      _KeywordSpec('SUMMARIZE', detail: 'DuckDB · instant table profile', boost: 26),
      _KeywordSpec('QUALIFY', detail: 'DuckDB · filter window functions', boost: 22),
      _KeywordSpec('ILIKE', detail: 'DuckDB · case-insensitive LIKE', boost: 22),
      _KeywordSpec('PIVOT', detail: 'DuckDB · pivot rows to columns', boost: 16),
      _KeywordSpec('UNPIVOT', detail: 'DuckDB · unpivot columns', boost: 14),
      _KeywordSpec('EXCLUDE', insertText: 'EXCLUDE (', detail: 'DuckDB · exclude columns from *', boost: 18),
      _KeywordSpec('COPY', detail: 'DuckDB · export/import Parquet/CSV', boost: 16),
      _KeywordSpec('CHECKPOINT', detail: 'DuckDB · flush WAL', isWriteOrDdl: true, boost: 10),
    ],
  };

  static const List<_FunctionSpec> _coreFunctions = [
    _FunctionSpec('COUNT', 'COUNT(*)', detail: 'Aggregate count'),
    _FunctionSpec('SUM', 'SUM(', detail: 'Aggregate sum'),
    _FunctionSpec('AVG', 'AVG(', detail: 'Aggregate average'),
    _FunctionSpec('MIN', 'MIN(', detail: 'Aggregate minimum'),
    _FunctionSpec('MAX', 'MAX(', detail: 'Aggregate maximum'),
    _FunctionSpec('COALESCE', 'COALESCE(', detail: 'First non-null value'),
    _FunctionSpec('NULLIF', 'NULLIF(', detail: 'Null if equal'),
    _FunctionSpec('LOWER', 'LOWER(', detail: 'Lowercase text'),
    _FunctionSpec('UPPER', 'UPPER(', detail: 'Uppercase text'),
    _FunctionSpec('LENGTH', 'LENGTH(', detail: 'String length'),
    _FunctionSpec('TRIM', 'TRIM(', detail: 'Trim whitespace'),
    _FunctionSpec('SUBSTRING', 'SUBSTRING(', detail: 'Extract substring'),
    _FunctionSpec('ROUND', 'ROUND(', detail: 'Round numeric value'),
    _FunctionSpec('CURRENT_TIMESTAMP', 'CURRENT_TIMESTAMP', detail: 'Current date & time'),
    _FunctionSpec('CURRENT_DATE', 'CURRENT_DATE', detail: 'Current date'),
    _FunctionSpec('ROW_NUMBER', 'ROW_NUMBER() OVER (', detail: 'Window row index'),
    _FunctionSpec('RANK', 'RANK() OVER (', detail: 'Window rank'),
  ];

  static const Map<DbEngineKind, List<_FunctionSpec>> _engineFunctions = {
    DbEngineKind.postgres: [
      _FunctionSpec('NOW', 'NOW()', detail: 'PostgreSQL · current timestamp'),
      _FunctionSpec('DATE_TRUNC', 'DATE_TRUNC(', detail: 'PostgreSQL · truncate timestamp'),
      _FunctionSpec('TO_CHAR', 'TO_CHAR(', detail: 'PostgreSQL · format date/number'),
      _FunctionSpec('STRING_AGG', 'STRING_AGG(', detail: 'PostgreSQL · concatenate group'),
      _FunctionSpec('JSONB_BUILD_OBJECT', 'JSONB_BUILD_OBJECT(', detail: 'PostgreSQL · build JSONB'),
      _FunctionSpec('JSONB_EXTRACT_PATH_TEXT', 'JSONB_EXTRACT_PATH_TEXT(', detail: 'PostgreSQL · extract JSONB field'),
      _FunctionSpec('GEN_RANDOM_UUID', 'gen_random_uuid()', detail: 'PostgreSQL · UUID v4'),
      _FunctionSpec('AGE', 'AGE(', detail: 'PostgreSQL · timestamp interval'),
    ],
    DbEngineKind.mysql: [
      _FunctionSpec('NOW', 'NOW()', detail: 'MySQL · current datetime'),
      _FunctionSpec('IFNULL', 'IFNULL(', detail: 'MySQL · fallback if NULL'),
      _FunctionSpec('GROUP_CONCAT', 'GROUP_CONCAT(', detail: 'MySQL · concatenate group'),
      _FunctionSpec('DATE_FORMAT', 'DATE_FORMAT(', detail: 'MySQL · format date'),
      _FunctionSpec('JSON_EXTRACT', 'JSON_EXTRACT(', detail: 'MySQL · extract JSON path'),
      _FunctionSpec('UUID', 'UUID()', detail: 'MySQL · generate UUID'),
    ],
    DbEngineKind.mariaDb: [
      _FunctionSpec('NOW', 'NOW()', detail: 'MariaDB · current datetime'),
      _FunctionSpec('IFNULL', 'IFNULL(', detail: 'MariaDB · fallback if NULL'),
      _FunctionSpec('GROUP_CONCAT', 'GROUP_CONCAT(', detail: 'MariaDB · concatenate group'),
      _FunctionSpec('DATE_FORMAT', 'DATE_FORMAT(', detail: 'MariaDB · format date'),
      _FunctionSpec('JSON_VALUE', 'JSON_VALUE(', detail: 'MariaDB · extract JSON scalar'),
      _FunctionSpec('UUID', 'UUID()', detail: 'MariaDB · generate UUID'),
    ],
    DbEngineKind.sqlite: [
      _FunctionSpec('IFNULL', 'IFNULL(', detail: 'SQLite · fallback if NULL'),
      _FunctionSpec('GROUP_CONCAT', 'GROUP_CONCAT(', detail: 'SQLite · concatenate group'),
      _FunctionSpec('STRFTIME', 'STRFTIME(', detail: 'SQLite · format timestamp'),
      _FunctionSpec('DATETIME', 'DATETIME(', detail: 'SQLite · datetime value'),
      _FunctionSpec('JSON_EXTRACT', 'JSON_EXTRACT(', detail: 'SQLite · extract JSON path'),
      _FunctionSpec('TYPEOF', 'TYPEOF(', detail: 'SQLite · storage class'),
    ],
    DbEngineKind.duckDb: [
      _FunctionSpec('READ_PARQUET', "read_parquet('", detail: 'DuckDB · query Parquet file'),
      _FunctionSpec('READ_CSV_AUTO', "read_csv_auto('", detail: 'DuckDB · query CSV file'),
      _FunctionSpec('READ_JSON_AUTO', "read_json_auto('", detail: 'DuckDB · query JSON file'),
      _FunctionSpec('DATE_TRUNC', 'DATE_TRUNC(', detail: 'DuckDB · truncate timestamp'),
      _FunctionSpec('UUID', 'uuid()', detail: 'DuckDB · generate UUID v4'),
      _FunctionSpec('STRING_AGG', 'STRING_AGG(', detail: 'DuckDB · concatenate group'),
      _FunctionSpec('LIST_AGG', 'LIST(', detail: 'DuckDB · aggregate into list'),
    ],
  };

  @override
  CompletionResult complete(CompletionContext ctx) {
    final text = ctx.text;
    final offset = ctx.cursorOffset.clamp(0, text.length);

    // Do not trigger inside single-quoted string literals or line comments
    if (_isInsideStringOrComment(text, offset)) {
      return CompletionResult.empty;
    }

    // Find current word span before cursor
    var tokenStart = offset;
    while (tokenStart > 0 && _tokenCharRe.hasMatch(text[tokenStart - 1])) {
      tokenStart--;
    }
    final prefix = text.substring(tokenStart, offset);

    // Check if preceded immediately by `<qualifier>.` (e.g. `personel.` or `public.pe`)
    String? qualifier;
    if (tokenStart > 0 && text[tokenStart - 1] == '.') {
      var qEnd = tokenStart - 1;
      if (qEnd > 0 && (text[qEnd - 1] == '"' || text[qEnd - 1] == '`')) {
        qEnd--;
      }
      var qStart = qEnd;
      while (qStart > 0 && _tokenCharRe.hasMatch(text[qStart - 1])) {
        qStart--;
      }
      if (qStart < qEnd) {
        qualifier = text.substring(qStart, qEnd);
      }
    }

    // Require at least 1 char unless right after `.` or manually triggered (Ctrl+Space)
    if (prefix.isEmpty && qualifier == null && !ctx.manualTrigger) {
      return CompletionResult.empty;
    }

    // Collect schemas, tables & views from schemaTree
    final schemas = <String>{};
    final objects = <({String? schema, String name, String kind})>[];
    void walk(List<SchemaNodeModel> nodes) {
      for (final node in nodes) {
        if (node.kind == 'schema' || node.kind == 'database') {
          if (node.name.isNotEmpty) schemas.add(node.name);
        } else if (node.kind == 'table' ||
            node.kind == 'view' ||
            node.kind == 'materialized_view') {
          if (node.schema != null && node.schema!.isNotEmpty) {
            schemas.add(node.schema!);
          }
          objects.add((schema: node.schema, name: node.name, kind: node.kind));
        }
        if (node.children.isNotEmpty) walk(node.children);
      }
    }

    walk(ctx.schemaTree);

    // Parse referenced tables & aliases in the current SQL text
    final aliases = <String, String>{}; // aliasLower -> tableLower
    final referencedTables = <String>[];
    for (final m in _fromJoinRe.allMatches(text)) {
      final tableName = m.group(2);
      if (tableName == null || tableName.isEmpty) continue;
      final tableLower = tableName.toLowerCase();
      if (!referencedTables.contains(tableLower)) {
        referencedTables.add(tableLower);
      }
      final alias = m.group(3);
      if (alias != null &&
          alias.isNotEmpty &&
          !_aliasStopWords.contains(alias.toUpperCase())) {
        aliases[alias.toLowerCase()] = tableLower;
      }
    }
    if (referencedTables.isEmpty &&
        ctx.activeTableName != null &&
        ctx.activeTableName!.isNotEmpty) {
      referencedTables.add(ctx.activeTableName!.toLowerCase());
    }

    // Identify referenced tables whose columns aren't cached yet
    final knownTableNames = {for (final o in objects) o.name.toLowerCase()};
    final missingTables = <String>[];
    void checkMissing(String tableLower) {
      if (knownTableNames.contains(tableLower) &&
          !ctx.tableColumnsCache.containsKey(tableLower) &&
          !missingTables.contains(tableLower)) {
        missingTables.add(tableLower);
      }
    }

    for (final t in referencedTables) {
      checkMissing(t);
    }
    if (qualifier != null) {
      final qLower = qualifier.toLowerCase();
      final resolved = aliases[qLower] ?? qLower;
      checkMissing(resolved);
    }

    final prefixLower = prefix.toLowerCase();
    final candidates = <CompletionItem>[];

    int matchScore(String target) {
      if (prefixLower.isEmpty) return 100;
      final tLower = target.toLowerCase();
      if (tLower == prefixLower) return 260;
      if (tLower.startsWith(prefixLower)) return 210;
      if (tLower.contains(prefixLower)) return 85;
      return -1;
    }

    // Case 1: Dot-qualified completion (`personel.col` or `public.personel`)
    if (qualifier != null) {
      final qLower = qualifier.toLowerCase();

      // 1a. Check if qualifier is a schema name -> list tables/views in that schema
      final matchingSchemaObjects =
          objects
              .where((o) => (o.schema ?? '').toLowerCase() == qLower)
              .toList();
      if (matchingSchemaObjects.isNotEmpty) {
        for (final obj in matchingSchemaObjects) {
          final ms = matchScore(obj.name);
          if (ms < 0) continue;
          candidates.add(
            CompletionItem(
              label: obj.name,
              insertText: obj.name,
              kind:
                  obj.kind == 'table'
                      ? CompletionKind.table
                      : CompletionKind.view,
              detail: '${obj.schema} · ${obj.kind}',
              score: ms + 400,
            ),
          );
        }
      }

      // 1b. Check if qualifier is a table name or alias -> list its columns
      final targetTable = aliases[qLower] ?? qLower;
      final cols = ctx.tableColumnsCache[targetTable];
      if (cols != null) {
        for (final col in cols) {
          final ms = matchScore(col.name);
          if (ms < 0) continue;
          candidates.add(
            CompletionItem(
              label: col.name,
              insertText: col.name,
              kind: CompletionKind.column,
              detail:
                  '${col.dataType}${col.isPrimaryKey ? ' · PK' : ''} ($targetTable)',
              score: ms + 480 + (col.isPrimaryKey ? 15 : 0),
            ),
          );
        }
      }

      candidates.sort(_compareItems);
      return CompletionResult(
        items: candidates.take(20).toList(),
        replaceStart: tokenStart,
        replaceEnd: offset,
        prefix: prefix,
        qualifier: qualifier,
        missingTablesToFetch: missingTables,
      );
    }

    // Case 2: Determine clause context from the previous keyword
    final prevKeyword = _findPreviousKeyword(text, tokenStart);
    final expectsTable = const {
      'FROM',
      'JOIN',
      'INTO',
      'UPDATE',
      'TRUNCATE',
      'TABLE',
    }.contains(prevKeyword);
    final expectsColumn = const {
      'SELECT',
      'DISTINCT',
      'WHERE',
      'AND',
      'OR',
      'ON',
      'SET',
      'BY',
      'HAVING',
      'WHEN',
      'THEN',
      'ELSE',
    }.contains(prevKeyword);

    final tableBaseBoost = expectsTable ? 520 : (expectsColumn ? 220 : 320);
    final columnBaseBoost = expectsColumn ? 470 : (expectsTable ? 120 : 270);
    final keywordBaseBoost = expectsTable ? 150 : (expectsColumn ? 410 : 460);
    final functionBaseBoost = expectsColumn ? 360 : (expectsTable ? 90 : 280);
    final schemaBaseBoost = expectsTable ? 390 : 180;

    // 2a. Tables & Views from schemaTree
    final seenObjects = <String>{};
    for (final obj in objects) {
      final key = '${obj.schema ?? ''}.${obj.name}'.toLowerCase();
      if (!seenObjects.add(key)) continue;
      final ms = matchScore(obj.name);
      if (ms < 0) continue;
      candidates.add(
        CompletionItem(
          label: obj.name,
          insertText: obj.name,
          kind:
              obj.kind == 'table' ? CompletionKind.table : CompletionKind.view,
          detail:
              obj.schema != null && obj.schema!.isNotEmpty
                  ? '${obj.schema} · ${obj.kind}'
                  : obj.kind,
          score: ms + tableBaseBoost,
        ),
      );
    }

    // 2b. Schemas
    for (final schema in schemas) {
      final ms = matchScore(schema);
      if (ms < 0) continue;
      candidates.add(
        CompletionItem(
          label: schema,
          insertText: '$schema.',
          kind: CompletionKind.schema,
          detail: 'schema',
          score: ms + schemaBaseBoost,
        ),
      );
    }

    // 2c. Columns from referenced tables (or active table)
    final seenCols = <String>{};
    for (final tableLower in referencedTables) {
      final cols = ctx.tableColumnsCache[tableLower];
      if (cols == null) continue;
      for (final col in cols) {
        if (!seenCols.add('${col.name.toLowerCase()}@$tableLower')) continue;
        final ms = matchScore(col.name);
        if (ms < 0) continue;
        candidates.add(
          CompletionItem(
            label: col.name,
            insertText: col.name,
            kind: CompletionKind.column,
            detail:
                '${col.dataType}${col.isPrimaryKey ? ' · PK' : ''} · $tableLower',
            score: ms + columnBaseBoost + (col.isPrimaryKey ? 12 : 0),
          ),
        );
      }
    }

    // 2d. SQL Keywords (core + engine-specific)
    final allKeywords = [
      ..._coreKeywords,
      ...(_engineKeywords[ctx.engine] ?? const <_KeywordSpec>[]),
    ];
    final seenKw = <String>{};
    for (final kw in allKeywords) {
      if (!seenKw.add(kw.label)) continue;
      final ms = matchScore(kw.label);
      if (ms < 0) continue;
      // Demote write/DDL keywords when session is in Read mode so SELECT/WHERE stay on top
      final modePenalty =
          (ctx.accessMode == DbAccessMode.read && kw.isWriteOrDdl) ? -220 : 0;
      candidates.add(
        CompletionItem(
          label: kw.label,
          insertText: kw.insertText,
          kind: CompletionKind.keyword,
          detail: kw.detail,
          score: ms + keywordBaseBoost + kw.boost + modePenalty,
          isWriteOrDdl: kw.isWriteOrDdl,
        ),
      );
    }

    // 2e. Engine Functions
    final allFns = [
      ..._coreFunctions,
      ...(_engineFunctions[ctx.engine] ?? const <_FunctionSpec>[]),
    ];
    final seenFn = <String>{};
    for (final fn in allFns) {
      if (!seenFn.add(fn.name)) continue;
      final ms = matchScore(fn.name);
      if (ms < 0) continue;
      candidates.add(
        CompletionItem(
          label: fn.signature,
          insertText: fn.signature,
          kind: CompletionKind.function,
          detail: fn.detail,
          score: ms + functionBaseBoost,
        ),
      );
    }

    candidates.sort(_compareItems);

    // Avoid showing redundant popup when only exact keyword is already fully typed
    final top = candidates.take(18).toList();
    if (!ctx.manualTrigger &&
        top.length == 1 &&
        top.first.label.toLowerCase() == prefixLower) {
      return CompletionResult(
        items: const [],
        replaceStart: tokenStart,
        replaceEnd: offset,
        prefix: prefix,
        missingTablesToFetch: missingTables,
      );
    }

    return CompletionResult(
      items: top,
      replaceStart: tokenStart,
      replaceEnd: offset,
      prefix: prefix,
      missingTablesToFetch: missingTables,
    );
  }

  static int _compareItems(CompletionItem a, CompletionItem b) {
    final cmp = b.score.compareTo(a.score);
    if (cmp != 0) return cmp;
    return a.label.toLowerCase().compareTo(b.label.toLowerCase());
  }

  static bool _isInsideStringOrComment(String text, int offset) {
    var inSingle = false;
    var inLineComment = false;
    var inBlockComment = false;
    for (var i = 0; i < offset; i++) {
      final ch = text[i];
      final next = i + 1 < offset ? text[i + 1] : '';
      if (inLineComment) {
        if (ch == '\n') inLineComment = false;
        continue;
      }
      if (inBlockComment) {
        if (ch == '*' && next == '/') {
          inBlockComment = false;
          i++;
        }
        continue;
      }
      if (inSingle) {
        if (ch == "'" && next == "'") {
          i++;
        } else if (ch == "'") {
          inSingle = false;
        }
        continue;
      }
      if (ch == '-' && next == '-') {
        inLineComment = true;
        i++;
      } else if (ch == '/' && next == '*') {
        inBlockComment = true;
        i++;
      } else if (ch == "'") {
        inSingle = true;
      }
    }
    return inSingle || inLineComment || inBlockComment;
  }

  static String? _findPreviousKeyword(String text, int tokenStart) {
    final before = text.substring(0, tokenStart).trimRight();
    if (before.isEmpty) return null;
    // If preceded by comma, look back for the enclosing SELECT/ORDER BY/GROUP BY
    if (before.endsWith(',')) {
      final upper = before.toUpperCase();
      final idxSelect = upper.lastIndexOf('SELECT');
      final idxFrom = upper.lastIndexOf('FROM');
      final idxGroup = upper.lastIndexOf('GROUP BY');
      final idxOrder = upper.lastIndexOf('ORDER BY');
      final idxSet = upper.lastIndexOf('SET');
      final maxColClause = [
        idxSelect,
        idxGroup,
        idxOrder,
        idxSet,
      ].reduce((a, b) => a > b ? a : b);
      if (maxColClause > idxFrom) return 'SELECT';
      if (idxFrom >= 0) return 'FROM';
    }

    final words = RegExp(r'[A-Za-z_]+').allMatches(before).toList();
    if (words.isEmpty) return null;
    return words.last.group(0)?.toUpperCase();
  }
}

/// Ready-to-plug NoSQL keyword & command catalogs for upcoming MongoDB and Redis
/// drivers so the autocomplete engine stays modular across SQL + NoSQL.
class NoSqlDialectKeywords {
  const NoSqlDialectKeywords();

  static const List<String> mongoCommandsAndOperators = [
    'find',
    'findOne',
    'aggregate',
    'countDocuments',
    'distinct',
    'insertOne',
    'insertMany',
    'updateOne',
    'updateMany',
    'deleteOne',
    'deleteMany',
    r'$match',
    r'$group',
    r'$project',
    r'$lookup',
    r'$unwind',
    r'$sort',
    r'$limit',
    r'$skip',
    r'$where',
    r'$and',
    r'$or',
    r'$in',
    r'$gte',
    r'$lte',
    r'$regex',
    r'$set',
    r'$push',
  ];

  static const List<String> redisCommands = [
    'GET',
    'SET',
    'DEL',
    'EXISTS',
    'TTL',
    'EXPIRE',
    'KEYS',
    'SCAN',
    'HGET',
    'HGETALL',
    'HSET',
    'LPUSH',
    'RPUSH',
    'LRANGE',
    'SMEMBERS',
    'SADD',
    'ZRANGE',
    'ZADD',
    'INFO',
    'DBSIZE',
  ];

  List<CompletionItem> matchMongo(String prefix) =>
      _matchList(mongoCommandsAndOperators, prefix, 'MongoDB');

  List<CompletionItem> matchRedis(String prefix) =>
      _matchList(redisCommands, prefix, 'Redis');

  List<CompletionItem> _matchList(
    List<String> source,
    String prefix,
    String engineLabel,
  ) {
    final p = prefix.toLowerCase();
    final out = <CompletionItem>[];
    for (final cmd in source) {
      final lower = cmd.toLowerCase();
      if (p.isEmpty || lower.startsWith(p) || lower.contains(p)) {
        final isOp = cmd.startsWith(r'$');
        out.add(
          CompletionItem(
            label: cmd,
            insertText: cmd,
            kind: isOp ? CompletionKind.operator : CompletionKind.keyword,
            detail: '$engineLabel ${isOp ? 'operator' : 'command'}',
            score: lower.startsWith(p) ? 200 : 100,
          ),
        );
      }
    }
    return out;
  }
}
