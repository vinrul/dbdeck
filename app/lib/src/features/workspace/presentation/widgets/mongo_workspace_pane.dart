import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/theme/dbdeck_theme.dart';
import '../../models/workspace_models.dart';
import '../../services/code_input_formatters.dart';
import '../../services/query_syntax_highlighter.dart';

enum MongoCollectionViewMode { documents, json, table, indexes, stats }

class MongoWorkspacePane extends StatefulWidget {
  const MongoWorkspacePane({
    super.key,
    required this.session,
    required this.tab,
    required this.cliVisible,
    required this.tableViewChild,
    required this.onToggleCli,
    required this.onRefresh,
    required this.onSetAutoRefresh,
    required this.onRunCollectionQuery,
    required this.onExecuteCommands,
    required this.onRunRawCommand,
    required this.onDropCollection,
  });

  final ActiveSessionModel session;
  final QueryTabModel tab;
  final bool cliVisible;
  final Widget tableViewChild;
  final VoidCallback onToggleCli;
  final VoidCallback onRefresh;
  final ValueChanged<int?> onSetAutoRefresh;
  final Future<void> Function(String mongoShellQuery) onRunCollectionQuery;
  final Future<bool> Function(List<String> commands, String successMessage)
  onExecuteCommands;
  final Future<QueryResultModel> Function(String query) onRunRawCommand;
  final Future<void> Function() onDropCollection;

  @override
  State<MongoWorkspacePane> createState() => _MongoWorkspacePaneState();
}

class _MongoWorkspacePaneState extends State<MongoWorkspacePane> {
  final QuerySyntaxTextController _filterCtrl = QuerySyntaxTextController(
    text: '{}',
    mode: QuerySyntaxMode.mongoJson,
  );
  final QuerySyntaxTextController _projectionCtrl = QuerySyntaxTextController(
    mode: QuerySyntaxMode.mongoJson,
  );
  final QuerySyntaxTextController _sortCtrl = QuerySyntaxTextController(
    mode: QuerySyntaxMode.mongoJson,
  );

  MongoCollectionViewMode _viewMode = MongoCollectionViewMode.documents;
  bool _busy = false;
  bool _loadingStats = false;
  Map<String, String>? _collStats;
  String? _statsError;
  String? _statsCollectionKey;

  bool get _canWrite => widget.session.accessMode != DbAccessMode.read;
  bool get _isFull => widget.session.accessMode == DbAccessMode.full;

  String get _collectionName => widget.tab.selectedTable ?? 'collection';
  String? get _dbName => widget.tab.selectedSchema;

  @override
  void didUpdateWidget(covariant MongoWorkspacePane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tab.id != widget.tab.id) {
      _filterCtrl.text = '{}';
      _projectionCtrl.clear();
      _sortCtrl.clear();
      _collStats = null;
      _statsError = null;
      _statsCollectionKey = null;
    }
  }

  @override
  void dispose() {
    _filterCtrl.dispose();
    _projectionCtrl.dispose();
    _sortCtrl.dispose();
    super.dispose();
  }

  List<Map<String, dynamic>> _extractDocuments() {
    final result = widget.tab.result;
    if (result == null || !result.isTabular) return const [];
    final cols = result.columns;
    final docs = <Map<String, dynamic>>[];

    for (final row in result.rows) {
      final doc = <String, dynamic>{};
      for (var i = 0; i < cols.length && i < row.length; i++) {
        final col = cols[i];
        final cell = row[i];
        if (cell.isNull) continue;
        doc[col.name] = _decodeCell(cell, col.dataType);
      }
      docs.add(doc);
    }
    return docs;
  }

  dynamic _decodeCell(CellModel cell, String dataType) {
    final dt = dataType.toUpperCase();
    final raw = cell.displayText;
    if (cell.kind == 'bool' || dt == 'BOOL') {
      return raw.toLowerCase() == 'true';
    }
    if (cell.kind == 'int' || dt == 'INT32' || dt == 'INT64') {
      return int.tryParse(raw) ?? raw;
    }
    if (cell.kind == 'float' || dt == 'DOUBLE') {
      return double.tryParse(raw) ?? raw;
    }
    if (cell.kind == 'json' || dt == 'OBJECT' || dt == 'ARRAY') {
      try {
        return jsonDecode(raw);
      } catch (_) {
        return raw;
      }
    }
    return raw;
  }

  Future<void> _runFind() async {
    final filter = _filterCtrl.text.trim().isEmpty ? '{}' : _filterCtrl.text.trim();
    final proj = _projectionCtrl.text.trim();
    final sort = _sortCtrl.text.trim();

    final args = <String>[filter];
    if (proj.isNotEmpty || sort.isNotEmpty) {
      args.add(proj.isEmpty ? '{}' : proj);
    }
    if (sort.isNotEmpty) {
      args.add(sort);
    }

    final cmd = 'db.$_collectionName.find(${args.join(', ')})';
    if (_dbName != null && _dbName!.isNotEmpty) {
      await widget.onRunRawCommand('use $_dbName').catchError(
        (_) => const QueryResultModel(
          isTabular: false,
          columns: [],
          rows: [],
          truncated: false,
          affectedRows: 0,
          message: '',
          elapsedMs: 0,
        ),
      );
    }
    await widget.onRunCollectionQuery(cmd);
  }

  Future<void> _resetFind() async {
    _filterCtrl.text = '{}';
    _projectionCtrl.clear();
    _sortCtrl.clear();
    setState(() {});
    widget.onRefresh();
  }

  Future<void> _loadStatsIfNeeded({bool force = false}) async {
    final key = '${_dbName ?? ""}.$_collectionName';
    if (!force && _statsCollectionKey == key && _collStats != null) return;
    setState(() {
      _loadingStats = true;
      _statsError = null;
      _statsCollectionKey = key;
    });
    try {
      if (_dbName != null && _dbName!.isNotEmpty) {
        await widget.onRunRawCommand('use $_dbName');
      }
      final res = await widget.onRunRawCommand('db.$_collectionName.stats()');
      final map = <String, String>{};
      if (res.isTabular && res.rows.isNotEmpty) {
        for (var i = 0; i < res.columns.length && i < res.rows.first.length; i++) {
          map[res.columns[i].name] = res.rows.first[i].displayText;
        }
      }
      if (mounted) {
        setState(() {
          _collStats = map;
          _loadingStats = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _statsError = e.toString();
          _loadingStats = false;
        });
      }
    }
  }

  Future<void> _openDocumentEditorDialog({
    Map<String, dynamic>? existingDoc,
    bool isDuplicate = false,
  }) async {
    final isEdit = existingDoc != null && !isDuplicate;
    final initialMap =
        existingDoc != null
            ? Map<String, dynamic>.from(existingDoc)
            : <String, dynamic>{};
    final originalId = isEdit ? initialMap['_id'] : null;
    if (isDuplicate) {
      initialMap.remove('_id');
    }

    final initialJson =
        initialMap.isEmpty
            ? '{\n  "name": "",\n  "active": true\n}'
            : const JsonEncoder.withIndent('  ').convert(initialMap);

    final resultJson = await showDialog<String>(
      context: context,
      builder:
          (_) => _MongoDocumentEditorDialog(
            title:
                isEdit
                    ? 'Edit Document in "$_collectionName"'
                    : (isDuplicate
                        ? 'Duplicate Document in "$_collectionName"'
                        : 'Insert Document into "$_collectionName"'),
            submitLabel: isEdit ? 'Replace Document' : 'Insert Document',
            initialJson: initialJson,
          ),
    );
    if (resultJson == null) return;

    setState(() => _busy = true);
    try {
      final cmds = <String>[];
      if (_dbName != null && _dbName!.isNotEmpty) {
        cmds.add('use $_dbName');
      }
      if (isEdit && originalId != null) {
        final filterJson = jsonEncode({'_id': originalId});
        cmds.add('db.$_collectionName.replaceOne($filterJson, $resultJson)');
      } else {
        cmds.add('db.$_collectionName.insertOne($resultJson)');
      }
      await widget.onExecuteCommands(
        cmds,
        isEdit
            ? 'Document updated in "$_collectionName"'
            : 'Document inserted into "$_collectionName"',
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmDeleteDocument(Map<String, dynamic> doc) async {
    final id = doc['_id'];
    if (id == null) return;
    final c = context.deckColors;
    final ok = await showDialog<bool>(
      context: context,
      builder:
          (ctx) => AlertDialog(
            title: const Text('Delete Document?'),
            content: Text(
              'Permanently delete document with _id = "$id" from "$_collectionName"?',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                key: const Key('mongo_delete_doc_confirm_btn'),
                style: FilledButton.styleFrom(backgroundColor: c.danger),
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('Delete'),
              ),
            ],
          ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      final cmds = <String>[];
      if (_dbName != null && _dbName!.isNotEmpty) {
        cmds.add('use $_dbName');
      }
      final filterJson = jsonEncode({'_id': id});
      cmds.add('db.$_collectionName.deleteOne($filterJson)');
      await widget.onExecuteCommands(cmds, 'Deleted document "$id"');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openCreateIndexDialog() async {
    final res = await showDialog<
      ({String field, int dir, bool unique, String name})
    >(
      context: context,
      builder: (_) => _MongoCreateIndexDialog(collectionName: _collectionName),
    );
    if (res == null) return;

    final keysJson = jsonEncode({res.field: res.dir});
    final opts = <String, dynamic>{
      if (res.unique) 'unique': true,
      if (res.name.isNotEmpty) 'name': res.name,
    };
    final cmd =
        opts.isEmpty
            ? 'db.$_collectionName.createIndex($keysJson)'
            : 'db.$_collectionName.createIndex($keysJson, ${jsonEncode(opts)})';
    final cmds = <String>[
      if (_dbName != null && _dbName!.isNotEmpty) 'use $_dbName',
      cmd,
    ];
    await widget.onExecuteCommands(
      cmds,
      'Created MongoDB index on "${res.field}"',
    );
  }

  Future<void> _confirmDropIndex(String indexName) async {
    final c = context.deckColors;
    final ok = await showDialog<bool>(
      context: context,
      builder:
          (ctx) => AlertDialog(
            title: Text('Drop Index "$indexName"?'),
            content: Text(
              'Remove index "$indexName" from "$_collectionName"?',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: c.danger),
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('Drop Index'),
              ),
            ],
          ),
    );
    if (ok != true) return;
    final cmds = <String>[
      if (_dbName != null && _dbName!.isNotEmpty) 'use $_dbName',
      'db.$_collectionName.dropIndex("$indexName")',
    ];
    await widget.onExecuteCommands(cmds, 'Dropped index "$indexName"');
  }

  Future<void> _confirmDropCollection() async {
    final c = context.deckColors;
    final ok = await showDialog<bool>(
      context: context,
      builder:
          (ctx) => AlertDialog(
            title: Text('Drop Collection "$_collectionName"?'),
            content: Text(
              'This permanently deletes collection "$_collectionName" and all its documents.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: c.danger),
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('Drop Collection'),
              ),
            ],
          ),
    );
    if (ok == true) {
      await widget.onDropCollection();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    final docs = _extractDocuments();

    return Container(
      key: const Key('mongo_workspace_pane'),
      color: c.canvas,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildCompassQueryBar(c),
          _buildCollectionToolbar(c, docs),
          if (widget.tab.error != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              color: c.dangerSoft,
              child: Row(
                children: [
                  Icon(Icons.error_outline_rounded, size: 16, color: c.danger),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      widget.tab.error!,
                      style: TextStyle(fontSize: 12.5, color: c.danger),
                    ),
                  ),
                ],
              ),
            ),
          Expanded(
            child: switch (_viewMode) {
              MongoCollectionViewMode.documents => _buildDocumentsView(c, docs),
              MongoCollectionViewMode.json => _buildJsonView(c, docs),
              MongoCollectionViewMode.table => widget.tableViewChild,
              MongoCollectionViewMode.indexes => _buildIndexesView(c),
              MongoCollectionViewMode.stats => _buildStatsView(c, docs.length),
            },
          ),
        ],
      ),
    );
  }

  Widget _buildCompassQueryBar(DbDeckColors c) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(bottom: BorderSide(color: c.border)),
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _buildQueryField(
            c,
            key: const Key('mongo_filter_field'),
            label: 'FILTER',
            controller: _filterCtrl,
            hint: '{ "status": "active" }',
            width: 240,
          ),
          _buildQueryField(
            c,
            key: const Key('mongo_projection_field'),
            label: 'PROJECT',
            controller: _projectionCtrl,
            hint: '{ "name": 1 }',
            width: 170,
          ),
          _buildQueryField(
            c,
            key: const Key('mongo_sort_field'),
            label: 'SORT',
            controller: _sortCtrl,
            hint: '{ "_id": -1 }',
            width: 160,
          ),
          FilledButton.icon(
            key: const Key('mongo_find_btn'),
            onPressed: widget.tab.isRunning ? null : _runFind,
            icon: const Icon(Icons.search_rounded, size: 16),
            label: const Text('Find'),
            style: FilledButton.styleFrom(
              minimumSize: const Size(44, 34),
              padding: const EdgeInsets.symmetric(horizontal: 14),
            ),
          ),
          OutlinedButton(
            key: const Key('mongo_reset_find_btn'),
            onPressed: widget.tab.isRunning ? null : _resetFind,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(40, 34),
              padding: const EdgeInsets.symmetric(horizontal: 10),
            ),
            child: const Text('Reset'),
          ),
          OutlinedButton.icon(
            key: const Key('mongo_cli_toggle_btn'),
            onPressed: widget.onToggleCli,
            icon: Icon(
              Icons.terminal_rounded,
              size: 15,
              color: widget.cliVisible ? c.accent : c.textSecondary,
            ),
            label: Text(
              widget.cliVisible ? 'Hide Shell' : 'Mongo Shell',
              style: TextStyle(
                color: widget.cliVisible ? c.accent : c.textPrimary,
              ),
            ),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(40, 34),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              backgroundColor:
                  widget.cliVisible ? c.accentSoft : Colors.transparent,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQueryField(
    DbDeckColors c, {
    required Key key,
    required String label,
    required TextEditingController controller,
    required String hint,
    required double width,
  }) {
    return Container(
      width: width,
      height: 34,
      decoration: BoxDecoration(
        color: c.surfaceSubtle,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: c.borderStrong),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: c.canvas,
              borderRadius: const BorderRadius.horizontal(
                left: Radius.circular(7),
              ),
              border: Border(right: BorderSide(color: c.border)),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 9.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.4,
                color: c.textMuted,
              ),
            ),
          ),
          Expanded(
            child: TextField(
              key: key,
              controller: controller,
              autocorrect: false,
              enableSuggestions: false,
              smartQuotesType: SmartQuotesType.disabled,
              smartDashesType: SmartDashesType.disabled,
              inputFormatters: const [
                CodeSmartPunctuationFormatter(normalizeSmartDashes: false),
              ],
              onSubmitted: (_) => _runFind(),
              style: TextStyle(
                fontFamily: DbDeckTheme.monoFontFamily,
                fontSize: 12,
                color: c.textPrimary,
              ),
              decoration: InputDecoration(
                hintText: hint,
                hintStyle: TextStyle(
                  fontFamily: DbDeckTheme.monoFontFamily,
                  fontSize: 11.5,
                  color: c.textMuted,
                ),
                isDense: true,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 7,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCollectionToolbar(
    DbDeckColors c,
    List<Map<String, dynamic>> docs,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: c.surfaceSubtle.withValues(alpha: 0.65),
        border: Border(bottom: BorderSide(color: c.border)),
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SegmentedButton<MongoCollectionViewMode>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(
                value: MongoCollectionViewMode.documents,
                icon: Icon(Icons.account_tree_outlined, size: 14),
                label: Text('Docs'),
              ),
              ButtonSegment(
                value: MongoCollectionViewMode.json,
                icon: Icon(Icons.data_object_rounded, size: 14),
                label: Text('JSON'),
              ),
              ButtonSegment(
                value: MongoCollectionViewMode.table,
                icon: Icon(Icons.table_chart_outlined, size: 14),
                label: Text('Table'),
              ),
              ButtonSegment(
                value: MongoCollectionViewMode.indexes,
                icon: Icon(Icons.bolt_rounded, size: 14),
                label: Text('Indexes'),
              ),
              ButtonSegment(
                value: MongoCollectionViewMode.stats,
                icon: Icon(Icons.analytics_outlined, size: 14),
                label: Text('Stats'),
              ),
            ],
            selected: {_viewMode},
            onSelectionChanged: (sel) {
              final next = sel.first;
              setState(() => _viewMode = next);
              if (next == MongoCollectionViewMode.stats) {
                _loadStatsIfNeeded();
              }
            },
            style: ButtonStyle(
              visualDensity: VisualDensity.compact,
              textStyle: WidgetStateProperty.all(
                const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ),
          ),
          OutlinedButton.icon(
            key: const Key('mongo_refresh_btn'),
            onPressed: widget.tab.isRunning ? null : widget.onRefresh,
            icon: const Icon(Icons.refresh_rounded, size: 15),
            label: const Text('Refresh'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(38, 34),
              padding: const EdgeInsets.symmetric(horizontal: 10),
            ),
          ),
          OutlinedButton.icon(
            onPressed:
                docs.isEmpty
                    ? null
                    : () {
                      final jsonStr = const JsonEncoder.withIndent(
                        '  ',
                      ).convert(docs);
                      Clipboard.setData(ClipboardData(text: jsonStr));
                    },
            icon: const Icon(Icons.copy_all_rounded, size: 15),
            label: Text('Copy JSON (${docs.length})'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(38, 34),
              padding: const EdgeInsets.symmetric(horizontal: 10),
            ),
          ),
          if (_canWrite)
            FilledButton.icon(
              key: const Key('mongo_insert_doc_btn'),
              onPressed: _busy ? null : () => _openDocumentEditorDialog(),
              icon: const Icon(Icons.add_rounded, size: 16),
              label: const Text('Insert Document'),
              style: FilledButton.styleFrom(
                minimumSize: const Size(40, 34),
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
            ),
          if (_isFull)
            OutlinedButton.icon(
              key: const Key('mongo_drop_collection_btn'),
              onPressed: _busy ? null : _confirmDropCollection,
              icon: Icon(
                Icons.delete_forever_outlined,
                size: 16,
                color: c.danger,
              ),
              label: Text(
                'Drop Collection',
                style: TextStyle(color: c.danger),
              ),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(40, 34),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                side: BorderSide(color: c.danger.withValues(alpha: 0.45)),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildDocumentsView(
    DbDeckColors c,
    List<Map<String, dynamic>> docs,
  ) {
    if (widget.tab.isRunning && docs.isEmpty) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (docs.isEmpty) {
      return _buildEmptyCollection(c);
    }

    return ListView.separated(
      padding: const EdgeInsets.all(14),
      itemCount: docs.length,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (_, idx) {
        final doc = docs[idx];
        return _MongoDocumentCard(
          index: idx,
          document: doc,
          canWrite: _canWrite,
          onCopy: () {
            final text = const JsonEncoder.withIndent('  ').convert(doc);
            Clipboard.setData(ClipboardData(text: text));
          },
          onEdit: () => _openDocumentEditorDialog(existingDoc: doc),
          onDuplicate:
              () => _openDocumentEditorDialog(
                existingDoc: doc,
                isDuplicate: true,
              ),
          onDelete: () => _confirmDeleteDocument(doc),
        );
      },
    );
  }

  Widget _buildJsonView(DbDeckColors c, List<Map<String, dynamic>> docs) {
    if (widget.tab.isRunning && docs.isEmpty) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (docs.isEmpty) {
      return _buildEmptyCollection(c);
    }

    const encoder = JsonEncoder.withIndent('  ');
    return ListView.separated(
      padding: const EdgeInsets.all(14),
      itemCount: docs.length,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (_, idx) {
        final doc = docs[idx];
        final pretty = encoder.convert(doc);
        return Container(
          decoration: BoxDecoration(
            color: c.surface,
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: c.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: c.surfaceSubtle,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(10),
                  ),
                  border: Border(bottom: BorderSide(color: c.border)),
                ),
                child: Row(
                  children: [
                    Text(
                      '#${idx + 1} · _id: ${doc['_id'] ?? '—'}',
                      style: TextStyle(
                        fontFamily: DbDeckTheme.monoFontFamily,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: c.textSecondary,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: 'Copy JSON',
                      visualDensity: VisualDensity.compact,
                      onPressed:
                          () => Clipboard.setData(ClipboardData(text: pretty)),
                      icon: const Icon(Icons.copy_rounded, size: 15),
                    ),
                    if (_canWrite)
                      IconButton(
                        tooltip: 'Edit Document JSON',
                        visualDensity: VisualDensity.compact,
                        onPressed:
                            () => _openDocumentEditorDialog(existingDoc: doc),
                        icon: const Icon(Icons.edit_outlined, size: 15),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(12),
                child: SelectableText.rich(
                  buildHighlightedTextSpan(
                    text: pretty,
                    mode: QuerySyntaxMode.mongoJson,
                    metadata: const QuerySyntaxMetadata(),
                    palette: QuerySyntaxPalette.of(context),
                    baseStyle: TextStyle(
                      fontFamily: DbDeckTheme.monoFontFamily,
                      fontSize: 12.5,
                      height: 1.48,
                      color: c.textPrimary,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildIndexesView(DbDeckColors c) {
    final indexes = widget.tab.tableDetails?.indexes ?? const [];
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                'COLLECTION INDEXES (${indexes.length})',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.6,
                  color: c.textMuted,
                ),
              ),
              const Spacer(),
              if (_isFull)
                FilledButton.icon(
                  key: const Key('mongo_create_index_btn'),
                  onPressed: _openCreateIndexDialog,
                  icon: const Icon(Icons.add_rounded, size: 16),
                  label: const Text('Create Index'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(40, 34),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Expanded(
            child:
                indexes.isEmpty
                    ? Center(
                      child: Text(
                        'No index metadata loaded.',
                        style: TextStyle(color: c.textMuted),
                      ),
                    )
                    : Material(
                      color: c.surface,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                        side: BorderSide(color: c.border),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: ListView.separated(
                        itemCount: indexes.length,
                        separatorBuilder:
                            (_, __) => Divider(height: 1, color: c.border),
                        itemBuilder: (_, idx) {
                          final ix = indexes[idx];
                          return ListTile(
                            dense: true,
                            leading: Icon(
                              ix.isPrimary
                                  ? Icons.key_rounded
                                  : Icons.bolt_rounded,
                              size: 18,
                              color: ix.isPrimary ? c.warning : c.accent,
                            ),
                            title: Row(
                              children: [
                                Text(
                                  ix.name,
                                  style: TextStyle(
                                    fontFamily: DbDeckTheme.monoFontFamily,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: c.textPrimary,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                if (ix.isPrimary)
                                  _buildPill(c, 'PRIMARY', c.warning, c.warningSoft)
                                else if (ix.isUnique)
                                  _buildPill(c, 'UNIQUE', c.accent, c.accentSoft),
                              ],
                            ),
                            subtitle: Text(
                              'Fields: ${ix.columns.join(', ')}',
                              style: TextStyle(
                                fontFamily: DbDeckTheme.monoFontFamily,
                                fontSize: 12,
                                color: c.textSecondary,
                              ),
                            ),
                            trailing:
                                (_isFull && !ix.isPrimary)
                                    ? IconButton(
                                      tooltip: 'Drop Index',
                                      onPressed:
                                          () => _confirmDropIndex(ix.name),
                                      icon: Icon(
                                        Icons.delete_outline_rounded,
                                        size: 18,
                                        color: c.danger,
                                      ),
                                    )
                                    : null,
                          );
                        },
                      ),
                    ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatsView(DbDeckColors c, int loadedDocs) {
    final fields = widget.tab.tableDetails?.columns ?? const [];
    final indexes = widget.tab.tableDetails?.indexes ?? const [];

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            Text(
              'COLLECTION METRICS & SCHEMA SAMPLE',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.6,
                color: c.textMuted,
              ),
            ),
            const Spacer(),
            OutlinedButton.icon(
              onPressed:
                  _loadingStats ? null : () => _loadStatsIfNeeded(force: true),
              icon: const Icon(Icons.refresh_rounded, size: 15),
              label: const Text('Reload collStats'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            _buildStatTile(
              c,
              'Loaded Documents',
              '$loadedDocs',
              Icons.description_outlined,
              c.accent,
            ),
            _buildStatTile(
              c,
              'Inferred Fields',
              '${fields.length}',
              Icons.schema_outlined,
              c.success,
            ),
            _buildStatTile(
              c,
              'Indexes',
              '${indexes.length}',
              Icons.bolt_rounded,
              c.warning,
            ),
            if (_collStats != null && _collStats!['count'] != null)
              _buildStatTile(
                c,
                'Total Docs (collStats)',
                _collStats!['count']!,
                Icons.numbers_rounded,
                c.accent,
              ),
            if (_collStats != null && _collStats!['size'] != null)
              _buildStatTile(
                c,
                'Data Size (bytes)',
                _collStats!['size']!,
                Icons.storage_rounded,
                c.textSecondary,
              ),
            if (_collStats != null && _collStats!['avgObjSize'] != null)
              _buildStatTile(
                c,
                'Avg Doc Size',
                '${_collStats!['avgObjSize']} B',
                Icons.straighten_rounded,
                c.textSecondary,
              ),
          ],
        ),
        if (_loadingStats)
          const Padding(
            padding: EdgeInsets.all(16),
            child: LinearProgressIndicator(minHeight: 2),
          ),
        if (_statsError != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              'collStats unavailable: $_statsError',
              style: TextStyle(fontSize: 12, color: c.textMuted),
            ),
          ),
        const SizedBox(height: 18),
        Text(
          'INFERRED BSON FIELDS (${fields.length})',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.6,
            color: c.textMuted,
          ),
        ),
        const SizedBox(height: 8),
        Container(
          decoration: BoxDecoration(
            color: c.surface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: c.border),
          ),
          child: Column(
            children: [
              for (var i = 0; i < fields.length; i++) ...[
                if (i > 0) Divider(height: 1, color: c.border),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 9,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          fields[i].name,
                          style: TextStyle(
                            fontFamily: DbDeckTheme.monoFontFamily,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: c.textPrimary,
                          ),
                        ),
                      ),
                      _buildPill(
                        c,
                        fields[i].dataType,
                        c.accent,
                        c.accentSoft,
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildStatTile(
    DbDeckColors c,
    String label,
    String value,
    IconData icon,
    Color accent,
  ) {
    return Container(
      width: 195,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: c.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 15, color: accent),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: c.textMuted,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            value,
            style: TextStyle(
              fontFamily: DbDeckTheme.monoFontFamily,
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: c.textPrimary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPill(DbDeckColors c, String text, Color fg, Color bg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontFamily: DbDeckTheme.monoFontFamily,
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }

  Widget _buildEmptyCollection(DbDeckColors c) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.folder_open_rounded, size: 42, color: c.textMuted),
            const SizedBox(height: 10),
            Text(
              'No documents matched in "$_collectionName"',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: c.textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Adjust the Filter query above or insert a new JSON document.',
              style: TextStyle(fontSize: 12.5, color: c.textSecondary),
            ),
            if (_canWrite) ...[
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: () => _openDocumentEditorDialog(),
                icon: const Icon(Icons.add_rounded, size: 16),
                label: const Text('Insert Document'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _MongoDocumentCard extends StatelessWidget {
  const _MongoDocumentCard({
    required this.index,
    required this.document,
    required this.canWrite,
    required this.onCopy,
    required this.onEdit,
    required this.onDuplicate,
    required this.onDelete,
  });

  final int index;
  final Map<String, dynamic> document;
  final bool canWrite;
  final VoidCallback onCopy;
  final VoidCallback onEdit;
  final VoidCallback onDuplicate;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    final idVal = document['_id'];
    return Container(
      key: Key('mongo_doc_card_$index'),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: c.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: c.surfaceSubtle,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(10),
              ),
              border: Border(bottom: BorderSide(color: c.border)),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: c.accentSoft,
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Text(
                    '#${index + 1}',
                    style: TextStyle(
                      fontFamily: DbDeckTheme.monoFontFamily,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      color: c.accent,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    idVal != null
                        ? '_id: $idVal'
                        : '${document.length} fields',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: DbDeckTheme.monoFontFamily,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: c.textSecondary,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Copy JSON',
                  visualDensity: VisualDensity.compact,
                  onPressed: onCopy,
                  icon: const Icon(Icons.copy_rounded, size: 15),
                ),
                if (canWrite) ...[
                  IconButton(
                    key: Key('mongo_edit_doc_$index'),
                    tooltip: 'Edit Document (replaceOne)',
                    visualDensity: VisualDensity.compact,
                    onPressed: onEdit,
                    icon: const Icon(Icons.edit_outlined, size: 16),
                  ),
                  IconButton(
                    tooltip: 'Duplicate Document',
                    visualDensity: VisualDensity.compact,
                    onPressed: onDuplicate,
                    icon: const Icon(
                      Icons.control_point_duplicate_rounded,
                      size: 16,
                    ),
                  ),
                  IconButton(
                    key: Key('mongo_delete_doc_$index'),
                    tooltip: 'Delete Document (deleteOne)',
                    visualDensity: VisualDensity.compact,
                    onPressed: onDelete,
                    icon: Icon(
                      Icons.delete_outline_rounded,
                      size: 16,
                      color: c.danger,
                    ),
                  ),
                ],
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: _MongoBsonTree(data: document),
          ),
        ],
      ),
    );
  }
}

class _MongoBsonTree extends StatefulWidget {
  const _MongoBsonTree({required this.data, this.depth = 0});

  final dynamic data;
  final int depth;

  @override
  State<_MongoBsonTree> createState() => _MongoBsonTreeState();
}

class _MongoBsonTreeState extends State<_MongoBsonTree> {
  final Set<String> _collapsed = {};

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    final data = widget.data;
    if (data is Map) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final entry in data.entries)
            _buildEntry(c, entry.key.toString(), entry.value),
        ],
      );
    }
    if (data is List) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < data.length; i++) _buildEntry(c, '[$i]', data[i]),
        ],
      );
    }
    return _buildScalar(c, null, data);
  }

  Widget _buildEntry(DbDeckColors c, String keyLabel, dynamic val) {
    final isComposite = val is Map || val is List;
    final isCollapsed = _collapsed.contains(keyLabel);

    if (!isComposite) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '$keyLabel: ',
              style: TextStyle(
                fontFamily: DbDeckTheme.monoFontFamily,
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: keyLabel == '_id' ? c.warning : c.textPrimary,
              ),
            ),
            Expanded(child: _buildScalar(c, keyLabel, val)),
          ],
        ),
      );
    }

    final summary =
        val is Map ? 'Object {${val.length}}' : 'Array [${val.length}]';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(4),
            onTap: () {
              setState(() {
                if (isCollapsed) {
                  _collapsed.remove(keyLabel);
                } else {
                  _collapsed.add(keyLabel);
                }
              });
            },
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  isCollapsed
                      ? Icons.keyboard_arrow_right_rounded
                      : Icons.keyboard_arrow_down_rounded,
                  size: 16,
                  color: c.textMuted,
                ),
                Text(
                  keyLabel,
                  style: TextStyle(
                    fontFamily: DbDeckTheme.monoFontFamily,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: c.textPrimary,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  summary,
                  style: TextStyle(
                    fontFamily: DbDeckTheme.monoFontFamily,
                    fontSize: 11.5,
                    color: c.textMuted,
                  ),
                ),
              ],
            ),
          ),
          if (!isCollapsed)
            Padding(
              padding: const EdgeInsets.only(left: 18, top: 2),
              child: _MongoBsonTree(data: val, depth: widget.depth + 1),
            ),
        ],
      ),
    );
  }

  Widget _buildScalar(DbDeckColors c, String? keyLabel, dynamic val) {
    if (val == null) {
      return Text(
        'null',
        style: TextStyle(
          fontFamily: DbDeckTheme.monoFontFamily,
          fontSize: 12.5,
          fontStyle: FontStyle.italic,
          color: c.textMuted,
        ),
      );
    }
    if (val is bool) {
      return Text(
        '$val',
        style: const TextStyle(
          fontFamily: DbDeckTheme.monoFontFamily,
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
          color: Color(0xFF7C3AED),
        ),
      );
    }
    if (val is num) {
      return Text(
        '$val',
        style: const TextStyle(
          fontFamily: DbDeckTheme.monoFontFamily,
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          color: Color(0xFF0284C7),
        ),
      );
    }
    final str = val.toString();
    final isObjectId =
        keyLabel == '_id' && RegExp(r'^[0-9a-fA-F]{24}$').hasMatch(str);
    return SelectableText(
      isObjectId ? 'ObjectId("$str")' : '"$str"',
      style: TextStyle(
        fontFamily: DbDeckTheme.monoFontFamily,
        fontSize: 12.5,
        color: isObjectId ? c.warning : c.success,
      ),
    );
  }
}

class _MongoCreateIndexDialog extends StatefulWidget {
  const _MongoCreateIndexDialog({required this.collectionName});

  final String collectionName;

  @override
  State<_MongoCreateIndexDialog> createState() =>
      _MongoCreateIndexDialogState();
}

class _MongoCreateIndexDialogState extends State<_MongoCreateIndexDialog> {
  final TextEditingController _fieldCtrl = TextEditingController();
  final TextEditingController _nameCtrl = TextEditingController();
  int _direction = 1;
  bool _isUnique = false;

  @override
  void dispose() {
    _fieldCtrl.dispose();
    _nameCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Create Index on "${widget.collectionName}"'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const Key('mongo_index_field_input'),
              controller: _fieldCtrl,
              autofocus: true,
              autocorrect: false,
              enableSuggestions: false,
              smartQuotesType: SmartQuotesType.disabled,
              smartDashesType: SmartDashesType.disabled,
              decoration: const InputDecoration(
                labelText: 'Field Name',
                hintText: 'e.g. email or user.id',
              ),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<int>(
              value: _direction,
              decoration: const InputDecoration(labelText: 'Sort Direction'),
              items: const [
                DropdownMenuItem(value: 1, child: Text('Ascending (1)')),
                DropdownMenuItem(value: -1, child: Text('Descending (-1)')),
              ],
              onChanged: (v) => setState(() => _direction = v ?? 1),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _nameCtrl,
              autocorrect: false,
              enableSuggestions: false,
              smartQuotesType: SmartQuotesType.disabled,
              smartDashesType: SmartDashesType.disabled,
              decoration: const InputDecoration(
                labelText: 'Index Name (optional)',
                hintText: 'e.g. idx_email_unique',
              ),
            ),
            const SizedBox(height: 8),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('Unique Index'),
              value: _isUnique,
              onChanged: (v) => setState(() => _isUnique = v),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('mongo_index_create_submit_btn'),
          onPressed: () {
            final f = _fieldCtrl.text.trim();
            if (f.isNotEmpty) {
              Navigator.of(context).pop((
                field: f,
                dir: _direction,
                unique: _isUnique,
                name: _nameCtrl.text.trim(),
              ));
            }
          },
          child: const Text('Create Index'),
        ),
      ],
    );
  }
}

class _MongoDocumentEditorDialog extends StatefulWidget {
  const _MongoDocumentEditorDialog({
    required this.title,
    required this.submitLabel,
    required this.initialJson,
  });

  final String title;
  final String submitLabel;
  final String initialJson;

  @override
  State<_MongoDocumentEditorDialog> createState() =>
      _MongoDocumentEditorDialogState();
}

class _MongoDocumentEditorDialogState
    extends State<_MongoDocumentEditorDialog> {
  late final QuerySyntaxTextController _ctrl;
  String? _validationError;

  @override
  void initState() {
    super.initState();
    _ctrl = QuerySyntaxTextController(
      text: widget.initialJson,
      mode: QuerySyntaxMode.mongoJson,
    );
    _validate();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _validate() {
    try {
      final decoded = jsonDecode(_ctrl.text);
      if (decoded is! Map<String, dynamic>) {
        setState(() => _validationError = 'Document root must be a JSON object { ... }');
        return;
      }
      setState(() => _validationError = null);
    } catch (e) {
      setState(() => _validationError = e.toString());
    }
  }

  void _formatJson() {
    try {
      final decoded = jsonDecode(_ctrl.text);
      _ctrl.text = const JsonEncoder.withIndent('  ').convert(decoded);
      _validate();
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 540,
        height: 360,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  _validationError == null
                      ? Icons.check_circle_outline_rounded
                      : Icons.error_outline_rounded,
                  size: 16,
                  color: _validationError == null ? c.success : c.danger,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    _validationError == null
                        ? 'Valid JSON Document'
                        : _validationError!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: _validationError == null ? c.success : c.danger,
                    ),
                  ),
                ),
                TextButton.icon(
                  onPressed: _validationError == null ? _formatJson : null,
                  icon: const Icon(Icons.auto_fix_high_rounded, size: 15),
                  label: const Text('Format'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Expanded(
              child: TextField(
                key: const Key('mongo_doc_json_editor'),
                controller: _ctrl,
                autocorrect: false,
                enableSuggestions: false,
                smartQuotesType: SmartQuotesType.disabled,
                smartDashesType: SmartDashesType.disabled,
                inputFormatters: const [
                  CodeSmartPunctuationFormatter(normalizeSmartDashes: false),
                ],
                onChanged: (_) => _validate(),
                maxLines: null,
                expands: true,
                textAlignVertical: TextAlignVertical.top,
                style: TextStyle(
                  fontFamily: DbDeckTheme.monoFontFamily,
                  fontSize: 13,
                  height: 1.5,
                  color: c.textPrimary,
                ),
                decoration: InputDecoration(
                  filled: true,
                  fillColor: c.editorBg,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('mongo_doc_submit_btn'),
          onPressed:
              _validationError == null
                  ? () {
                    final compact = jsonEncode(jsonDecode(_ctrl.text));
                    Navigator.of(context).pop(compact);
                  }
                  : null,
          child: Text(widget.submitLabel),
        ),
      ],
    );
  }
}
