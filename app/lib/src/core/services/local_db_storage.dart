import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../../features/workspace/models/workspace_models.dart';

/// Cross-platform filesystem helper for embedded file-based databases
/// (SQLite & DuckDB) and persistent backup exports across Desktop, Android, and iOS.
class LocalDbStorage {
  const LocalDbStorage._();

  static bool get isMobile => Platform.isAndroid || Platform.isIOS;

  static String defaultExtension(DbEngineKind engine) => switch (engine) {
    DbEngineKind.duckDb => '.duckdb',
    _ => '.db',
  };

  static List<String> allowedExtensions(DbEngineKind engine) => switch (engine) {
    DbEngineKind.duckDb => const ['duckdb', 'ddb'],
    _ => const ['db', 'sqlite', 'sqlite3', 'db3'],
  };

  /// Cleans a user-entered file name and appends the engine's default extension
  /// if it does not already carry one of the engine's recognized extensions.
  static String ensureFileName(String rawName, DbEngineKind engine) {
    var cleaned =
        rawName
            .trim()
            .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]+'), '_')
            .replaceAll(RegExp(r'\s+'), '_')
            .replaceAll(RegExp(r'^_+|_+$'), '');
    if (cleaned.isEmpty) {
      cleaned = engine == DbEngineKind.duckDb ? 'analytics' : 'database';
    }
    final lower = cleaned.toLowerCase();
    final hasKnownExt = allowedExtensions(
      engine,
    ).any((ext) => lower.endsWith('.$ext'));
    if (hasKnownExt) return cleaned;
    return '$cleaned${defaultExtension(engine)}';
  }

  /// Replaces a file name's extension when the user switches between SQLite and DuckDB.
  static String switchEngineExtension(String fileName, DbEngineKind target) {
    var trimmed = fileName.trim();
    if (trimmed.isEmpty) {
      return ensureFileName('', target);
    }
    final allExts = [
      ...allowedExtensions(DbEngineKind.sqlite),
      ...allowedExtensions(DbEngineKind.duckDb),
    ];
    final lower = trimmed.toLowerCase();
    for (final ext in allExts) {
      if (lower.endsWith('.$ext')) {
        trimmed = trimmed.substring(0, trimmed.length - ext.length - 1);
        break;
      }
    }
    return ensureFileName(trimmed, target);
  }

  /// Persistent directory for managed local SQLite & DuckDB files.
  ///
  /// - Android / iOS: `<ApplicationDocumentsDirectory>/databases`
  ///   (full POSIX access for WAL/journal files without Scoped Storage issues).
  /// - Desktop: `<ApplicationDocumentsDirectory>/DBDeck/databases`
  /// - Headless / test fallback: `<systemTemp>/dbdeck_databases`
  static Future<Directory> getDefaultDatabasesDir() async {
    final sep = Platform.pathSeparator;
    try {
      final docs = await getApplicationDocumentsDirectory();
      final sub = isMobile ? 'databases' : 'DBDeck${sep}databases';
      final dir = Directory('${docs.path}$sep$sub');
      if (!dir.existsSync()) {
        await dir.create(recursive: true);
      }
      return dir;
    } catch (_) {
      final fallback = Directory(
        '${Directory.systemTemp.path}${sep}dbdeck_databases',
      );
      if (!fallback.existsSync()) {
        await fallback.create(recursive: true);
      }
      return fallback;
    }
  }

  /// Persistent directory for DBDeck backup files.
  static Future<Directory> getDefaultBackupsDir() async {
    final sep = Platform.pathSeparator;
    try {
      final docs = await getApplicationDocumentsDirectory();
      final sub = isMobile ? 'backups' : 'DBDeck${sep}backups';
      final dir = Directory('${docs.path}$sep$sub');
      if (!dir.existsSync()) {
        await dir.create(recursive: true);
      }
      return dir;
    } catch (_) {
      final fallback = Directory(
        '${Directory.systemTemp.path}${sep}dbdeck_backups',
      );
      if (!fallback.existsSync()) {
        await fallback.create(recursive: true);
      }
      return fallback;
    }
  }

  /// Builds a clean absolute path for a brand-new database file.
  static Future<String> buildNewDatabasePath({
    required DbEngineKind engine,
    required String fileName,
    String? directoryPath,
  }) async {
    final sep = Platform.pathSeparator;
    final dirPath =
        (directoryPath != null && directoryPath.trim().isNotEmpty)
            ? directoryPath.trim()
            : (await getDefaultDatabasesDir()).path;
    final normalizedDir =
        dirPath.endsWith(sep) || dirPath.endsWith('/')
            ? dirPath.substring(0, dirPath.length - 1)
            : dirPath;
    final finalName = ensureFileName(fileName, engine);
    return '$normalizedDir$sep$finalName';
  }

  /// Imports a picked file (e.g. from Android/iOS FilePicker cache) into the
  /// persistent DBDeck workspace directory so edits are never lost when the OS
  /// purges temporary caches. Never overwrites an existing file.
  static Future<String> importIntoWorkspace({
    required String sourcePath,
    required DbEngineKind engine,
    String? preferredFileName,
  }) async {
    final src = File(sourcePath);
    if (!src.existsSync()) {
      throw FileSystemException('Selected database file not found', sourcePath);
    }

    final targetDir = await getDefaultDatabasesDir();
    final sep = Platform.pathSeparator;

    // If the file is already inside our persistent workspace directory, reuse it directly.
    final normalizedSource = src.absolute.path;
    final normalizedDir = targetDir.absolute.path;
    if (normalizedSource.startsWith('$normalizedDir$sep')) {
      return normalizedSource;
    }

    final rawName =
        (preferredFileName != null && preferredFileName.trim().isNotEmpty)
            ? preferredFileName.trim()
            : normalizedSource.split(RegExp(r'[\\/]')).last;
    final safeName = ensureFileName(rawName, engine);

    final dotIdx = safeName.lastIndexOf('.');
    final stem = dotIdx > 0 ? safeName.substring(0, dotIdx) : safeName;
    final ext = dotIdx > 0 ? safeName.substring(dotIdx) : '';

    var candidate = File('${targetDir.path}$sep$safeName');
    var suffix = 2;
    while (candidate.existsSync()) {
      candidate = File('${targetDir.path}$sep${stem}_$suffix$ext');
      suffix++;
    }

    await src.copy(candidate.path);
    return candidate.path;
  }

  /// Converts a [FilePicker] [Uri] result into a readable local file path or URI string.
  static String formatPickedUri(Uri uri) =>
      uri.scheme == 'file' ? uri.toFilePath() : uri.toString();

  /// Returns a real local filesystem path for a picked [PlatformFile].
  /// On Android SAF (`content://`) where `file.path` is null, streams bytes
  /// to a local file in the temporary directory so native Rust drivers can open it.
  static Future<String?> materializePickedFile(PlatformFile file) async {
    final directPath = file.path;
    if (directPath != null && directPath.trim().isNotEmpty) {
      return directPath.trim();
    }
    final bytes = await file.readAsBytes();
    final safeName =
        file.name.trim().isEmpty
            ? 'picked_${DateTime.now().millisecondsSinceEpoch}'
            : file.name.trim().replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final tempDir = await Directory.systemTemp.createTemp('dbdeck_picked_');
    final outFile = File('${tempDir.path}${Platform.pathSeparator}$safeName');
    await outFile.writeAsBytes(bytes, flush: true);
    return outFile.path;
  }

  /// Exports a local file (such as a `.db`, `.duckdb`, `.sql`, or `.sql.gz` snapshot)
  /// to a user-chosen destination across Desktop (Save As dialog) and Mobile (SAF / Files).
  /// Returns the destination path/message if saved, or `null` if the user cancelled.
  static Future<String?> exportFileToUserLocation({
    required String sourcePath,
    required String suggestedFileName,
    String dialogTitle = 'Export Database File',
  }) async {
    final sourceFile = File(sourcePath);
    if (!sourceFile.existsSync()) {
      throw FileSystemException('Source file does not exist', sourcePath);
    }

    final bytes = await sourceFile.readAsBytes();
    final saved = await FilePicker.saveFile(
      dialogTitle: dialogTitle,
      fileName: suggestedFileName,
      bytes: bytes,
    );
    if (saved == null) return null;
    final formatted = formatPickedUri(saved).trim();
    return formatted.isEmpty ? null : formatted;
  }
}
