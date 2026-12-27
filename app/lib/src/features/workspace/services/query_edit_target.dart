import '../models/workspace_models.dart';

class QueryEditResolution {
  const QueryEditResolution.editable(this.target) : readOnlyReason = null;
  const QueryEditResolution.readOnly(this.readOnlyReason) : target = null;

  final QueryEditTarget? target;
  final String? readOnlyReason;

  bool get isEditable => target != null;
}

/// Resolves whether a custom query result can be safely edited inline and
/// committed back to the underlying table / collection / Redis key.
QueryEditResolution resolveCustomQueryEditTarget({
  required DbEngineKind engine,
  required String query,
  required QueryResultModel result,
  List<SchemaNodeModel> schemaTree = const [],
  String? activeSchema,
}) {
  if (!result.isTabular) {
    return const QueryEditResolution.readOnly('Command result is not tabular');
  }
  if (engine == DbEngineKind.mongoDb) {
    return resolveMongoEditTarget(
      query: query,
      result: result,
      activeSchema: activeSchema,
    );
  }
  if (engine == DbEngineKind.redis) {
    return resolveRedisEditTarget(query: query, result: result);
  }
  return resolveSqlEditTarget(
    sql: query,
    result: result,
    schemaTree: schemaTree,
  );
}

// ---------------------------------------------------------------------------
// SQL Single-Table Resolver
// ---------------------------------------------------------------------------

class _SqlToken {
  const _SqlToken(this.text, this.upper, this.isQuoted, this.depth);

  final String text;
  final String upper;
  final bool isQuoted;
  final int depth;
}

const Set<String> _sqlAggregateFuncs = {
  'COUNT', 'SUM', 'AVG', 'MIN', 'MAX', 'GROUP_CONCAT', 'STRING_AGG',
  'ARRAY_AGG', 'JSON_AGG', 'JSONB_AGG', 'BOOL_AND', 'BOOL_OR',
};

const Set<String> _sqlClauseStoppers = {
  'WHERE', 'ORDER', 'LIMIT', 'OFFSET', 'FETCH', 'FOR', 'GROUP', 'HAVING',
  'UNION', 'INTERSECT', 'EXCEPT', 'WINDOW', 'INTO', 'SET',
};

QueryEditResolution resolveSqlEditTarget({
  required String sql,
  required QueryResultModel result,
  List<SchemaNodeModel> schemaTree = const [],
}) {
  final tokens = _lexSqlForEditTarget(sql);
  if (tokens.isEmpty) {
    return const QueryEditResolution.readOnly('Empty SQL query');
  }

  // Strip trailing semicolons; reject multi-statement scripts.
  var end = tokens.length;
  while (end > 0 && tokens[end - 1].text == ';') {
    end--;
  }
  if (end == 0) {
    return const QueryEditResolution.readOnly('Empty SQL query');
  }
  for (var i = 0; i < end; i++) {
    if (tokens[i].depth == 0 && tokens[i].text == ';') {
      return const QueryEditResolution.readOnly(
        'Multi-statement query results are read-only',
      );
    }
  }

  final first = tokens.first;
  if (first.isQuoted || first.upper != 'SELECT') {
    return const QueryEditResolution.readOnly(
      'Only single-table SELECT queries can be edited inline',
    );
  }

  var fromIdx = -1;
  for (var i = 1; i < end; i++) {
    final t = tokens[i];
    if (t.depth != 0 || t.isQuoted) continue;

    if (t.upper == 'FROM' && fromIdx < 0) {
      fromIdx = i;
      continue;
    }
    if (fromIdx < 0 && t.upper == 'DISTINCT') {
      return const QueryEditResolution.readOnly(
        'DISTINCT query results are read-only',
      );
    }
    if (t.upper == 'UNION' || t.upper == 'INTERSECT' || t.upper == 'EXCEPT') {
      return const QueryEditResolution.readOnly(
        'Set operation (UNION / INTERSECT / EXCEPT) results are read-only',
      );
    }
    if (t.upper == 'GROUP' &&
        i + 1 < end &&
        !tokens[i + 1].isQuoted &&
        tokens[i + 1].upper == 'BY') {
      return const QueryEditResolution.readOnly(
        'GROUP BY aggregated results are read-only',
      );
    }
    if (t.upper == 'HAVING') {
      return const QueryEditResolution.readOnly(
        'Aggregated (HAVING) results are read-only',
      );
    }
    if (t.upper == 'JOIN') {
      return const QueryEditResolution.readOnly(
        'JOIN query results are read-only',
      );
    }
  }

  if (fromIdx < 0 || fromIdx + 1 >= end) {
    return const QueryEditResolution.readOnly(
      'Query does not reference a table',
    );
  }

  // Reject top-level aggregate function calls in SELECT projection list.
  for (var i = 1; i < fromIdx; i++) {
    final t = tokens[i];
    if (t.depth == 0 &&
        !t.isQuoted &&
        _sqlAggregateFuncs.contains(t.upper) &&
        i + 1 < fromIdx &&
        tokens[i + 1].text == '(') {
      return const QueryEditResolution.readOnly(
        'Aggregated query results are read-only',
      );
    }
  }

  // Parse single FROM target: [ONLY] [schema.]table [AS alias | alias]
  var idx = fromIdx + 1;
  if (idx < end && !tokens[idx].isQuoted && tokens[idx].upper == 'ONLY') {
    idx++;
  }
  if (idx >= end) {
    return const QueryEditResolution.readOnly(
      'Query does not reference a table',
    );
  }
  if (tokens[idx].text == '(') {
    return const QueryEditResolution.readOnly(
      'Subquery FROM results are read-only',
    );
  }

  String? schemaName;
  var tableName = _unquoteIdentifier(tokens[idx].text);
  idx++;

  if (idx + 1 < end && tokens[idx].text == '.') {
    schemaName = tableName;
    tableName = _unquoteIdentifier(tokens[idx + 1].text);
    idx += 2;
  }

  // Check if there is a comma-separated second table before the next clause.
  while (idx < end) {
    final t = tokens[idx];
    if (t.depth == 0) {
      if (t.text == ',') {
        return const QueryEditResolution.readOnly(
          'Multi-table query results are read-only',
        );
      }
      if (!t.isQuoted && _sqlClauseStoppers.contains(t.upper)) {
        break;
      }
    }
    idx++;
  }

  if (tableName.isEmpty) {
    return const QueryEditResolution.readOnly(
      'Could not resolve target table',
    );
  }

  // Cross-check against loaded schemaTree (resolve schema & reject views).
  if (schemaTree.isNotEmpty) {
    final lowerTable = tableName.toLowerCase();
    final matches = <({String? schema, SchemaNodeModel node})>[];
    for (final root in schemaTree) {
      if (schemaName != null &&
          root.name.toLowerCase() != schemaName.toLowerCase()) {
        continue;
      }
      for (final child in root.children) {
        if (child.name.toLowerCase() == lowerTable) {
          matches.add((schema: root.name, node: child));
        }
      }
    }
    if (matches.length == 1) {
      final matched = matches.first;
      if (matched.node.kind == 'view' ||
          matched.node.kind == 'materialized_view') {
        return const QueryEditResolution.readOnly(
          'View results cannot be edited directly',
        );
      }
      schemaName ??= matched.schema;
      tableName = matched.node.name;
    }
  }

  return QueryEditResolution.editable(
    QueryEditTarget(
      kind: QueryEditTargetKind.sqlTable,
      schema: schemaName,
      targetName: tableName,
    ),
  );
}

List<_SqlToken> _lexSqlForEditTarget(String sql) {
  final tokens = <_SqlToken>[];
  final len = sql.length;
  var i = 0;
  var depth = 0;

  bool isIdentStart(int ch) =>
      (ch >= 65 && ch <= 90) ||
      (ch >= 97 && ch <= 122) ||
      ch == 95 ||
      ch == 36;
  bool isIdentPart(int ch) => isIdentStart(ch) || (ch >= 48 && ch <= 57);

  while (i < len) {
    final ch = sql.codeUnitAt(i);
    if (ch == 32 || ch == 9 || ch == 10 || ch == 13) {
      i++;
      continue;
    }
    // -- line comment
    if (ch == 45 && i + 1 < len && sql.codeUnitAt(i + 1) == 45) {
      i += 2;
      while (i < len && sql.codeUnitAt(i) != 10) {
        i++;
      }
      continue;
    }
    // /* block comment */
    if (ch == 47 && i + 1 < len && sql.codeUnitAt(i + 1) == 42) {
      i += 2;
      while (i + 1 < len &&
          !(sql.codeUnitAt(i) == 42 && sql.codeUnitAt(i + 1) == 47)) {
        i++;
      }
      i = i + 1 < len ? i + 2 : len;
      continue;
    }
    // 'string literal'
    if (ch == 39) {
      final start = i;
      i++;
      while (i < len) {
        if (sql.codeUnitAt(i) == 39) {
          i++;
          if (i < len && sql.codeUnitAt(i) == 39) {
            i++;
            continue;
          }
          break;
        }
        i++;
      }
      final lit = sql.substring(start, i);
      tokens.add(_SqlToken(lit, lit, true, depth));
      continue;
    }
    // "quoted" or `quoted` or [quoted] identifier
    if (ch == 34 || ch == 96 || ch == 91) {
      final endCh = ch == 91 ? 93 : ch;
      final start = i;
      i++;
      while (i < len && sql.codeUnitAt(i) != endCh) {
        i++;
      }
      if (i < len) i++;
      final raw = sql.substring(start, i);
      tokens.add(_SqlToken(raw, raw.toUpperCase(), true, depth));
      continue;
    }
    if (ch == 40) {
      tokens.add(_SqlToken('(', '(', false, depth));
      depth++;
      i++;
      continue;
    }
    if (ch == 41) {
      if (depth > 0) depth--;
      tokens.add(_SqlToken(')', ')', false, depth));
      i++;
      continue;
    }
    if (ch == 46 || ch == 44 || ch == 59 || ch == 42) {
      final s = String.fromCharCode(ch);
      tokens.add(_SqlToken(s, s, false, depth));
      i++;
      continue;
    }
    if (isIdentStart(ch)) {
      final start = i;
      i++;
      while (i < len && isIdentPart(sql.codeUnitAt(i))) {
        i++;
      }
      final word = sql.substring(start, i);
      tokens.add(_SqlToken(word, word.toUpperCase(), false, depth));
      continue;
    }
    i++;
  }
  return tokens;
}

String _unquoteIdentifier(String raw) {
  final t = raw.trim();
  if (t.length >= 2) {
    if ((t.startsWith('"') && t.endsWith('"')) ||
        (t.startsWith('`') && t.endsWith('`')) ||
        (t.startsWith('[') && t.endsWith(']'))) {
      return t.substring(1, t.length - 1);
    }
  }
  return t;
}

// ---------------------------------------------------------------------------
// MongoDB Custom Query Resolver
// ---------------------------------------------------------------------------

QueryEditResolution resolveMongoEditTarget({
  required String query,
  required QueryResultModel result,
  String? activeSchema,
}) {
  final trimmed = query.trim();
  if (trimmed.isEmpty) {
    return const QueryEditResolution.readOnly('Empty MongoDB query');
  }

  String? parsedDb = activeSchema;
  var mainStmt = trimmed;
  final lines =
      trimmed
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty && !l.startsWith('//'))
          .toList();
  if (lines.length > 1 && lines.first.toLowerCase().startsWith('use ')) {
    parsedDb =
        lines.first
            .substring(4)
            .trim()
            .replaceAll(';', '')
            .replaceAll('"', '')
            .replaceAll("'", '');
    mainStmt = lines.sublist(1).join('\n');
  }

  if (RegExp(r'\.aggregate\s*\(', caseSensitive: false).hasMatch(mainStmt)) {
    return const QueryEditResolution.readOnly(
      'MongoDB aggregate() results are read-only',
    );
  }

  final match = RegExp(
    r'^db\.([A-Za-z0-9_.\-$]+)\.(find|findOne)\s*\(',
    caseSensitive: false,
  ).firstMatch(mainStmt);
  if (match == null) {
    return const QueryEditResolution.readOnly(
      'Only db.<collection>.find() / findOne() results can be edited inline',
    );
  }

  final collection = match.group(1)!;
  final hasIdCol = result.columns.any((c) => c.name == '_id');
  if (!hasIdCol) {
    return const QueryEditResolution.readOnly(
      "Include '_id' in projection to edit MongoDB query results",
    );
  }

  return QueryEditResolution.editable(
    QueryEditTarget(
      kind: QueryEditTargetKind.mongoCollection,
      schema: parsedDb,
      targetName: collection,
      readOnlyColumns: const {'_id'},
      primaryKeyColumns: const ['_id'],
    ),
  );
}

// ---------------------------------------------------------------------------
// Redis Custom Command Resolver
// ---------------------------------------------------------------------------

QueryEditResolution resolveRedisEditTarget({
  required String query,
  required QueryResultModel result,
}) {
  final lines =
      query
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty && !l.startsWith('#'))
          .toList();
  if (lines.isEmpty) {
    return const QueryEditResolution.readOnly('Empty Redis command');
  }
  final lastLine = lines.last.replaceFirst(RegExp(r';+\s*$'), '').trim();
  final args = tokenizeRedisArgs(lastLine);
  if (args.isEmpty) {
    return const QueryEditResolution.readOnly('Empty Redis command');
  }

  final cmd = args[0].toUpperCase();
  final colNames = result.columns.map((c) => c.name.toLowerCase()).toList();

  // Keyspace tabular result (key, type, ttl, value)
  if (colNames.contains('key') && colNames.contains('value')) {
    return const QueryEditResolution.editable(
      QueryEditTarget(
        kind: QueryEditTargetKind.redisKeyTable,
        targetName: 'keyspace',
        editableColumns: {'value'},
        readOnlyColumns: {'key', 'type', 'ttl'},
        primaryKeyColumns: ['key'],
      ),
    );
  }

  if (cmd == 'GET' && args.length >= 2 && colNames.contains('value')) {
    return QueryEditResolution.editable(
      QueryEditTarget(
        kind: QueryEditTargetKind.redisStringKey,
        targetName: args[1],
        editableColumns: const {'value'},
      ),
    );
  }

  if (cmd == 'HGETALL' &&
      args.length >= 2 &&
      colNames.contains('field') &&
      colNames.contains('value')) {
    return QueryEditResolution.editable(
      QueryEditTarget(
        kind: QueryEditTargetKind.redisHashKey,
        targetName: args[1],
        editableColumns: const {'value'},
        readOnlyColumns: const {'field'},
        primaryKeyColumns: const ['field'],
      ),
    );
  }

  if (cmd == 'HGET' && args.length >= 3 && colNames.contains('value')) {
    return QueryEditResolution.editable(
      QueryEditTarget(
        kind: QueryEditTargetKind.redisHashField,
        targetName: args[1],
        redisHashField: args[2],
        editableColumns: const {'value'},
      ),
    );
  }

  if (cmd == 'LRANGE' &&
      args.length >= 4 &&
      colNames.contains('index') &&
      colNames.contains('value')) {
    final startIdx = int.tryParse(args[2]);
    if (startIdx != null && startIdx >= 0) {
      return QueryEditResolution.editable(
        QueryEditTarget(
          kind: QueryEditTargetKind.redisListKey,
          targetName: args[1],
          redisListStartOffset: startIdx,
          editableColumns: const {'value'},
          readOnlyColumns: const {'index'},
          primaryKeyColumns: const ['index'],
        ),
      );
    }
  }

  if (cmd == 'MGET' &&
      args.length >= 2 &&
      colNames.contains('index') &&
      colNames.contains('value')) {
    return QueryEditResolution.editable(
      QueryEditTarget(
        kind: QueryEditTargetKind.redisMultiKeys,
        targetName: 'MGET',
        redisKeys: args.sublist(1),
        editableColumns: const {'value'},
        readOnlyColumns: const {'index'},
        primaryKeyColumns: const ['index'],
      ),
    );
  }

  return QueryEditResolution.readOnly(
    'Redis "$cmd" result is read-only',
  );
}

List<String> tokenizeRedisArgs(String line) {
  final args = <String>[];
  final buf = StringBuffer();
  var inQuote = '';
  var i = 0;

  while (i < line.length) {
    final ch = line[i];
    if (inQuote.isNotEmpty) {
      if (ch == r'\' && i + 1 < line.length) {
        final next = line[i + 1];
        if (next == 'n') {
          buf.write('\n');
        } else if (next == 'r') {
          buf.write('\r');
        } else {
          buf.write(next);
        }
        i += 2;
        continue;
      }
      if (ch == inQuote) {
        inQuote = '';
        i++;
        continue;
      }
      buf.write(ch);
      i++;
      continue;
    }

    if (ch == '"' || ch == "'") {
      inQuote = ch;
      i++;
      continue;
    }
    if (ch == ' ' || ch == '\t') {
      if (buf.isNotEmpty) {
        args.add(buf.toString());
        buf.clear();
      }
      i++;
      continue;
    }
    buf.write(ch);
    i++;
  }
  if (buf.isNotEmpty) {
    args.add(buf.toString());
  }
  return args;
}
