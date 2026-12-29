import '../models/workspace_models.dart';

/// Parsed fields from a pasted database connection URL / URI.
class ParsedConnectionUri {
  const ParsedConnectionUri({
    required this.engine,
    this.host,
    this.port,
    this.database,
    this.username,
    this.password,
    this.filePath,
    this.sslMode,
    this.suggestedName,
    this.isInMemory = false,
  });

  final DbEngineKind engine;
  final String? host;
  final int? port;
  final String? database;
  final String? username;
  final String? password;
  final String? filePath;
  final DbSslMode? sslMode;
  final String? suggestedName;
  final bool isInMemory;
}

/// Parses standard database connection strings (`postgres://`, `mysql://`,
/// `mariadb://`, `mongodb://`, `mongodb+srv://`, `redis://`, `rediss://`,
/// `sqlite://`, `duckdb://`, or direct local `.db`/`.duckdb` paths).
class ConnectionUriParser {
  ConnectionUriParser._();

  static ParsedConnectionUri parse(String rawInput) {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('Connection URL cannot be empty.');
    }

    // Handle bare file paths for SQLite / DuckDB (e.g. /path/to/app.db or C:\data\analytics.duckdb)
    if (!trimmed.contains('://')) {
      final lower = trimmed.toLowerCase();
      if (lower == ':memory:') {
        return const ParsedConnectionUri(
          engine: DbEngineKind.sqlite,
          filePath: ':memory:',
          isInMemory: true,
          suggestedName: 'In-Memory SQLite',
        );
      }
      if (lower.endsWith('.duckdb') || lower.endsWith('.ddb')) {
        return ParsedConnectionUri(
          engine: DbEngineKind.duckDb,
          filePath: trimmed,
          suggestedName: _fileBaseName(trimmed),
        );
      }
      if (lower.endsWith('.db') ||
          lower.endsWith('.sqlite') ||
          lower.endsWith('.sqlite3')) {
        return ParsedConnectionUri(
          engine: DbEngineKind.sqlite,
          filePath: trimmed,
          suggestedName: _fileBaseName(trimmed),
        );
      }
      throw const FormatException(
        'Missing URL scheme. Expected postgres://, mysql://, mariadb://, mongodb://, redis://, sqlite://, or duckdb://',
      );
    }

    final schemeEnd = trimmed.indexOf('://');
    final scheme = trimmed.substring(0, schemeEnd).toLowerCase();

    // Handle sqlite:// and duckdb:// specially so Windows/Unix file paths stay intact
    if (scheme == 'sqlite' || scheme == 'sqlite3' || scheme == 'duckdb') {
      final engine =
          scheme == 'duckdb' ? DbEngineKind.duckDb : DbEngineKind.sqlite;
      var remainder = trimmed.substring(schemeEnd + 3);
      final queryIdx = remainder.indexOf('?');
      if (queryIdx >= 0) {
        remainder = remainder.substring(0, queryIdx);
      }
      final decoded = Uri.decodeFull(remainder).trim();
      if (decoded.isEmpty || decoded == ':memory:' || decoded == '/:memory:') {
        return ParsedConnectionUri(
          engine: engine,
          filePath: ':memory:',
          isInMemory: true,
          suggestedName: 'In-Memory ${engine.label}',
        );
      }
      // Normalize triple-slash Windows paths like sqlite:///C:/foo/bar.db -> C:/foo/bar.db
      var filePath = decoded;
      if (RegExp(r'^/[A-Za-z]:[/\\]').hasMatch(filePath)) {
        filePath = filePath.substring(1);
      }
      return ParsedConnectionUri(
        engine: engine,
        filePath: filePath,
        suggestedName: _fileBaseName(filePath),
      );
    }

    final engine = _schemeToEngine(scheme);
    if (engine == null) {
      throw FormatException(
        'Unsupported URL scheme "$scheme://". Supported: postgres, postgresql, mysql, mariadb, mongodb, mongodb+srv, redis, rediss, sqlite, duckdb.',
      );
    }

    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.host.isEmpty) {
      throw const FormatException(
        'Invalid connection URL format. Check host, port, and special characters in password.',
      );
    }

    String? username;
    String? password;
    if (uri.userInfo.isNotEmpty) {
      final colonIdx = uri.userInfo.indexOf(':');
      if (colonIdx >= 0) {
        final rawUser = uri.userInfo.substring(0, colonIdx);
        final rawPass = uri.userInfo.substring(colonIdx + 1);
        username = rawUser.isEmpty ? null : Uri.decodeComponent(rawUser);
        password = rawPass.isEmpty ? null : Uri.decodeComponent(rawPass);
      } else {
        username = Uri.decodeComponent(uri.userInfo);
      }
    }

    String? database;
    if (uri.path.isNotEmpty && uri.path != '/') {
      final stripped =
          uri.path.startsWith('/') ? uri.path.substring(1) : uri.path;
      if (stripped.isNotEmpty) {
        database = Uri.decodeComponent(stripped);
      }
    }

    final qp = _lowercaseQueryParams(uri.queryParameters);
    var sslMode = _parseSslMode(qp, scheme: scheme);

    // For mongodb+srv://, preserve the full URI as host if query options or SRV are present
    // while still extracting username/password/db cleanly, OR keep host as full srv URI
    // because dbdeck-driver-mongodb recognizes mongodb+srv:// in host!
    final String effectiveHost;
    final int? effectivePort;
    if (scheme == 'mongodb+srv') {
      // Strip credentials from host field since username/password are stored separately in vault
      effectiveHost = 'mongodb+srv://${uri.host}';
      effectivePort = null;
      sslMode ??= DbSslMode.require;
    } else {
      effectiveHost = uri.host;
      effectivePort = uri.hasPort ? uri.port : engine.defaultPort;
    }

    final suggested = _suggestProfileName(
      engine: engine,
      host: uri.host,
      database: database,
    );

    return ParsedConnectionUri(
      engine: engine,
      host: effectiveHost,
      port: effectivePort,
      database: database,
      username: username,
      password: password,
      sslMode: sslMode,
      suggestedName: suggested,
    );
  }

  static DbEngineKind? _schemeToEngine(String scheme) => switch (scheme) {
    'postgres' || 'postgresql' || 'pg' => DbEngineKind.postgres,
    'mysql' || 'mysql2' => DbEngineKind.mysql,
    'mariadb' => DbEngineKind.mariaDb,
    'mongodb' || 'mongodb+srv' || 'mongo' => DbEngineKind.mongoDb,
    'redis' || 'rediss' => DbEngineKind.redis,
    _ => null,
  };

  static Map<String, String> _lowercaseQueryParams(Map<String, String> params) {
    final out = <String, String>{};
    params.forEach((k, v) {
      out[k.toLowerCase()] = v.trim().toLowerCase();
    });
    return out;
  }

  static DbSslMode? _parseSslMode(
    Map<String, String> qp, {
    required String scheme,
  }) {
    if (scheme == 'rediss') return DbSslMode.require;

    final rawMode = qp['sslmode'] ?? qp['ssl-mode'] ?? qp['ssl_mode'];
    if (rawMode != null) {
      switch (rawMode) {
        case 'disable' || 'disabled' || 'false' || '0' || 'none':
          return DbSslMode.disable;
        case 'allow' || 'prefer' || 'preferred':
          return DbSslMode.prefer;
        case 'require' || 'required' || 'true' || '1':
          return DbSslMode.require;
        case 'verify-ca' || 'verify-full' || 'verify_full' || 'verify_identity':
          return DbSslMode.verifyFull;
      }
    }

    final tlsFlag = qp['tls'] ?? qp['ssl'];
    if (tlsFlag != null) {
      if (tlsFlag == 'true' || tlsFlag == '1') return DbSslMode.require;
      if (tlsFlag == 'false' || tlsFlag == '0') return DbSslMode.disable;
    }

    return null;
  }

  static String _fileBaseName(String path) {
    final normalized = path.replaceAll('\\', '/');
    final seg = normalized.split('/').where((s) => s.isNotEmpty).lastOrNull;
    if (seg == null || seg.isEmpty) return 'Local Database';
    final dot = seg.lastIndexOf('.');
    return dot > 0 ? seg.substring(0, dot) : seg;
  }

  static String _suggestProfileName({
    required DbEngineKind engine,
    required String host,
    String? database,
  }) {
    final cleanHost = host.split('.').first;
    if (database != null && database.isNotEmpty) {
      return '${engine.label} · $database ($cleanHost)';
    }
    return '${engine.label} · $cleanHost';
  }
}
