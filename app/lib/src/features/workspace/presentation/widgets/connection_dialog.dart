import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/services/local_db_storage.dart';
import '../../../../core/theme/dbdeck_theme.dart';
import '../../../../core/widgets/db_engine_icon.dart';
import '../../models/workspace_models.dart';
import '../../services/connection_uri_parser.dart';

part 'connection_dialog_engine_picker.dart';
part 'connection_dialog_local_storage.dart';

enum _LocalDbMode { createNew, openExisting, inMemory }

class _PasteConnectionUrlDialog extends StatefulWidget {
  const _PasteConnectionUrlDialog();

  @override
  State<_PasteConnectionUrlDialog> createState() =>
      _PasteConnectionUrlDialogState();
}

class _PasteConnectionUrlDialogState extends State<_PasteConnectionUrlDialog> {
  final TextEditingController _uriCtrl = TextEditingController();
  String? _parseError;

  @override
  void initState() {
    super.initState();
    Clipboard.getData(Clipboard.kTextPlain)
        .then((clip) {
          if (!mounted || _uriCtrl.text.isNotEmpty) return;
          final clipText = clip?.text?.trim() ?? '';
          if (clipText.contains('://') &&
              RegExp(
                r'^(postgres|postgresql|pg|mysql|mysql2|mariadb|mongodb|mongodb\+srv|mongo|redis|rediss|sqlite|sqlite3|duckdb)://',
                caseSensitive: false,
              ).hasMatch(clipText)) {
            _uriCtrl.text = clipText;
          }
        })
        .catchError((_) {});
  }

  @override
  void dispose() {
    _uriCtrl.dispose();
    super.dispose();
  }

  void _apply() {
    try {
      final res = ConnectionUriParser.parse(_uriCtrl.text);
      Navigator.of(context).pop(res);
    } on FormatException catch (e) {
      setState(() => _parseError = e.message);
    } catch (e) {
      setState(() => _parseError = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Row(
        children: [
          Icon(Icons.link_rounded, size: 20),
          SizedBox(width: 8),
          Text('Import from Connection URL'),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Paste a PostgreSQL, MySQL, MariaDB, MongoDB, Redis, SQLite, or DuckDB connection string to auto-fill all fields.',
                style: TextStyle(fontSize: 12.5),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('paste_connection_url_field'),
                controller: _uriCtrl,
                autofocus: true,
                autocorrect: false,
                enableSuggestions: false,
                smartQuotesType: SmartQuotesType.disabled,
                smartDashesType: SmartDashesType.disabled,
                maxLines: 3,
                minLines: 1,
                style: const TextStyle(
                  fontFamily: DbDeckTheme.monoFontFamily,
                  fontSize: 12.5,
                ),
                decoration: const InputDecoration(
                  labelText: 'Connection URL',
                  hintText:
                      'postgres://user:pass@host:5432/mydb?sslmode=require',
                ),
                onChanged: (_) {
                  if (_parseError != null) {
                    setState(() => _parseError = null);
                  }
                },
                onSubmitted: (_) => _apply(),
              ),
              if (_parseError != null) ...[
                const SizedBox(height: 8),
                Text(
                  _parseError!,
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.error,
                  ),
                ),
              ],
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
          key: const Key('paste_connection_url_apply_btn'),
          onPressed: _apply,
          icon: const Icon(Icons.check_rounded, size: 17),
          label: const Text('Apply URL'),
        ),
      ],
    );
  }
}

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
    this.isEditingActiveSession = false,
    this.hasActiveTransactionOrEdits = false,
    this.onPickPrivateKeyFile,
    this.onPickSqliteFile,
    this.onPickNewDbPath,
    this.defaultDatabasesDirPath,
  });

  final Future<int> Function(ConnectionProfile profile) onTestConnection;
  final ConnectionProfile? initialProfile;

  /// When true, the user is editing the currently connected profile.
  final bool isEditingActiveSession;

  /// Guardrail flag: disables Save & Reconnect while a transaction or staged edits are uncommitted.
  final bool hasActiveTransactionOrEdits;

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
  void _update(VoidCallback fn) => setState(fn);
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
  bool _obscureSshKeyPem = true;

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
        _obscureSshKeyPem = true;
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
      _obscureSshKeyPem = true;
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

  String _describePemKey(String pem) {
    final trimmed = pem.trim();
    final firstLine = trimmed.split('\n').first.toUpperCase();
    final String kind;
    if (firstLine.contains('OPENSSH PRIVATE KEY')) {
      kind = 'OpenSSH Private Key';
    } else if (firstLine.contains('RSA PRIVATE KEY')) {
      kind = 'RSA Private Key';
    } else if (firstLine.contains('EC PRIVATE KEY')) {
      kind = 'EC Private Key';
    } else if (firstLine.contains('ENCRYPTED PRIVATE KEY')) {
      kind = 'Encrypted Private Key';
    } else if (firstLine.contains('PRIVATE KEY')) {
      kind = 'PEM Private Key';
    } else {
      kind = 'Private Key';
    }
    return '$kind · ${trimmed.length} chars';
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

  Future<void> _openPasteConnectionUrlDialog() async {
    final parsed = await showDialog<ParsedConnectionUri>(
      context: context,
      builder: (_) => const _PasteConnectionUrlDialog(),
    );
    if (parsed == null || !mounted) return;
    _applyParsedUri(parsed);
  }

  void _applyParsedUri(ParsedConnectionUri parsed) {
    setState(() {
      _engine = parsed.engine;
      _step = 1;
      _testMessage = 'Parsed ${parsed.engine.label} connection URL.';
      _testSucceeded = true;

      if (widget.initialProfile == null &&
          parsed.suggestedName != null &&
          (_nameCtrl.text.trim().isEmpty ||
              _nameCtrl.text.trim() == 'Primary Database')) {
        _nameCtrl.text = parsed.suggestedName!;
      }

      if (parsed.engine.isFileBased) {
        if (parsed.isInMemory || parsed.filePath == ':memory:') {
          _localDbMode = _LocalDbMode.inMemory;
          _sqlitePathCtrl.text = ':memory:';
        } else if (parsed.filePath != null && parsed.filePath!.isNotEmpty) {
          final exists = File(parsed.filePath!).existsSync();
          _localDbMode =
              exists ? _LocalDbMode.openExisting : _LocalDbMode.createNew;
          _customCreatePath = _localDbMode == _LocalDbMode.createNew;
          _sqlitePathCtrl.text = parsed.filePath!;
          final base = parsed.filePath!.split(RegExp(r'[\\/]')).last;
          if (base.isNotEmpty) _newDbFileNameCtrl.text = base;
        }
      } else {
        if (parsed.host != null) _hostCtrl.text = parsed.host!;
        if (parsed.port != null) {
          _portCtrl.text = '${parsed.port}';
        } else if (parsed.engine.defaultPort != null) {
          _portCtrl.text = '${parsed.engine.defaultPort}';
        }
        _databaseCtrl.text =
            parsed.database ??
            (parsed.engine == DbEngineKind.redis ? '0' : '');
        _userCtrl.text = parsed.username ?? '';
        _passCtrl.text = parsed.password ?? '';
        if (parsed.sslMode != null) {
          _sslMode = parsed.sslMode!;
        }
      }
    });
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
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: c.textMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            key: const Key('connection_step1_paste_url_btn'),
                            tooltip: 'Import from Connection URL',
                            onPressed: _openPasteConnectionUrlDialog,
                            icon: const Icon(Icons.link_rounded, size: 20),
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
                    if (widget.isEditingActiveSession) ...[
                      Container(
                        key: const Key('active_session_edit_banner'),
                        margin: const EdgeInsets.only(bottom: 14),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color:
                              widget.hasActiveTransactionOrEdits
                                  ? c.warningSoft
                                  : c.accentSoft,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: (widget.hasActiveTransactionOrEdits
                                    ? c.warning
                                    : c.accent)
                                .withValues(alpha: 0.35),
                          ),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              widget.hasActiveTransactionOrEdits
                                  ? Icons.warning_amber_rounded
                                  : Icons.info_outline_rounded,
                              size: 17,
                              color:
                                  widget.hasActiveTransactionOrEdits
                                      ? c.warning
                                      : c.accent,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                widget.hasActiveTransactionOrEdits
                                    ? 'Active transaction or unsaved staged edits detected. Commit or rollback before reconnecting, or use Save Only.'
                                    : 'This connection is currently active. Save Only updates stored settings; Save & Reconnect restarts the session with your new config.',
                                style: TextStyle(
                                  fontSize: 12,
                                  height: 1.4,
                                  color:
                                      widget.hasActiveTransactionOrEdits
                                          ? c.warning
                                          : c.accent,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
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
                          autocorrect: false,
                          enableSuggestions: false,
                          smartQuotesType: SmartQuotesType.disabled,
                          smartDashesType: SmartDashesType.disabled,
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
                          autocorrect: false,
                          enableSuggestions: false,
                          smartQuotesType: SmartQuotesType.disabled,
                          smartDashesType: SmartDashesType.disabled,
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
                          autocorrect: false,
                          enableSuggestions: false,
                          smartQuotesType: SmartQuotesType.disabled,
                          smartDashesType: SmartDashesType.disabled,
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
                          autocorrect: false,
                          enableSuggestions: false,
                          smartQuotesType: SmartQuotesType.disabled,
                          smartDashesType: SmartDashesType.disabled,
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
                                      autocorrect: false,
                                      enableSuggestions: false,
                                      smartQuotesType: SmartQuotesType.disabled,
                                      smartDashesType: SmartDashesType.disabled,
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
                                autocorrect: false,
                                enableSuggestions: false,
                                smartQuotesType: SmartQuotesType.disabled,
                                smartDashesType: SmartDashesType.disabled,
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
                                  autocorrect: false,
                                  enableSuggestions: false,
                                  smartQuotesType: SmartQuotesType.disabled,
                                  smartDashesType: SmartDashesType.disabled,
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
                                if (_sshKeyPemCtrl.text.trim().isNotEmpty &&
                                    _obscureSshKeyPem)
                                  Container(
                                    key: const Key('ssh_key_masked_card'),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 10,
                                    ),
                                    decoration: BoxDecoration(
                                      color: c.surface,
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(color: c.borderStrong),
                                    ),
                                    child: Row(
                                      children: [
                                        Icon(
                                          Icons.lock_outline_rounded,
                                          size: 18,
                                          color: c.success,
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                _describePemKey(
                                                  _sshKeyPemCtrl.text,
                                                ),
                                                style: TextStyle(
                                                  fontSize: 12.5,
                                                  fontWeight: FontWeight.w600,
                                                  color: c.textPrimary,
                                                ),
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                '••••••••••••••••••••••••••••••••  (hidden for privacy)',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontFamily:
                                                      DbDeckTheme.monoFontFamily,
                                                  fontSize: 11,
                                                  color: c.textMuted,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        IconButton(
                                          key: const Key(
                                            'ssh_key_visibility_toggle',
                                          ),
                                          tooltip: 'Reveal private key',
                                          visualDensity: VisualDensity.compact,
                                          onPressed:
                                              () => setState(
                                                () => _obscureSshKeyPem = false,
                                              ),
                                          icon: const Icon(
                                            Icons.visibility_outlined,
                                            size: 18,
                                          ),
                                        ),
                                        IconButton(
                                          key: const Key('ssh_key_clear_btn'),
                                          tooltip: 'Remove private key',
                                          visualDensity: VisualDensity.compact,
                                          onPressed:
                                              () => setState(() {
                                                _sshKeyPemCtrl.clear();
                                                _loadedKeyFileName = null;
                                                _obscureSshKeyPem = true;
                                              }),
                                          icon: Icon(
                                            Icons.delete_outline_rounded,
                                            size: 18,
                                            color: c.danger,
                                          ),
                                        ),
                                      ],
                                    ),
                                  )
                                else
                                  TextFormField(
                                    key: const Key('ssh_key_pem_field'),
                                    controller: _sshKeyPemCtrl,
                                    maxLines: 4,
                                    autocorrect: false,
                                    enableSuggestions: false,
                                    smartQuotesType: SmartQuotesType.disabled,
                                    smartDashesType: SmartDashesType.disabled,
                                    onChanged: (_) {
                                      setState(() {
                                        if (_loadedKeyFileName != null) {
                                          _loadedKeyFileName = null;
                                        }
                                      });
                                    },
                                    style: const TextStyle(
                                      fontFamily: DbDeckTheme.monoFontFamily,
                                      fontSize: 12,
                                    ),
                                    decoration: InputDecoration(
                                      labelText: 'OpenSSH Private Key (PEM)',
                                      hintText:
                                          '-----BEGIN OPENSSH PRIVATE KEY-----',
                                      alignLabelWithHint: true,
                                      suffixIcon:
                                          _sshKeyPemCtrl.text.trim().isNotEmpty
                                              ? IconButton(
                                                key: const Key(
                                                  'ssh_key_visibility_toggle',
                                                ),
                                                tooltip: 'Hide private key',
                                                onPressed:
                                                    () => setState(
                                                      () =>
                                                          _obscureSshKeyPem =
                                                              true,
                                                    ),
                                                icon: const Icon(
                                                  Icons.visibility_off_outlined,
                                                  size: 18,
                                                ),
                                              )
                                              : null,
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
                                  autocorrect: false,
                                  enableSuggestions: false,
                                  smartQuotesType: SmartQuotesType.disabled,
                                  smartDashesType: SmartDashesType.disabled,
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
                                autocorrect: false,
                                enableSuggestions: false,
                                smartQuotesType: SmartQuotesType.disabled,
                                smartDashesType: SmartDashesType.disabled,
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
                        label: Text(
                          widget.isEditingActiveSession ? 'Save Only' : 'Save',
                        ),
                      ),
                      FilledButton.icon(
                        key: const Key('connection_save_connect_btn'),
                        onPressed:
                            (widget.isEditingActiveSession &&
                                    widget.hasActiveTransactionOrEdits)
                                ? null
                                : () {
                                  if (_formKey.currentState!.validate()) {
                                    Navigator.of(context).pop(
                                      ConnectionDialogResult(
                                        profile: _buildProfile(),
                                        connectImmediately: true,
                                      ),
                                    );
                                  }
                                },
                        icon: Icon(
                          widget.isEditingActiveSession
                              ? Icons.refresh_rounded
                              : Icons.bolt_rounded,
                          size: 17,
                        ),
                        label: Text(
                          widget.isEditingActiveSession
                              ? 'Save & Reconnect'
                              : 'Connect',
                        ),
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
