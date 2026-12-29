import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/theme/dbdeck_theme.dart';
import '../../models/workspace_models.dart';
import '../../services/code_input_formatters.dart';
import '../../services/query_autocomplete.dart';
import '../../services/query_syntax_highlighter.dart';
import '../../services/sql_formatter.dart';
import 'read_analytics_dialogs.dart';
import 'read_write_dialogs.dart';

class SqlEditorPane extends StatefulWidget {
  const SqlEditorPane({
    super.key,
    required this.tabId,
    required this.sql,
    required this.isRunning,
    required this.safety,
    required this.accessMode,
    required this.isProduction,
    required this.onChanged,
    required this.onRun,
    this.onCancel,
    this.supportsCancel = false,
    this.engine = DbEngineKind.postgres,
    this.schemaTree = const [],
    this.tableColumnsCache = const {},
    this.activeTableName,
    this.onPrefetchTableColumns,
    this.onDryRun,
    this.onExplain,
    this.savedQueries = const [],
    this.queryHistory = const [],
    this.onClearQueryHistory,
    this.onSaveQuery,
    this.onDeleteSavedQuery,
    this.initiallyCollapsed = false,
    this.editorFontSize = 13.5,
  });

  final String tabId;
  final String sql;
  final bool isRunning;
  final QuerySafetyModel safety;
  final DbAccessMode accessMode;
  final bool isProduction;
  final ValueChanged<String> onChanged;
  final void Function({String? overrideSql}) onRun;
  final VoidCallback? onCancel;
  final bool supportsCancel;
  final DbEngineKind engine;
  final List<SchemaNodeModel> schemaTree;
  final Map<String, List<TableColumnModel>> tableColumnsCache;
  final String? activeTableName;
  final ValueChanged<String>? onPrefetchTableColumns;
  final void Function({String? overrideSql})? onDryRun;
  final void Function({String? overrideSql})? onExplain;
  final List<SavedQueryModel> savedQueries;
  final List<QueryHistoryEntry> queryHistory;
  final VoidCallback? onClearQueryHistory;
  final Future<void> Function(String title, String sql)? onSaveQuery;
  final ValueChanged<String>? onDeleteSavedQuery;
  final bool initiallyCollapsed;
  final double editorFontSize;

  @override
  State<SqlEditorPane> createState() => _SqlEditorPaneState();
}

class _SqlEditorPaneState extends State<SqlEditorPane> {
  static const _tapRegionGroupId = 'sql_editor_autocomplete_group';
  static const double _editorPadding = 14.0;

  late QuerySyntaxTextController _controller;
  late bool _collapsed;
  final FocusNode _editorFocusNode = FocusNode();
  final ScrollController _editorScrollController = ScrollController();
  final GlobalKey _editorBoxKey = GlobalKey();
  final LayerLink _editorLayerLink = LayerLink();
  final QueryAutocompleteEngine _autocompleteEngine = QueryAutocompleteEngine();

  OverlayEntry? _completionOverlay;
  CompletionResult _completionResult = CompletionResult.empty;
  int _selectedCompletionIndex = 0;

  static const _sqlTouchSymbols = [
    'SELECT ',
    'WHERE ',
    'LIMIT ',
    'JOIN ',
    ':param',
    ';',
    "'",
    '"',
    '(',
    ')',
    '*',
    '=',
    '!=',
    '_',
    '%',
  ];

  static const _redisTouchSymbols = [
    'GET ',
    'SET ',
    'HGETALL ',
    'SCAN 0 MATCH * COUNT 100',
    'TTL ',
    'EXPIRE ',
    'DEL ',
    'INFO',
    'DBSIZE',
    '"',
    '*',
  ];

  static const _mongoTouchSymbols = [
    'db.',
    '.find({})',
    '.aggregate([])',
    '.countDocuments({})',
    r'$match',
    r'$group',
    '{',
    '}',
    '[',
    ']',
    '"',
  ];

  List<String> get _activeTouchSymbols => switch (widget.engine) {
    DbEngineKind.redis => _redisTouchSymbols,
    DbEngineKind.mongoDb => _mongoTouchSymbols,
    _ => _sqlTouchSymbols,
  };

  QuerySyntaxMode get _syntaxMode => switch (widget.engine) {
    DbEngineKind.redis => QuerySyntaxMode.redis,
    DbEngineKind.mongoDb => QuerySyntaxMode.mongoShell,
    _ => QuerySyntaxMode.sql,
  };

  QuerySyntaxMetadata _buildSyntaxMetadata() =>
      QuerySyntaxMetadata.fromWorkspace(
        schemaTree: widget.schemaTree,
        tableColumnsCache: widget.tableColumnsCache,
        activeTableName: widget.activeTableName,
      );

  @override
  void initState() {
    super.initState();
    _collapsed = widget.initiallyCollapsed;
    _controller = QuerySyntaxTextController(
      text: widget.sql,
      mode: _syntaxMode,
      metadata: _buildSyntaxMetadata(),
    );
    _editorFocusNode.onKeyEvent = _handleEditorKeyEvent;
    _editorFocusNode.addListener(_onFocusChanged);
    _editorScrollController.addListener(_onEditorScrolled);
  }

  @override
  void didUpdateWidget(covariant SqlEditorPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tabId != widget.tabId) {
      _collapsed = widget.initiallyCollapsed;
    }
    if (oldWidget.engine != widget.engine ||
        oldWidget.schemaTree != widget.schemaTree ||
        oldWidget.tableColumnsCache != widget.tableColumnsCache ||
        oldWidget.activeTableName != widget.activeTableName) {
      _controller.updateConfig(
        mode: _syntaxMode,
        metadata: _buildSyntaxMetadata(),
      );
    }
    if (oldWidget.tabId != widget.tabId ||
        (_controller.text != widget.sql && oldWidget.sql != widget.sql)) {
      _controller.value = TextEditingValue(
        text: widget.sql,
        selection: TextSelection.collapsed(offset: widget.sql.length),
      );
      _hideCompletions();
    } else if (_completionOverlay != null &&
        (oldWidget.tableColumnsCache.length !=
                widget.tableColumnsCache.length ||
            oldWidget.schemaTree.length != widget.schemaTree.length)) {
      // Refresh open popup when background column metadata finishes loading
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _completionOverlay != null) {
          _updateCompletions();
        }
      });
    }
  }

  @override
  void deactivate() {
    _removeOverlay();
    super.deactivate();
  }

  @override
  void dispose() {
    _removeOverlay();
    _editorScrollController.removeListener(_onEditorScrolled);
    _editorScrollController.dispose();
    _editorFocusNode.removeListener(_onFocusChanged);
    _editorFocusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _onEditorScrolled() {
    if (_completionOverlay != null) {
      _completionOverlay!.markNeedsBuild();
    }
  }

  TextStyle _editorTextStyle(DbDeckColors c) => TextStyle(
    fontFamily: DbDeckTheme.monoFontFamily,
    fontSize: widget.editorFontSize,
    height: 1.55,
    color: c.textPrimary,
  );

  Offset _computeCaretPopupOffset(double popupWidth) {
    final c = context.deckColors;
    final box = _editorBoxKey.currentContext?.findRenderObject() as RenderBox?;
    final editorWidth = box?.size.width ?? 600.0;
    final editorHeight = box?.size.height ?? 136.0;
    final contentWidth = (editorWidth - (_editorPadding * 2)).clamp(
      80.0,
      4000.0,
    );

    final text = _controller.text;
    final anchorOffset = _completionResult.replaceStart.clamp(0, text.length);

    final painter = TextPainter(
      text: _controller.buildTextSpan(
        context: context,
        style: _editorTextStyle(c),
        withComposing: false,
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout(maxWidth: contentWidth);

    final caretPos = TextPosition(offset: anchorOffset);
    final caretOffset = painter.getOffsetForCaret(caretPos, Rect.zero);
    final rawHeight = painter.getFullHeightForCaret(caretPos, Rect.zero);
    final lineHeight = rawHeight > 0 ? rawHeight : painter.preferredLineHeight;
    painter.dispose();

    final scrollOffset =
        _editorScrollController.hasClients
            ? _editorScrollController.offset
            : 0.0;

    final rawX = _editorPadding + caretOffset.dx;
    final maxX = (editorWidth - popupWidth - 8.0).clamp(8.0, double.infinity);
    final dx = rawX.clamp(8.0, maxX);

    // Anchor tightly (4px gap) directly below the active line / caret
    final rawY =
        _editorPadding + caretOffset.dy - scrollOffset + lineHeight + 4.0;
    final dy = rawY.clamp(34.0, editorHeight + 4.0);

    return Offset(dx, dy);
  }

  void _onFocusChanged() {
    if (!_editorFocusNode.hasFocus) {
      _hideCompletions();
    }
  }

  KeyEventResult _handleEditorKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }

    final key = event.logicalKey;
    final isCtrlOrMeta =
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed;

    // Ctrl+Space / Cmd+Space manually opens autocomplete
    if (key == LogicalKeyboardKey.space && isCtrlOrMeta) {
      _updateCompletions(manualTrigger: true);
      return KeyEventResult.handled;
    }

    if (_completionResult.isEmpty || _completionOverlay == null) {
      return KeyEventResult.ignored;
    }

    final count = _completionResult.items.length;
    if (key == LogicalKeyboardKey.arrowDown) {
      _selectedCompletionIndex = (_selectedCompletionIndex + 1) % count;
      _completionOverlay?.markNeedsBuild();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _selectedCompletionIndex = (_selectedCompletionIndex - 1 + count) % count;
      _completionOverlay?.markNeedsBuild();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      _hideCompletions();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.tab ||
        (key == LogicalKeyboardKey.enter && !isCtrlOrMeta)) {
      final idx = _selectedCompletionIndex.clamp(0, count - 1);
      _acceptCompletion(_completionResult.items[idx]);
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  void _updateCompletions({bool manualTrigger = false}) {
    final value = _controller.value;
    final offset =
        value.selection.baseOffset >= 0
            ? value.selection.baseOffset
            : value.text.length;

    final result = _autocompleteEngine.complete(
      CompletionContext(
        text: value.text,
        cursorOffset: offset,
        engine: widget.engine,
        accessMode: widget.accessMode,
        schemaTree: widget.schemaTree,
        tableColumnsCache: widget.tableColumnsCache,
        activeTableName: widget.activeTableName,
        manualTrigger: manualTrigger,
      ),
    );

    // Lazily fetch columns for tables referenced in FROM/JOIN
    if (widget.onPrefetchTableColumns != null) {
      for (final tbl in result.missingTablesToFetch) {
        widget.onPrefetchTableColumns!(tbl);
      }
    }

    if (result.isEmpty) {
      _hideCompletions();
      return;
    }

    _completionResult = result;
    _selectedCompletionIndex = 0;

    if (_completionOverlay == null) {
      final overlay = Overlay.maybeOf(context);
      if (overlay == null) return;
      _completionOverlay = OverlayEntry(builder: _buildCompletionOverlay);
      overlay.insert(_completionOverlay!);
    } else {
      _completionOverlay!.markNeedsBuild();
    }
  }

  void _acceptCompletion(CompletionItem item) {
    final text = _controller.text;
    final start = _completionResult.replaceStart.clamp(0, text.length);
    final end = _completionResult.replaceEnd.clamp(start, text.length);
    final updated = text.replaceRange(start, end, item.insertText);
    final newCursor = start + item.insertText.length;

    _controller.value = TextEditingValue(
      text: updated,
      selection: TextSelection.collapsed(offset: newCursor),
    );
    widget.onChanged(updated);

    // If user accepted a schema like `public.` immediately show its tables!
    if (item.insertText.endsWith('.')) {
      _updateCompletions(manualTrigger: true);
    } else {
      _hideCompletions();
    }
    if (!_editorFocusNode.hasFocus) {
      _editorFocusNode.requestFocus();
    }
  }

  void _hideCompletions() {
    _completionResult = CompletionResult.empty;
    _selectedCompletionIndex = 0;
    _removeOverlay();
  }

  void _removeOverlay() {
    _completionOverlay?.remove();
    _completionOverlay = null;
  }

  (Color fg, Color bg) _kindColors(DbDeckColors c, CompletionKind kind) {
    return switch (kind) {
      CompletionKind.keyword => (c.accent, c.accentSoft),
      CompletionKind.table => (c.success, c.successSoft),
      CompletionKind.view => (c.warning, c.warningSoft),
      CompletionKind.column => (
        const Color(0xFF7C3AED),
        const Color(0xFF7C3AED).withValues(alpha: 0.14),
      ),
      CompletionKind.function => (
        const Color(0xFF0891B2),
        const Color(0xFF0891B2).withValues(alpha: 0.14),
      ),
      CompletionKind.schema => (c.textSecondary, c.surfaceSubtle),
      CompletionKind.operator => (c.warning, c.warningSoft),
    };
  }

  Widget _buildCompletionOverlay(BuildContext overlayContext) {
    final c = context.deckColors;
    final items = _completionResult.items;
    if (items.isEmpty) return const SizedBox.shrink();

    final maxPopupWidth =
        (MediaQuery.sizeOf(context).width - 40).clamp(240.0, 390.0);
    final popupOffset = _computeCaretPopupOffset(maxPopupWidth);

    return Positioned(
      width: maxPopupWidth,
      child: CompositedTransformFollower(
        link: _editorLayerLink,
        showWhenUnlinked: false,
        targetAnchor: Alignment.topLeft,
        followerAnchor: Alignment.topLeft,
        offset: popupOffset,
        child: TapRegion(
          groupId: _tapRegionGroupId,
          onTapOutside: (_) => _hideCompletions(),
          child: Material(
            key: const Key('sql_autocomplete_popup'),
            color: c.surface,
            elevation: 10,
            shadowColor: Colors.black.withValues(alpha: 0.28),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(11),
              side: BorderSide(color: c.borderStrong),
            ),
            clipBehavior: Clip.antiAlias,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 248),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: c.surfaceSubtle,
                      border: Border(bottom: BorderSide(color: c.border)),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.auto_awesome_rounded,
                          size: 13,
                          color: c.accent,
                        ),
                        const SizedBox(width: 5),
                        Expanded(
                          child: Text(
                            'Autocomplete (${items.length})',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: c.textSecondary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            '↑↓ · Tab/Enter · Esc',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.right,
                            style: TextStyle(
                              fontFamily: DbDeckTheme.monoFontFamily,
                              fontSize: 10,
                              color: c.textMuted,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        InkWell(
                          key: const Key('sql_autocomplete_close_btn'),
                          borderRadius: BorderRadius.circular(4),
                          onTap: _hideCompletions,
                          child: Icon(
                            Icons.close_rounded,
                            size: 14,
                            color: c.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Flexible(
                    child: ListView.builder(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      shrinkWrap: true,
                      itemCount: items.length,
                      itemBuilder: (ctx, idx) {
                        final item = items[idx];
                        final selected = idx == _selectedCompletionIndex;
                        final (badgeFg, badgeBg) = _kindColors(c, item.kind);
                        return InkWell(
                          key: Key(
                            'autocomplete_item_${item.kind.name}_${item.label}',
                          ),
                          onTap: () => _acceptCompletion(item),
                          child: Container(
                            color:
                                selected
                                    ? c.accentSoft.withValues(alpha: 0.7)
                                    : Colors.transparent,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 7,
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 38,
                                  alignment: Alignment.center,
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: badgeBg,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    item.kind.badge,
                                    style: TextStyle(
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w800,
                                      color: badgeFg,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    item.label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontFamily: DbDeckTheme.monoFontFamily,
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                      color:
                                          selected ? c.accent : c.textPrimary,
                                    ),
                                  ),
                                ),
                                if (item.detail != null &&
                                    item.detail!.isNotEmpty) ...[
                                  const SizedBox(width: 8),
                                  ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      maxWidth: 135,
                                    ),
                                    child: Text(
                                      item.detail!,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      textAlign: TextAlign.right,
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        color: c.textMuted,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _insertSnippet(String snippet) {
    final value = _controller.value;
    final start =
        value.selection.start >= 0 ? value.selection.start : value.text.length;
    final end =
        value.selection.end >= 0 ? value.selection.end : value.text.length;
    final updated = value.text.replaceRange(start, end, snippet);
    _controller.value = TextEditingValue(
      text: updated,
      selection: TextSelection.collapsed(offset: start + snippet.length),
    );
    widget.onChanged(updated);
    _hideCompletions();
  }

  Future<String?> _resolveNamedParameters(String rawSql) async {
    final params = extractNamedSqlParameters(rawSql);
    if (params.isEmpty) return rawSql;
    return showDialog<String>(
      context: context,
      builder: (_) => QueryParametersDialog(sql: rawSql, parameters: params),
    );
  }

  Future<void> _handleDryRunPressed() async {
    _hideCompletions();
    if (widget.onDryRun == null) return;
    final resolved = await _resolveNamedParameters(_controller.text);
    if (resolved == null || !mounted) return;
    widget.onDryRun!(overrideSql: resolved);
  }

  Future<void> _handleExplainPressed() async {
    _hideCompletions();
    if (widget.onExplain == null) return;
    final resolved = await _resolveNamedParameters(_controller.text);
    if (resolved == null || !mounted) return;
    widget.onExplain!(overrideSql: resolved);
  }

  Future<void> _openQueryHistoryDialog() async {
    _hideCompletions();
    await showDialog<void>(
      context: context,
      builder:
          (_) => QueryHistoryDialog(
            entries: widget.queryHistory,
            onLoadSql: (sql) {
              _controller.text = sql;
              widget.onChanged(sql);
            },
            onRunSql: (sql) {
              _controller.text = sql;
              widget.onChanged(sql);
              widget.onRun(overrideSql: sql);
            },
            onClear: () => widget.onClearQueryHistory?.call(),
          ),
    );
  }

  Future<void> _handleRunPressed() async {
    _hideCompletions();
    final resolved = await _resolveNamedParameters(_controller.text);
    if (resolved == null || !mounted) return;

    if (widget.safety.isDestructive ||
        (widget.isProduction && widget.safety.isWrite)) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) {
          final c = ctx.deckColors;
          return AlertDialog(
            title: Row(
              children: [
                Icon(Icons.warning_amber_rounded, color: c.danger),
                const SizedBox(width: 8),
                Text(
                  widget.isProduction
                      ? 'Confirm Production Write'
                      : 'Destructive SQL Detected',
                ),
              ],
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (widget.safety.reasons.isNotEmpty)
                  for (final r in widget.safety.reasons)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text('• $r'),
                    )
                else
                  const Text(
                    'This statement modifies data on a Production connection.',
                  ),
                const SizedBox(height: 12),
                Text(
                  'Tip: Use Dry-Run first to preview affected rows with automatic Rollback.',
                  style: TextStyle(fontSize: 12.5, color: c.textSecondary),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: c.danger),
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('Run Anyway'),
              ),
            ],
          );
        },
      );
      if (confirmed != true) return;
    }
    widget.onRun(overrideSql: resolved);
  }

  Future<void> _openSaveQueryDialog() async {
    if (widget.onSaveQuery == null || _controller.text.trim().isEmpty) return;
    final title = await showDialog<String>(
      context: context,
      builder: (_) => const _SaveQueryDialog(),
    );
    if (title != null && title.isNotEmpty) {
      await widget.onSaveQuery!(title, _controller.text.trim());
    }
  }

  Future<void> _openSavedQueriesDialog() async {
    await showDialog<void>(
      context: context,
      builder:
          (_) => SavedQueriesDialog(
            queries: widget.savedQueries,
            onSelectQuery: (item) {
              _controller.text = item.sql;
              widget.onChanged(item.sql);
            },
            onDeleteQuery: (id) => widget.onDeleteSavedQuery?.call(id),
          ),
    );
  }

  void _handleFormatPressed() {
    final current = _controller.text;
    if (current.trim().isEmpty) return;
    final formatted = SqlFormatter.format(current, engine: widget.engine);
    if (formatted == current) return;
    _controller.value = TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
    _hideCompletions();
    widget.onChanged(formatted);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    final paramCount = extractNamedSqlParameters(_controller.text).length;

    final isBlockedByMode = widget.safety.isBlockedBy(widget.accessMode);
    final (safetyLabel, safetyColor, safetyBg) =
        isBlockedByMode
            ? ('BLOCKED (${widget.accessMode.badge})', c.danger, c.dangerSoft)
            : switch (widget.safety.level) {
              'destructive' => ('DESTRUCTIVE', c.danger, c.dangerSoft),
              'caution' =>
                widget.safety.isDdlOrAdmin
                    ? ('DDL', c.warning, c.warningSoft)
                    : ('WRITE', c.warning, c.warningSoft),
              _ => ('READ', c.success, c.successSoft),
            };

    final isCompactPhone = MediaQuery.sizeOf(context).width < 600;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter, control: true):
            _handleRunPressed,
        const SingleActivator(LogicalKeyboardKey.enter, meta: true):
            _handleRunPressed,
        const SingleActivator(LogicalKeyboardKey.keyF, control: true, shift: true):
            _handleFormatPressed,
        const SingleActivator(LogicalKeyboardKey.keyF, meta: true, shift: true):
            _handleFormatPressed,
      },
      child: Container(
        decoration: BoxDecoration(
          color: c.editorBg,
          border: Border(bottom: BorderSide(color: c.border)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: EdgeInsets.symmetric(
                horizontal: isCompactPhone ? 10 : 14,
                vertical: _collapsed ? 5 : 7,
              ),
              decoration: BoxDecoration(
                color: c.surface,
                border:
                    _collapsed
                        ? null
                        : Border(bottom: BorderSide(color: c.border)),
              ),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 6,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      InkWell(
                        key: const Key('sql_editor_collapse_toggle_btn'),
                        borderRadius: BorderRadius.circular(5),
                        onTap: () {
                          setState(() {
                            _collapsed = !_collapsed;
                            if (_collapsed) _hideCompletions();
                          });
                        },
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              _collapsed
                                  ? Icons.expand_more_rounded
                                  : Icons.expand_less_rounded,
                              size: 16,
                              color: c.textSecondary,
                            ),
                            const SizedBox(width: 2),
                            Text(
                              widget.engine == DbEngineKind.redis
                                  ? 'REDIS CONSOLE'
                                  : (widget.engine == DbEngineKind.mongoDb
                                      ? 'MONGODB QUERY'
                                      : 'SQL EDITOR'),
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.6,
                                color: c.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: safetyBg,
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Text(
                          safetyLabel,
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: safetyColor,
                          ),
                        ),
                      ),
                      if (paramCount > 0) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: c.accentSoft,
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Text(
                            '$paramCount :param',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: c.accent,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (!_collapsed) ...[
                        OutlinedButton.icon(
                          key: const Key('sql_history_btn'),
                          onPressed: _openQueryHistoryDialog,
                          icon: const Icon(Icons.history_rounded, size: 15),
                          label: Text(
                            widget.queryHistory.isEmpty
                                ? 'History'
                                : 'History (${widget.queryHistory.length})',
                          ),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(36, 32),
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                          ),
                        ),
                        OutlinedButton.icon(
                          key: const Key('sql_saved_queries_btn'),
                          onPressed: _openSavedQueriesDialog,
                          icon: const Icon(Icons.bookmarks_outlined, size: 15),
                          label: Text(
                            widget.savedQueries.isEmpty
                                ? 'Snippets'
                                : 'Snippets (${widget.savedQueries.length})',
                          ),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(36, 32),
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                          ),
                        ),
                        if (widget.onSaveQuery != null)
                          IconButton(
                            key: const Key('sql_save_query_btn'),
                            tooltip: 'Save query snippet',
                            visualDensity: VisualDensity.compact,
                            onPressed:
                                _controller.text.trim().isEmpty
                                    ? null
                                    : _openSaveQueryDialog,
                            icon: const Icon(
                              Icons.bookmark_add_outlined,
                              size: 18,
                            ),
                          ),
                        IconButton(
                          key: const Key('sql_format_btn'),
                          tooltip: 'Format query (Ctrl+Shift+F)',
                          visualDensity: VisualDensity.compact,
                          onPressed:
                              _controller.text.trim().isEmpty
                                  ? null
                                  : _handleFormatPressed,
                          icon: const Icon(
                            Icons.auto_fix_high_outlined,
                            size: 17,
                          ),
                        ),
                        IconButton(
                          key: const Key('sql_clear_btn'),
                          tooltip: 'Clear editor',
                          visualDensity: VisualDensity.compact,
                          onPressed:
                              _controller.text.isEmpty
                                  ? null
                                  : () {
                                    _controller.clear();
                                    _hideCompletions();
                                    widget.onChanged('');
                                    setState(() {});
                                  },
                          icon: const Icon(
                            Icons.cleaning_services_outlined,
                            size: 16,
                          ),
                        ),
                        if (widget.engine.isSql && widget.onExplain != null)
                          OutlinedButton.icon(
                            key: const Key('sql_explain_btn'),
                            onPressed:
                                widget.isRunning ||
                                        _controller.text.trim().isEmpty
                                    ? null
                                    : _handleExplainPressed,
                            icon: const Icon(
                              Icons.account_tree_outlined,
                              size: 15,
                            ),
                            label: const Text('Explain'),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(40, 32),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                            ),
                          ),
                        if (widget.engine.isSql &&
                            widget.onDryRun != null &&
                            widget.accessMode != DbAccessMode.read)
                          OutlinedButton.icon(
                            key: const Key('sql_dry_run_btn'),
                            onPressed:
                                widget.isRunning ? null : _handleDryRunPressed,
                            icon: Icon(
                              Icons.science_outlined,
                              size: 15,
                              color: c.warning,
                            ),
                            label: Text(
                              'Dry-Run',
                              style: TextStyle(color: c.warning),
                            ),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(40, 32),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                              side: BorderSide(
                                color: c.warning.withValues(alpha: 0.45),
                              ),
                            ),
                          ),
                      ],
                      if (widget.isRunning &&
                          widget.supportsCancel &&
                          widget.onCancel != null)
                        FilledButton.icon(
                          key: const Key('sql_stop_query_btn'),
                          onPressed: widget.onCancel,
                          icon: const Icon(Icons.stop_rounded, size: 17),
                          label: Text(_collapsed ? 'Stop' : 'Stop'),
                          style: FilledButton.styleFrom(
                            backgroundColor: c.danger,
                            foregroundColor: Colors.white,
                            minimumSize: Size(40, _collapsed ? 30 : 34),
                            padding: EdgeInsets.symmetric(
                              horizontal: _collapsed ? 10 : 12,
                            ),
                          ),
                        ),
                      FilledButton.icon(
                        key: const Key('sql_run_query_btn'),
                        onPressed: widget.isRunning ? null : _handleRunPressed,
                        icon:
                            widget.isRunning
                                ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                                : const Icon(Icons.play_arrow_rounded, size: 18),
                        label: Text(
                          widget.isRunning
                              ? 'Running...'
                              : (_collapsed ? 'Run' : 'Run Query'),
                        ),
                        style: FilledButton.styleFrom(
                          minimumSize: Size(40, _collapsed ? 30 : 34),
                          padding: EdgeInsets.symmetric(
                            horizontal: _collapsed ? 10 : 14,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (!_collapsed) ...[
              CompositedTransformTarget(
                link: _editorLayerLink,
                child: SizedBox(
                  key: _editorBoxKey,
                  height: isCompactPhone ? 112 : 136,
                  child: TapRegion(
                    groupId: _tapRegionGroupId,
                    child: TextField(
                      key: const Key('sql_editor_textfield'),
                      controller: _controller,
                      focusNode: _editorFocusNode,
                      scrollController: _editorScrollController,
                      autocorrect: false,
                      enableSuggestions: false,
                      smartQuotesType: SmartQuotesType.disabled,
                      smartDashesType: SmartDashesType.disabled,
                      inputFormatters: const [
                        CodeSmartPunctuationFormatter(),
                      ],
                      onChanged: (val) {
                        widget.onChanged(val);
                        _updateCompletions();
                      },
                      maxLines: null,
                      expands: true,
                      keyboardType: TextInputType.multiline,
                      textAlignVertical: TextAlignVertical.top,
                      style: _editorTextStyle(c),
                      decoration: InputDecoration(
                        hintText:
                            widget.engine == DbEngineKind.redis
                                ? 'Type Redis command... (e.g. GET key, HGETALL user:1, SCAN 0, INFO)'
                                : (widget.engine == DbEngineKind.mongoDb
                                    ? 'Type MongoDB query... (e.g. db.users.find({"active": true}) or {"dbStats": 1})'
                                    : 'Write SQL here... (Autocomplete active · Ctrl+Space · :param & Dry-Run)'),
                        hintStyle: TextStyle(
                          fontFamily: DbDeckTheme.monoFontFamily,
                          fontSize: 13,
                          color: c.textMuted,
                        ),
                        filled: true,
                        fillColor: c.editorBg,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        contentPadding: const EdgeInsets.all(_editorPadding),
                      ),
                    ),
                  ),
                ),
              ),
              // Touch SQL accessory strip
              Container(
                height: 40,
                decoration: BoxDecoration(
                  color: c.surface,
                  border: Border(top: BorderSide(color: c.border)),
                ),
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  itemCount: _activeTouchSymbols.length + 1,
                  separatorBuilder: (_, __) => const SizedBox(width: 6),
                  itemBuilder: (context, idx) {
                    if (idx == 0) {
                      return Tooltip(
                        message: 'Show Autocomplete (Ctrl+Space)',
                        child: InkWell(
                          key: const Key('sql_autocomplete_trigger_btn'),
                          borderRadius: BorderRadius.circular(7),
                          onTap: () {
                            _editorFocusNode.requestFocus();
                            _updateCompletions(manualTrigger: true);
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: c.accentSoft,
                              borderRadius: BorderRadius.circular(7),
                              border: Border.all(
                                color: c.accent.withValues(alpha: 0.35),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.auto_awesome_rounded,
                                  size: 13,
                                  color: c.accent,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  'Suggest',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: c.accent,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    }
                    final token = _activeTouchSymbols[idx - 1];
                    return InkWell(
                      borderRadius: BorderRadius.circular(7),
                      onTap: () => _insertSnippet(token),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: c.surfaceSubtle,
                          borderRadius: BorderRadius.circular(7),
                          border: Border.all(color: c.border),
                        ),
                        child: Text(
                          token.trim(),
                          style: TextStyle(
                            fontFamily: DbDeckTheme.monoFontFamily,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: c.textSecondary,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SaveQueryDialog extends StatefulWidget {
  const _SaveQueryDialog();

  @override
  State<_SaveQueryDialog> createState() => _SaveQueryDialogState();
}

class _SaveQueryDialogState extends State<_SaveQueryDialog> {
  final _titleCtrl = TextEditingController();

  @override
  void dispose() {
    _titleCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Save Query Snippet'),
      content: TextField(
        key: const Key('save_query_title_field'),
        controller: _titleCtrl,
        autofocus: true,
        decoration: const InputDecoration(
          labelText: 'Snippet Title',
          hintText: 'e.g. Monthly Active Orders (:status)',
        ),
        onSubmitted: (_) => Navigator.of(context).pop(_titleCtrl.text.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('save_query_confirm_btn'),
          onPressed: () => Navigator.of(context).pop(_titleCtrl.text.trim()),
          child: const Text('Save'),
        ),
      ],
    );
  }
}

