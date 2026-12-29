import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/theme/dbdeck_theme.dart';
import '../../models/workspace_models.dart';
import '../../services/code_input_formatters.dart';

/// Export Table Data / Schema DDL dialog (CSV, JSON, SQL INSERT, Schema DDL).
class ExportTableDialog extends StatefulWidget {
  const ExportTableDialog({
    super.key,
    required this.tableName,
    this.schema,
    required this.onGenerateExport,
  });

  final String tableName;
  final String? schema;
  final Future<String> Function({required String format, required int limit})
  onGenerateExport;

  @override
  State<ExportTableDialog> createState() => _ExportTableDialogState();
}

class _ExportTableDialogState extends State<ExportTableDialog> {
  String _format = 'csv';
  int _limit = 5000;
  bool _loading = false;
  String? _output;
  String? _error;
  String? _savedStatus;

  static const _formats = <(String id, String label, String ext)>[
    ('csv', 'CSV (.csv)', 'csv'),
    ('json', 'JSON (.json)', 'json'),
    ('sql_insert', 'SQL INSERT (.sql)', 'sql'),
    ('schema_ddl', 'Schema DDL (.sql)', 'sql'),
  ];

  @override
  void initState() {
    super.initState();
    _generate();
  }

  Future<void> _generate() async {
    setState(() {
      _loading = true;
      _error = null;
      _savedStatus = null;
    });
    try {
      final content = await widget.onGenerateExport(
        format: _format,
        limit: _limit,
      );
      if (!mounted) return;
      setState(() {
        _output = content;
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

  Future<void> _saveToFile() async {
    final text = _output;
    if (text == null) return;
    final ext = _formats.firstWhere((f) => f.$1 == _format).$3;
    final defaultName = '${widget.tableName}_$_format.$ext';
    try {
      final savedUri = await FilePicker.saveFile(
        dialogTitle: 'Export ${widget.tableName}',
        fileName: defaultName,
        bytes: Uint8List.fromList(utf8.encode(text)),
      );
      if (savedUri != null) {
        final path =
            savedUri.scheme == 'file'
                ? savedUri.toFilePath()
                : savedUri.toString();
        if (mounted) {
          setState(() => _savedStatus = 'Saved to $path');
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Save failed: $e');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    final preview =
        _output == null
            ? ''
            : (_output!.length > 4000
                ? '${_output!.substring(0, 4000)}\n... (${_output!.length} chars total)'
                : _output!);

    final isCompactPhone = MediaQuery.sizeOf(context).width < 600;
    return AlertDialog(
      backgroundColor: c.surface,
      insetPadding:
          isCompactPhone
              ? const EdgeInsets.symmetric(horizontal: 10, vertical: 16)
              : const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
      title: Row(
        children: [
          Icon(Icons.download_rounded, color: c.accent, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Export "${widget.tableName}"',
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 580),
        child: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final f in _formats)
                    ChoiceChip(
                      key: Key('export_fmt_${f.$1}'),
                      label: Text(f.$2),
                      selected: _format == f.$1,
                      onSelected: (_) {
                        setState(() => _format = f.$1);
                        _generate();
                      },
                    ),
                ],
              ),
              if (_format != 'schema_ddl') ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    Text(
                      'Row Limit:',
                      style: TextStyle(fontSize: 12.5, color: c.textSecondary),
                    ),
                    const SizedBox(width: 10),
                    for (final lim in const [500, 1000, 5000, 20000])
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text('$lim'),
                          selected: _limit == lim,
                          visualDensity: VisualDensity.compact,
                          onSelected: (_) {
                            setState(() => _limit = lim);
                            _generate();
                          },
                        ),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 12),
              if (_error != null)
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: c.dangerSoft,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    _error!,
                    style: TextStyle(fontSize: 12, color: c.danger),
                  ),
                ),
              if (_savedStatus != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Container(
                    padding: const EdgeInsets.all(9),
                    decoration: BoxDecoration(
                      color: c.successSoft,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      _savedStatus!,
                      style: TextStyle(fontSize: 12, color: c.success),
                    ),
                  ),
                ),
              Container(
                height: 230,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: c.editorBg,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: c.border),
                ),
                child:
                    _loading
                        ? const Center(child: CircularProgressIndicator())
                        : SingleChildScrollView(
                          child: SelectableText(
                            key: const Key('export_preview_text'),
                            preview,
                            style: TextStyle(
                              fontFamily: DbDeckTheme.monoFontFamily,
                              fontSize: 11.5,
                              height: 1.45,
                              color: c.textPrimary,
                            ),
                          ),
                        ),
              ),
            ],
          ),
        ),
      ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
        OutlinedButton.icon(
          key: const Key('export_copy_btn'),
          onPressed:
              _output == null
                  ? null
                  : () {
                    Clipboard.setData(ClipboardData(text: _output!));
                    setState(
                      () => _savedStatus = 'Copied ${_output!.length} chars to clipboard',
                    );
                  },
          icon: const Icon(Icons.copy_rounded, size: 16),
          label: const Text('Copy'),
        ),
        FilledButton.icon(
          key: const Key('export_save_file_btn'),
          onPressed: _output == null ? null : _saveToFile,
          icon: const Icon(Icons.save_alt_rounded, size: 16),
          label: const Text('Save File'),
        ),
      ],
    );
  }
}

/// Import CSV or JSON rows into an existing table with column mapping.
class ImportRowsDialog extends StatefulWidget {
  const ImportRowsDialog({
    super.key,
    required this.tableName,
    required this.targetColumns,
  });

  final String tableName;
  final List<String> targetColumns;

  @override
  State<ImportRowsDialog> createState() => _ImportRowsDialogState();
}

class _ImportRowsDialogState extends State<ImportRowsDialog> {
  String _format = 'csv';
  final _inputCtrl = TextEditingController();
  List<String> _sourceHeaders = const [];
  List<Map<String, String?>> _parsedRows = const [];
  final Map<String, String?> _columnMap = {};
  String? _parseError;

  @override
  void dispose() {
    _inputCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickFile() async {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const ['csv', 'json', 'txt'],
    );
    if (file == null) return;
    final bytes = await file.readAsBytes();
    final raw = utf8.decode(bytes, allowMalformed: true);
    if (file.name.toLowerCase().endsWith('.json')) {
      _format = 'json';
    } else if (file.name.toLowerCase().endsWith('.csv')) {
      _format = 'csv';
    }
    _inputCtrl.text = raw;
    _parseInput();
  }

  void _parseInput() {
    final raw = _inputCtrl.text.trim();
    if (raw.isEmpty) {
      setState(() {
        _sourceHeaders = const [];
        _parsedRows = const [];
        _columnMap.clear();
        _parseError = null;
      });
      return;
    }
    try {
      if (_format == 'json') {
        final decoded = jsonDecode(raw);
        if (decoded is! List) {
          throw const FormatException('JSON root must be an array of objects');
        }
        final headers = <String>{};
        final rows = <Map<String, String?>>[];
        for (final item in decoded) {
          if (item is Map) {
            final row = <String, String?>{};
            for (final e in item.entries) {
              final k = e.key.toString();
              headers.add(k);
              row[k] = e.value?.toString();
            }
            rows.add(row);
          }
        }
        _applyParsed(headers.toList(), rows);
      } else {
        final matrix = _parseCsvMatrix(raw);
        if (matrix.isEmpty) {
          throw const FormatException('CSV has no rows');
        }
        final headers = matrix.first.map((h) => h.trim()).toList();
        final rows = <Map<String, String?>>[];
        for (var i = 1; i < matrix.length; i++) {
          final line = matrix[i];
          if (line.every((cell) => cell.trim().isEmpty)) continue;
          final map = <String, String?>{};
          for (var c = 0; c < headers.length; c++) {
            final val = c < line.length ? line[c] : '';
            map[headers[c]] = val.isEmpty ? null : val;
          }
          rows.add(map);
        }
        _applyParsed(headers, rows);
      }
    } catch (e) {
      setState(() {
        _parseError = 'Parse error: $e';
        _sourceHeaders = const [];
        _parsedRows = const [];
      });
    }
  }

  void _applyParsed(List<String> headers, List<Map<String, String?>> rows) {
    final lowerTargets = {
      for (final col in widget.targetColumns) col.toLowerCase(): col,
    };
    _columnMap.clear();
    for (final h in headers) {
      _columnMap[h] = lowerTargets[h.toLowerCase()];
    }
    setState(() {
      _sourceHeaders = headers;
      _parsedRows = rows;
      _parseError = null;
    });
  }

  List<List<String>> _parseCsvMatrix(String input) {
    final rows = <List<String>>[];
    var row = <String>[];
    final cell = StringBuffer();
    var inQuotes = false;

    for (var i = 0; i < input.length; i++) {
      final ch = input[i];
      if (inQuotes) {
        if (ch == '"') {
          if (i + 1 < input.length && input[i + 1] == '"') {
            cell.write('"');
            i++;
          } else {
            inQuotes = false;
          }
        } else {
          cell.write(ch);
        }
      } else {
        if (ch == '"') {
          inQuotes = true;
        } else if (ch == ',') {
          row.add(cell.toString());
          cell.clear();
        } else if (ch == '\n' || ch == '\r') {
          if (ch == '\r' && i + 1 < input.length && input[i + 1] == '\n') {
            i++;
          }
          row.add(cell.toString());
          cell.clear();
          rows.add(row);
          row = <String>[];
        } else {
          cell.write(ch);
        }
      }
    }
    if (cell.isNotEmpty || row.isNotEmpty) {
      row.add(cell.toString());
      rows.add(row);
    }
    return rows;
  }

  List<List<ColumnValueEntry>> _buildImportPayload() {
    final out = <List<ColumnValueEntry>>[];
    for (final row in _parsedRows) {
      final entries = <ColumnValueEntry>[];
      for (final header in _sourceHeaders) {
        final target = _columnMap[header];
        if (target == null || target.isEmpty) continue;
        entries.add(ColumnValueEntry(column: target, value: row[header]));
      }
      if (entries.isNotEmpty) out.add(entries);
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    final mappedCount = _columnMap.values.where((v) => v != null).length;

    final isCompactPhone = MediaQuery.sizeOf(context).width < 600;
    return AlertDialog(
      backgroundColor: c.surface,
      insetPadding:
          isCompactPhone
              ? const EdgeInsets.symmetric(horizontal: 10, vertical: 16)
              : const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
      title: Row(
        children: [
          Icon(Icons.upload_file_rounded, color: c.accent, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Import into "${widget.tableName}"',
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 580),
        child: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  ChoiceChip(
                    label: const Text('CSV'),
                    selected: _format == 'csv',
                    onSelected: (_) {
                      setState(() => _format = 'csv');
                      _parseInput();
                    },
                  ),
                  const SizedBox(width: 8),
                  ChoiceChip(
                    label: const Text('JSON'),
                    selected: _format == 'json',
                    onSelected: (_) {
                      setState(() => _format = 'json');
                      _parseInput();
                    },
                  ),
                  const Spacer(),
                  OutlinedButton.icon(
                    onPressed: _pickFile,
                    icon: const Icon(Icons.folder_open_rounded, size: 16),
                    label: const Text('Choose File'),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                key: const Key('import_raw_input'),
                controller: _inputCtrl,
                autocorrect: false,
                enableSuggestions: false,
                smartQuotesType: SmartQuotesType.disabled,
                smartDashesType: SmartDashesType.disabled,
                maxLines: 6,
                onChanged: (_) => _parseInput(),
                style: const TextStyle(
                  fontFamily: DbDeckTheme.monoFontFamily,
                  fontSize: 12,
                ),
                decoration: InputDecoration(
                  labelText:
                      _format == 'csv'
                          ? 'Paste CSV (first row = headers)'
                          : 'Paste JSON array of objects',
                  hintText:
                      _format == 'csv'
                          ? 'name,email\nAlice,alice@example.com'
                          : '[{"name": "Alice", "email": "alice@example.com"}]',
                  alignLabelWithHint: true,
                ),
              ),
              if (_parseError != null) ...[
                const SizedBox(height: 8),
                Text(
                  _parseError!,
                  style: TextStyle(fontSize: 12, color: c.danger),
                ),
              ],
              if (_sourceHeaders.isNotEmpty) ...[
                const SizedBox(height: 14),
                Text(
                  'COLUMN MAPPING (${_parsedRows.length} rows detected)',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.5,
                    color: c.textMuted,
                  ),
                ),
                const SizedBox(height: 8),
                for (final header in _sourceHeaders)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            header,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontFamily: DbDeckTheme.monoFontFamily,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Icon(
                          Icons.arrow_forward_rounded,
                          size: 16,
                          color: c.textMuted,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 2,
                          child: DropdownButtonFormField<String?>(
                            value: _columnMap[header],
                            isExpanded: true,
                            decoration: const InputDecoration(
                              isDense: true,
                              contentPadding: EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                            ),
                            items: [
                              const DropdownMenuItem<String?>(
                                value: null,
                                child: Text('(Skip column)'),
                              ),
                              for (final col in widget.targetColumns)
                                DropdownMenuItem<String?>(
                                  value: col,
                                  child: Text(col),
                                ),
                            ],
                            onChanged:
                                (v) => setState(() => _columnMap[header] = v),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          key: const Key('import_submit_btn'),
          onPressed:
              (_parsedRows.isEmpty || mappedCount == 0)
                  ? null
                  : () => Navigator.of(context).pop(_buildImportPayload()),
          icon: const Icon(Icons.upload_rounded, size: 16),
          label: Text('Import ${_parsedRows.length} Row(s)'),
        ),
      ],
    );
  }
}

/// Run a multi-statement `.sql` file or pasted script cleanly.
class RunSqlScriptDialog extends StatefulWidget {
  const RunSqlScriptDialog({super.key, required this.engine});

  final DbEngineKind engine;

  @override
  State<RunSqlScriptDialog> createState() => _RunSqlScriptDialogState();
}

class _RunSqlScriptDialogState extends State<RunSqlScriptDialog> {
  final _scriptCtrl = TextEditingController();
  String? _loadedFileName;

  @override
  void dispose() {
    _scriptCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickSqlFile() async {
    final f = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const ['sql', 'txt'],
    );
    if (f == null) return;
    final bytes = await f.readAsBytes();
    final content = utf8.decode(bytes, allowMalformed: true);
    setState(() {
      _loadedFileName = f.name;
      _scriptCtrl.text = content;
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    final isCompactPhone = MediaQuery.sizeOf(context).width < 600;
    return AlertDialog(
      backgroundColor: c.surface,
      insetPadding:
          isCompactPhone
              ? const EdgeInsets.symmetric(horizontal: 10, vertical: 16)
              : const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
      title: Row(
        children: [
          Icon(Icons.description_outlined, color: c.accent, size: 20),
          const SizedBox(width: 8),
          const Expanded(child: Text('Run SQL Script (.sql)')),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 580),
        child: SizedBox(
          width: double.maxFinite,
          child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                OutlinedButton.icon(
                  key: const Key('run_sql_choose_file_btn'),
                  onPressed: _pickSqlFile,
                  icon: const Icon(Icons.folder_open_rounded, size: 16),
                  label: const Text('Choose .sql File'),
                ),
                const SizedBox(width: 10),
                if (_loadedFileName != null)
                  Expanded(
                    child: Text(
                      'Loaded: $_loadedFileName',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: c.accent),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('run_sql_script_field'),
              controller: _scriptCtrl,
              autocorrect: false,
              enableSuggestions: false,
              smartQuotesType: SmartQuotesType.disabled,
              smartDashesType: SmartDashesType.disabled,
              inputFormatters: const [CodeSmartPunctuationFormatter()],
              maxLines: 11,
              onChanged: (_) => setState(() {}),
              style: const TextStyle(
                fontFamily: DbDeckTheme.monoFontFamily,
                fontSize: 12,
                height: 1.45,
              ),
              decoration: InputDecoration(
                labelText: 'SQL Script (${widget.engine.label})',
                hintText:
                    'CREATE TABLE ...\nINSERT INTO ...;\nCREATE INDEX ...;',
                alignLabelWithHint: true,
              ),
            ),
          ],
        ),
      ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          key: const Key('run_sql_script_submit_btn'),
          onPressed:
              _scriptCtrl.text.trim().isEmpty
                  ? null
                  : () => Navigator.of(context).pop(_scriptCtrl.text.trim()),
          icon: const Icon(Icons.play_arrow_rounded, size: 18),
          label: const Text('Execute Script'),
        ),
      ],
    );
  }
}
