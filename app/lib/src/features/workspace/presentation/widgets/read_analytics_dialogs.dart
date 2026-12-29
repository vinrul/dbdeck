import 'dart:convert';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/theme/dbdeck_theme.dart';
import '../../models/workspace_models.dart';

/// Visual EXPLAIN Query Plan modal highlighting Full Table Scans vs Index Scans.
class ExplainPlanDialog extends StatefulWidget {
  const ExplainPlanDialog({super.key, required this.onLoadPlan});

  final Future<ExplainPlanReportModel> Function() onLoadPlan;

  @override
  State<ExplainPlanDialog> createState() => _ExplainPlanDialogState();
}

class _ExplainPlanDialogState extends State<ExplainPlanDialog> {
  ExplainPlanReportModel? _report;
  String? _error;
  bool _loading = true;
  bool _showRaw = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rep = await widget.onLoadPlan();
      if (!mounted) return;
      setState(() {
        _report = rep;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    final rep = _report;

    return Dialog(
      backgroundColor: c.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: c.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 660, maxHeight: 620),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.account_tree_outlined, color: c.accent, size: 21),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Visual Query Plan (EXPLAIN)',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (rep != null)
                    TextButton.icon(
                      onPressed: () => setState(() => _showRaw = !_showRaw),
                      icon: Icon(
                        _showRaw
                            ? Icons.view_agenda_outlined
                            : Icons.code_rounded,
                        size: 16,
                      ),
                      label: Text(_showRaw ? 'Visual Cards' : 'Raw Plan'),
                    ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, size: 19),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Expanded(
                child:
                    _loading
                        ? const Center(child: CircularProgressIndicator())
                        : _error != null
                        ? Center(
                          child: Text(
                            _error!,
                            style: TextStyle(color: c.danger),
                          ),
                        )
                        : rep == null
                        ? const SizedBox.shrink()
                        : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Container(
                              key: const Key('explain_summary_banner'),
                              padding: const EdgeInsets.all(11),
                              decoration: BoxDecoration(
                                color:
                                    rep.hasFullScan
                                        ? c.warningSoft
                                        : c.successSoft,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: (rep.hasFullScan
                                          ? c.warning
                                          : c.success)
                                      .withValues(alpha: 0.4),
                                ),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    rep.hasFullScan
                                        ? Icons.warning_amber_rounded
                                        : Icons.verified_outlined,
                                    size: 18,
                                    color:
                                        rep.hasFullScan ? c.warning : c.success,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      rep.hasFullScan
                                          ? 'Full Table / Sequential Scan detected · Consider adding an index for large tables (${rep.elapsedMs}ms)'
                                          : 'Plan uses indexed or lightweight access (${rep.steps.length} step(s) · ${rep.elapsedMs}ms)',
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                        color:
                                            rep.hasFullScan
                                                ? c.warning
                                                : c.success,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 12),
                            Expanded(
                              child:
                                  _showRaw
                                      ? Container(
                                        padding: const EdgeInsets.all(12),
                                        decoration: BoxDecoration(
                                          color: c.editorBg,
                                          borderRadius: BorderRadius.circular(
                                            10,
                                          ),
                                          border: Border.all(color: c.border),
                                        ),
                                        child: SingleChildScrollView(
                                          child: SelectableText(
                                            rep.rawPlan,
                                            style: TextStyle(
                                              fontFamily:
                                                  DbDeckTheme.monoFontFamily,
                                              fontSize: 12,
                                              height: 1.5,
                                              color: c.textPrimary,
                                            ),
                                          ),
                                        ),
                                      )
                                      : ListView.separated(
                                        itemCount: rep.steps.length,
                                        separatorBuilder:
                                            (_, __) => const SizedBox(height: 8),
                                        itemBuilder: (ctx, idx) {
                                          final step = rep.steps[idx];
                                          final color =
                                              step.isFullScan
                                                  ? c.warning
                                                  : (step.isIndexScan
                                                      ? c.success
                                                      : c.accent);
                                          final bg =
                                              step.isFullScan
                                                  ? c.warningSoft
                                                  : (step.isIndexScan
                                                      ? c.successSoft
                                                      : c.accentSoft);
                                          return Container(
                                            padding: const EdgeInsets.all(11),
                                            decoration: BoxDecoration(
                                              color: c.surfaceSubtle,
                                              borderRadius:
                                                  BorderRadius.circular(10),
                                              border: Border.all(
                                                color:
                                                    step.isFullScan
                                                        ? c.warning.withValues(
                                                          alpha: 0.45,
                                                        )
                                                        : c.border,
                                              ),
                                            ),
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Row(
                                                  children: [
                                                    Container(
                                                      padding:
                                                          const EdgeInsets.symmetric(
                                                            horizontal: 7,
                                                            vertical: 2,
                                                          ),
                                                      decoration: BoxDecoration(
                                                        color: bg,
                                                        borderRadius:
                                                            BorderRadius.circular(
                                                              5,
                                                            ),
                                                      ),
                                                      child: Text(
                                                        step.label,
                                                        style: TextStyle(
                                                          fontSize: 10.5,
                                                          fontWeight:
                                                              FontWeight.w700,
                                                          color: color,
                                                        ),
                                                      ),
                                                    ),
                                                    if (step.estimatedRows !=
                                                        null) ...[
                                                      const SizedBox(width: 8),
                                                      Text(
                                                        '~${step.estimatedRows} rows',
                                                        style: TextStyle(
                                                          fontFamily:
                                                              DbDeckTheme
                                                                  .monoFontFamily,
                                                          fontSize: 11,
                                                          color: c.textMuted,
                                                        ),
                                                      ),
                                                    ],
                                                  ],
                                                ),
                                                const SizedBox(height: 6),
                                                SelectableText(
                                                  step.detail,
                                                  style: TextStyle(
                                                    fontFamily:
                                                        DbDeckTheme
                                                            .monoFontFamily,
                                                    fontSize: 12,
                                                    color: c.textPrimary,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          );
                                        },
                                      ),
                            ),
                          ],
                        ),
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (rep != null)
                    OutlinedButton.icon(
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: rep.rawPlan));
                      },
                      icon: const Icon(Icons.copy_rounded, size: 15),
                      label: const Text('Copy Plan'),
                    ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Close'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 1-Tap Column Quick Stats & Profiling dialog.
class ColumnStatsDialog extends StatefulWidget {
  const ColumnStatsDialog({
    super.key,
    required this.tableName,
    required this.columnName,
    required this.onLoadStats,
  });

  final String tableName;
  final String columnName;
  final Future<ColumnStatsReportModel> Function() onLoadStats;

  @override
  State<ColumnStatsDialog> createState() => _ColumnStatsDialogState();
}

class _ColumnStatsDialogState extends State<ColumnStatsDialog> {
  ColumnStatsReportModel? _stats;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await widget.onLoadStats();
      if (!mounted) return;
      setState(() {
        _stats = res;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    final s = _stats;
    final nullPct =
        (s != null && s.totalRows > 0)
            ? ((s.nullRows / s.totalRows) * 100).toStringAsFixed(1)
            : '0.0';

    return Dialog(
      backgroundColor: c.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: c.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 540, maxHeight: 580),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.insights_rounded, color: c.accent, size: 21),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Column Stats — ${widget.tableName}.${widget.columnName}',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, size: 19),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Expanded(
                child:
                    _loading
                        ? const Center(child: CircularProgressIndicator())
                        : _error != null
                        ? Center(
                          child: Text(
                            _error!,
                            style: TextStyle(color: c.danger),
                          ),
                        )
                        : s == null
                        ? const SizedBox.shrink()
                        : SingleChildScrollView(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  _kpi(c, 'TOTAL ROWS', '${s.totalRows}'),
                                  _kpi(c, 'NON-NULL', '${s.nonNullRows}'),
                                  _kpi(
                                    c,
                                    'NULLS',
                                    '${s.nullRows} ($nullPct%)',
                                  ),
                                  _kpi(c, 'DISTINCT', '${s.distinctCount}'),
                                ],
                              ),
                              const SizedBox(height: 12),
                              Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: c.surfaceSubtle,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: c.border),
                                ),
                                child: Column(
                                  children: [
                                    _statRow(c, 'Minimum', s.minValue ?? '—'),
                                    Divider(height: 14, color: c.border),
                                    _statRow(c, 'Maximum', s.maxValue ?? '—'),
                                    if (s.avgValue != null) ...[
                                      Divider(height: 14, color: c.border),
                                      _statRow(c, 'Average', s.avgValue!),
                                    ],
                                  ],
                                ),
                              ),
                              const SizedBox(height: 14),
                              Text(
                                'TOP ${s.topValues.length} MOST FREQUENT VALUES',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.6,
                                  color: c.textMuted,
                                ),
                              ),
                              const SizedBox(height: 8),
                              if (s.topValues.isEmpty)
                                Text(
                                  'No non-null values found.',
                                  style: TextStyle(color: c.textMuted),
                                )
                              else
                                for (final tv in s.topValues) ...[
                                  Builder(
                                    builder: (_) {
                                      final maxCount = math.max(
                                        1,
                                        s.topValues.first.count,
                                      );
                                      final ratio = tv.count / maxCount;
                                      return Padding(
                                        padding: const EdgeInsets.only(
                                          bottom: 8,
                                        ),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                Expanded(
                                                  child: Text(
                                                    tv.value,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: const TextStyle(
                                                      fontFamily:
                                                          DbDeckTheme
                                                              .monoFontFamily,
                                                      fontSize: 12,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                    ),
                                                  ),
                                                ),
                                                const SizedBox(width: 8),
                                                Text(
                                                  '${tv.count}',
                                                  style: TextStyle(
                                                    fontFamily:
                                                        DbDeckTheme
                                                            .monoFontFamily,
                                                    fontSize: 11.5,
                                                    color: c.accent,
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 4),
                                            ClipRRect(
                                              borderRadius:
                                                  BorderRadius.circular(4),
                                              child: LinearProgressIndicator(
                                                value: ratio.clamp(0.02, 1.0),
                                                minHeight: 7,
                                                backgroundColor: c.surfaceSubtle,
                                                valueColor:
                                                    AlwaysStoppedAnimation(
                                                      c.accent,
                                                    ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      );
                                    },
                                  ),
                                ],
                            ],
                          ),
                        ),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Close'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _kpi(DbDeckColors c, String label, String value) {
    return Container(
      width: 116,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: c.surfaceSubtle,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: c.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w700,
              color: c.textMuted,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: DbDeckTheme.monoFontFamily,
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: c.textPrimary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _statRow(DbDeckColors c, String label, String value) {
    return Row(
      children: [
        SizedBox(
          width: 90,
          child: Text(
            label,
            style: TextStyle(fontSize: 12, color: c.textMuted),
          ),
        ),
        Expanded(
          child: SelectableText(
            value,
            style: const TextStyle(
              fontFamily: DbDeckTheme.monoFontFamily,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}

/// Export ANY custom query result (JOIN / GROUP BY / Table) to CSV, JSON, or Markdown Table.
class ExportQueryResultDialog extends StatefulWidget {
  const ExportQueryResultDialog({
    super.key,
    required this.title,
    required this.result,
  });

  final String title;
  final QueryResultModel result;

  @override
  State<ExportQueryResultDialog> createState() =>
      _ExportQueryResultDialogState();
}

class _ExportQueryResultDialogState extends State<ExportQueryResultDialog> {
  String _format = 'csv';
  String? _status;

  String _render() {
    final cols = widget.result.columns;
    final rows = widget.result.rows;

    if (_format == 'json') {
      final arr = <Map<String, dynamic>>[];
      for (final row in rows) {
        final map = <String, dynamic>{};
        for (var i = 0; i < cols.length && i < row.length; i++) {
          map[cols[i].name] = row[i].isNull ? null : row[i].displayText;
        }
        arr.add(map);
      }
      return const JsonEncoder.withIndent('  ').convert(arr);
    }

    if (_format == 'markdown') {
      String escMd(String s) =>
          s.replaceAll('|', r'\|').replaceAll('\n', ' ').replaceAll('\r', '');
      final buf = StringBuffer();
      buf.writeln('| ${cols.map((c) => escMd(c.name)).join(' | ')} |');
      buf.writeln('| ${cols.map((_) => '---').join(' | ')} |');
      for (final row in rows) {
        final cells = List.generate(
          cols.length,
          (i) =>
              i < row.length
                  ? (row[i].isNull ? '*NULL*' : escMd(row[i].displayText))
                  : '',
        );
        buf.writeln('| ${cells.join(' | ')} |');
      }
      return buf.toString();
    }

    // CSV
    String escCsv(String s) =>
        (s.contains(',') || s.contains('"') || s.contains('\n'))
            ? '"${s.replaceAll('"', '""')}"'
            : s;
    final buf = StringBuffer();
    buf.writeln(cols.map((c) => escCsv(c.name)).join(','));
    for (final row in rows) {
      buf.writeln(
        List.generate(
          cols.length,
          (i) =>
              i < row.length && !row[i].isNull
                  ? escCsv(row[i].displayText)
                  : '',
        ).join(','),
      );
    }
    return buf.toString();
  }

  Future<void> _saveFile(String content) async {
    final ext =
        _format == 'markdown' ? 'md' : (_format == 'json' ? 'json' : 'csv');
    final savedUri = await FilePicker.saveFile(
      dialogTitle: 'Export Query Result',
      fileName: 'query_result.$ext',
      bytes: Uint8List.fromList(utf8.encode(content)),
    );
    if (savedUri != null) {
      final path =
          savedUri.scheme == 'file'
              ? savedUri.toFilePath()
              : savedUri.toString();
      if (mounted) setState(() => _status = 'Saved to $path');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    final content = _render();

    return AlertDialog(
      backgroundColor: c.surface,
      title: Text(
        'Export Result (${widget.result.rows.length} rows)',
      ),
      content: SizedBox(
        width: 560,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 8,
              children: [
                ChoiceChip(
                  key: const Key('export_res_csv'),
                  label: const Text('CSV (.csv)'),
                  selected: _format == 'csv',
                  onSelected: (_) => setState(() => _format = 'csv'),
                ),
                ChoiceChip(
                  key: const Key('export_res_json'),
                  label: const Text('JSON (.json)'),
                  selected: _format == 'json',
                  onSelected: (_) => setState(() => _format = 'json'),
                ),
                ChoiceChip(
                  key: const Key('export_res_markdown'),
                  label: const Text('Markdown (.md)'),
                  selected: _format == 'markdown',
                  onSelected: (_) => setState(() => _format = 'markdown'),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (_status != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  _status!,
                  style: TextStyle(fontSize: 12, color: c.success),
                ),
              ),
            Container(
              height: 220,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: c.editorBg,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: c.border),
              ),
              child: SingleChildScrollView(
                child: SelectableText(
                  key: const Key('export_res_preview'),
                  content.length > 4000 ? content.substring(0, 4000) : content,
                  style: TextStyle(
                    fontFamily: DbDeckTheme.monoFontFamily,
                    fontSize: 11.5,
                    color: c.textPrimary,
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
          child: const Text('Close'),
        ),
        OutlinedButton.icon(
          onPressed: () {
            Clipboard.setData(ClipboardData(text: content));
            setState(() => _status = 'Copied to clipboard');
          },
          icon: const Icon(Icons.copy_rounded, size: 15),
          label: const Text('Copy'),
        ),
        FilledButton.icon(
          onPressed: () => _saveFile(content),
          icon: const Icon(Icons.save_alt_rounded, size: 15),
          label: const Text('Save File'),
        ),
      ],
    );
  }
}

/// Session Query Execution History dialog with 1-tap Load or Re-run.
class QueryHistoryDialog extends StatefulWidget {
  const QueryHistoryDialog({
    super.key,
    required this.entries,
    required this.onLoadSql,
    required this.onRunSql,
    required this.onClear,
  });

  final List<QueryHistoryEntry> entries;
  final ValueChanged<String> onLoadSql;
  final ValueChanged<String> onRunSql;
  final VoidCallback onClear;

  @override
  State<QueryHistoryDialog> createState() => _QueryHistoryDialogState();
}

class _QueryHistoryDialogState extends State<QueryHistoryDialog> {
  String _filter = '';
  bool _errorsOnly = false;

  String _formatTimestamp(DateTime dt) {
    final local = dt.toLocal();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    final now = DateTime.now();
    if (local.year == now.year &&
        local.month == now.month &&
        local.day == now.day) {
      return '$hh:$mm';
    }
    final mo = local.month.toString().padLeft(2, '0');
    final dy = local.day.toString().padLeft(2, '0');
    return '$mo-$dy $hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    final q = _filter.trim().toLowerCase();
    final filtered =
        widget.entries.where((e) {
          if (_errorsOnly && e.error == null) return false;
          if (q.isEmpty) return true;
          return e.sql.toLowerCase().contains(q) ||
              (e.connectionName?.toLowerCase().contains(q) ?? false) ||
              (e.engineName?.toLowerCase().contains(q) ?? false) ||
              (e.error?.toLowerCase().contains(q) ?? false);
        }).toList();

    return Dialog(
      backgroundColor: c.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: c.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 660, maxHeight: 560),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.history_rounded, color: c.accent, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Query History (${widget.entries.length})',
                      style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (widget.entries.isNotEmpty)
                    TextButton(
                      onPressed: () {
                        widget.onClear();
                        Navigator.of(context).pop();
                      },
                      child: Text('Clear', style: TextStyle(color: c.danger)),
                    ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, size: 18),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('query_history_search_field'),
                      onChanged: (v) => setState(() => _filter = v),
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search_rounded, size: 17),
                        hintText: 'Filter by SQL, connection, or engine...',
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilterChip(
                    key: const Key('query_history_errors_only_chip'),
                    label: const Text('Errors', style: TextStyle(fontSize: 12)),
                    selected: _errorsOnly,
                    onSelected: (v) => setState(() => _errorsOnly = v),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Expanded(
                child:
                    filtered.isEmpty
                        ? Center(
                          child: Text(
                            widget.entries.isEmpty
                                ? 'No queries recorded yet.'
                                : 'No matching queries found.',
                            style: TextStyle(color: c.textMuted),
                          ),
                        )
                        : ListView.separated(
                          itemCount: filtered.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 8),
                          itemBuilder: (ctx, idx) {
                            final item = filtered[idx];
                            final isErr = item.error != null;
                            return Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: c.surfaceSubtle,
                                borderRadius: BorderRadius.circular(9),
                                border: Border.all(
                                  color:
                                      isErr
                                          ? c.danger.withValues(alpha: 0.4)
                                          : c.border,
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color:
                                              isErr
                                                  ? c.dangerSoft
                                                  : c.successSoft,
                                          borderRadius: BorderRadius.circular(
                                            5,
                                          ),
                                        ),
                                        child: Text(
                                          isErr
                                              ? 'ERROR'
                                              : '${item.rowCount ?? 0} rows · ${item.elapsedMs}ms',
                                          style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w700,
                                            color:
                                                isErr ? c.danger : c.success,
                                          ),
                                        ),
                                      ),
                                      if (item.engineName != null ||
                                          item.connectionName != null) ...[
                                        const SizedBox(width: 6),
                                        Flexible(
                                          child: Text(
                                            [
                                              if (item.engineName != null)
                                                item.engineName!,
                                              if (item.connectionName != null)
                                                item.connectionName!,
                                            ].join(' · '),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 10.5,
                                              color: c.textMuted,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                        ),
                                      ],
                                      const SizedBox(width: 6),
                                      Text(
                                        _formatTimestamp(item.timestamp),
                                        style: TextStyle(
                                          fontFamily:
                                              DbDeckTheme.monoFontFamily,
                                          fontSize: 10,
                                          color: c.textMuted,
                                        ),
                                      ),
                                      const Spacer(),
                                      TextButton(
                                        onPressed: () {
                                          Navigator.of(context).pop();
                                          widget.onLoadSql(item.sql);
                                        },
                                        child: const Text('Load'),
                                      ),
                                      FilledButton.tonalIcon(
                                        onPressed: () {
                                          Navigator.of(context).pop();
                                          widget.onRunSql(item.sql);
                                        },
                                        icon: const Icon(
                                          Icons.play_arrow_rounded,
                                          size: 15,
                                        ),
                                        label: const Text('Re-run'),
                                        style: FilledButton.styleFrom(
                                          visualDensity: VisualDensity.compact,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  SelectableText(
                                    item.sql,
                                    maxLines: 3,
                                    style: const TextStyle(
                                      fontFamily: DbDeckTheme.monoFontFamily,
                                      fontSize: 11.5,
                                    ),
                                  ),
                                  if (item.error != null &&
                                      item.error!.trim().isNotEmpty) ...[
                                    const SizedBox(height: 4),
                                    Text(
                                      item.error!,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: c.danger,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            );
                          },
                        ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Pin / Freeze Columns & Show/Hide Columns manager dialog.
class ColumnVisibilityDialog extends StatefulWidget {
  const ColumnVisibilityDialog({
    super.key,
    required this.columns,
    required this.pinnedColumns,
    required this.hiddenColumns,
    required this.onTogglePin,
    required this.onToggleHide,
    required this.onReset,
  });

  final List<ColumnModel> columns;
  final List<String> pinnedColumns;
  final Set<String> hiddenColumns;
  final ValueChanged<String> onTogglePin;
  final ValueChanged<String> onToggleHide;
  final VoidCallback onReset;

  @override
  State<ColumnVisibilityDialog> createState() => _ColumnVisibilityDialogState();
}

class _ColumnVisibilityDialogState extends State<ColumnVisibilityDialog> {
  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    return AlertDialog(
      backgroundColor: c.surface,
      title: Row(
        children: [
          Icon(Icons.view_column_outlined, color: c.accent, size: 20),
          const SizedBox(width: 8),
          const Expanded(child: Text('Pin & Show/Hide Columns')),
        ],
      ),
      content: SizedBox(
        width: 440,
        height: 400,
        child: ListView.separated(
          itemCount: widget.columns.length,
          separatorBuilder: (_, __) => Divider(height: 1, color: c.border),
          itemBuilder: (ctx, idx) {
            final col = widget.columns[idx];
            final isPinned = widget.pinnedColumns.contains(col.name);
            final isHidden = widget.hiddenColumns.contains(col.name);
            return ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Checkbox(
                key: Key('col_vis_hide_${col.name}'),
                value: !isHidden,
                onChanged: (_) {
                  widget.onToggleHide(col.name);
                  setState(() {});
                },
              ),
              title: Text(
                col.name,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: isHidden ? c.textMuted : c.textPrimary,
                  decoration: isHidden ? TextDecoration.lineThrough : null,
                ),
              ),
              subtitle: Text(
                col.dataType,
                style: TextStyle(
                  fontFamily: DbDeckTheme.monoFontFamily,
                  fontSize: 11,
                  color: c.textMuted,
                ),
              ),
              trailing: IconButton(
                key: Key('col_vis_pin_${col.name}'),
                tooltip: isPinned ? 'Unpin column' : 'Pin column to left',
                onPressed: () {
                  widget.onTogglePin(col.name);
                  setState(() {});
                },
                icon: Icon(
                  isPinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                  size: 18,
                  color: isPinned ? c.accent : c.textMuted,
                ),
              ),
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            widget.onReset();
            setState(() {});
          },
          child: const Text('Reset All'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Done'),
        ),
      ],
    );
  }
}

/// Read-Only Server Health, Table Sizes & Running Queries Monitor.
class ServerMonitorDialog extends StatefulWidget {
  const ServerMonitorDialog({super.key, required this.onLoadMonitor});

  final Future<ServerMonitorReportModel> Function() onLoadMonitor;

  @override
  State<ServerMonitorDialog> createState() => _ServerMonitorDialogState();
}

class _ServerMonitorDialogState extends State<ServerMonitorDialog> {
  ServerMonitorReportModel? _report;
  String? _error;
  bool _loading = true;
  String _tab = 'sizes';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rep = await widget.onLoadMonitor();
      if (!mounted) return;
      setState(() {
        _report = rep;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  String _fmtBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    final rep = _report;

    return Dialog(
      backgroundColor: c.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: c.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680, maxHeight: 600),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.monitor_heart_outlined, color: c.accent, size: 21),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Server Health & Activity Monitor (Read-Only)',
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Refresh monitor',
                    onPressed: _load,
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, size: 19),
                  ),
                ],
              ),
              if (rep != null) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: c.surfaceSubtle,
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(color: c.border),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          rep.serverVersion,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: DbDeckTheme.monoFontFamily,
                            fontSize: 11.5,
                          ),
                        ),
                      ),
                      if (rep.databaseSizeBytes != null) ...[
                        const SizedBox(width: 10),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: c.accentSoft,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            'DB Size: ${_fmtBytes(rep.databaseSizeBytes!)}',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: c.accent,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                SegmentedButton<String>(
                  segments: [
                    ButtonSegment(
                      value: 'sizes',
                      label: Text('Table Sizes (${rep.tableSizes.length})'),
                    ),
                    ButtonSegment(
                      value: 'queries',
                      label: Text(
                        'Active Queries (${rep.activeQueries.length})',
                      ),
                    ),
                  ],
                  selected: {_tab},
                  onSelectionChanged: (s) => setState(() => _tab = s.first),
                ),
              ],
              const SizedBox(height: 12),
              Expanded(
                child:
                    _loading
                        ? const Center(child: CircularProgressIndicator())
                        : _error != null
                        ? Center(
                          child: Text(
                            _error!,
                            style: TextStyle(color: c.danger),
                          ),
                        )
                        : rep == null
                        ? const SizedBox.shrink()
                        : _tab == 'sizes'
                        ? _buildTableSizes(c, rep)
                        : _buildActiveQueries(c, rep),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTableSizes(DbDeckColors c, ServerMonitorReportModel rep) {
    if (rep.tableSizes.isEmpty) {
      return Center(
        child: Text(
          'No table size metrics available.',
          style: TextStyle(color: c.textMuted),
        ),
      );
    }
    final maxVal = math.max(
      1,
      rep.tableSizes
          .map(
            (t) =>
                t.totalBytes > 0 ? t.totalBytes : (t.rowCountEstimate ?? 0),
          )
          .reduce(math.max),
    );

    return ListView.separated(
      itemCount: rep.tableSizes.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (ctx, idx) {
        final t = rep.tableSizes[idx];
        final metric =
            t.totalBytes > 0 ? t.totalBytes : (t.rowCountEstimate ?? 0);
        final ratio = metric / maxVal;
        return Container(
          padding: const EdgeInsets.all(11),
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
                  Expanded(
                    child: Text(
                      t.schema != null ? '${t.schema}.${t.name}' : t.name,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                    ),
                  ),
                  if (t.rowCountEstimate != null)
                    Text(
                      '~${t.rowCountEstimate} rows',
                      style: TextStyle(fontSize: 11.5, color: c.textMuted),
                    ),
                  if (t.totalBytes > 0) ...[
                    const SizedBox(width: 10),
                    Text(
                      '${_fmtBytes(t.totalBytes)} (Data ${_fmtBytes(t.dataBytes)} · Idx ${_fmtBytes(t.indexBytes)})',
                      style: TextStyle(
                        fontFamily: DbDeckTheme.monoFontFamily,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: c.accent,
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: ratio.clamp(0.02, 1.0),
                  minHeight: 6,
                  backgroundColor: c.surface,
                  valueColor: AlwaysStoppedAnimation(c.accent),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildActiveQueries(DbDeckColors c, ServerMonitorReportModel rep) {
    if (rep.activeQueries.isEmpty) {
      return Center(
        child: Text(
          'No active queries reported.',
          style: TextStyle(color: c.textMuted),
        ),
      );
    }
    return ListView.separated(
      itemCount: rep.activeQueries.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (ctx, idx) {
        final q = rep.activeQueries[idx];
        return Container(
          padding: const EdgeInsets.all(11),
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
                  Text(
                    'PID ${q.pid} · ${q.user}',
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(width: 8),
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
                      q.state,
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: c.accent,
                      ),
                    ),
                  ),
                  const Spacer(),
                  if (q.durationSecs != null)
                    Text(
                      '${q.durationSecs}s',
                      style: TextStyle(
                        fontFamily: DbDeckTheme.monoFontFamily,
                        fontSize: 11,
                        color: c.textMuted,
                      ),
                    ),
                ],
              ),
              if (q.query.isNotEmpty) ...[
                const SizedBox(height: 5),
                SelectableText(
                  q.query,
                  maxLines: 3,
                  style: TextStyle(
                    fontFamily: DbDeckTheme.monoFontFamily,
                    fontSize: 11.5,
                    color: c.textSecondary,
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}
