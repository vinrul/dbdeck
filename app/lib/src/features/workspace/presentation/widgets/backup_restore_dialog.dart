import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/services/local_db_storage.dart';
import '../../../../core/theme/dbdeck_theme.dart';
import '../../models/workspace_models.dart';

/// Pure-Rust Streaming Backup & Restore modal tailored for iPad, Android Tablet & Desktop.
class BackupRestoreDialog extends StatefulWidget {
  const BackupRestoreDialog({
    super.key,
    required this.session,
    required this.availableTables,
    required this.availableSchemas,
    required this.onRunBackup,
    required this.onInspectBackupFile,
    required this.onRunRestore,
    this.initialSchema,
    this.preselectedTables,
    this.initialTab = 'backup',
    this.onPickSavePath,
    this.onPickRestorePath,
  });

  final ActiveSessionModel session;
  final List<SchemaNodeModel> availableTables;
  final List<String> availableSchemas;
  final Future<BackupReportModel> Function(BackupConfigModel config)
  onRunBackup;
  final Future<BackupFilePreviewModel> Function(String sourcePath)
  onInspectBackupFile;
  final Future<RestoreReportModel> Function(String sourcePath) onRunRestore;
  final String? initialSchema;
  final List<String>? preselectedTables;
  final String initialTab;
  final Future<String?> Function(String suggestedFileName)? onPickSavePath;
  final Future<String?> Function()? onPickRestorePath;

  @override
  State<BackupRestoreDialog> createState() => _BackupRestoreDialogState();
}

class _BackupRestoreDialogState extends State<BackupRestoreDialog> {
  late String _tab;

  // Backup state
  String? _selectedSchema;
  final Set<String> _selectedTables = {};
  DbBackupMode _mode = DbBackupMode.structureAndData;
  bool _compressGzip = true;
  bool _includeDropTable = true;
  bool _wrapInTransaction = true;
  bool _disableFkChecks = true;
  int _batchSize = 200;
  late final TextEditingController _outputPathCtrl;
  bool _runningBackup = false;
  BackupReportModel? _backupReport;
  String? _backupError;
  String? _exportCopyMessage;
  bool _exportingCopy = false;

  // Restore state
  final TextEditingController _restorePathCtrl = TextEditingController();
  bool _inspectingFile = false;
  BackupFilePreviewModel? _filePreview;
  String? _inspectError;
  bool _confirmProdRestore = false;
  bool _runningRestore = false;
  RestoreReportModel? _restoreReport;
  String? _restoreError;

  @override
  void initState() {
    super.initState();
    _tab = widget.initialTab;
    _selectedSchema =
        widget.initialSchema ??
        (widget.availableSchemas.length == 1
            ? widget.availableSchemas.first
            : null);

    if (widget.preselectedTables != null &&
        widget.preselectedTables!.isNotEmpty) {
      _selectedTables.addAll(widget.preselectedTables!);
    } else {
      _selectAllVisibleTables();
    }

    _outputPathCtrl = TextEditingController(text: _defaultOutputPath());
    _resolvePersistentBackupDir();
  }

  Future<void> _resolvePersistentBackupDir() async {
    final dir = await LocalDbStorage.getDefaultBackupsDir();
    if (!mounted) return;
    final sep = Platform.pathSeparator;
    final current = _outputPathCtrl.text.trim();
    if (current.startsWith(Directory.systemTemp.path)) {
      setState(() {
        _outputPathCtrl.text = '${dir.path}$sep${_suggestedFileName()}';
      });
    }
  }

  @override
  void dispose() {
    _outputPathCtrl.dispose();
    _restorePathCtrl.dispose();
    super.dispose();
  }

  List<SchemaNodeModel> get _visibleTables {
    if (_selectedSchema == null || _selectedSchema!.isEmpty) {
      return widget.availableTables;
    }
    return widget.availableTables
        .where((t) => t.schema == _selectedSchema)
        .toList();
  }

  void _selectAllVisibleTables() {
    _selectedTables
      ..clear()
      ..addAll(_visibleTables.map((t) => t.name));
  }

  int get _estimatedSelectedRows {
    var total = 0;
    for (final t in _visibleTables) {
      if (_selectedTables.contains(t.name)) {
        total += t.rowCountEstimate ?? 0;
      }
    }
    return total;
  }

  String _suggestedFileName() {
    final safeName = widget.session.connectionName
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final base = safeName.isEmpty ? 'dbdeck_backup' : safeName;
    final now = DateTime.now();
    final ts =
        '${now.year}${now.month.toString().padLeft(2, "0")}${now.day.toString().padLeft(2, "0")}_'
        '${now.hour.toString().padLeft(2, "0")}${now.minute.toString().padLeft(2, "0")}';
    if (_mode == DbBackupMode.sqliteBinary) {
      return '${base}_$ts.db';
    }
    if (_mode == DbBackupMode.duckDbBinary) {
      return '${base}_$ts.duckdb';
    }
    return _compressGzip ? '${base}_$ts.sql.gz' : '${base}_$ts.sql';
  }

  String _defaultOutputPath() {
    final sep = Platform.pathSeparator;
    final baseDir = Directory.systemTemp.path;
    return '$baseDir${sep}dbdeck_backups$sep${_suggestedFileName()}';
  }

  void _syncOutputExtension() {
    final current = _outputPathCtrl.text.trim();
    if (current.isEmpty) {
      _outputPathCtrl.text = _defaultOutputPath();
      return;
    }
    var stripped = current;
    for (final ext in const ['.sql.gz', '.sql', '.duckdb', '.db']) {
      if (stripped.toLowerCase().endsWith(ext)) {
        stripped = stripped.substring(0, stripped.length - ext.length);
        break;
      }
    }
    final nextExt = switch (_mode) {
      DbBackupMode.sqliteBinary => '.db',
      DbBackupMode.duckDbBinary => '.duckdb',
      _ => _compressGzip ? '.sql.gz' : '.sql',
    };
    _outputPathCtrl.text = '$stripped$nextExt';
  }

  Future<void> _pickSaveLocation() async {
    final suggested = _suggestedFileName();
    String? chosen;
    if (widget.onPickSavePath != null) {
      chosen = await widget.onPickSavePath!(suggested);
    } else {
      final savedUri = await FilePicker.saveFile(
        dialogTitle: 'Choose Backup Destination',
        fileName: suggested,
        bytes: Uint8List(0),
      );
      if (savedUri != null) {
        chosen = LocalDbStorage.formatPickedUri(savedUri);
      }
    }
    if (chosen != null && chosen.trim().isNotEmpty && mounted) {
      setState(() => _outputPathCtrl.text = chosen!.trim());
    }
  }

  Future<void> _exportBackupCopy() async {
    final report = _backupReport;
    if (report == null) return;
    setState(() {
      _exportingCopy = true;
      _exportCopyMessage = null;
      _backupError = null;
    });
    try {
      final fileName = report.outputPath.split(RegExp(r'[\\/]')).last;
      final saved = await LocalDbStorage.exportFileToUserLocation(
        sourcePath: report.outputPath,
        suggestedFileName:
            fileName.isNotEmpty ? fileName : _suggestedFileName(),
        dialogTitle: 'Export Copy of Backup',
      );
      if (!mounted) return;
      setState(() {
        _exportingCopy = false;
        if (saved != null) {
          _exportCopyMessage = 'Exported copy to $saved';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _exportingCopy = false;
        _backupError = 'Export copy failed: $e';
      });
    }
  }

  Future<void> _executeBackup() async {
    final path = _outputPathCtrl.text.trim();
    if (path.isEmpty) return;
    setState(() {
      _runningBackup = true;
      _backupError = null;
      _backupReport = null;
    });
    try {
      final allSelected =
          _selectedTables.length >= _visibleTables.length &&
          _visibleTables.isNotEmpty;
      final config = BackupConfigModel(
        schema: _selectedSchema,
        tables: allSelected ? const [] : _selectedTables.toList(),
        mode: _mode,
        includeDropTable: _includeDropTable,
        wrapInTransaction: _wrapInTransaction,
        disableFkChecks: _disableFkChecks,
        compressGzip: !_mode.isBinarySnapshot && _compressGzip,
        batchSize: _batchSize,
        outputPath: path,
      );
      final report = await widget.onRunBackup(config);
      if (!mounted) return;
      setState(() {
        _backupReport = report;
        _runningBackup = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _backupError = e.toString();
        _runningBackup = false;
      });
    }
  }

  Future<void> _pickRestoreFile() async {
    String? chosen;
    if (widget.onPickRestorePath != null) {
      chosen = await widget.onPickRestorePath!();
    } else {
      final picked = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: const ['sql', 'gz', 'db', 'duckdb', 'ddb'],
      );
      if (picked != null) {
        chosen = await LocalDbStorage.materializePickedFile(picked);
      }
    }
    if (chosen == null || chosen.trim().isEmpty) return;
    _restorePathCtrl.text = chosen.trim();
    await _inspectSelectedBackup(chosen.trim());
  }

  Future<void> _inspectSelectedBackup(String path) async {
    setState(() {
      _inspectingFile = true;
      _inspectError = null;
      _filePreview = null;
      _restoreReport = null;
      _restoreError = null;
    });
    try {
      final preview = await widget.onInspectBackupFile(path);
      if (!mounted) return;
      setState(() {
        _filePreview = preview;
        _inspectingFile = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _inspectError = e.toString();
        _inspectingFile = false;
      });
    }
  }

  Future<void> _executeRestore() async {
    final path = _restorePathCtrl.text.trim();
    if (path.isEmpty) return;
    setState(() {
      _runningRestore = true;
      _restoreError = null;
      _restoreReport = null;
    });
    try {
      final report = await widget.onRunRestore(path);
      if (!mounted) return;
      setState(() {
        _restoreReport = report;
        _runningRestore = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _restoreError = e.toString();
        _runningRestore = false;
      });
    }
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    final screenSize = MediaQuery.sizeOf(context);
    final isCompactPhone = screenSize.width < 600;

    final tabSwitcher = SegmentedButton<String>(
      showSelectedIcon: !isCompactPhone,
      segments: const [
        ButtonSegment(
          value: 'backup',
          icon: Icon(Icons.cloud_download_outlined, size: 15),
          label: Text('Backup'),
        ),
        ButtonSegment(
          value: 'restore',
          icon: Icon(Icons.restore_rounded, size: 15),
          label: Text('Restore'),
        ),
      ],
      selected: {_tab},
      onSelectionChanged: (s) => setState(() => _tab = s.first),
      style: const ButtonStyle(
        visualDensity: VisualDensity.compact,
      ),
    );

    return Dialog(
      backgroundColor: c.surface,
      insetPadding:
          isCompactPhone
              ? const EdgeInsets.symmetric(horizontal: 10, vertical: 16)
              : const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: c.border),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: isCompactPhone ? screenSize.width : 660,
          maxHeight: isCompactPhone ? screenSize.height * 0.92 : 720,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header
            Container(
              padding: EdgeInsets.fromLTRB(
                isCompactPhone ? 14 : 18,
                12,
                10,
                12,
              ),
              decoration: BoxDecoration(
                color: c.canvas,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(16),
                ),
                border: Border(bottom: BorderSide(color: c.border)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(Icons.backup_outlined, color: c.accent, size: 22),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Backup & Restore',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              '${widget.session.connectionName} · Pure-Rust Streaming Engine',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: c.textMuted,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      if (!isCompactPhone) ...[
                        const SizedBox(width: 8),
                        tabSwitcher,
                      ],
                      const SizedBox(width: 4),
                      IconButton(
                        tooltip: 'Close',
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close_rounded, size: 19),
                      ),
                    ],
                  ),
                  if (isCompactPhone) ...[
                    const SizedBox(height: 10),
                    SizedBox(width: double.infinity, child: tabSwitcher),
                  ],
                ],
              ),
            ),
            Expanded(
              child:
                  _tab == 'backup'
                      ? _buildBackupBody(c)
                      : _buildRestoreBody(c),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBackupBody(DbDeckColors c) {
    final modes = <DbBackupMode>[
      DbBackupMode.structureAndData,
      DbBackupMode.structureOnly,
      DbBackupMode.dataOnly,
      if (widget.session.engine == DbEngineKind.sqlite)
        DbBackupMode.sqliteBinary,
      if (widget.session.engine == DbEngineKind.duckDb)
        DbBackupMode.duckDbBinary,
    ];
    final isLogical = !_mode.isBinarySnapshot;
    final canStart =
        !_runningBackup &&
        _outputPathCtrl.text.trim().isNotEmpty &&
        (!isLogical || _selectedTables.isNotEmpty);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_backupError != null) ...[
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: c.dangerSoft,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      _backupError!,
                      style: TextStyle(fontSize: 12, color: c.danger),
                    ),
                  ),
                ],
                if (_backupReport != null) ...[
                  Container(
                    key: const Key('backup_success_card'),
                    margin: const EdgeInsets.only(bottom: 14),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: c.successSoft,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: c.success.withValues(alpha: 0.4),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.check_circle_outline_rounded,
                              color: c.success,
                              size: 18,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              'Backup Completed (${_formatBytes(_backupReport!.bytesWritten)})',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 13,
                                color: c.success,
                              ),
                            ),
                            const Spacer(),
                            if (_backupReport!.compressed)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: c.surface,
                                  borderRadius: BorderRadius.circular(5),
                                ),
                                child: Text(
                                  'GZIP',
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: c.accent,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _backupReport!.summary,
                          style: TextStyle(fontSize: 12, color: c.textPrimary),
                        ),
                        const SizedBox(height: 4),
                        SelectableText(
                          _backupReport!.outputPath,
                          style: TextStyle(
                            fontFamily: DbDeckTheme.monoFontFamily,
                            fontSize: 11,
                            color: c.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            OutlinedButton.icon(
                              onPressed: () {
                                Clipboard.setData(
                                  ClipboardData(
                                    text: _backupReport!.outputPath,
                                  ),
                                );
                              },
                              icon: const Icon(Icons.copy_rounded, size: 14),
                              label: const Text('Copy Path'),
                              style: OutlinedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                              ),
                            ),
                            OutlinedButton.icon(
                              key: const Key('backup_export_copy_btn'),
                              onPressed:
                                  _exportingCopy ? null : _exportBackupCopy,
                              icon: const Icon(
                                Icons.ios_share_rounded,
                                size: 14,
                              ),
                              label: Text(
                                _exportingCopy
                                    ? 'Exporting...'
                                    : 'Export / Save Copy...',
                              ),
                              style: OutlinedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                              ),
                            ),
                            if (!_mode.isBinarySnapshot)
                              FilledButton.tonalIcon(
                                onPressed: () {
                                  final path = _backupReport!.outputPath;
                                  setState(() {
                                    _tab = 'restore';
                                    _restorePathCtrl.text = path;
                                  });
                                  _inspectSelectedBackup(path);
                                },
                                icon: const Icon(
                                  Icons.restore_rounded,
                                  size: 14,
                                ),
                                label: const Text('Inspect in Restore'),
                                style: FilledButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                ),
                              ),
                          ],
                        ),
                        if (_exportCopyMessage != null) ...[
                          const SizedBox(height: 6),
                          Text(
                            _exportCopyMessage!,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: c.success,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
                Text(
                  'BACKUP MODE',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.6,
                    color: c.textMuted,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final m in modes)
                      ChoiceChip(
                        key: Key('backup_mode_${m.name}'),
                        label: Text(m.label),
                        selected: _mode == m,
                        onSelected: (_) {
                          setState(() {
                            _mode = m;
                            _syncOutputExtension();
                          });
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  _mode.description,
                  style: TextStyle(fontSize: 12, color: c.textSecondary),
                ),
                if (isLogical) ...[
                  const SizedBox(height: 14),
                  if (widget.availableSchemas.length > 1) ...[
                    DropdownButtonFormField<String?>(
                      value: _selectedSchema,
                      decoration: InputDecoration(
                        labelText:
                            widget.session.engine == DbEngineKind.postgres
                                ? 'Schema'
                                : 'Database',
                        isDense: true,
                      ),
                      items: [
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text('All schemas'),
                        ),
                        for (final s in widget.availableSchemas)
                          DropdownMenuItem<String?>(value: s, child: Text(s)),
                      ],
                      onChanged: (v) {
                        setState(() {
                          _selectedSchema = v;
                          _selectAllVisibleTables();
                        });
                      },
                    ),
                    const SizedBox(height: 12),
                  ],
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      Text(
                        'TABLES (${_selectedTables.length}/${_visibleTables.length})',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.6,
                          color: c.textMuted,
                        ),
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          TextButton(
                            onPressed:
                                () => setState(() => _selectAllVisibleTables()),
                            child: const Text('Select All'),
                          ),
                          TextButton(
                            onPressed:
                                () => setState(() => _selectedTables.clear()),
                            child: const Text('Clear'),
                          ),
                        ],
                      ),
                    ],
                  ),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 150),
                    child: Material(
                      color: c.surfaceSubtle,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                        side: BorderSide(color: c.border),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child:
                          _visibleTables.isEmpty
                            ? Padding(
                              padding: const EdgeInsets.all(14),
                              child: Text(
                                'No tables found in this schema.',
                                style: TextStyle(color: c.textMuted),
                              ),
                            )
                            : ListView.builder(
                              shrinkWrap: true,
                              itemCount: _visibleTables.length,
                              itemBuilder: (ctx, idx) {
                                final t = _visibleTables[idx];
                                final checked = _selectedTables.contains(
                                  t.name,
                                );
                                return CheckboxListTile(
                                  dense: true,
                                  visualDensity: VisualDensity.compact,
                                  value: checked,
                                  title: Text(
                                    t.name,
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                  secondary:
                                      t.rowCountEstimate != null
                                          ? Text(
                                            '~${t.rowCountEstimate} rows',
                                            style: TextStyle(
                                              fontSize: 11,
                                              color: c.textMuted,
                                            ),
                                          )
                                          : null,
                                  onChanged: (v) {
                                    setState(() {
                                      if (v == true) {
                                        _selectedTables.add(t.name);
                                      } else {
                                        _selectedTables.remove(t.name);
                                      }
                                    });
                                  },
                                );
                              },
                            ),
                    ),
                  ),
                  if (_estimatedSelectedRows >= 100000 &&
                      _mode != DbBackupMode.structureOnly) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: c.warningSoft,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: c.warning.withValues(alpha: 0.4),
                        ),
                      ),
                      child: Text(
                        'Large dataset (~$_estimatedSelectedRows estimated rows). Logical client backup streams directly to disk, but for multi-GB production databases consider server-side snapshots.',
                        style: TextStyle(fontSize: 11.5, color: c.warning),
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      FilterChip(
                        key: const Key('backup_opt_gzip'),
                        avatar: const Icon(Icons.compress_rounded, size: 15),
                        label: const Text('Gzip (.sql.gz)'),
                        selected: _compressGzip,
                        onSelected: (v) {
                          setState(() {
                            _compressGzip = v;
                            _syncOutputExtension();
                          });
                        },
                      ),
                      if (_mode != DbBackupMode.dataOnly)
                        FilterChip(
                          label: const Text('DROP TABLE IF EXISTS'),
                          selected: _includeDropTable,
                          onSelected:
                              (v) => setState(() => _includeDropTable = v),
                        ),
                      FilterChip(
                        label: const Text('Transaction (BEGIN/COMMIT)'),
                        selected: _wrapInTransaction,
                        onSelected:
                            (v) => setState(() => _wrapInTransaction = v),
                      ),
                      FilterChip(
                        label: const Text('Disable FK checks'),
                        selected: _disableFkChecks,
                        onSelected: (v) => setState(() => _disableFkChecks = v),
                      ),
                    ],
                  ),
                  if (_mode != DbBackupMode.structureOnly) ...[
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          'Batch INSERT rows:',
                          style: TextStyle(
                            fontSize: 12,
                            color: c.textSecondary,
                          ),
                        ),
                        for (final b in const [100, 200, 500])
                          ChoiceChip(
                            label: Text('$b'),
                            selected: _batchSize == b,
                            visualDensity: VisualDensity.compact,
                            onSelected: (_) => setState(() => _batchSize = b),
                          ),
                      ],
                    ),
                  ],
                ],
                const SizedBox(height: 14),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: TextField(
                        key: const Key('backup_output_path_field'),
                        controller: _outputPathCtrl,
                        autocorrect: false,
                        enableSuggestions: false,
                        smartQuotesType: SmartQuotesType.disabled,
                        smartDashesType: SmartDashesType.disabled,
                        onChanged: (_) => setState(() {}),
                        style: const TextStyle(
                          fontFamily: DbDeckTheme.monoFontFamily,
                          fontSize: 12,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Backup Output File Path',
                          isDense: true,
                        ),
                      ),
                    ),
                    if (!LocalDbStorage.isMobile ||
                        widget.onPickSavePath != null) ...[
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        key: const Key('backup_choose_path_btn'),
                        onPressed: _runningBackup ? null : _pickSaveLocation,
                        icon: const Icon(Icons.folder_open_rounded, size: 16),
                        label: const Text('Save As...'),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(44, 42),
                        ),
                      ),
                    ],
                  ],
                ),
                if (LocalDbStorage.isMobile) ...[
                  const SizedBox(height: 6),
                  Text(
                    'Saved to DBDeck persistent backups first; tap "Export / Save Copy..." afterward to copy it to Downloads, Drive, or Files.',
                    style: TextStyle(fontSize: 11.5, color: c.textMuted),
                  ),
                ],
              ],
            ),
          ),
        ),
        Container(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: c.border)),
          ),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              Text(
                'Works in Read, Read-Write & Full modes',
                style: TextStyle(fontSize: 11.5, color: c.textMuted),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Close'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    key: const Key('backup_start_btn'),
                    onPressed: canStart ? _executeBackup : null,
                    icon:
                        _runningBackup
                            ? const SizedBox(
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                            : const Icon(Icons.backup_rounded, size: 17),
                    label: Text(_runningBackup ? 'Backing up...' : 'Start Backup'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildRestoreBody(DbDeckColors c) {
    final isReadMode = widget.session.accessMode == DbAccessMode.read;
    final isProd = widget.session.environment == DbEnvironmentTag.production;
    final preview = _filePreview;
    final canRestore =
        !_runningRestore &&
        !isReadMode &&
        preview != null &&
        !preview.isBinarySnapshot &&
        (!isProd || _confirmProdRestore);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (isReadMode)
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(11),
                    decoration: BoxDecoration(
                      color: c.dangerSoft,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.lock_outline_rounded, color: c.danger, size: 18),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Restore is blocked in Read mode. Switch session access mode to Full (or Read-Write for Data-Only backups).',
                            style: TextStyle(fontSize: 12, color: c.danger),
                          ),
                        ),
                      ],
                    ),
                  ),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: const Key('restore_path_field'),
                        controller: _restorePathCtrl,
                        autocorrect: false,
                        enableSuggestions: false,
                        smartQuotesType: SmartQuotesType.disabled,
                        smartDashesType: SmartDashesType.disabled,
                        style: const TextStyle(
                          fontFamily: DbDeckTheme.monoFontFamily,
                          fontSize: 12,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Backup File (.sql or .sql.gz)',
                          hintText: 'Choose a backup file to inspect & restore',
                          isDense: true,
                        ),
                        onSubmitted: (v) {
                          if (v.trim().isNotEmpty) {
                            _inspectSelectedBackup(v.trim());
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      key: const Key('restore_choose_file_btn'),
                      onPressed: _runningRestore ? null : _pickRestoreFile,
                      icon: const Icon(Icons.folder_open_rounded, size: 16),
                      label: const Text('Choose File'),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(44, 42),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (_inspectingFile)
                  const Padding(
                    padding: EdgeInsets.all(20),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                if (_inspectError != null)
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: c.dangerSoft,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      _inspectError!,
                      style: TextStyle(fontSize: 12, color: c.danger),
                    ),
                  ),
                if (preview != null) ...[
                  Container(
                    key: const Key('restore_preview_card'),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: c.surfaceSubtle,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: c.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            _tag(
                              c,
                              preview.isSqliteBinary
                                  ? 'SQLITE BINARY'
                                  : (preview.isDuckDbBinary
                                      ? 'DUCKDB BINARY'
                                      : (preview.isGzip
                                          ? 'GZIP SQL'
                                          : 'PLAIN SQL')),
                              c.accent,
                              c.accentSoft,
                            ),
                            _tag(
                              c,
                              _formatBytes(preview.fileSizeBytes),
                              c.textSecondary,
                              c.surface,
                            ),
                            if (preview.detectedEngine != null)
                              _tag(
                                c,
                                'Origin: ${preview.detectedEngine}',
                                c.success,
                                c.successSoft,
                              ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Container(
                          height: 150,
                          width: double.infinity,
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: c.editorBg,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: c.border),
                          ),
                          child: SingleChildScrollView(
                            child: SelectableText(
                              preview.headerPreview,
                              style: TextStyle(
                                fontFamily: DbDeckTheme.monoFontFamily,
                                fontSize: 11.5,
                                height: 1.4,
                                color: c.textPrimary,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (isProd && !preview.isBinarySnapshot) ...[
                    const SizedBox(height: 10),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: _confirmProdRestore,
                      onChanged:
                          (v) =>
                              setState(() => _confirmProdRestore = v ?? false),
                      title: Text(
                        'I confirm restoring this backup into PRODUCTION "${widget.session.connectionName}"',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: c.danger,
                        ),
                      ),
                    ),
                  ],
                ],
                if (_restoreError != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: c.dangerSoft,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      _restoreError!,
                      style: TextStyle(fontSize: 12, color: c.danger),
                    ),
                  ),
                ],
                if (_restoreReport != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    key: const Key('restore_success_card'),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: c.successSoft,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: c.success.withValues(alpha: 0.4),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.check_circle_outline_rounded,
                          color: c.success,
                          size: 18,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _restoreReport!.summary,
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 12.5,
                              color: c.success,
                            ),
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
        Container(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: c.border)),
          ),
          child: Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Close'),
              ),
              FilledButton.icon(
                key: const Key('restore_start_btn'),
                style: FilledButton.styleFrom(
                  backgroundColor: isProd ? c.danger : c.accent,
                ),
                onPressed: canRestore ? _executeRestore : null,
                icon:
                    _runningRestore
                        ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                        : const Icon(Icons.restore_rounded, size: 17),
                label: Text(
                  _runningRestore ? 'Restoring...' : 'Restore Backup',
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _tag(DbDeckColors c, String label, Color fg, Color bg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: c.border),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }
}
