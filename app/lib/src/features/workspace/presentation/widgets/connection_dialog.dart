import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/services/local_db_storage.dart';
import '../../../../core/theme/dbdeck_theme.dart';
import '../../../../core/widgets/db_engine_icon.dart';
import '../../models/workspace_models.dart';

enum _LocalDbMode { createNew, openExisting, inMemory }

class PickedKeyFile {
  const PickedKeyFile({required this.fileName, required this.content});

  final String fileName;
  final String content;
}

class ConnectionDialogResult {
  const ConnectionDialogResult({
    required this.profile,
    required this.connectImmediately,
  });

  final ConnectionProfile profile;
  final bool connectImmediately;
}

class ConnectionDialog extends StatefulWidget {
  const ConnectionDialog({
    super.key,
    required this.onTestConnection,
    this.initialProfile,
    this.onPickPrivateKeyFile,
    this.onPickSqliteFile,
    this.onPickNewDbPath,
    this.defaultDatabasesDirPath,
  });

  final Future<int> Function(ConnectionProfile profile) onTestConnection;
  final ConnectionProfile? initialProfile;

  /// Optional test seam for picking an SSH private key file.
  final Future<PickedKeyFile?> Function()? onPickPrivateKeyFile;

  /// Optional test seam for picking an existing local SQLite / DuckDB file.
  final Future<String?> Function()? onPickSqliteFile;

  /// Optional test seam for choosing a Save As destination for a new local DB file.
  final Future<String?> Function(String suggestedFileName)? onPickNewDbPath;

  /// Optional override for the default managed databases directory (useful in tests).
  final String? defaultDatabasesDirPath;

  @override
  State<ConnectionDialog> createState() => _ConnectionDialogState();
}

class _ConnectionDialogState extends State<ConnectionDialog> {
  final _formKey = GlobalKey<FormState>();

  late DbEngineKind _engine;
  late DbEnvironmentTag _environment;
  late DbSslMode _sslMode;
  late DbAccessMode _accessMode;
  bool _accessModeCustomized = false;
  late bool _enableSsh;
  late bool _sshUsePrivateKey;

  // 2-step Wizard state: Step 0 = Choose Database Engine, Step 1 = Configure Details
  late int _step;
  DbEngineCategory? _selectedCategory; // null = All
  bool _gridView = true;
  late final TextEditingController _engineSearchCtrl;
  DbEngineKind? _lastTappedEngine;
  DateTime? _lastEngineTapAt;

  bool _obscureDbPassword = true;
  bool _obscureSshPassword = true;
  bool _obscureSshPassphrase = true;

  String? _loadedKeyFileName;
  String? _keyFileError;

  late final TextEditingController _nameCtrl;
  late final TextEditingController _hostCtrl;
  late final TextEditingController _portCtrl;
  late final TextEditingController _databaseCtrl;
  late final TextEditingController _userCtrl;
  late final TextEditingController _passCtrl;
  late final TextEditingController _sqlitePathCtrl;
  late final TextEditingController _newDbFileNameCtrl;

  late _LocalDbMode _localDbMode;
  late String _defaultDbDir;
  bool _customCreatePath = false;
  late bool _importPickedToWorkspace;
  String? _localFileNotice;

  late final TextEditingController _sshHostCtrl;
  late final TextEditingController _sshPortCtrl;
  late final TextEditingController _sshUserCtrl;
  late final TextEditingController _sshPassCtrl;
  late final TextEditingController _sshKeyPemCtrl;
  late final TextEditingController _sshPassphraseCtrl;
  late final TextEditingController _sshFingerprintCtrl;

  bool _testing = false;
  String? _testMessage;
  bool _testSucceeded = false;

  @override
  void initState() {
    super.initState();
    final p = widget.initialProfile;
    _step = p == null ? 0 : 1;
    _engineSearchCtrl = TextEditingController();
    _engine = p?.engine ?? DbEngineKind.postgres;
    _environment = p?.environment ?? DbEnvironmentTag.development;
    _sslMode = p?.sslMode ?? DbSslMode.prefer;
    _accessMode =
        p?.accessMode ?? DbAccessMode.recommendedFor(_environment);
    _accessModeCustomized = p != null;
    _enableSsh = p?.sshTunnel != null;
    _sshUsePrivateKey = p?.sshTunnel?.usePrivateKey ?? false;

    _nameCtrl = TextEditingController(text: p?.name ?? 'Primary Database');
    _hostCtrl = TextEditingController(text: p?.host ?? '127.0.0.1');
    _portCtrl = TextEditingController(
      text: '${p?.port ?? _engine.defaultPort ?? 5432}',
    );
    _databaseCtrl = TextEditingController(text: p?.database ?? '');
    _userCtrl = TextEditingController(text: p?.username ?? '');
    _passCtrl = TextEditingController(text: p?.password ?? '');
    _importPickedToWorkspace = LocalDbStorage.isMobile;

    final sep = Platform.pathSeparator;
    _defaultDbDir =
        widget.defaultDatabasesDirPath ??
        '${Directory.systemTemp.path}${sep}dbdeck_databases';

    final initialFilePath = p?.filePath?.trim();
    if (p == null) {
      _localDbMode = _LocalDbMode.createNew;
      final defaultFile = LocalDbStorage.ensureFileName('my_database', _engine);
      _newDbFileNameCtrl = TextEditingController(text: defaultFile);
      _sqlitePathCtrl = TextEditingController(
        text: '$_defaultDbDir$sep$defaultFile',
      );
    } else if (initialFilePath == null ||
        initialFilePath.isEmpty ||
        initialFilePath == ':memory:') {
      _localDbMode = _LocalDbMode.inMemory;
      _newDbFileNameCtrl = TextEditingController(
        text: LocalDbStorage.ensureFileName(p.name, _engine),
      );
      _sqlitePathCtrl = TextEditingController(text: ':memory:');
    } else {
      final existsOnDisk = File(initialFilePath).existsSync();
      _localDbMode =
          (!p.createIfMissing || existsOnDisk)
              ? _LocalDbMode.openExisting
              : _LocalDbMode.createNew;
      _customCreatePath = _localDbMode == _LocalDbMode.createNew;
      final baseName = initialFilePath.split(RegExp(r'[\\/]')).last;
      _newDbFileNameCtrl = TextEditingController(
        text:
            baseName.isNotEmpty
                ? baseName
                : LocalDbStorage.ensureFileName(p.name, _engine),
      );
      _sqlitePathCtrl = TextEditingController(text: initialFilePath);
    }

    if (widget.defaultDatabasesDirPath == null) {
      _resolveDefaultDatabasesDir();
    }

    _sshHostCtrl = TextEditingController(text: p?.sshTunnel?.host ?? '');
    _sshPortCtrl = TextEditingController(
      text: '${p?.sshTunnel?.port ?? 22}',
    );
    _sshUserCtrl = TextEditingController(text: p?.sshTunnel?.username ?? '');
    _sshPassCtrl = TextEditingController(text: p?.sshTunnel?.password ?? '');
    _sshKeyPemCtrl = TextEditingController(
      text: p?.sshTunnel?.privateKeyPem ?? '',
    );
    _loadedKeyFileName = p?.sshTunnel?.privateKeyFileName;
    _sshPassphraseCtrl = TextEditingController(
      text: p?.sshTunnel?.passphrase ?? '',
    );
    _sshFingerprintCtrl = TextEditingController(
      text: p?.sshTunnel?.expectedHostFingerprint ?? '',
    );
  }

  @override
  void dispose() {
    _engineSearchCtrl.dispose();
    for (final ctrl in [
      _nameCtrl,
      _hostCtrl,
      _portCtrl,
      _databaseCtrl,
      _userCtrl,
      _passCtrl,
      _sqlitePathCtrl,
      _newDbFileNameCtrl,
      _sshHostCtrl,
      _sshPortCtrl,
      _sshUserCtrl,
      _sshPassCtrl,
      _sshKeyPemCtrl,
      _sshPassphraseCtrl,
      _sshFingerprintCtrl,
    ]) {
      ctrl.dispose();
    }
    super.dispose();
  }

  ConnectionProfile _buildProfile() {
    final id =
        widget.initialProfile?.id ??
        'conn_${DateTime.now().microsecondsSinceEpoch}';

    SshTunnelProfile? ssh;
    if (!_engine.isFileBased && _enableSsh) {
      ssh = SshTunnelProfile(
        host: _sshHostCtrl.text.trim(),
        port: int.tryParse(_sshPortCtrl.text.trim()) ?? 22,
        username: _sshUserCtrl.text.trim(),
        usePrivateKey: _sshUsePrivateKey,
        password: _sshUsePrivateKey ? null : _sshPassCtrl.text,
        privateKeyPem: _sshUsePrivateKey ? _sshKeyPemCtrl.text.trim() : null,
        privateKeyFileName: _sshUsePrivateKey ? _loadedKeyFileName : null,
        passphrase:
            _sshUsePrivateKey && _sshPassphraseCtrl.text.isNotEmpty
                ? _sshPassphraseCtrl.text
                : null,
        expectedHostFingerprint:
            _sshFingerprintCtrl.text.trim().isEmpty
                ? null
                : _sshFingerprintCtrl.text.trim(),
      );
    }

    final resolvedFilePath =
        !_engine.isFileBased
            ? null
            : (_localDbMode == _LocalDbMode.inMemory
                ? ':memory:'
                : _sqlitePathCtrl.text.trim());
    final resolvedCreateIfMissing =
        !_engine.isFileBased || _localDbMode != _LocalDbMode.openExisting;

    return ConnectionProfile(
      id: id,
      name:
          _nameCtrl.text.trim().isEmpty
              ? '${_engine.label} Connection'
              : _nameCtrl.text.trim(),
      engine: _engine,
      environment: _environment,
      host: _engine.isFileBased ? null : _hostCtrl.text.trim(),
      port:
          _engine.isFileBased
              ? null
              : int.tryParse(_portCtrl.text.trim()) ?? _engine.defaultPort,
      database: _engine.isFileBased ? 'main' : _databaseCtrl.text.trim(),
      username: _engine.isFileBased ? null : _userCtrl.text.trim(),
      password: _engine.isFileBased ? null : _passCtrl.text,
      filePath: resolvedFilePath,
      createIfMissing: resolvedCreateIfMissing,
      sslMode: _engine.isFileBased ? DbSslMode.disable : _sslMode,
      sshTunnel: ssh,
      accessMode: _accessMode,
    );
  }

  Future<void> _resolveDefaultDatabasesDir() async {
    final dir = await LocalDbStorage.getDefaultDatabasesDir();
    if (!mounted) return;
    setState(() {
      _defaultDbDir = dir.path;
      if (_localDbMode == _LocalDbMode.createNew && !_customCreatePath) {
        _syncCreateFilePathFromName();
      }
    });
  }

  void _syncCreateFilePathFromName() {
    final sep = Platform.pathSeparator;
    final dir =
        _defaultDbDir.endsWith(sep) || _defaultDbDir.endsWith('/')
            ? _defaultDbDir.substring(0, _defaultDbDir.length - 1)
            : _defaultDbDir;
    final fileName = LocalDbStorage.ensureFileName(
      _newDbFileNameCtrl.text,
      _engine,
    );
    _sqlitePathCtrl.text = '$dir$sep$fileName';
  }

  Future<void> _pickNewDatabaseSaveLocation() async {
    try {
      final suggested = LocalDbStorage.ensureFileName(
        _newDbFileNameCtrl.text,
        _engine,
      );
      String? pickedPath;
      if (widget.onPickNewDbPath != null) {
        pickedPath = await widget.onPickNewDbPath!(suggested);
      } else {
        final savedUri = await FilePicker.saveFile(
          dialogTitle: 'Create New ${_engine.label} Database File',
          fileName: suggested,
          bytes: Uint8List(0),
        );
        if (savedUri != null) {
          pickedPath = LocalDbStorage.formatPickedUri(savedUri);
          final placeholder = File(pickedPath);
          if (placeholder.existsSync() && placeholder.lengthSync() == 0) {
            try {
              placeholder.deleteSync();
            } catch (_) {}
          }
        }
      }
      if (pickedPath == null || pickedPath.trim().isEmpty || !mounted) return;
      var normalized = pickedPath.trim();
      final lower = normalized.toLowerCase();
      final hasKnownExt = LocalDbStorage.allowedExtensions(
        _engine,
      ).any((ext) => lower.endsWith('.$ext'));
      if (!hasKnownExt) {
        normalized = '$normalized${LocalDbStorage.defaultExtension(_engine)}';
      }
      final baseName = normalized.split(RegExp(r'[\\/]')).last;
      setState(() {
        _sqlitePathCtrl.text = normalized;
        if (baseName.isNotEmpty) {
          _newDbFileNameCtrl.text = baseName;
        }
        _customCreatePath = true;
        _localFileNotice = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _testSucceeded = false;
        _testMessage =
            'Failed to choose ${_engine.label} save location: ${_formatError(e)}';
      });
    }
  }

  Future<void> _pickPrivateKeyFile() async {
    setState(() => _keyFileError = null);
    try {
      PickedKeyFile? picked;
      if (widget.onPickPrivateKeyFile != null) {
        picked = await widget.onPickPrivateKeyFile!();
      } else {
        final file = await FilePicker.pickFile(
          type: FileType.any,
          dialogTitle: 'Select SSH Private Key (.pem / id_ed25519 / id_rsa)',
        );
        if (file != null) {
          final bytes = await file.readAsBytes();
          final content = utf8.decode(bytes, allowMalformed: false);
          picked = PickedKeyFile(fileName: file.name, content: content);
        }
      }

      if (picked == null || !mounted) return;
      setState(() {
        _sshKeyPemCtrl.text = picked!.content.trim();
        _loadedKeyFileName = picked.fileName;
        _keyFileError = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _keyFileError = 'Failed to load key file: ${_formatError(e)}';
      });
    }
  }

  Future<void> _pastePrivateKey() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim();
    if (!mounted) return;
    if (text == null || text.isEmpty) {
      setState(() {
        _keyFileError = 'Clipboard is empty';
      });
      return;
    }
    setState(() {
      _sshKeyPemCtrl.text = text;
      _loadedKeyFileName = null;
      _keyFileError = null;
    });
  }

  Future<void> _pickSqliteFile() async {
    try {
      String? pickedPath;
      String? pickedFileName;
      if (widget.onPickSqliteFile != null) {
        pickedPath = await widget.onPickSqliteFile!();
      } else {
        final file = await FilePicker.pickFile(
          type: FileType.any,
          dialogTitle: 'Select ${_engine.label} Database File',
        );
        if (file != null) {
          pickedPath = await LocalDbStorage.materializePickedFile(file);
          pickedFileName = file.name;
        }
      }
      if (pickedPath == null || pickedPath.isEmpty || !mounted) return;

      var finalPath = pickedPath;
      String? notice;
      if (_importPickedToWorkspace && widget.onPickSqliteFile == null) {
        finalPath = await LocalDbStorage.importIntoWorkspace(
          sourcePath: pickedPath,
          engine: _engine,
          preferredFileName: pickedFileName,
        );
        notice =
            'Imported into DBDeck persistent workspace so changes stay saved offline.';
      }

      if (!mounted) return;
      setState(() {
        _sqlitePathCtrl.text = finalPath;
        _localFileNotice = notice;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _testSucceeded = false;
        _testMessage =
            'Failed to select ${_engine.label} file: ${_formatError(e)}';
      });
    }
  }

  String _formatError(Object error) {
    var msg = error.toString().trim();
    if (msg.startsWith('AnyhowException(') && msg.endsWith(')')) {
      msg = msg.substring('AnyhowException('.length, msg.length - 1).trim();
    }
    if (msg.startsWith('Exception:')) {
      msg = msg.substring('Exception:'.length).trim();
    }
    if (msg.startsWith('FormatException:')) {
      msg = msg.substring('FormatException:'.length).trim();
    }
    return msg.isEmpty ? 'Unknown connection error' : msg;
  }

  Future<void> _runTest() async {
    if (!_formKey.currentState!.validate()) {
      setState(() {
        _testSucceeded = false;
        _testMessage = 'Please complete the required fields highlighted above.';
      });
      return;
    }
    setState(() {
      _testing = true;
      _testMessage = null;
    });
    try {
      final profile = _buildProfile();
      final ms = await widget.onTestConnection(profile);
      if (!mounted) return;
      final viaSsh = profile.sshTunnel != null ? ' via SSH Tunnel' : '';
      setState(() {
        _testSucceeded = true;
        _testMessage =
            'Connected to ${profile.engine.label}$viaSsh in $ms ms.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _testSucceeded = false;
        _testMessage = _formatError(e);
      });
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Widget _passwordVisibilityToggle({
    required Key buttonKey,
    required bool obscured,
    required VoidCallback onToggle,
  }) {
    return IconButton(
      key: buttonKey,
      tooltip: obscured ? 'Show password' : 'Hide password',
      onPressed: onToggle,
      icon: Icon(
        obscured ? Icons.visibility_outlined : Icons.visibility_off_outlined,
        size: 19,
      ),
    );
  }

  void _selectEngine(DbEngineKind kind) {
    setState(() {
      _engine = kind;
      _testMessage = null;
      _localFileNotice = null;
      if (kind.defaultPort != null) {
        _portCtrl.text = '${kind.defaultPort}';
      }
      if (kind == DbEngineKind.redis && _databaseCtrl.text.trim().isEmpty) {
        _databaseCtrl.text = '0';
      }
      if (kind.isFileBased) {
        _newDbFileNameCtrl.text = LocalDbStorage.switchEngineExtension(
          _newDbFileNameCtrl.text,
          kind,
        );
        if (_localDbMode == _LocalDbMode.createNew && !_customCreatePath) {
          _syncCreateFilePathFromName();
        }
      }
    });
  }

  void _handleEngineCardTap(DbEngineKind kind) {
    final now = DateTime.now();
    final isQuickSecondTap =
        _lastTappedEngine == kind &&
        _lastEngineTapAt != null &&
        now.difference(_lastEngineTapAt!) < const Duration(milliseconds: 380);
    _lastTappedEngine = kind;
    _lastEngineTapAt = now;
    _selectEngine(kind);
    if (isQuickSecondTap) {
      setState(() => _step = 1);
    }
  }

  String _engineSubtitle(DbEngineKind kind) => switch (kind) {
    DbEngineKind.postgres => 'Port 5432 · Relational',
    DbEngineKind.mysql => 'Port 3306 · Relational',
    DbEngineKind.mariaDb => 'Port 3306 · Relational',
    DbEngineKind.sqlite => 'Local File / :memory:',
    DbEngineKind.duckDb => 'Local File / :memory: · OLAP',
    DbEngineKind.mongoDb => 'Port 27017 · Document',
    DbEngineKind.redis => 'Port 6379 · Key-Value',
  };

  List<DbEngineKind> _filteredEngines() {
    final q = _engineSearchCtrl.text.trim().toLowerCase();
    return DbEngineKind.values.where((kind) {
      if (_selectedCategory != null && kind.category != _selectedCategory) {
        return false;
      }
      if (q.isEmpty) return true;
      return kind.label.toLowerCase().contains(q) ||
          kind.category.label.toLowerCase().contains(q) ||
          _engineSubtitle(kind).toLowerCase().contains(q);
    }).toList();
  }

  Widget _buildEnginePickerStep(
    DbDeckColors c, {
    required bool isCompactPhone,
  }) {
    final engines = _filteredEngines();
    final categories = <({DbEngineCategory? cat, String label, int count})>[
      (cat: null, label: 'All', count: DbEngineKind.values.length),
      for (final cat in DbEngineCategory.values)
        (cat: cat, label: cat.label, count: cat.engines.length),
    ];

    Widget buildEngineGridOrList() {
      if (engines.isEmpty) {
        return Center(
          child: Text(
            'No matching database engines.',
            style: TextStyle(color: c.textMuted),
          ),
        );
      }
      if (_gridView) {
        return GridView.builder(
          padding: EdgeInsets.all(isCompactPhone ? 12 : 16),
          gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: isCompactPhone ? 180 : 155,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: isCompactPhone ? 1.08 : 1.05,
          ),
          itemCount: engines.length,
          itemBuilder: (ctx, idx) {
            final kind = engines[idx];
            final selected = _engine == kind;
            return InkWell(
              key: Key('engine_chip_${kind.name}'),
              borderRadius: BorderRadius.circular(12),
              onTap: () => _handleEngineCardTap(kind),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color:
                      selected
                          ? c.accentSoft.withValues(alpha: 0.45)
                          : c.surfaceSubtle,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: selected ? c.accent : c.border,
                    width: selected ? 1.8 : 1.0,
                  ),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    DbEngineIcon(
                      engine: kind,
                      size: isCompactPhone ? 34 : 40,
                      showBadge: true,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      kind.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: selected ? c.accent : c.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _engineSubtitle(kind),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10,
                        color: c.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      }
      return ListView.separated(
        padding: EdgeInsets.all(isCompactPhone ? 12 : 14),
        itemCount: engines.length,
        separatorBuilder: (_, __) => const SizedBox(height: 8),
        itemBuilder: (ctx, idx) {
          final kind = engines[idx];
          final selected = _engine == kind;
          return InkWell(
            key: Key('engine_chip_${kind.name}'),
            borderRadius: BorderRadius.circular(10),
            onTap: () => _handleEngineCardTap(kind),
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 10,
              ),
              decoration: BoxDecoration(
                color:
                    selected
                        ? c.accentSoft.withValues(alpha: 0.45)
                        : c.surfaceSubtle,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: selected ? c.accent : c.border,
                  width: selected ? 1.6 : 1.0,
                ),
              ),
              child: Row(
                children: [
                  DbEngineIcon(
                    engine: kind,
                    size: 30,
                    showBadge: true,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          kind.label,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: selected ? c.accent : c.textPrimary,
                          ),
                        ),
                        Text(
                          _engineSubtitle(kind),
                          style: TextStyle(
                            fontSize: 11.5,
                            color: c.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (selected)
                    Icon(
                      Icons.check_circle_rounded,
                      size: 18,
                      color: c.accent,
                    ),
                ],
              ),
            ),
          );
        },
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Wizard Step 1 Header
        Container(
          padding: EdgeInsets.fromLTRB(isCompactPhone ? 14 : 20, 12, 10, 10),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: c.border)),
          ),
          child: Row(
            children: [
              const Expanded(
                child: Text(
                  'New Connection',
                  style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700),
                ),
              ),
              IconButton(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
        ),
        // View Toggle + Search Bar
        Container(
          padding: EdgeInsets.fromLTRB(
            isCompactPhone ? 12 : 16,
            10,
            isCompactPhone ? 12 : 16,
            10,
          ),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: c.border)),
          ),
          child: Row(
            children: [
              Container(
                decoration: BoxDecoration(
                  color: c.surfaceSubtle,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: c.border),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      key: const Key('wizard_view_grid_btn'),
                      tooltip: 'Grid view',
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints(
                        minWidth: 34,
                        minHeight: 34,
                      ),
                      onPressed: () => setState(() => _gridView = true),
                      icon: Icon(
                        Icons.grid_view_rounded,
                        size: 17,
                        color: _gridView ? c.accent : c.textMuted,
                      ),
                    ),
                    IconButton(
                      key: const Key('wizard_view_list_btn'),
                      tooltip: 'List view',
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints(
                        minWidth: 34,
                        minHeight: 34,
                      ),
                      onPressed: () => setState(() => _gridView = false),
                      icon: Icon(
                        Icons.view_list_rounded,
                        size: 18,
                        color: !_gridView ? c.accent : c.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: SizedBox(
                  height: 36,
                  child: TextField(
                    key: const Key('wizard_engine_search_field'),
                    controller: _engineSearchCtrl,
                    onChanged: (_) => setState(() {}),
                    style: const TextStyle(fontSize: 13),
                    decoration: InputDecoration(
                      hintText: 'Search database types',
                      isDense: true,
                      prefixIcon: const Icon(Icons.search_rounded, size: 17),
                      suffixIcon:
                          _engineSearchCtrl.text.isNotEmpty
                              ? IconButton(
                                padding: EdgeInsets.zero,
                                icon: const Icon(Icons.close_rounded, size: 15),
                                onPressed: () {
                                  _engineSearchCtrl.clear();
                                  setState(() {});
                                },
                              )
                              : null,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (isCompactPhone) ...[
          // Compact Smartphone: horizontal category pills above full-width grid
          Container(
            height: 46,
            decoration: BoxDecoration(
              color: c.surfaceSubtle.withValues(alpha: 0.45),
              border: Border(bottom: BorderSide(color: c.border)),
            ),
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              itemCount: categories.length,
              separatorBuilder: (_, __) => const SizedBox(width: 6),
              itemBuilder: (ctx, idx) {
                final entry = categories[idx];
                final active = _selectedCategory == entry.cat;
                return InkWell(
                  key: Key('engine_category_${entry.cat?.name ?? 'all'}'),
                  borderRadius: BorderRadius.circular(18),
                  onTap: () {
                    setState(() {
                      _selectedCategory = entry.cat;
                      final visible = _filteredEngines();
                      if (visible.isNotEmpty && !visible.contains(_engine)) {
                        _selectEngine(visible.first);
                      }
                    });
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 5,
                    ),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: active ? c.accentSoft : c.surface,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: active ? c.accent : c.border,
                      ),
                    ),
                    child: Text(
                      '${entry.label} (${entry.count})',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                        color: active ? c.accent : c.textSecondary,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          Expanded(child: buildEngineGridOrList()),
        ] else ...[
          // Tablet & Desktop 2-Pane Split: Left Category Rail | Right Database Cards
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  width: 192,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: c.surfaceSubtle.withValues(alpha: 0.45),
                    border: Border(right: BorderSide(color: c.border)),
                  ),
                  child: ListView(
                    children: [
                      for (final entry in categories)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: InkWell(
                            key: Key(
                              'engine_category_${entry.cat?.name ?? 'all'}',
                            ),
                            borderRadius: BorderRadius.circular(8),
                            onTap: () {
                              setState(() {
                                _selectedCategory = entry.cat;
                                final visible = _filteredEngines();
                                if (visible.isNotEmpty &&
                                    !visible.contains(_engine)) {
                                  _selectEngine(visible.first);
                                }
                              });
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 9,
                              ),
                              decoration: BoxDecoration(
                                color:
                                    _selectedCategory == entry.cat
                                        ? c.accentSoft
                                        : Colors.transparent,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      entry.label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight:
                                            _selectedCategory == entry.cat
                                                ? FontWeight.w700
                                                : FontWeight.w500,
                                        color:
                                            _selectedCategory == entry.cat
                                                ? c.accent
                                                : c.textSecondary,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    '${entry.count}',
                                    style: TextStyle(
                                      fontFamily: DbDeckTheme.monoFontFamily,
                                      fontSize: 11,
                                      color:
                                          _selectedCategory == entry.cat
                                              ? c.accent
                                              : c.textMuted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                Expanded(child: buildEngineGridOrList()),
              ],
            ),
          ),
        ],
        // Wizard Step 1 Footer
        Container(
          padding: EdgeInsets.fromLTRB(
            isCompactPhone ? 12 : 20,
            10,
            isCompactPhone ? 12 : 20,
            12,
          ),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: c.border)),
          ),
          child: Row(
            children: [
              DbEngineIcon(engine: _engine, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isCompactPhone ? _engine.label : 'Selected: ${_engine.label}',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: c.textSecondary,
                  ),
                ),
              ),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Cancel'),
              ),
              const SizedBox(width: 6),
              FilledButton(
                key: const Key('wizard_next_btn'),
                onPressed: () => setState(() => _step = 1),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('Next'),
                    SizedBox(width: 4),
                    Icon(Icons.chevron_right_rounded, size: 18),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _adaptiveFieldPair({
    required bool stack,
    required Widget first,
    required Widget second,
    int firstFlex = 1,
    int secondFlex = 1,
    double gap = 12,
  }) {
    if (stack) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [first, SizedBox(height: gap), second],
      );
    }
    return Row(
      children: [
        Expanded(flex: firstFlex, child: first),
        SizedBox(width: gap),
        Expanded(flex: secondFlex, child: second),
      ],
    );
  }

  Widget _buildLocalFileDatabaseSection(
    DbDeckColors c, {
    required bool isCompactPhone,
  }) {
    final extLabel = LocalDbStorage.defaultExtension(_engine);
    final isDuck = _engine == DbEngineKind.duckDb;
    final pathText = _sqlitePathCtrl.text.trim();
    final targetExists =
        _localDbMode == _LocalDbMode.createNew &&
        pathText.isNotEmpty &&
        pathText != ':memory:' &&
        File(pathText).existsSync();

    return Material(
      color: c.surfaceSubtle,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: c.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.storage_rounded, size: 17, color: c.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${_engine.label} Storage Mode',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: c.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: SegmentedButton<_LocalDbMode>(
              key: const Key('local_db_mode_selector'),
              showSelectedIcon: !isCompactPhone,
              segments: [
                ButtonSegment(
                  value: _LocalDbMode.createNew,
                  icon:
                      isCompactPhone
                          ? null
                          : const Icon(
                            Icons.add_circle_outline_rounded,
                            size: 16,
                          ),
                  label: const Text('Create New'),
                ),
                ButtonSegment(
                  value: _LocalDbMode.openExisting,
                  icon:
                      isCompactPhone
                          ? null
                          : const Icon(Icons.folder_open_rounded, size: 16),
                  label: const Text('Open File'),
                ),
                ButtonSegment(
                  value: _LocalDbMode.inMemory,
                  icon:
                      isCompactPhone
                          ? null
                          : const Icon(Icons.memory_rounded, size: 16),
                  label: const Text('In-Memory'),
                ),
              ],
              selected: {_localDbMode},
              onSelectionChanged: (selection) {
                final next = selection.first;
                setState(() {
                  _localDbMode = next;
                  _testMessage = null;
                  _localFileNotice = null;
                  if (next == _LocalDbMode.createNew) {
                    if (_sqlitePathCtrl.text.trim().isEmpty ||
                        _sqlitePathCtrl.text.trim() == ':memory:') {
                      _customCreatePath = false;
                      _syncCreateFilePathFromName();
                    }
                  } else if (next == _LocalDbMode.openExisting) {
                    if (_sqlitePathCtrl.text.trim() == ':memory:') {
                      _sqlitePathCtrl.clear();
                    }
                  } else {
                    _sqlitePathCtrl.text = ':memory:';
                  }
                });
              },
            ),
          ),
          const SizedBox(height: 12),
          if (_localDbMode == _LocalDbMode.createNew) ...[
            TextFormField(
              key: const Key('new_db_filename_field'),
              controller: _newDbFileNameCtrl,
              decoration: InputDecoration(
                labelText: 'New ${_engine.label} File Name',
                hintText: isDuck ? 'analytics.duckdb' : 'my_database.db',
                helperText: 'Auto-appends $extLabel if omitted',
              ),
              onChanged: (value) {
                setState(() {
                  _customCreatePath = false;
                  _syncCreateFilePathFromName();
                });
              },
              validator:
                  (v) =>
                      (_localDbMode == _LocalDbMode.createNew &&
                              _sqlitePathCtrl.text.trim().isEmpty &&
                              (v == null || v.trim().isEmpty))
                          ? 'File name is required'
                          : null,
            ),
            const SizedBox(height: 10),
            if (isCompactPhone) ...[
              TextFormField(
                key: const Key('sqlite_path_field'),
                controller: _sqlitePathCtrl,
                style: const TextStyle(
                  fontFamily: DbDeckTheme.monoFontFamily,
                  fontSize: 12,
                ),
                decoration: InputDecoration(
                  labelText: 'Destination File Path',
                  hintText:
                      isDuck
                          ? '/path/to/analytics.duckdb'
                          : '/path/to/app.db',
                ),
                onChanged: (_) {
                  setState(() {
                    _customCreatePath = true;
                  });
                },
                validator: (v) {
                  if (_localDbMode != _LocalDbMode.createNew) return null;
                  final trimmed = v?.trim() ?? '';
                  if (trimmed.isEmpty || trimmed == ':memory:') {
                    return 'Enter a file path for the new database';
                  }
                  return null;
                },
              ),
              if (!LocalDbStorage.isMobile ||
                  widget.onPickNewDbPath != null) ...[
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: OutlinedButton.icon(
                    key: const Key('create_db_save_as_btn'),
                    onPressed: _pickNewDatabaseSaveLocation,
                    icon: const Icon(Icons.save_as_outlined, size: 17),
                    label: const Text('Save As...'),
                  ),
                ),
              ],
            ] else
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextFormField(
                      key: const Key('sqlite_path_field'),
                      controller: _sqlitePathCtrl,
                      style: const TextStyle(
                        fontFamily: DbDeckTheme.monoFontFamily,
                        fontSize: 12,
                      ),
                      decoration: InputDecoration(
                        labelText: 'Destination File Path',
                        hintText:
                            isDuck
                                ? '/path/to/analytics.duckdb'
                                : '/path/to/app.db',
                      ),
                      onChanged: (_) {
                        setState(() {
                          _customCreatePath = true;
                        });
                      },
                      validator: (v) {
                        if (_localDbMode != _LocalDbMode.createNew) return null;
                        final trimmed = v?.trim() ?? '';
                        if (trimmed.isEmpty || trimmed == ':memory:') {
                          return 'Enter a file path for the new database';
                        }
                        return null;
                      },
                    ),
                  ),
                  if (!LocalDbStorage.isMobile ||
                      widget.onPickNewDbPath != null) ...[
                    const SizedBox(width: 10),
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: OutlinedButton.icon(
                        key: const Key('create_db_save_as_btn'),
                        onPressed: _pickNewDatabaseSaveLocation,
                        icon: const Icon(Icons.save_as_outlined, size: 17),
                        label: const Text('Save As...'),
                      ),
                    ),
                  ],
                ],
              ),
            const SizedBox(height: 8),
            if (targetExists)
              Container(
                key: const Key('create_db_exists_warning'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: c.warningSoft,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: c.warning.withValues(alpha: 0.35)),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.info_outline_rounded,
                      size: 16,
                      color: c.warning,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'A file already exists at this path — connecting will open the existing database without overwriting it.',
                        style: TextStyle(fontSize: 11.5, color: c.warning),
                      ),
                    ),
                  ],
                ),
              )
            else
              Text(
                LocalDbStorage.isMobile
                    ? 'Stored in DBDeck persistent workspace (full WAL & offline support). Export a copy anytime from Backup & Restore.'
                    : 'Creates a new ${_engine.label} database file (and missing folders) when you connect.',
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.35,
                  color: c.textSecondary,
                ),
              ),
          ] else if (_localDbMode == _LocalDbMode.openExisting) ...[
            if (isCompactPhone) ...[
              TextFormField(
                key: const Key('sqlite_path_field'),
                controller: _sqlitePathCtrl,
                style: const TextStyle(
                  fontFamily: DbDeckTheme.monoFontFamily,
                  fontSize: 12,
                ),
                decoration: InputDecoration(
                  labelText: 'Existing ${_engine.label} File Path',
                  hintText:
                      isDuck
                          ? '/path/to/analytics.duckdb'
                          : '/path/to/app.db',
                ),
                validator: (v) {
                  if (_localDbMode != _LocalDbMode.openExisting) {
                    return null;
                  }
                  final trimmed = v?.trim() ?? '';
                  if (trimmed.isEmpty || trimmed == ':memory:') {
                    return 'Choose or enter an existing database file path';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: OutlinedButton.icon(
                  key: const Key('open_db_choose_file_btn'),
                  onPressed: _pickSqliteFile,
                  icon: const Icon(Icons.folder_open_rounded, size: 17),
                  label: const Text('Choose File'),
                ),
              ),
            ] else
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextFormField(
                      key: const Key('sqlite_path_field'),
                      controller: _sqlitePathCtrl,
                      style: const TextStyle(
                        fontFamily: DbDeckTheme.monoFontFamily,
                        fontSize: 12,
                      ),
                      decoration: InputDecoration(
                        labelText: 'Existing ${_engine.label} File Path',
                        hintText:
                            isDuck
                                ? '/path/to/analytics.duckdb'
                                : '/path/to/app.db',
                      ),
                      validator: (v) {
                        if (_localDbMode != _LocalDbMode.openExisting) {
                          return null;
                        }
                        final trimmed = v?.trim() ?? '';
                        if (trimmed.isEmpty || trimmed == ':memory:') {
                          return 'Choose or enter an existing database file path';
                        }
                        return null;
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: OutlinedButton.icon(
                      key: const Key('open_db_choose_file_btn'),
                      onPressed: _pickSqliteFile,
                      icon: const Icon(Icons.folder_open_rounded, size: 17),
                      label: const Text('Choose File'),
                    ),
                  ),
                ],
              ),
            const SizedBox(height: 6),
            CheckboxListTile(
              key: const Key('open_db_import_workspace_checkbox'),
              contentPadding: EdgeInsets.zero,
              dense: true,
              controlAffinity: ListTileControlAffinity.leading,
              value: _importPickedToWorkspace,
              onChanged:
                  (v) => setState(() => _importPickedToWorkspace = v ?? false),
              title: Text(
                'Import picked file into DBDeck persistent workspace',
                style: TextStyle(fontSize: 12, color: c.textPrimary),
              ),
              subtitle: Text(
                LocalDbStorage.isMobile
                    ? 'Recommended on Android/iOS so edits persist safely outside temporary file-picker caches.'
                    : 'Keep unchecked to open and edit the file directly in its original folder.',
                style: TextStyle(fontSize: 11, color: c.textMuted),
              ),
            ),
            if (_localFileNotice != null) ...[
              const SizedBox(height: 4),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: c.accentSoft,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  _localFileNotice!,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    color: c.accent,
                  ),
                ),
              ),
            ],
          ] else ...[
            Container(
              key: const Key('in_memory_info_card'),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: c.surface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: c.border),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.memory_rounded, size: 18, color: c.accent),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Runs a temporary in-memory ${_engine.label} database (:memory:). Data stays in RAM and is cleared on disconnect — use Backup & Restore to save a $extLabel snapshot or .sql dump anytime.',
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.4,
                        color: c.textSecondary,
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
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    final screenSize = MediaQuery.sizeOf(context);
    final isCompactPhone = screenSize.width < 600;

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
          maxWidth:
              isCompactPhone
                  ? screenSize.width
                  : (_step == 0 ? 740 : 660),
          maxHeight:
              isCompactPhone
                  ? screenSize.height * 0.92
                  : (_step == 0 ? 580 : 760),
        ),
        child:
            _step == 0
                ? _buildEnginePickerStep(c, isCompactPhone: isCompactPhone)
                : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: EdgeInsets.fromLTRB(
                        isCompactPhone ? 12 : 20,
                        14,
                        10,
                        12,
                      ),
                      decoration: BoxDecoration(
                        border: Border(bottom: BorderSide(color: c.border)),
                      ),
                      child: Row(
                        children: [
                          if (widget.initialProfile == null) ...[
                            IconButton(
                              key: const Key('wizard_back_btn'),
                              tooltip: 'Back to database type selection',
                              onPressed: () => setState(() => _step = 0),
                              icon: const Icon(Icons.arrow_back_rounded),
                            ),
                            const SizedBox(width: 4),
                          ],
                          DbEngineIcon(
                            engine: _engine,
                            size: isCompactPhone ? 28 : 32,
                            showBadge: true,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  widget.initialProfile == null
                                      ? 'New ${_engine.label} Connection'
                                      : 'Edit ${_engine.label} Connection',
                                  style: TextStyle(
                                    fontSize: isCompactPhone ? 15 : 16,
                                    fontWeight: FontWeight.w700,
                                    color: c.textPrimary,
                                  ),
                                ),
                                Text(
                                  'Passwords & SSH keys are stored encrypted in OS Keychain / Keystore',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: c.textMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: () => Navigator.of(context).pop(),
                            icon: const Icon(Icons.close_rounded),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: Form(
                        key: _formKey,
                        child: ListView(
                          padding: EdgeInsets.all(isCompactPhone ? 14 : 20),
                          children: [
                    _adaptiveFieldPair(
                      stack: isCompactPhone,
                      firstFlex: 2,
                      secondFlex: 1,
                      first: TextFormField(
                        controller: _nameCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Connection Name',
                        ),
                        validator:
                            (v) =>
                                (v == null || v.trim().isEmpty)
                                    ? 'Required'
                                    : null,
                      ),
                      second: DropdownButtonFormField<DbEnvironmentTag>(
                        value: _environment,
                        decoration: const InputDecoration(
                          labelText: 'Environment',
                        ),
                        items:
                            DbEnvironmentTag.values
                                .map(
                                  (e) => DropdownMenuItem(
                                    value: e,
                                    child: Text(e.label),
                                  ),
                                )
                                .toList(),
                        onChanged: (v) {
                          if (v != null) {
                            setState(() {
                              _environment = v;
                              if (!_accessModeCustomized) {
                                _accessMode = DbAccessMode.recommendedFor(v);
                              }
                            });
                          }
                        },
                      ),
                    ),
                    const SizedBox(height: 14),
                    if (_engine.isFileBased) ...[
                      _buildLocalFileDatabaseSection(
                        c,
                        isCompactPhone: isCompactPhone,
                      ),
                    ] else ...[
                      _adaptiveFieldPair(
                        stack: isCompactPhone,
                        firstFlex: 3,
                        secondFlex: 1,
                        first: TextFormField(
                          controller: _hostCtrl,
                          decoration: InputDecoration(
                            labelText:
                                _engine == DbEngineKind.mongoDb
                                    ? 'Host (or mongodb:// URI)'
                                    : 'Host',
                            hintText:
                                _engine == DbEngineKind.mongoDb
                                    ? '127.0.0.1 or mongodb+srv://...'
                                    : '127.0.0.1',
                          ),
                          validator:
                              (v) =>
                                  (v == null || v.trim().isEmpty)
                                      ? 'Required'
                                      : null,
                        ),
                        second: TextFormField(
                          controller: _portCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'Port'),
                        ),
                      ),
                      const SizedBox(height: 12),
                      _adaptiveFieldPair(
                        stack: isCompactPhone,
                        first: TextFormField(
                          controller: _databaseCtrl,
                          decoration: InputDecoration(
                            labelText:
                                _engine == DbEngineKind.redis
                                    ? 'DB Index (0–15)'
                                    : 'Database Name',
                            hintText:
                                _engine == DbEngineKind.redis
                                    ? '0'
                                    : (_engine == DbEngineKind.mongoDb
                                        ? 'admin'
                                        : null),
                          ),
                        ),
                        second: DropdownButtonFormField<DbSslMode>(
                          value: _sslMode,
                          decoration: const InputDecoration(
                            labelText: 'TLS / SSL Mode',
                          ),
                          items:
                              DbSslMode.values
                                  .map(
                                    (m) => DropdownMenuItem(
                                      value: m,
                                      child: Text(m.label),
                                    ),
                                  )
                                  .toList(),
                          onChanged: (v) {
                            if (v != null) setState(() => _sslMode = v);
                          },
                        ),
                      ),
                      const SizedBox(height: 12),
                      _adaptiveFieldPair(
                        stack: isCompactPhone,
                        first: TextFormField(
                          controller: _userCtrl,
                          decoration: InputDecoration(
                            labelText:
                                _engine == DbEngineKind.redis
                                    ? 'Username (ACL optional)'
                                    : 'Username',
                          ),
                        ),
                        second: TextFormField(
                          key: const Key('db_password_field'),
                          controller: _passCtrl,
                          obscureText: _obscureDbPassword,
                          decoration: InputDecoration(
                            labelText: 'Password',
                            suffixIcon: _passwordVisibilityToggle(
                              buttonKey: const Key('db_password_toggle'),
                              obscured: _obscureDbPassword,
                              onToggle:
                                  () => setState(
                                    () =>
                                        _obscureDbPassword =
                                            !_obscureDbPassword,
                                  ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      // SSH Tunnel Section
                      Material(
                        color: c.surfaceSubtle,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide(color: c.border),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SwitchListTile.adaptive(
                              contentPadding: EdgeInsets.zero,
                              title: Row(
                                children: [
                                  Icon(
                                    Icons.shield_outlined,
                                    size: 18,
                                    color: c.accent,
                                  ),
                                  const SizedBox(width: 8),
                                  const Text(
                                    'SSH Tunnel',
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                              subtitle: const Text(
                                'Forward DB traffic over pure-Rust SSH (russh)',
                                style: TextStyle(fontSize: 12),
                              ),
                              value: _enableSsh,
                              onChanged: (v) => setState(() => _enableSsh = v),
                            ),
                            if (_enableSsh) ...[
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Expanded(
                                    flex: 3,
                                    child: TextFormField(
                                      controller: _sshHostCtrl,
                                      decoration: const InputDecoration(
                                        labelText: 'SSH Bastion Host',
                                      ),
                                      validator:
                                          (v) =>
                                              (_enableSsh &&
                                                      (v == null ||
                                                          v.trim().isEmpty))
                                                  ? 'SSH host required'
                                                  : null,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: TextFormField(
                                      controller: _sshPortCtrl,
                                      keyboardType: TextInputType.number,
                                      decoration: const InputDecoration(
                                        labelText: 'SSH Port',
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              TextFormField(
                                controller: _sshUserCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'SSH Username',
                                ),
                                validator:
                                    (v) =>
                                        (_enableSsh &&
                                                (v == null || v.trim().isEmpty))
                                            ? 'SSH user required'
                                            : null,
                              ),
                              const SizedBox(height: 10),
                              SegmentedButton<bool>(
                                segments: const [
                                  ButtonSegment(
                                    value: false,
                                    label: Text('Password'),
                                  ),
                                  ButtonSegment(
                                    value: true,
                                    label: Text('Private Key (PEM)'),
                                  ),
                                ],
                                selected: {_sshUsePrivateKey},
                                onSelectionChanged:
                                    (s) => setState(() {
                                      _sshUsePrivateKey = s.first;
                                      _keyFileError = null;
                                    }),
                              ),
                              const SizedBox(height: 10),
                              if (!_sshUsePrivateKey)
                                TextFormField(
                                  key: const Key('ssh_password_field'),
                                  controller: _sshPassCtrl,
                                  obscureText: _obscureSshPassword,
                                  decoration: InputDecoration(
                                    labelText: 'SSH Password',
                                    suffixIcon: _passwordVisibilityToggle(
                                      buttonKey: const Key(
                                        'ssh_password_toggle',
                                      ),
                                      obscured: _obscureSshPassword,
                                      onToggle:
                                          () => setState(
                                            () =>
                                                _obscureSshPassword =
                                                    !_obscureSshPassword,
                                          ),
                                    ),
                                  ),
                                )
                              else ...[
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        'SSH Private Key (Paste or Choose File)',
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600,
                                          color: c.textSecondary,
                                        ),
                                      ),
                                    ),
                                    TextButton.icon(
                                      key: const Key('ssh_key_paste_btn'),
                                      onPressed: _pastePrivateKey,
                                      icon: const Icon(
                                        Icons.content_paste_rounded,
                                        size: 15,
                                      ),
                                      label: const Text('Paste'),
                                    ),
                                    const SizedBox(width: 4),
                                    OutlinedButton.icon(
                                      key: const Key('ssh_key_choose_file_btn'),
                                      onPressed: _pickPrivateKeyFile,
                                      icon: const Icon(
                                        Icons.upload_file_rounded,
                                        size: 16,
                                      ),
                                      label: const Text('Choose File'),
                                      style: OutlinedButton.styleFrom(
                                        minimumSize: const Size(40, 34),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                if (_loadedKeyFileName != null) ...[
                                  const SizedBox(height: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 6,
                                    ),
                                    decoration: BoxDecoration(
                                      color: c.accentSoft,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Row(
                                      children: [
                                        Icon(
                                          Icons.vpn_key_outlined,
                                          size: 15,
                                          color: c.accent,
                                        ),
                                        const SizedBox(width: 6),
                                        Expanded(
                                          child: Text(
                                            'Loaded from $_loadedKeyFileName',
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600,
                                              color: c.accent,
                                            ),
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                        InkWell(
                                          onTap: () {
                                            setState(() {
                                              _sshKeyPemCtrl.clear();
                                              _loadedKeyFileName = null;
                                            });
                                          },
                                          child: Icon(
                                            Icons.close_rounded,
                                            size: 16,
                                            color: c.accent,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                                if (_keyFileError != null) ...[
                                  const SizedBox(height: 6),
                                  Text(
                                    _keyFileError!,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: c.danger,
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 8),
                                TextFormField(
                                  key: const Key('ssh_key_pem_field'),
                                  controller: _sshKeyPemCtrl,
                                  maxLines: 4,
                                  onChanged: (_) {
                                    if (_loadedKeyFileName != null) {
                                      setState(() => _loadedKeyFileName = null);
                                    }
                                  },
                                  style: const TextStyle(
                                    fontFamily: DbDeckTheme.monoFontFamily,
                                    fontSize: 12,
                                  ),
                                  decoration: const InputDecoration(
                                    labelText: 'OpenSSH Private Key (PEM)',
                                    hintText:
                                        '-----BEGIN OPENSSH PRIVATE KEY-----',
                                    alignLabelWithHint: true,
                                  ),
                                  validator:
                                      (v) =>
                                          (_enableSsh &&
                                                  _sshUsePrivateKey &&
                                                  (v == null ||
                                                      v.trim().isEmpty))
                                              ? 'Paste a private key or choose a key file'
                                              : null,
                                ),
                                const SizedBox(height: 10),
                                TextFormField(
                                  key: const Key('ssh_passphrase_field'),
                                  controller: _sshPassphraseCtrl,
                                  obscureText: _obscureSshPassphrase,
                                  decoration: InputDecoration(
                                    labelText: 'Key Passphrase (optional)',
                                    suffixIcon: _passwordVisibilityToggle(
                                      buttonKey: const Key(
                                        'ssh_passphrase_toggle',
                                      ),
                                      obscured: _obscureSshPassphrase,
                                      onToggle:
                                          () => setState(
                                            () =>
                                                _obscureSshPassphrase =
                                                    !_obscureSshPassphrase,
                                          ),
                                    ),
                                  ),
                                ),
                              ],
                              const SizedBox(height: 10),
                              TextFormField(
                                controller: _sshFingerprintCtrl,
                                decoration: const InputDecoration(
                                  labelText:
                                      'Expected SHA-256 Host Fingerprint (optional)',
                                  hintText: 'SHA256:...',
                                ),
                              ),
                            ],
                          ],
                        ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: c.surfaceSubtle,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: c.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                Icons.verified_user_outlined,
                                size: 17,
                                color: c.accent,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                'Access Mode',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                  color: c.textPrimary,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          SizedBox(
                            width: double.infinity,
                            child: SegmentedButton<DbAccessMode>(
                              key: const Key('access_mode_selector'),
                              showSelectedIcon: !isCompactPhone,
                              segments: [
                                ButtonSegment(
                                  value: DbAccessMode.read,
                                  icon:
                                      isCompactPhone
                                          ? null
                                          : const Icon(
                                            Icons.visibility_outlined,
                                            size: 16,
                                          ),
                                  label: const Text('Read'),
                                ),
                                ButtonSegment(
                                  value: DbAccessMode.readWrite,
                                  icon:
                                      isCompactPhone
                                          ? null
                                          : const Icon(
                                            Icons.edit_note_rounded,
                                            size: 16,
                                          ),
                                  label: const Text('Read-Write'),
                                ),
                                ButtonSegment(
                                  value: DbAccessMode.full,
                                  icon:
                                      isCompactPhone
                                          ? null
                                          : const Icon(
                                            Icons.admin_panel_settings_outlined,
                                            size: 16,
                                          ),
                                  label: const Text('Full'),
                                ),
                              ],
                              selected: {_accessMode},
                              onSelectionChanged: (set) {
                                setState(() {
                                  _accessMode = set.first;
                                  _accessModeCustomized = true;
                                });
                              },
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _accessMode.description,
                            style: TextStyle(
                              fontSize: 12,
                              height: 1.4,
                              color: c.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            // Pinned Test Connection status banner — always visible above footer
            if (_testMessage != null)
              Container(
                key: const Key('test_connection_banner'),
                margin: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: _testSucceeded ? c.successSoft : c.dangerSoft,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: (_testSucceeded ? c.success : c.danger).withValues(
                      alpha: 0.35,
                    ),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: Icon(
                        _testSucceeded
                            ? Icons.check_circle_rounded
                            : Icons.error_rounded,
                        size: 18,
                        color: _testSucceeded ? c.success : c.danger,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _testSucceeded
                                ? 'Connection Successful'
                                : 'Connection Failed',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: _testSucceeded ? c.success : c.danger,
                            ),
                          ),
                          const SizedBox(height: 2),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxHeight: 72),
                            child: SingleChildScrollView(
                              child: SelectableText(
                                _testMessage!,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: c.textPrimary,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (!_testSucceeded)
                      IconButton(
                        tooltip: 'Copy error',
                        visualDensity: VisualDensity.compact,
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: _testMessage!));
                        },
                        icon: Icon(
                          Icons.copy_rounded,
                          size: 15,
                          color: c.danger,
                        ),
                      ),
                    IconButton(
                      tooltip: 'Dismiss',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => setState(() => _testMessage = null),
                      icon: Icon(
                        Icons.close_rounded,
                        size: 16,
                        color: c.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
            Container(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: c.border)),
              ),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: _testing ? null : _runTest,
                    icon:
                        _testing
                            ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                            : const Icon(Icons.network_check_rounded, size: 17),
                    label: Text(_testing ? 'Testing...' : 'Test Connection'),
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('Cancel'),
                      ),
                      OutlinedButton.icon(
                        key: const Key('connection_save_only_btn'),
                        onPressed: () {
                          if (_formKey.currentState!.validate()) {
                            Navigator.of(context).pop(
                              ConnectionDialogResult(
                                profile: _buildProfile(),
                                connectImmediately: false,
                              ),
                            );
                          }
                        },
                        icon: const Icon(
                          Icons.bookmark_added_outlined,
                          size: 17,
                        ),
                        label: const Text('Save'),
                      ),
                      FilledButton.icon(
                        key: const Key('connection_save_connect_btn'),
                        onPressed: () {
                          if (_formKey.currentState!.validate()) {
                            Navigator.of(context).pop(
                              ConnectionDialogResult(
                                profile: _buildProfile(),
                                connectImmediately: true,
                              ),
                            );
                          }
                        },
                        icon: const Icon(Icons.bolt_rounded, size: 17),
                        label: const Text('Connect'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
