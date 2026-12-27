import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/theme/dbdeck_theme.dart';
import '../../models/workspace_models.dart';
import '../../services/query_syntax_highlighter.dart';
import 'create_database_object_dialog.dart';
import 'ddl_sql_preview.dart';

/// Builds a safe read-only inspection query for non-tabular database objects
/// (functions, procedures, aggregates, sequences, types, extensions, triggers,
/// indexes, events, macros, Redis modules/functions).
String? buildObjectInspectQuery({
  required DbEngineKind engine,
  required SchemaNodeModel node,
}) {
  final rawName = _stripParentheticalSuffix(node.name);
  final schema = node.schema;

  if (engine == DbEngineKind.postgres) {
    final safeSchema = _escapeSqlSingle(schema ?? 'public');
    final safeName = _escapeSqlSingle(rawName);
    switch (node.kind) {
      case 'function':
      case 'procedure':
      case 'aggregate':
        final oid = _extractPostgresOidFromNodeId(node.id);
        if (oid != null) {
          return '''
SELECT p.proname AS name,
       n.nspname AS schema,
       l.lanname AS language,
       pg_catalog.pg_get_function_result(p.oid) AS returns,
       pg_catalog.pg_get_function_arguments(p.oid) AS arguments,
       CASE WHEN p.prokind = 'a'
            THEN 'AGGREGATE ' || n.nspname || '.' || p.proname || '(' || pg_catalog.pg_get_function_identity_arguments(p.oid) || ')'
            ELSE pg_catalog.pg_get_functiondef(p.oid)
       END AS definition
FROM pg_catalog.pg_proc p
JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
JOIN pg_catalog.pg_language l ON l.oid = p.prolang
WHERE p.oid = $oid''';
        }
        return '''
SELECT p.proname AS name,
       n.nspname AS schema,
       l.lanname AS language,
       pg_catalog.pg_get_function_result(p.oid) AS returns,
       pg_catalog.pg_get_function_arguments(p.oid) AS arguments,
       CASE WHEN p.prokind = 'a'
            THEN 'AGGREGATE ' || n.nspname || '.' || p.proname || '(' || pg_catalog.pg_get_function_identity_arguments(p.oid) || ')'
            ELSE pg_catalog.pg_get_functiondef(p.oid)
       END AS definition
FROM pg_catalog.pg_proc p
JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
JOIN pg_catalog.pg_language l ON l.oid = p.prolang
WHERE n.nspname = '$safeSchema' AND p.proname = '$safeName'
LIMIT 5''';
      case 'sequence':
        return '''
SELECT schemaname, sequencename, data_type, start_value, min_value, max_value,
       increment_by, cycle, cache_size, last_value
FROM pg_catalog.pg_sequences
WHERE schemaname = '$safeSchema' AND sequencename = '$safeName' ''';
      case 'data_type':
        return '''
SELECT n.nspname AS schema,
       t.typname AS name,
       CASE t.typtype
         WHEN 'e' THEN 'ENUM'
         WHEN 'd' THEN 'DOMAIN'
         WHEN 'c' THEN 'COMPOSITE'
         WHEN 'r' THEN 'RANGE'
         WHEN 'm' THEN 'MULTIRANGE'
         ELSE t.typtype::text
       END AS type_kind,
       COALESCE(
         (SELECT string_agg(e.enumlabel, ', ' ORDER BY e.enumsortorder)
          FROM pg_catalog.pg_enum e WHERE e.enumtypid = t.oid),
         pg_catalog.format_type(t.typbasetype, t.typtypmod),
         ''
       ) AS details
FROM pg_catalog.pg_type t
JOIN pg_catalog.pg_namespace n ON n.oid = t.typnamespace
WHERE n.nspname = '$safeSchema' AND t.typname = '$safeName' ''';
      case 'trigger':
        return '''
SELECT t.tgname AS name,
       c.relname AS table_name,
       pg_catalog.pg_get_triggerdef(t.oid, true) AS definition
FROM pg_catalog.pg_trigger t
JOIN pg_catalog.pg_class c ON c.oid = t.tgrelid
JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
WHERE NOT t.tgisinternal
  AND n.nspname = '$safeSchema'
  AND t.tgname = '$safeName' ''';
      case 'extension':
        return '''
SELECT e.extname AS name,
       e.extversion AS installed_version,
       n.nspname AS schema,
       a.default_version,
       a.comment
FROM pg_catalog.pg_extension e
JOIN pg_catalog.pg_namespace n ON n.oid = e.extnamespace
LEFT JOIN pg_catalog.pg_available_extensions a ON a.name = e.extname
WHERE e.extname = '$safeName' ''';
    }
  }

  if (engine == DbEngineKind.mysql || engine == DbEngineKind.mariaDb) {
    final target = quoteSqlTable(schema, rawName, engine);
    switch (node.kind) {
      case 'function':
        return 'SHOW CREATE FUNCTION $target';
      case 'procedure':
        return 'SHOW CREATE PROCEDURE $target';
      case 'trigger':
        return 'SHOW CREATE TRIGGER $target';
      case 'event':
        return 'SHOW CREATE EVENT $target';
      case 'sequence':
        return 'SHOW CREATE TABLE $target';
    }
  }

  if (engine == DbEngineKind.sqlite) {
    final safeName = _escapeSqlSingle(rawName);
    if (node.kind == 'index' || node.kind == 'trigger') {
      return "SELECT type, name, tbl_name, sql AS definition FROM sqlite_master WHERE name = '$safeName'";
    }
  }

  if (engine == DbEngineKind.duckDb) {
    final safeName = _escapeSqlSingle(rawName);
    switch (node.kind) {
      case 'sequence':
        return "SELECT * FROM duckdb_sequences() WHERE sequence_name = '$safeName'";
      case 'macro':
      case 'function':
      case 'aggregate':
        return "SELECT schema_name, function_name, function_type, parameters, return_type, macro_definition AS definition, description FROM duckdb_functions() WHERE function_name = '$safeName' LIMIT 5";
      case 'data_type':
        return "SELECT schema_name, type_name, logical_type, type_size, alias_of FROM duckdb_types() WHERE type_name = '$safeName' LIMIT 5";
      case 'extension':
        return "SELECT extension_name, loaded, installed, extension_version, description, install_path FROM duckdb_extensions() WHERE extension_name = '$safeName'";
    }
  }

  if (engine == DbEngineKind.redis) {
    if (node.kind == 'module') {
      return 'MODULE LIST';
    }
    if (node.kind == 'function') {
      return 'FUNCTION LIST WITHCODE';
    }
  }

  return null;
}

/// Builds a convenient ready-to-run query snippet when user clicks "Open in Editor".
String buildObjectEditorTemplate({
  required DbEngineKind engine,
  required SchemaNodeModel node,
  String? extractedDefinition,
}) {
  if (extractedDefinition != null && extractedDefinition.trim().isNotEmpty) {
    return extractedDefinition.trim();
  }
  final rawName = _stripParentheticalSuffix(node.name);
  final qualified =
      node.schema != null && node.schema!.isNotEmpty
          ? quoteSqlTable(node.schema, rawName, engine)
          : quoteSqlIdent(rawName, engine);

  if (engine == DbEngineKind.redis) {
    if (node.kind == 'module') return 'MODULE LIST';
    if (node.kind == 'function') return 'FUNCTION LIST WITHCODE';
  }

  switch (node.kind) {
    case 'procedure':
      return 'CALL $qualified();';
    case 'function':
    case 'macro':
    case 'aggregate':
      return 'SELECT $qualified();';
    case 'sequence':
      return engine == DbEngineKind.postgres
          ? "SELECT last_value, is_called FROM $qualified;"
          : "SELECT * FROM $qualified;";
    case 'extension':
      return engine == DbEngineKind.postgres
          ? "SELECT * FROM pg_extension WHERE extname = '${_escapeSqlSingle(rawName)}';"
          : "SELECT * FROM duckdb_extensions() WHERE extension_name = '${_escapeSqlSingle(rawName)}';";
    default:
      return buildObjectInspectQuery(engine: engine, node: node) ?? '';
  }
}

String _stripParentheticalSuffix(String name) {
  final idx = name.indexOf('(');
  if (idx > 0) return name.substring(0, idx).trim();
  return name.trim();
}

int? _extractPostgresOidFromNodeId(String id) {
  final parts = id.split('.');
  if (parts.length >= 3) {
    return int.tryParse(parts.last);
  }
  return null;
}

String _escapeSqlSingle(String v) => v.replaceAll("'", "''");

/// Displays rich metadata and syntax-highlighted DDL/definition for a database
/// object clicked in the sidebar (Functions, Procedures, Aggregates, Sequences,
/// Types, Extensions, Triggers, Indexes, Events, Macros, Redis Modules).
class DatabaseObjectInspectorDialog extends StatefulWidget {
  const DatabaseObjectInspectorDialog({
    super.key,
    required this.engine,
    required this.node,
    required this.onRunInspectQuery,
    required this.onOpenInEditor,
    this.onOpenPostgresObjects,
    this.canDrop = false,
    this.onDropObject,
  });

  final DbEngineKind engine;
  final SchemaNodeModel node;
  final Future<QueryResultModel> Function(String query) onRunInspectQuery;
  final ValueChanged<String> onOpenInEditor;
  final VoidCallback? onOpenPostgresObjects;
  final bool canDrop;
  final Future<void> Function(List<String> statements, String description)?
  onDropObject;

  @override
  State<DatabaseObjectInspectorDialog> createState() =>
      _DatabaseObjectInspectorDialogState();
}

class _DatabaseObjectInspectorDialogState
    extends State<DatabaseObjectInspectorDialog> {
  bool _loading = true;
  String? _error;
  QueryResultModel? _result;
  String? _inspectQuery;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final query = buildObjectInspectQuery(
      engine: widget.engine,
      node: widget.node,
    );
    _inspectQuery = query;
    if (query == null) {
      setState(() => _loading = false);
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await widget.onRunInspectQuery(query);
      if (mounted) {
        setState(() {
          _result = res;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _loading = false;
        });
      }
    }
  }

  String? _extractDefinition(QueryResultModel? res) {
    if (res == null || !res.isTabular || res.rows.isEmpty) return null;
    final row = res.rows.first;
    for (var i = 0; i < res.columns.length && i < row.length; i++) {
      final name = res.columns[i].name.toLowerCase();
      if (name == 'definition' ||
          name == 'sql' ||
          name.startsWith('create ') ||
          name == 'sql original statement') {
        final cell = row[i];
        if (!cell.isNull && cell.displayText.trim().isNotEmpty) {
          return cell.displayText;
        }
      }
    }
    return null;
  }

  String get _kindBadge => switch (widget.node.kind) {
    'function' => 'FUNCTION',
    'procedure' => 'PROCEDURE',
    'aggregate' => 'AGGREGATE',
    'sequence' => 'SEQUENCE',
    'data_type' => 'TYPE',
    'extension' => 'EXTENSION',
    'trigger' => 'TRIGGER',
    'index' => 'INDEX',
    'event' => 'EVENT',
    'macro' => 'MACRO',
    'module' => 'MODULE',
    _ => widget.node.kind.toUpperCase(),
  };

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    final definition = _extractDefinition(_result);
    final syntaxMode =
        widget.engine == DbEngineKind.redis
            ? QuerySyntaxMode.redis
            : QuerySyntaxMode.sql;
    final showPgManagerBtn =
        widget.engine == DbEngineKind.postgres &&
        widget.onOpenPostgresObjects != null &&
        (widget.node.kind == 'sequence' || widget.node.kind == 'data_type');
    final showDropBtn =
        widget.canDrop &&
        widget.onDropObject != null &&
        canDropObjectKind(widget.engine, widget.node.kind);

    Future<void> confirmDrop() async {
      var cascade = false;
      final confirmed = await showDialog<bool>(
        context: context,
        builder:
            (ctx) => StatefulBuilder(
              builder: (ctx, setModal) {
                final stmts = buildDropObjectStatements(
                  engine: widget.engine,
                  node: widget.node,
                  cascade: cascade,
                );
                return AlertDialog(
                  title: Text('Drop $_kindBadge "${widget.node.name}"?'),
                  content: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text(
                        'This permanently removes the object from the database.',
                      ),
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: c.editorBg,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: c.border),
                        ),
                        child: SelectableText(
                          stmts.join('\n'),
                          style: TextStyle(
                            fontFamily: DbDeckTheme.monoFontFamily,
                            fontSize: 12,
                            color: c.danger,
                          ),
                        ),
                      ),
                      if (widget.engine == DbEngineKind.postgres) ...[
                        const SizedBox(height: 6),
                        SwitchListTile.adaptive(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('CASCADE (drop dependent objects)'),
                          value: cascade,
                          onChanged: (v) => setModal(() => cascade = v),
                        ),
                      ],
                    ],
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.of(ctx).pop(false),
                      child: const Text('Cancel'),
                    ),
                    FilledButton(
                      key: const Key('object_inspector_confirm_drop_btn'),
                      style: FilledButton.styleFrom(backgroundColor: c.danger),
                      onPressed: () => Navigator.of(ctx).pop(true),
                      child: const Text('Drop'),
                    ),
                  ],
                );
              },
            ),
      );
      if (confirmed != true || !mounted) return;
      final stmts = buildDropObjectStatements(
        engine: widget.engine,
        node: widget.node,
        cascade: cascade,
      );
      if (stmts.isEmpty) return;
      try {
        await widget.onDropObject!(
          stmts,
          'Dropped $_kindBadge "${widget.node.name}"',
        );
        if (mounted) Navigator.of(context).pop();
      } catch (e) {
        if (mounted) {
          setState(() => _error = 'Drop failed: $e');
        }
      }
    }

    return Dialog(
      backgroundColor: c.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: c.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680, maxHeight: 580),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
              decoration: BoxDecoration(
                color: c.canvas,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(14),
                ),
                border: Border(bottom: BorderSide(color: c.border)),
              ),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: c.accentSoft,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      _kindBadge,
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        color: c.accent,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.node.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: DbDeckTheme.monoFontFamily,
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: c.textPrimary,
                          ),
                        ),
                        if (widget.node.schema != null &&
                            widget.node.schema!.isNotEmpty)
                          Text(
                            '${widget.engine.label} · ${widget.node.schema}',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: c.textMuted,
                            ),
                          ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Refresh',
                    onPressed: _loading ? null : _load,
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, size: 19),
                  ),
                ],
              ),
            ),
            Expanded(
              child:
                  _loading
                      ? const Center(child: CircularProgressIndicator())
                      : _error != null
                      ? Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(
                          _error!,
                          style: TextStyle(color: c.danger, fontSize: 12.5),
                        ),
                      )
                      : SingleChildScrollView(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (_result != null &&
                                _result!.isTabular &&
                                _result!.rows.isNotEmpty)
                              _buildMetadataCard(c, _result!),
                            if (definition != null) ...[
                              const SizedBox(height: 12),
                              Text(
                                'DEFINITION / DDL',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.6,
                                  color: c.textMuted,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: c.editorBg,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: c.border),
                                ),
                                child: SelectableText.rich(
                                  buildHighlightedTextSpan(
                                    text: definition,
                                    mode: syntaxMode,
                                    metadata: const QuerySyntaxMetadata(),
                                    palette: QuerySyntaxPalette.of(context),
                                    baseStyle: TextStyle(
                                      fontFamily: DbDeckTheme.monoFontFamily,
                                      fontSize: 12.5,
                                      height: 1.5,
                                      color: c.textPrimary,
                                    ),
                                  ),
                                ),
                              ),
                            ] else if (_result == null ||
                                _result!.rows.isEmpty) ...[
                              Text(
                                'No extra catalog metadata returned for "${widget.node.name}".',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: c.textSecondary,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: c.canvas,
                borderRadius: const BorderRadius.vertical(
                  bottom: Radius.circular(14),
                ),
                border: Border(top: BorderSide(color: c.border)),
              ),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.end,
                children: [
                  if (showDropBtn)
                    OutlinedButton.icon(
                      key: const Key('object_inspector_drop_btn'),
                      onPressed: confirmDrop,
                      icon: Icon(
                        Icons.delete_outline_rounded,
                        size: 15,
                        color: c.danger,
                      ),
                      label: Text('Drop', style: TextStyle(color: c.danger)),
                      style: OutlinedButton.styleFrom(
                        side: BorderSide(color: c.danger.withValues(alpha: 0.45)),
                      ),
                    ),
                  if (showPgManagerBtn)
                    OutlinedButton.icon(
                      onPressed: () {
                        Navigator.of(context).pop();
                        widget.onOpenPostgresObjects!();
                      },
                      icon: const Icon(Icons.tune_rounded, size: 15),
                      label: const Text('Manage PG Objects'),
                    ),
                  if (definition != null || _inspectQuery != null)
                    OutlinedButton.icon(
                      onPressed: () {
                        final textToCopy = definition ?? _inspectQuery ?? '';
                        Clipboard.setData(ClipboardData(text: textToCopy));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Copied to clipboard')),
                        );
                      },
                      icon: const Icon(Icons.copy_rounded, size: 15),
                      label: const Text('Copy'),
                    ),
                  FilledButton.icon(
                    key: const Key('object_inspector_open_editor_btn'),
                    onPressed: () {
                      final template = buildObjectEditorTemplate(
                        engine: widget.engine,
                        node: widget.node,
                        extractedDefinition: definition,
                      );
                      Navigator.of(context).pop();
                      if (template.isNotEmpty) {
                        widget.onOpenInEditor(template);
                      }
                    },
                    icon: const Icon(Icons.code_rounded, size: 16),
                    label: const Text('Open in Editor'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMetadataCard(DbDeckColors c, QueryResultModel res) {
    final row = res.rows.first;
    final entries = <(String, String)>[];
    for (var i = 0; i < res.columns.length && i < row.length; i++) {
      final colName = res.columns[i].name;
      final lower = colName.toLowerCase();
      if (lower == 'definition' ||
          lower == 'sql' ||
          lower.startsWith('create ')) {
        continue;
      }
      final cell = row[i];
      entries.add((colName, cell.isNull ? 'NULL' : cell.displayText));
    }
    if (entries.isEmpty) return const SizedBox.shrink();

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: c.surfaceSubtle,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (k, v) in entries)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 140,
                    child: Text(
                      k,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: c.textMuted,
                      ),
                    ),
                  ),
                  Expanded(
                    child: SelectableText(
                      v,
                      style: TextStyle(
                        fontFamily: DbDeckTheme.monoFontFamily,
                        fontSize: 12,
                        color: c.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
