import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/theme/dbdeck_theme.dart';
import '../../models/workspace_models.dart';
import '../../services/code_input_formatters.dart';
import '../../services/query_syntax_highlighter.dart';

/// Slide-over Cell Inspector with Smart Type-Aware Editors (Boolean, Date/Time,
/// UUID v4 generator, Enum dropdown, live JSON validation/format) + FK Lookup & Jump.
class CellInspectorDrawer extends StatefulWidget {
  const CellInspectorDrawer({
    super.key,
    required this.selection,
    required this.onClose,
    this.onApplyEdit,
    this.enumValues = const [],
    this.foreignKey,
    this.onJumpToForeignKey,
    this.onLookupForeignKey,
    this.onOpenColumnStats,
  });

  final InspectorCellSelection selection;
  final VoidCallback onClose;
  final ValueChanged<String?>? onApplyEdit;
  final List<String> enumValues;
  final TableForeignKeyModel? foreignKey;
  final void Function(TableForeignKeyModel fk, String value)? onJumpToForeignKey;
  final Future<String?> Function(TableForeignKeyModel fk)? onLookupForeignKey;
  final VoidCallback? onOpenColumnStats;

  @override
  State<CellInspectorDrawer> createState() => _CellInspectorDrawerState();
}

class _CellInspectorDrawerState extends State<CellInspectorDrawer> {
  late QuerySyntaxTextController _editCtrl;
  bool _isEditing = false;
  bool _jsonTreeMode = true;

  @override
  void initState() {
    super.initState();
    final initialText = _formatValue(widget.selection.cell);
    _editCtrl = QuerySyntaxTextController(
      text: initialText,
      mode: QuerySyntaxMode.json,
      highlightingEnabled: _looksLikeJson(initialText),
    );
  }

  bool _looksLikeJson(String value) {
    final t = value.trim();
    return (t.startsWith('{') && t.endsWith('}')) ||
        (t.startsWith('[') && t.endsWith(']'));
  }

  @override
  void didUpdateWidget(covariant CellInspectorDrawer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selection.rowIndex != widget.selection.rowIndex ||
        oldWidget.selection.columnName != widget.selection.columnName ||
        oldWidget.selection.newRowTempId != widget.selection.newRowTempId ||
        oldWidget.selection.cell.displayText !=
            widget.selection.cell.displayText ||
        oldWidget.selection.cell.isNull != widget.selection.cell.isNull) {
      _isEditing = false;
      final nextText =
          widget.selection.cell.isNull
              ? ''
              : _formatValue(widget.selection.cell);
      _editCtrl.text = nextText;
      _editCtrl.updateConfig(highlightingEnabled: _looksLikeJson(nextText));
    }
  }

  @override
  void dispose() {
    _editCtrl.dispose();
    super.dispose();
  }

  String get _lowerType => widget.selection.columnType.toLowerCase();

  bool get _isBoolType =>
      _lowerType == 'bool' ||
      _lowerType == 'boolean' ||
      _lowerType.startsWith('tinyint(1)') ||
      widget.selection.cell.kind == 'bool';

  bool get _isDateType =>
      _lowerType == 'date' ||
      _lowerType.contains('timestamp') ||
      _lowerType.contains('datetime');

  bool get _isDateOnly => _lowerType == 'date';

  bool get _isUuidType =>
      _lowerType.contains('uuid') ||
      RegExp(
        r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
      ).hasMatch(widget.selection.cell.displayText);

  bool get _isJsonType =>
      _lowerType.contains('json') ||
      widget.selection.cell.kind == 'json' ||
      (_editCtrl.text.trim().startsWith('{') &&
          _editCtrl.text.trim().endsWith('}')) ||
      (_editCtrl.text.trim().startsWith('[') &&
          _editCtrl.text.trim().endsWith(']'));

  String? _jsonValidationError() {
    if (!_isJsonType || _editCtrl.text.trim().isEmpty) return null;
    try {
      jsonDecode(_editCtrl.text);
      return null;
    } catch (e) {
      return e.toString().replaceFirst('FormatException: ', '');
    }
  }

  String _formatValue(CellModel cell) {
    if (cell.isNull) return 'NULL';
    if (cell.kind == 'json' ||
        (cell.displayText.startsWith('{') && cell.displayText.endsWith('}')) ||
        (cell.displayText.startsWith('[') && cell.displayText.endsWith(']'))) {
      try {
        final decoded = jsonDecode(cell.displayText);
        return const JsonEncoder.withIndent('  ').convert(decoded);
      } catch (_) {}
    }
    return cell.displayText;
  }

  void _prettyPrintJson() {
    try {
      final decoded = jsonDecode(_editCtrl.text);
      setState(() {
        _editCtrl.text = const JsonEncoder.withIndent('  ').convert(decoded);
      });
    } catch (_) {}
  }

  void _minifyJson() {
    try {
      final decoded = jsonDecode(_editCtrl.text);
      setState(() {
        _editCtrl.text = jsonEncode(decoded);
      });
    } catch (_) {}
  }

  Future<void> _pickDateTime() async {
    final now = DateTime.now();
    final initial = DateTime.tryParse(_editCtrl.text.trim()) ?? now;
    final pickedDate = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(1970),
      lastDate: DateTime(2100),
    );
    if (pickedDate == null || !mounted) return;
    if (_isDateOnly) {
      setState(() {
        _editCtrl.text =
            '${pickedDate.year}-${pickedDate.month.toString().padLeft(2, "0")}-${pickedDate.day.toString().padLeft(2, "0")}';
      });
      return;
    }
    final pickedTime = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
    );
    if (!mounted) return;
    final combined = DateTime(
      pickedDate.year,
      pickedDate.month,
      pickedDate.day,
      pickedTime?.hour ?? initial.hour,
      pickedTime?.minute ?? initial.minute,
    );
    setState(() {
      _editCtrl.text = combined.toIso8601String();
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    final sel = widget.selection;
    final formatted = _formatValue(sel.cell);
    final canEdit = sel.canEdit && widget.onApplyEdit != null;
    final fk = widget.foreignKey;

    return Container(
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(left: BorderSide(color: c.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: c.border)),
            ),
            child: Row(
              children: [
                Icon(Icons.manage_search_rounded, size: 18, color: c.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        sel.columnName,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: c.textPrimary,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        '${sel.isNewRow ? "New Row" : "Row #${sel.rowIndex + 1}"} · ${sel.columnType} (${sel.cell.kind})',
                        style: TextStyle(fontSize: 11.5, color: c.textMuted),
                      ),
                    ],
                  ),
                ),
                if (widget.onOpenColumnStats != null)
                  IconButton(
                    key: const Key('inspector_col_stats_btn'),
                    tooltip: 'Column Quick Stats',
                    onPressed: widget.onOpenColumnStats,
                    icon: const Icon(Icons.insights_rounded, size: 17),
                  ),
                IconButton(
                  tooltip: 'Copy value',
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: formatted));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Copied cell value to clipboard'),
                        duration: Duration(seconds: 1),
                      ),
                    );
                  },
                  icon: const Icon(Icons.copy_rounded, size: 17),
                ),
                IconButton(
                  tooltip: 'Close inspector',
                  onPressed: widget.onClose,
                  icon: const Icon(Icons.close_rounded, size: 18),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(14),
              children: [
                if (fk != null) ...[
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: c.accentSoft.withValues(alpha: 0.6),
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(
                        color: c.accent.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.link_rounded, size: 15, color: c.accent),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                'FK → ${fk.refTable}(${fk.refColumns.join(", ")})',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: c.accent,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            if (!sel.cell.isNull &&
                                sel.cell.displayText.isNotEmpty &&
                                widget.onJumpToForeignKey != null)
                              OutlinedButton.icon(
                                key: const Key('inspector_fk_jump_btn'),
                                onPressed:
                                    () => widget.onJumpToForeignKey!(
                                      fk,
                                      sel.cell.displayText,
                                    ),
                                icon: const Icon(
                                  Icons.open_in_new_rounded,
                                  size: 14,
                                ),
                                label: Text('Jump to ${fk.refTable}'),
                                style: OutlinedButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                ),
                              ),
                            if (canEdit && widget.onLookupForeignKey != null)
                              FilledButton.tonalIcon(
                                key: const Key('inspector_fk_lookup_btn'),
                                onPressed: () async {
                                  final picked =
                                      await widget.onLookupForeignKey!(fk);
                                  if (picked != null && mounted) {
                                    widget.onApplyEdit!(picked);
                                    setState(() {
                                      _editCtrl.text = picked;
                                      _isEditing = false;
                                    });
                                  }
                                },
                                icon: const Icon(
                                  Icons.manage_search_rounded,
                                  size: 15,
                                ),
                                label: Text('Pick from ${fk.refTable}'),
                                style: FilledButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
                Row(
                  children: [
                    Text(
                      'CELL VALUE',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.6,
                        color: c.textMuted,
                      ),
                    ),
                    const Spacer(),
                    if (canEdit && !_isEditing)
                      TextButton.icon(
                        key: const Key('inspector_edit_btn'),
                        onPressed: () {
                          setState(() {
                            _isEditing = true;
                            _editCtrl.text =
                                sel.cell.isNull ? '' : formatted;
                          });
                        },
                        icon: const Icon(Icons.edit_outlined, size: 15),
                        label: const Text('Edit'),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                if (_isEditing && canEdit) ...[
                  _buildSmartEditorControls(c),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      if (_isJsonType) ...[
                        OutlinedButton(
                          onPressed: _prettyPrintJson,
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(40, 32),
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                          ),
                          child: const Text('Format JSON'),
                        ),
                        OutlinedButton(
                          onPressed: _minifyJson,
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(40, 32),
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                          ),
                          child: const Text('Minify'),
                        ),
                      ],
                      OutlinedButton(
                        onPressed: () {
                          widget.onApplyEdit!(null);
                          setState(() => _isEditing = false);
                        },
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(40, 32),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                        child: const Text('Set NULL'),
                      ),
                      FilledButton(
                        key: const Key('inspector_apply_btn'),
                        onPressed: () {
                          widget.onApplyEdit!(_editCtrl.text);
                          setState(() => _isEditing = false);
                        },
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(40, 32),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                        ),
                        child: const Text('Apply'),
                      ),
                    ],
                  ),
                ] else ...[
                  ..._buildRichReadPreview(c, sel, formatted),
                ],
                const SizedBox(height: 18),
                Text(
                  'ROW RECORD (${sel.columns.length} COLUMNS)',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.6,
                    color: c.textMuted,
                  ),
                ),
                const SizedBox(height: 8),
                for (var i = 0; i < sel.columns.length; i++)
                  Container(
                    margin: const EdgeInsets.only(bottom: 6),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color:
                          sel.columns[i].name == sel.columnName
                              ? c.accentSoft
                              : c.surfaceSubtle,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                sel.columns[i].name,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: c.textPrimary,
                                ),
                              ),
                            ),
                            Text(
                              sel.columns[i].dataType,
                              style: TextStyle(
                                fontSize: 10.5,
                                color: c.textMuted,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          i < sel.fullRow.length
                              ? sel.fullRow[i].displayText
                              : '',
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: DbDeckTheme.monoFontFamily,
                            fontSize: 12,
                            color:
                                (i < sel.fullRow.length &&
                                        sel.fullRow[i].isNull)
                                    ? c.nullBadgeText
                                    : c.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSmartEditorControls(DbDeckColors c) {
    final jsonErr = _jsonValidationError();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. Boolean 1-tap toggle
        if (_isBoolType) ...[
          Wrap(
            spacing: 6,
            children: [
              ChoiceChip(
                key: const Key('inspector_bool_true'),
                label: const Text('true'),
                selected:
                    _editCtrl.text.trim().toLowerCase() == 'true' ||
                    _editCtrl.text.trim() == '1',
                onSelected: (_) => setState(() => _editCtrl.text = 'true'),
              ),
              ChoiceChip(
                key: const Key('inspector_bool_false'),
                label: const Text('false'),
                selected:
                    _editCtrl.text.trim().toLowerCase() == 'false' ||
                    _editCtrl.text.trim() == '0',
                onSelected: (_) => setState(() => _editCtrl.text = 'false'),
              ),
            ],
          ),
          const SizedBox(height: 8),
        ],
        // 2. Enum dropdown
        if (widget.enumValues.isNotEmpty) ...[
          DropdownButtonFormField<String>(
            key: const Key('inspector_enum_dropdown'),
            value:
                widget.enumValues.contains(_editCtrl.text)
                    ? _editCtrl.text
                    : null,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Pick ENUM value',
              isDense: true,
            ),
            items:
                widget.enumValues
                    .map((v) => DropdownMenuItem(value: v, child: Text(v)))
                    .toList(),
            onChanged: (v) {
              if (v != null) setState(() => _editCtrl.text = v);
            },
          ),
          const SizedBox(height: 8),
        ],
        // 3. Date / Timestamp picker + Set NOW()
        if (_isDateType) ...[
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              OutlinedButton.icon(
                key: const Key('inspector_date_picker_btn'),
                onPressed: _pickDateTime,
                icon: const Icon(Icons.calendar_today_rounded, size: 14),
                label: Text(_isDateOnly ? 'Pick Date' : 'Pick Date/Time'),
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
              ),
              FilledButton.tonalIcon(
                key: const Key('inspector_set_now_btn'),
                onPressed: () {
                  final now = DateTime.now().toUtc();
                  setState(() {
                    _editCtrl.text =
                        _isDateOnly
                            ? '${now.year}-${now.month.toString().padLeft(2, "0")}-${now.day.toString().padLeft(2, "0")}'
                            : now.toIso8601String();
                  });
                },
                icon: const Icon(Icons.schedule_rounded, size: 14),
                label: const Text('Set NOW()'),
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
        ],
        // 4. UUID v4 generator
        if (_isUuidType) ...[
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.tonalIcon(
              key: const Key('inspector_gen_uuid_btn'),
              onPressed: () => setState(() => _editCtrl.text = generateUuidV4()),
              icon: const Icon(Icons.auto_awesome_rounded, size: 14),
              label: const Text('Generate UUID v4'),
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
        // Main editable text field (always available for precision editing)
        TextField(
          key: const Key('inspector_edit_field'),
          controller: _editCtrl,
          autocorrect: false,
          enableSuggestions: false,
          smartQuotesType: SmartQuotesType.disabled,
          smartDashesType: SmartDashesType.disabled,
          inputFormatters:
              _isJsonType
                  ? const [
                    CodeSmartPunctuationFormatter(normalizeSmartDashes: false),
                  ]
                  : null,
          maxLines: _isJsonType ? 9 : 5,
          minLines: _isJsonType ? 4 : 2,
          onChanged: (_) => setState(() {}),
          style: TextStyle(
            fontFamily: DbDeckTheme.monoFontFamily,
            fontSize: 12.5,
            height: 1.5,
            color: c.textPrimary,
          ),
          decoration: const InputDecoration(
            hintText: 'Enter value (or tap Set NULL)...',
          ),
        ),
        // 5. Live JSON syntax validation indicator
        if (_isJsonType && _editCtrl.text.trim().isNotEmpty) ...[
          const SizedBox(height: 6),
          Row(
            children: [
              Icon(
                jsonErr == null
                    ? Icons.check_circle_outline_rounded
                    : Icons.error_outline_rounded,
                size: 14,
                color: jsonErr == null ? c.success : c.danger,
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  jsonErr == null ? 'Valid JSON' : 'Invalid JSON: $jsonErr',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: jsonErr == null ? c.success : c.danger,
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  List<Widget> _buildRichReadPreview(
    DbDeckColors c,
    InspectorCellSelection sel,
    String formatted,
  ) {
    final raw = sel.cell.isNull ? '' : sel.cell.displayText.trim();
    final widgets = <Widget>[];

    // 1. Auto-decode JWT token (eyJ...header.payload.signature)
    final jwt = _tryDecodeJwt(raw);
    if (jwt != null) {
      final exp = jwt.payload['exp'];
      DateTime? expDt;
      if (exp is num) {
        expDt = DateTime.fromMillisecondsSinceEpoch(
          exp.toInt() * 1000,
          isUtc: true,
        );
      }
      final isExpired = expDt != null && expDt.isBefore(DateTime.now().toUtc());
      widgets.add(
        Container(
          key: const Key('inspector_jwt_card'),
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: c.surfaceSubtle,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: c.accent.withValues(alpha: 0.35)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.vpn_key_outlined, size: 15, color: c.accent),
                  const SizedBox(width: 6),
                  Text(
                    'JWT DECODED',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: c.accent,
                    ),
                  ),
                  const Spacer(),
                  if (expDt != null)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: isExpired ? c.dangerSoft : c.successSoft,
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Text(
                        isExpired ? 'EXPIRED' : 'VALID',
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                          color: isExpired ? c.danger : c.success,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              SelectableText(
                const JsonEncoder.withIndent('  ').convert(jwt.payload),
                style: TextStyle(
                  fontFamily: DbDeckTheme.monoFontFamily,
                  fontSize: 11.5,
                  height: 1.4,
                  color: c.textPrimary,
                ),
              ),
            ],
          ),
        ),
      );
    }

    // 2. Relative Date / Unix Epoch viewer
    final parsedDt = _tryParseDateTimeOrEpoch(raw);
    if (parsedDt != null) {
      widgets.add(
        Container(
          key: const Key('inspector_date_card'),
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: c.surfaceSubtle,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: c.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.schedule_rounded, size: 14, color: c.accent),
                  const SizedBox(width: 6),
                  Text(
                    _relativeTimeLabel(parsedDt),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: c.accent,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'Local: ${parsedDt.toLocal().toIso8601String()}',
                style: TextStyle(
                  fontFamily: DbDeckTheme.monoFontFamily,
                  fontSize: 11,
                  color: c.textSecondary,
                ),
              ),
              Text(
                'UTC:   ${parsedDt.toUtc().toIso8601String()}',
                style: TextStyle(
                  fontFamily: DbDeckTheme.monoFontFamily,
                  fontSize: 11,
                  color: c.textMuted,
                ),
              ),
            ],
          ),
        ),
      );
    }

    // 3. Collapsible JSON Tree Viewer vs Raw
    dynamic decodedJson;
    if (!sel.cell.isNull &&
        ((raw.startsWith('{') && raw.endsWith('}')) ||
            (raw.startsWith('[') && raw.endsWith(']')))) {
      try {
        decodedJson = jsonDecode(raw);
      } catch (_) {}
    }

    if (decodedJson != null) {
      widgets.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              ChoiceChip(
                key: const Key('inspector_json_tree_chip'),
                label: const Text('JSON Tree'),
                selected: _jsonTreeMode,
                visualDensity: VisualDensity.compact,
                onSelected: (_) => setState(() => _jsonTreeMode = true),
              ),
              ChoiceChip(
                key: const Key('inspector_json_raw_chip'),
                label: const Text('Raw JSON'),
                selected: !_jsonTreeMode,
                visualDensity: VisualDensity.compact,
                onSelected: (_) => setState(() => _jsonTreeMode = false),
              ),
            ],
          ),
        ),
      );
      if (_jsonTreeMode) {
        widgets.add(
          Container(
            key: const Key('inspector_json_tree_view'),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: c.editorBg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: c.border),
            ),
            child: _JsonTreeNode(nodeKey: 'root', value: decodedJson),
          ),
        );
        return widgets;
      }
    }

    widgets.add(
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: c.editorBg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: c.border),
        ),
        child: SelectableText(
          formatted,
          style: TextStyle(
            fontFamily: DbDeckTheme.monoFontFamily,
            fontSize: 12.5,
            height: 1.5,
            color: sel.cell.isNull ? c.nullBadgeText : c.textPrimary,
          ),
        ),
      ),
    );
    return widgets;
  }

  ({Map<String, dynamic> header, Map<String, dynamic> payload})? _tryDecodeJwt(
    String raw,
  ) {
    if (!raw.startsWith('eyJ')) return null;
    final parts = raw.split('.');
    if (parts.length != 3) return null;
    try {
      Map<String, dynamic> decodePart(String seg) {
        final normalized = base64Url.normalize(seg);
        final text = utf8.decode(base64Url.decode(normalized));
        final obj = jsonDecode(text);
        if (obj is Map<String, dynamic>) return obj;
        throw const FormatException('not a JSON object');
      }

      return (header: decodePart(parts[0]), payload: decodePart(parts[1]));
    } catch (_) {
      return null;
    }
  }

  DateTime? _tryParseDateTimeOrEpoch(String raw) {
    if (raw.isEmpty) return null;
    if (RegExp(r'^\d{4}-\d{2}-\d{2}').hasMatch(raw)) {
      return DateTime.tryParse(raw);
    }
    if (RegExp(r'^\d{10}$').hasMatch(raw)) {
      final secs = int.tryParse(raw);
      if (secs != null && secs > 946684800 && secs < 4102444800) {
        return DateTime.fromMillisecondsSinceEpoch(secs * 1000, isUtc: true);
      }
    }
    if (RegExp(r'^\d{13}$').hasMatch(raw)) {
      final ms = int.tryParse(raw);
      if (ms != null && ms > 946684800000 && ms < 4102444800000) {
        return DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
      }
    }
    return null;
  }

  String _relativeTimeLabel(DateTime dt) {
    final diff = DateTime.now().difference(dt.toLocal());
    final abs = diff.abs();
    final future = diff.isNegative;
    String unit;
    if (abs.inSeconds < 60) {
      unit = '${abs.inSeconds}s';
    } else if (abs.inMinutes < 60) {
      unit = '${abs.inMinutes}m';
    } else if (abs.inHours < 48) {
      unit = '${abs.inHours}h';
    } else {
      unit = '${abs.inDays}d';
    }
    return future ? 'in $unit' : '$unit ago';
  }
}

class _JsonTreeNode extends StatefulWidget {
  const _JsonTreeNode({
    required this.nodeKey,
    required this.value,
    this.depth = 0,
  });

  final String nodeKey;
  final dynamic value;
  final int depth;

  @override
  State<_JsonTreeNode> createState() => _JsonTreeNodeState();
}

class _JsonTreeNodeState extends State<_JsonTreeNode> {
  late bool _expanded;

  @override
  void initState() {
    super.initState();
    _expanded = widget.depth < 2;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    final val = widget.value;

    if (val is Map) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: EdgeInsets.only(left: widget.depth * 12.0, top: 2, bottom: 2),
              child: Row(
                children: [
                  Icon(
                    _expanded
                        ? Icons.expand_more_rounded
                        : Icons.chevron_right_rounded,
                    size: 15,
                    color: c.textMuted,
                  ),
                  const SizedBox(width: 2),
                  Text(
                    '${widget.nodeKey}: ',
                    style: TextStyle(
                      fontFamily: DbDeckTheme.monoFontFamily,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: c.accent,
                    ),
                  ),
                  Text(
                    '{${val.length}}',
                    style: TextStyle(
                      fontFamily: DbDeckTheme.monoFontFamily,
                      fontSize: 11.5,
                      color: c.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_expanded)
            for (final entry in val.entries)
              _JsonTreeNode(
                nodeKey: entry.key.toString(),
                value: entry.value,
                depth: widget.depth + 1,
              ),
        ],
      );
    }

    if (val is List) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: EdgeInsets.only(left: widget.depth * 12.0, top: 2, bottom: 2),
              child: Row(
                children: [
                  Icon(
                    _expanded
                        ? Icons.expand_more_rounded
                        : Icons.chevron_right_rounded,
                    size: 15,
                    color: c.textMuted,
                  ),
                  const SizedBox(width: 2),
                  Text(
                    '${widget.nodeKey}: ',
                    style: TextStyle(
                      fontFamily: DbDeckTheme.monoFontFamily,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: c.accent,
                    ),
                  ),
                  Text(
                    '[${val.length}]',
                    style: TextStyle(
                      fontFamily: DbDeckTheme.monoFontFamily,
                      fontSize: 11.5,
                      color: c.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_expanded)
            for (var i = 0; i < val.length; i++)
              _JsonTreeNode(
                nodeKey: '[$i]',
                value: val[i],
                depth: widget.depth + 1,
              ),
        ],
      );
    }

    final valColor =
        val == null
            ? c.nullBadgeText
            : (val is num
                ? c.warning
                : (val is bool ? c.accent : c.success));
    return Padding(
      padding: EdgeInsets.only(
        left: widget.depth * 12.0 + 16,
        top: 2,
        bottom: 2,
      ),
      child: RichText(
        text: TextSpan(
          style: const TextStyle(
            fontFamily: DbDeckTheme.monoFontFamily,
            fontSize: 12,
          ),
          children: [
            TextSpan(
              text: '${widget.nodeKey}: ',
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: c.textSecondary,
              ),
            ),
            TextSpan(
              text: val is String ? '"$val"' : '$val',
              style: TextStyle(color: valColor),
            ),
          ],
        ),
      ),
    );
  }
}
