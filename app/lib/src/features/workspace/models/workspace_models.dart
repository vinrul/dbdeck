// Domain models used across the Flutter presentation layer.
// Kept decoupled from FFI wire types so UI components remain clean and testable.
import 'dart:math';

enum DbEngineCategory {
  relational,
  lightweight,
  nosql;

  String get label => switch (this) {
    DbEngineCategory.relational => 'Relational',
    DbEngineCategory.lightweight => 'Lightweight',
    DbEngineCategory.nosql => 'NoSQL / Docs / Search',
  };

  List<DbEngineKind> get engines =>
      DbEngineKind.values.where((e) => e.category == this).toList();
}

enum DbEngineKind {
  postgres,
  mysql,
  mariaDb,
  sqlite,
  duckDb,
  mongoDb,
  redis;

  String get label => switch (this) {
    DbEngineKind.sqlite => 'SQLite',
    DbEngineKind.duckDb => 'DuckDB',
    DbEngineKind.postgres => 'PostgreSQL',
    DbEngineKind.mysql => 'MySQL',
    DbEngineKind.mariaDb => 'MariaDB',
    DbEngineKind.mongoDb => 'MongoDB',
    DbEngineKind.redis => 'Redis',
  };

  DbEngineCategory get category => switch (this) {
    DbEngineKind.postgres ||
    DbEngineKind.mysql ||
    DbEngineKind.mariaDb => DbEngineCategory.relational,
    DbEngineKind.sqlite || DbEngineKind.duckDb => DbEngineCategory.lightweight,
    DbEngineKind.mongoDb || DbEngineKind.redis => DbEngineCategory.nosql,
  };

  int? get defaultPort => switch (this) {
    DbEngineKind.sqlite || DbEngineKind.duckDb => null,
    DbEngineKind.postgres => 5432,
    DbEngineKind.mysql || DbEngineKind.mariaDb => 3306,
    DbEngineKind.mongoDb => 27017,
    DbEngineKind.redis => 6379,
  };

  bool get isFileBased =>
      this == DbEngineKind.sqlite || this == DbEngineKind.duckDb;

  bool get isSql =>
      this != DbEngineKind.mongoDb && this != DbEngineKind.redis;
}

enum DbEnvironmentTag {
  local,
  development,
  staging,
  production;

  String get label => switch (this) {
    DbEnvironmentTag.local => 'Local',
    DbEnvironmentTag.development => 'Dev',
    DbEnvironmentTag.staging => 'Staging',
    DbEnvironmentTag.production => 'Prod',
  };
}

enum DbAccessMode {
  read,
  readWrite,
  full;

  String get label => switch (this) {
    DbAccessMode.read => 'Read',
    DbAccessMode.readWrite => 'Read-Write',
    DbAccessMode.full => 'Full',
  };

  String get badge => switch (this) {
    DbAccessMode.read => 'READ',
    DbAccessMode.readWrite => 'READ-WRITE',
    DbAccessMode.full => 'FULL',
  };

  String get description => switch (this) {
    DbAccessMode.read =>
      'Query & inspect only (SELECT, SHOW, EXPLAIN). Blocks all INSERT, UPDATE, DELETE, and schema changes.',
    DbAccessMode.readWrite =>
      'Query + edit/insert/delete rows & transactions. Blocks CREATE, ALTER, DROP, and TRUNCATE.',
    DbAccessMode.full =>
      'Full access: query, edit data, create/alter/drop tables, indexes, and schema structures.',
  };

  static DbAccessMode recommendedFor(DbEnvironmentTag env) => switch (env) {
    DbEnvironmentTag.production => DbAccessMode.read,
    DbEnvironmentTag.staging => DbAccessMode.readWrite,
    DbEnvironmentTag.local || DbEnvironmentTag.development => DbAccessMode.full,
  };
}

enum DbSslMode {
  disable,
  prefer,
  require,
  verifyFull;

  String get label => switch (this) {
    DbSslMode.disable => 'Disable',
    DbSslMode.prefer => 'Prefer',
    DbSslMode.require => 'Require',
    DbSslMode.verifyFull => 'Verify Full',
  };
}

enum DbIsolationLevel {
  defaultLevel,
  readUncommitted,
  readCommitted,
  repeatableRead,
  serializable;

  String get label => switch (this) {
    DbIsolationLevel.defaultLevel => 'Default',
    DbIsolationLevel.readUncommitted => 'Read Uncommitted',
    DbIsolationLevel.readCommitted => 'Read Committed',
    DbIsolationLevel.repeatableRead => 'Repeatable Read',
    DbIsolationLevel.serializable => 'Serializable',
  };
}

class SshTunnelProfile {
  const SshTunnelProfile({
    required this.host,
    this.port = 22,
    required this.username,
    this.usePrivateKey = false,
    this.password,
    this.privateKeyPem,
    this.privateKeyFileName,
    this.passphrase,
    this.expectedHostFingerprint,
    this.keepaliveSecs = 20,
  });

  final String host;
  final int port;
  final String username;
  final bool usePrivateKey;
  final String? password;
  final String? privateKeyPem;
  final String? privateKeyFileName;
  final String? passphrase;
  final String? expectedHostFingerprint;
  final int keepaliveSecs;

  SshTunnelProfile copyWith({
    String? host,
    int? port,
    String? username,
    bool? usePrivateKey,
    String? password,
    String? privateKeyPem,
    String? privateKeyFileName,
    String? passphrase,
    String? expectedHostFingerprint,
    int? keepaliveSecs,
  }) {
    return SshTunnelProfile(
      host: host ?? this.host,
      port: port ?? this.port,
      username: username ?? this.username,
      usePrivateKey: usePrivateKey ?? this.usePrivateKey,
      password: password ?? this.password,
      privateKeyPem: privateKeyPem ?? this.privateKeyPem,
      privateKeyFileName: privateKeyFileName ?? this.privateKeyFileName,
      passphrase: passphrase ?? this.passphrase,
      expectedHostFingerprint:
          expectedHostFingerprint ?? this.expectedHostFingerprint,
      keepaliveSecs: keepaliveSecs ?? this.keepaliveSecs,
    );
  }

  Map<String, dynamic> toSafeMetadataJson() => {
    'host': host,
    'port': port,
    'username': username,
    'usePrivateKey': usePrivateKey,
    'privateKeyFileName': privateKeyFileName,
    'expectedHostFingerprint': expectedHostFingerprint,
    'keepaliveSecs': keepaliveSecs,
  };

  factory SshTunnelProfile.fromJson(Map<String, dynamic> json) {
    return SshTunnelProfile(
      host: json['host'] as String? ?? '',
      port: json['port'] as int? ?? 22,
      username: json['username'] as String? ?? '',
      usePrivateKey: json['usePrivateKey'] as bool? ?? false,
      privateKeyFileName: json['privateKeyFileName'] as String?,
      expectedHostFingerprint: json['expectedHostFingerprint'] as String?,
      keepaliveSecs: json['keepaliveSecs'] as int? ?? 20,
    );
  }
}

class ConnectionProfile {
  const ConnectionProfile({
    required this.id,
    required this.name,
    required this.engine,
    this.environment = DbEnvironmentTag.local,
    this.host,
    this.port,
    this.database,
    this.username,
    this.password,
    this.filePath,
    this.createIfMissing = true,
    this.sslMode = DbSslMode.prefer,
    this.sshTunnel,
    this.accessMode = DbAccessMode.full,
    this.connectTimeoutSecs = 15,
  });

  final String id;
  final String name;
  final DbEngineKind engine;
  final DbEnvironmentTag environment;
  final String? host;
  final int? port;
  final String? database;
  final String? username;
  final String? password;
  final String? filePath;
  final bool createIfMissing;
  final DbSslMode sslMode;
  final SshTunnelProfile? sshTunnel;
  final DbAccessMode accessMode;
  final int connectTimeoutSecs;

  bool get hasStoredCredentials =>
      (password != null && password!.isNotEmpty) ||
      (sshTunnel?.password != null && sshTunnel!.password!.isNotEmpty) ||
      (sshTunnel?.privateKeyPem != null &&
          sshTunnel!.privateKeyPem!.isNotEmpty);

  ConnectionProfile copyWith({
    String? id,
    String? name,
    DbEngineKind? engine,
    DbEnvironmentTag? environment,
    String? host,
    int? port,
    String? database,
    String? username,
    String? password,
    String? filePath,
    bool? createIfMissing,
    DbSslMode? sslMode,
    SshTunnelProfile? sshTunnel,
    DbAccessMode? accessMode,
    int? connectTimeoutSecs,
  }) {
    return ConnectionProfile(
      id: id ?? this.id,
      name: name ?? this.name,
      engine: engine ?? this.engine,
      environment: environment ?? this.environment,
      host: host ?? this.host,
      port: port ?? this.port,
      database: database ?? this.database,
      username: username ?? this.username,
      password: password ?? this.password,
      filePath: filePath ?? this.filePath,
      createIfMissing: createIfMissing ?? this.createIfMissing,
      sslMode: sslMode ?? this.sslMode,
      sshTunnel: sshTunnel ?? this.sshTunnel,
      accessMode: accessMode ?? this.accessMode,
      connectTimeoutSecs: connectTimeoutSecs ?? this.connectTimeoutSecs,
    );
  }

  /// Persists non-secret connection metadata only (passwords & SSH keys stay out of plain prefs).
  Map<String, dynamic> toSafeMetadataJson() => {
    'id': id,
    'name': name,
    'engine': engine.name,
    'environment': environment.name,
    'host': host,
    'port': port,
    'database': database,
    'username': username,
    'filePath': filePath,
    'createIfMissing': createIfMissing,
    'sslMode': sslMode.name,
    'sshTunnel': sshTunnel?.toSafeMetadataJson(),
    'accessMode': accessMode.name,
    'connectTimeoutSecs': connectTimeoutSecs,
  };

  factory ConnectionProfile.fromJson(Map<String, dynamic> json) {
    final rawMode = json['accessMode'] as String?;
    final DbAccessMode resolvedMode;
    if (rawMode != null) {
      resolvedMode = DbAccessMode.values.firstWhere(
        (m) => m.name == rawMode,
        orElse: () => DbAccessMode.full,
      );
    } else {
      // Backward compatibility for profiles saved before AccessMode was introduced.
      resolvedMode =
          (json['readOnly'] as bool? ?? false)
              ? DbAccessMode.read
              : DbAccessMode.full;
    }

    return ConnectionProfile(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? 'Untitled',
      engine: DbEngineKind.values.firstWhere(
        (e) => e.name == json['engine'],
        orElse: () => DbEngineKind.postgres,
      ),
      environment: DbEnvironmentTag.values.firstWhere(
        (e) => e.name == json['environment'],
        orElse: () => DbEnvironmentTag.local,
      ),
      host: json['host'] as String?,
      port: json['port'] as int?,
      database: json['database'] as String?,
      username: json['username'] as String?,
      filePath: json['filePath'] as String?,
      createIfMissing: json['createIfMissing'] as bool? ?? true,
      sslMode: DbSslMode.values.firstWhere(
        (e) => e.name == json['sslMode'],
        orElse: () => DbSslMode.prefer,
      ),
      sshTunnel:
          json['sshTunnel'] is Map<String, dynamic>
              ? SshTunnelProfile.fromJson(
                json['sshTunnel'] as Map<String, dynamic>,
              )
              : null,
      accessMode: resolvedMode,
      connectTimeoutSecs: json['connectTimeoutSecs'] as int? ?? 15,
    );
  }
}

class TxStatusModel {
  const TxStatusModel({
    this.active = false,
    this.startedAtUnixMs,
    this.statementCount = 0,
    this.savepoints = const [],
    this.isolationLevel,
  });

  final bool active;
  final int? startedAtUnixMs;
  final int statementCount;
  final List<String> savepoints;
  final DbIsolationLevel? isolationLevel;
}

class ActiveSessionModel {
  const ActiveSessionModel({
    required this.sessionId,
    required this.connectionId,
    required this.connectionName,
    required this.engine,
    required this.environment,
    required this.accessMode,
    required this.viaSshTunnel,
    required this.supportsTransactions,
    required this.supportsSavepoints,
    this.supportsForeignKeys = true,
    this.supportsTriggers = true,
    this.supportsPartitions = false,
    this.supportsCancel = false,
    this.sshHostFingerprint,
    this.transaction = const TxStatusModel(),
  });

  final String sessionId;
  final String connectionId;
  final String connectionName;
  final DbEngineKind engine;
  final DbEnvironmentTag environment;
  final DbAccessMode accessMode;
  final bool viaSshTunnel;
  final bool supportsTransactions;
  final bool supportsSavepoints;
  final bool supportsForeignKeys;
  final bool supportsTriggers;
  final bool supportsPartitions;
  final bool supportsCancel;
  final String? sshHostFingerprint;
  final TxStatusModel transaction;

  ActiveSessionModel copyWith({
    String? connectionName,
    DbEnvironmentTag? environment,
    TxStatusModel? transaction,
    DbAccessMode? accessMode,
  }) {
    return ActiveSessionModel(
      sessionId: sessionId,
      connectionId: connectionId,
      connectionName: connectionName ?? this.connectionName,
      engine: engine,
      environment: environment ?? this.environment,
      accessMode: accessMode ?? this.accessMode,
      viaSshTunnel: viaSshTunnel,
      supportsTransactions: supportsTransactions,
      supportsSavepoints: supportsSavepoints,
      supportsForeignKeys: supportsForeignKeys,
      supportsTriggers: supportsTriggers,
      supportsPartitions: supportsPartitions,
      supportsCancel: supportsCancel,
      sshHostFingerprint: sshHostFingerprint,
      transaction: transaction ?? this.transaction,
    );
  }
}

class SchemaNodeModel {
  const SchemaNodeModel({
    required this.id,
    required this.name,
    required this.kind,
    this.schema,
    this.rowCountEstimate,
    this.children = const [],
  });

  final String id;
  final String name;
  final String kind;
  final String? schema;
  final int? rowCountEstimate;
  final List<SchemaNodeModel> children;
}

class CellModel {
  const CellModel({
    required this.kind,
    required this.displayText,
    required this.isNull,
  });

  final String kind;
  final String displayText;
  final bool isNull;
}

class ColumnModel {
  const ColumnModel({
    required this.name,
    required this.dataType,
    this.nullable,
  });

  final String name;
  final String dataType;
  final bool? nullable;
}

class QueryResultModel {
  const QueryResultModel({
    required this.isTabular,
    required this.columns,
    required this.rows,
    required this.truncated,
    required this.affectedRows,
    required this.message,
    required this.elapsedMs,
    this.warnings = const [],
  });

  final bool isTabular;
  final List<ColumnModel> columns;
  final List<List<CellModel>> rows;
  final bool truncated;
  final int affectedRows;
  final String message;
  final int elapsedMs;
  final List<String> warnings;
}

class TableColumnModel {
  const TableColumnModel({
    required this.name,
    required this.dataType,
    required this.nullable,
    required this.isPrimaryKey,
    this.defaultValue,
    this.extra,
    this.comment,
  });

  final String name;
  final String dataType;
  final bool nullable;
  final bool isPrimaryKey;
  final String? defaultValue;
  final String? extra;
  final String? comment;
}

class TableIndexModel {
  const TableIndexModel({
    required this.name,
    required this.columns,
    required this.isUnique,
    required this.isPrimary,
  });

  final String name;
  final List<String> columns;
  final bool isUnique;
  final bool isPrimary;
}

class TableForeignKeyModel {
  const TableForeignKeyModel({
    required this.name,
    required this.columns,
    this.refSchema,
    required this.refTable,
    required this.refColumns,
    required this.onUpdate,
    required this.onDelete,
  });

  final String name;
  final List<String> columns;
  final String? refSchema;
  final String refTable;
  final List<String> refColumns;
  final String onUpdate;
  final String onDelete;
}

class TableConstraintModel {
  const TableConstraintModel({
    required this.name,
    required this.kind,
    required this.definition,
  });

  final String name;
  final String kind;
  final String definition;
}

class TableTriggerModel {
  const TableTriggerModel({
    required this.name,
    required this.timing,
    required this.event,
    required this.definition,
  });

  final String name;
  final String timing;
  final String event;
  final String definition;
}

class TablePartitionModel {
  const TablePartitionModel({
    required this.name,
    required this.method,
    required this.expression,
    required this.bound,
    this.rowCountEstimate,
  });

  final String name;
  final String method;
  final String expression;
  final String bound;
  final int? rowCountEstimate;
}

class TableDetailsModel {
  const TableDetailsModel({
    required this.name,
    required this.columns,
    required this.indexes,
    this.foreignKeys = const [],
    this.constraints = const [],
    this.triggers = const [],
    this.partitions = const [],
    this.schema,
    this.ddl,
    this.tableComment,
  });

  final String? schema;
  final String name;
  final List<TableColumnModel> columns;
  final List<TableIndexModel> indexes;
  final List<TableForeignKeyModel> foreignKeys;
  final List<TableConstraintModel> constraints;
  final List<TableTriggerModel> triggers;
  final List<TablePartitionModel> partitions;
  final String? ddl;
  final String? tableComment;
}

class CreateIndexModel {
  const CreateIndexModel({
    required this.name,
    required this.columns,
    this.isUnique = false,
  });

  final String name;
  final List<String> columns;
  final bool isUnique;
}

class AddForeignKeyModel {
  const AddForeignKeyModel({
    required this.name,
    required this.columns,
    this.refSchema,
    required this.refTable,
    required this.refColumns,
    this.onDelete = 'NO ACTION',
    this.onUpdate = 'NO ACTION',
  });

  final String name;
  final List<String> columns;
  final String? refSchema;
  final String refTable;
  final List<String> refColumns;
  final String onDelete;
  final String onUpdate;
}

class AddConstraintModel {
  const AddConstraintModel({
    required this.name,
    required this.kind,
    this.columns = const [],
    this.checkExpression,
  });

  final String name;
  final String kind; // CHECK | UNIQUE
  final List<String> columns;
  final String? checkExpression;
}

class QuerySafetyModel {
  const QuerySafetyModel({
    required this.level,
    this.category = 'read',
    required this.isWrite,
    this.isDdlOrAdmin = false,
    required this.statementCount,
    this.reasons = const [],
  });

  final String level; // safe | caution | destructive
  final String category; // read | transaction | data_write | schema_admin
  final bool isWrite;
  final bool isDdlOrAdmin;
  final int statementCount;
  final List<String> reasons;

  bool get isDestructive => level == 'destructive';

  bool isBlockedBy(DbAccessMode mode) => switch (mode) {
    DbAccessMode.full => false,
    DbAccessMode.read => isWrite || isDdlOrAdmin,
    DbAccessMode.readWrite => isDdlOrAdmin,
  };
}

enum WorkspaceResultView { data, structure, chart }

enum TableFilterOperator {
  eq,
  neq,
  contains,
  startsWith,
  gt,
  gte,
  lt,
  lte,
  isNull,
  isNotNull;

  String get label => switch (this) {
    TableFilterOperator.eq => '=',
    TableFilterOperator.neq => '!=',
    TableFilterOperator.contains => 'Contains',
    TableFilterOperator.startsWith => 'Starts with',
    TableFilterOperator.gt => '>',
    TableFilterOperator.gte => '>=',
    TableFilterOperator.lt => '<',
    TableFilterOperator.lte => '<=',
    TableFilterOperator.isNull => 'IS NULL',
    TableFilterOperator.isNotNull => 'IS NOT NULL',
  };

  bool get needsValue =>
      this != TableFilterOperator.isNull &&
      this != TableFilterOperator.isNotNull;
}

class TableFilterModel {
  const TableFilterModel({
    required this.column,
    required this.operator,
    this.value,
  });

  final String column;
  final TableFilterOperator operator;
  final String? value;
}

class TableSortModel {
  const TableSortModel({required this.column, required this.ascending});

  final String column;
  final bool ascending;
}

class TablePageModel {
  const TablePageModel({
    required this.result,
    required this.executedSql,
    this.totalRows,
  });

  final QueryResultModel result;
  final String executedSql;
  final int? totalRows;
}

class ColumnValueEntry {
  const ColumnValueEntry({required this.column, required this.value});

  final String column;
  final String? value;
}

class StagedNewRow {
  StagedNewRow({required this.tempId, required this.values});

  final String tempId;
  final Map<String, String?> values;
}

class CommitChangesReportModel {
  const CommitChangesReportModel({
    required this.inserted,
    required this.updated,
    required this.deleted,
    required this.elapsedMs,
  });

  final int inserted;
  final int updated;
  final int deleted;
  final int elapsedMs;
}

class ColumnDefModel {
  const ColumnDefModel({
    required this.name,
    required this.dataType,
    this.nullable = true,
    this.defaultValue,
    this.isPrimaryKey = false,
    this.autoIncrement = false,
    this.autoUuid = false,
    this.comment,
  });

  final String name;
  final String dataType;
  final bool nullable;
  final String? defaultValue;
  final bool isPrimaryKey;
  final bool autoIncrement;
  final bool autoUuid;
  final String? comment;
}

class AlterColumnModel {
  const AlterColumnModel({
    required this.oldName,
    required this.newName,
    required this.dataType,
    required this.nullable,
    this.defaultValue,
    this.autoIncrement = false,
    this.autoUuid = false,
    this.comment,
  });

  final String oldName;
  final String newName;
  final String dataType;
  final bool nullable;
  final String? defaultValue;
  final bool autoIncrement;
  final bool autoUuid;
  final String? comment;
}

enum AddRowPlacement { belowSelected, aboveSelected, atEnd }

enum QueryEditTargetKind {
  sqlTable,
  mongoCollection,
  redisStringKey,
  redisHashKey,
  redisHashField,
  redisListKey,
  redisMultiKeys,
  redisKeyTable,
}

class QueryEditTarget {
  const QueryEditTarget({
    required this.kind,
    required this.targetName,
    this.schema,
    this.redisHashField,
    this.redisListStartOffset = 0,
    this.redisKeys = const [],
    this.editableColumns,
    this.readOnlyColumns = const {},
    this.primaryKeyColumns = const [],
  });

  final QueryEditTargetKind kind;
  final String targetName;
  final String? schema;
  final String? redisHashField;
  final int redisListStartOffset;
  final List<String> redisKeys;

  /// When non-null, only columns whose lowercase name is in this set can be
  /// edited (filters out computed aliases like `UPPER(name) AS upper_name`).
  final Set<String>? editableColumns;

  /// Columns explicitly disallowed from editing (e.g. `_id` in Mongo, `field` in HGETALL).
  final Set<String> readOnlyColumns;
  final List<String> primaryKeyColumns;

  String get displayLabel => switch (kind) {
    QueryEditTargetKind.sqlTable =>
      schema != null && schema!.isNotEmpty ? '$schema.$targetName' : targetName,
    QueryEditTargetKind.mongoCollection =>
      schema != null && schema!.isNotEmpty ? '$schema.$targetName' : targetName,
    QueryEditTargetKind.redisStringKey => targetName,
    QueryEditTargetKind.redisHashKey => '$targetName (hash)',
    QueryEditTargetKind.redisHashField => '$targetName[$redisHashField]',
    QueryEditTargetKind.redisListKey => '$targetName (list)',
    QueryEditTargetKind.redisMultiKeys => '${redisKeys.length} Redis keys',
    QueryEditTargetKind.redisKeyTable => 'Redis keys',
  };

  bool get supportsDeleteRow => switch (kind) {
    QueryEditTargetKind.sqlTable => true,
    QueryEditTargetKind.mongoCollection => true,
    QueryEditTargetKind.redisHashKey => true,
    QueryEditTargetKind.redisStringKey => true,
    QueryEditTargetKind.redisKeyTable => true,
    _ => false,
  };

  bool canEditColumn(String columnName) {
    final lower = columnName.toLowerCase();
    if (readOnlyColumns.contains(lower)) return false;
    if (editableColumns != null && !editableColumns!.contains(lower)) {
      return false;
    }
    return true;
  }

  QueryEditTarget copyWith({
    String? schema,
    String? targetName,
    Set<String>? editableColumns,
    Set<String>? readOnlyColumns,
    List<String>? primaryKeyColumns,
  }) {
    return QueryEditTarget(
      kind: kind,
      targetName: targetName ?? this.targetName,
      schema: schema ?? this.schema,
      redisHashField: redisHashField,
      redisListStartOffset: redisListStartOffset,
      redisKeys: redisKeys,
      editableColumns: editableColumns ?? this.editableColumns,
      readOnlyColumns: readOnlyColumns ?? this.readOnlyColumns,
      primaryKeyColumns: primaryKeyColumns ?? this.primaryKeyColumns,
    );
  }
}

class QueryTabModel {
  QueryTabModel({
    required this.id,
    required this.title,
    required this.sql,
    this.selectedSchema,
    this.selectedTable,
    this.selectedObjectKind = 'table',
    this.result,
    this.tableDetails,
    this.queryEditTarget,
    this.queryEditReadOnlyReason,
    this.error,
    this.isRunning = false,
    this.resultView = WorkspaceResultView.data,
    this.pageSize = 100,
    this.currentPage = 1,
    this.totalRows,
    this.executedSql,
    this.sort,
    List<TableFilterModel>? filters,
    this.autoRefreshSeconds,
    this.selectedRowIndex,
    this.selectedNewRowId,
    Map<int, Map<String, String?>>? editedCells,
    Set<int>? deletedRows,
    List<StagedNewRow>? addedRows,
    this.addRowPlacement = AddRowPlacement.atEnd,
  }) : filters = filters ?? [],
       editedCells = editedCells ?? {},
       deletedRows = deletedRows ?? {},
       addedRows = addedRows ?? [];

  final String id;
  String title;
  String sql;
  String? selectedSchema;
  String? selectedTable;
  /// `'table'`, `'view'`, or `'materialized_view'`.
  String selectedObjectKind;
  QueryResultModel? result;
  TableDetailsModel? tableDetails;
  QueryEditTarget? queryEditTarget;
  String? queryEditReadOnlyReason;
  String? error;
  bool isRunning;
  WorkspaceResultView resultView;

  // Table pagination, sorting & filtering
  int pageSize;
  int currentPage;
  int? totalRows;
  String? executedSql;
  TableSortModel? sort;
  List<TableFilterModel> filters;

  // Per-table auto refresh interval (null = off)
  int? autoRefreshSeconds;

  // Row selection & staged changes (blue = edited, green = added, red = deleted)
  int? selectedRowIndex;
  String? selectedNewRowId;
  final Map<int, Map<String, String?>> editedCells;
  final Set<int> deletedRows;
  final List<StagedNewRow> addedRows;
  AddRowPlacement addRowPlacement;

  // Multi-row checkbox selection on the current page
  final Set<int> checkedRowIndices = {};

  // Read-mode exploration ergonomics: Pin columns, Hide columns, Quick Cross-Column Search
  final List<String> pinnedColumns = [];
  final Set<String> hiddenColumns = {};
  String quickSearch = '';

  // Undo / Redo history for staged edits (before Commit)
  final List<StagedEditSnapshot> _undoStack = [];
  final List<StagedEditSnapshot> _redoStack = [];

  bool get canUndo => _undoStack.isNotEmpty;
  bool get canRedo => _redoStack.isNotEmpty;

  StagedEditSnapshot captureSnapshot() {
    return StagedEditSnapshot(
      editedCells: {
        for (final entry in editedCells.entries)
          entry.key: Map<String, String?>.from(entry.value),
      },
      deletedRows: Set<int>.from(deletedRows),
      addedRows:
          addedRows
              .map(
                (r) => StagedNewRow(
                  tempId: r.tempId,
                  values: Map<String, String?>.from(r.values),
                ),
              )
              .toList(),
    );
  }

  void pushUndoSnapshot() {
    _undoStack.add(captureSnapshot());
    if (_undoStack.length > 50) {
      _undoStack.removeAt(0);
    }
    _redoStack.clear();
  }

  bool undoStaged() {
    if (_undoStack.isEmpty) return false;
    _redoStack.add(captureSnapshot());
    _restoreSnapshot(_undoStack.removeLast());
    return true;
  }

  bool redoStaged() {
    if (_redoStack.isEmpty) return false;
    _undoStack.add(captureSnapshot());
    _restoreSnapshot(_redoStack.removeLast());
    return true;
  }

  void _restoreSnapshot(StagedEditSnapshot snap) {
    editedCells
      ..clear()
      ..addAll({
        for (final e in snap.editedCells.entries)
          e.key: Map<String, String?>.from(e.value),
      });
    deletedRows
      ..clear()
      ..addAll(snap.deletedRows);
    addedRows
      ..clear()
      ..addAll(
        snap.addedRows.map(
          (r) => StagedNewRow(
            tempId: r.tempId,
            values: Map<String, String?>.from(r.values),
          ),
        ),
      );
  }

  bool get isTableTab => selectedTable != null && selectedTable!.isNotEmpty;
  bool get isViewTab =>
      isTableTab &&
      (selectedObjectKind == 'view' ||
          selectedObjectKind == 'materialized_view');
  bool get isMaterializedViewTab =>
      isTableTab && selectedObjectKind == 'materialized_view';

  /// True when a custom SQL / MongoDB / Redis query result resolved to a safe
  /// editable target (e.g. single-table `SELECT`, `db.col.find`, `GET`/`HGETALL`).
  bool get isEditableQueryResult => !isTableTab && queryEditTarget != null;

  /// True when cells in the active result grid can be staged for inline editing.
  bool get supportsRowEditing =>
      (isTableTab && !isViewTab) || queryEditTarget != null;

  bool get supportsDeleteRow =>
      (isTableTab && !isViewTab) ||
      (queryEditTarget?.supportsDeleteRow ?? false);

  String? get effectiveEditSchema =>
      isTableTab ? selectedSchema : queryEditTarget?.schema;

  String? get effectiveEditTable =>
      isTableTab ? selectedTable : queryEditTarget?.targetName;

  bool canEditColumn(String columnName) {
    if (isTableTab) {
      return !isViewTab;
    }
    final target = queryEditTarget;
    if (target == null) return false;
    return target.canEditColumn(columnName);
  }

  int get totalPages {
    final total = totalRows;
    if (total == null || total == 0) return 1;
    return ((total + pageSize - 1) ~/ pageSize).clamp(1, 999999);
  }

  int get pendingChangeCount =>
      editedCells.length + deletedRows.length + addedRows.length;

  bool get hasPendingChanges => pendingChangeCount > 0;

  void clearStagedChanges() {
    editedCells.clear();
    deletedRows.clear();
    addedRows.clear();
    checkedRowIndices.clear();
    _undoStack.clear();
    _redoStack.clear();
    selectedNewRowId = null;
  }

  String get tableKey => '${selectedSchema ?? ''}.${selectedTable ?? ''}';
}

class InspectorCellSelection {
  const InspectorCellSelection({
    required this.columnName,
    required this.columnType,
    required this.rowIndex,
    required this.cell,
    required this.fullRow,
    required this.columns,
    this.isNewRow = false,
    this.newRowTempId,
    this.canEdit = false,
  });

  final String columnName;
  final String columnType;
  final int rowIndex;
  final CellModel cell;
  final List<CellModel> fullRow;
  final List<ColumnModel> columns;
  final bool isNewRow;
  final String? newRowTempId;
  final bool canEdit;
}

class EnumTypeModel {
  const EnumTypeModel({
    this.schema,
    required this.name,
    required this.values,
  });

  final String? schema;
  final String name;
  final List<String> values;
}

class SequenceModel {
  const SequenceModel({
    this.schema,
    required this.name,
    this.lastValue,
    required this.incrementBy,
  });

  final String? schema;
  final String name;
  final int? lastValue;
  final int incrementBy;
}

class DatabaseObjectsModel {
  const DatabaseObjectsModel({
    this.enums = const [],
    this.sequences = const [],
  });

  final List<EnumTypeModel> enums;
  final List<SequenceModel> sequences;
}

class ErTableNodeModel {
  const ErTableNodeModel({
    this.schema,
    required this.name,
    required this.columns,
  });

  final String? schema;
  final String name;
  final List<TableColumnModel> columns;

  String get qualifiedKey =>
      (schema != null && schema!.isNotEmpty) ? '$schema.$name' : name;
}

class ErRelationEdgeModel {
  const ErRelationEdgeModel({
    required this.name,
    this.fromSchema,
    required this.fromTable,
    required this.fromColumns,
    this.toSchema,
    required this.toTable,
    required this.toColumns,
    required this.onDelete,
    required this.onUpdate,
  });

  final String name;
  final String? fromSchema;
  final String fromTable;
  final List<String> fromColumns;
  final String? toSchema;
  final String toTable;
  final List<String> toColumns;
  final String onDelete;
  final String onUpdate;

  String get fromKey =>
      (fromSchema != null && fromSchema!.isNotEmpty)
          ? '$fromSchema.$fromTable'
          : fromTable;

  String get toKey =>
      (toSchema != null && toSchema!.isNotEmpty)
          ? '$toSchema.$toTable'
          : toTable;
}

class ErDiagramModel {
  const ErDiagramModel({
    this.tables = const [],
    this.relations = const [],
  });

  final List<ErTableNodeModel> tables;
  final List<ErRelationEdgeModel> relations;
}

class SqlScriptReportModel {
  const SqlScriptReportModel({
    required this.executedStatements,
    required this.totalAffectedRows,
    required this.elapsedMs,
    required this.summary,
  });

  final int executedStatements;
  final int totalAffectedRows;
  final int elapsedMs;
  final String summary;
}

class MaintenanceReportModel {
  const MaintenanceReportModel({
    required this.operation,
    required this.executedSql,
    required this.output,
    required this.elapsedMs,
  });

  final String operation;
  final String executedSql;
  final String output;
  final int elapsedMs;
}

class DdlHistoryEntry {
  const DdlHistoryEntry({
    required this.id,
    required this.timestamp,
    required this.engine,
    required this.action,
    this.target,
    required this.sql,
  });

  final String id;
  final DateTime timestamp;
  final DbEngineKind engine;
  final String action;
  final String? target;
  final String sql;
}

enum DbBackupMode {
  structureAndData,
  structureOnly,
  dataOnly,
  sqliteBinary,
  duckDbBinary;

  bool get isBinarySnapshot =>
      this == DbBackupMode.sqliteBinary || this == DbBackupMode.duckDbBinary;

  String get label => switch (this) {
    DbBackupMode.structureAndData => 'Structure + Data',
    DbBackupMode.structureOnly => 'Structure Only',
    DbBackupMode.dataOnly => 'Data Only',
    DbBackupMode.sqliteBinary => 'SQLite Binary (.db)',
    DbBackupMode.duckDbBinary => 'DuckDB Binary (.duckdb)',
  };

  String get description => switch (this) {
    DbBackupMode.structureAndData =>
      'Full DDL, indexes, foreign keys, triggers, views & batched INSERT rows',
    DbBackupMode.structureOnly =>
      'Schema DDL, indexes, constraints, triggers & views without row data',
    DbBackupMode.dataOnly =>
      'Batched INSERT statements only (for seeding or restoring data)',
    DbBackupMode.sqliteBinary =>
      'Online SQLite physical snapshot via VACUUM INTO (.db)',
    DbBackupMode.duckDbBinary =>
      'Standalone DuckDB binary database snapshot (.duckdb)',
  };
}

class BackupConfigModel {
  const BackupConfigModel({
    this.schema,
    this.tables = const [],
    this.mode = DbBackupMode.structureAndData,
    this.includeDropTable = true,
    this.wrapInTransaction = true,
    this.disableFkChecks = true,
    this.compressGzip = true,
    this.batchSize = 200,
    required this.outputPath,
  });

  final String? schema;
  final List<String> tables;
  final DbBackupMode mode;
  final bool includeDropTable;
  final bool wrapInTransaction;
  final bool disableFkChecks;
  final bool compressGzip;
  final int batchSize;
  final String outputPath;
}

class BackupReportModel {
  const BackupReportModel({
    required this.outputPath,
    required this.tablesBackedUp,
    required this.rowsBackedUp,
    required this.bytesWritten,
    required this.compressed,
    required this.elapsedMs,
    required this.summary,
    this.warnings = const [],
  });

  final String outputPath;
  final int tablesBackedUp;
  final int rowsBackedUp;
  final int bytesWritten;
  final bool compressed;
  final int elapsedMs;
  final String summary;
  final List<String> warnings;
}

class BackupFilePreviewModel {
  const BackupFilePreviewModel({
    required this.path,
    required this.fileSizeBytes,
    required this.isGzip,
    required this.isSqliteBinary,
    this.isDuckDbBinary = false,
    required this.headerPreview,
    this.detectedEngine,
  });

  final String path;
  final int fileSizeBytes;
  final bool isGzip;
  final bool isSqliteBinary;
  final bool isDuckDbBinary;
  final String headerPreview;
  final String? detectedEngine;

  bool get isBinarySnapshot => isSqliteBinary || isDuckDbBinary;
}

class RestoreReportModel {
  const RestoreReportModel({
    required this.sourcePath,
    required this.executedStatements,
    required this.totalAffectedRows,
    required this.elapsedMs,
    required this.summary,
  });

  final String sourcePath;
  final int executedStatements;
  final int totalAffectedRows;
  final int elapsedMs;
  final String summary;
}

class StagedEditSnapshot {
  const StagedEditSnapshot({
    required this.editedCells,
    required this.deletedRows,
    required this.addedRows,
  });

  final Map<int, Map<String, String?>> editedCells;
  final Set<int> deletedRows;
  final List<StagedNewRow> addedRows;
}

class DryRunReportModel {
  const DryRunReportModel({
    required this.affectedRows,
    required this.returnedRows,
    required this.elapsedMs,
    required this.message,
    required this.rolledBack,
  });

  final int affectedRows;
  final int returnedRows;
  final int elapsedMs;
  final String message;
  final bool rolledBack;
}

class SavedQueryModel {
  const SavedQueryModel({
    required this.id,
    required this.title,
    required this.sql,
    this.engineHint,
    required this.updatedAtIso,
  });

  final String id;
  final String title;
  final String sql;
  final String? engineHint;
  final String updatedAtIso;

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'sql': sql,
    'engineHint': engineHint,
    'updatedAtIso': updatedAtIso,
  };

  factory SavedQueryModel.fromJson(Map<String, dynamic> json) {
    return SavedQueryModel(
      id: json['id'] as String? ?? '',
      title: json['title'] as String? ?? 'Untitled Query',
      sql: json['sql'] as String? ?? '',
      engineHint: json['engineHint'] as String?,
      updatedAtIso:
          json['updatedAtIso'] as String? ?? DateTime.now().toIso8601String(),
    );
  }
}

/// Generates a standards-compliant RFC-4122 UUID v4 using secure randomness.
String generateUuidV4() {
  final rng = Random.secure();
  final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  String hex(int start, int end) => bytes
      .sublist(start, end)
      .map((b) => b.toRadixString(16).padLeft(2, '0'))
      .join();
  return '${hex(0, 4)}-${hex(4, 6)}-${hex(6, 8)}-${hex(8, 10)}-${hex(10, 16)}';
}

class ExplainStepModel {
  const ExplainStepModel({
    required this.label,
    required this.detail,
    required this.isFullScan,
    required this.isIndexScan,
    this.estimatedRows,
  });

  final String label;
  final String detail;
  final bool isFullScan;
  final bool isIndexScan;
  final int? estimatedRows;
}

class ExplainPlanReportModel {
  const ExplainPlanReportModel({
    required this.engine,
    required this.executedSql,
    required this.steps,
    required this.rawPlan,
    required this.hasFullScan,
    required this.elapsedMs,
  });

  final DbEngineKind engine;
  final String executedSql;
  final List<ExplainStepModel> steps;
  final String rawPlan;
  final bool hasFullScan;
  final int elapsedMs;
}

class ColumnTopValueModel {
  const ColumnTopValueModel({required this.value, required this.count});

  final String value;
  final int count;
}

class ColumnStatsReportModel {
  const ColumnStatsReportModel({
    required this.column,
    required this.totalRows,
    required this.nonNullRows,
    required this.nullRows,
    required this.distinctCount,
    this.minValue,
    this.maxValue,
    this.avgValue,
    this.topValues = const [],
    required this.elapsedMs,
  });

  final String column;
  final int totalRows;
  final int nonNullRows;
  final int nullRows;
  final int distinctCount;
  final String? minValue;
  final String? maxValue;
  final String? avgValue;
  final List<ColumnTopValueModel> topValues;
  final int elapsedMs;
}

class TableSizeModel {
  const TableSizeModel({
    this.schema,
    required this.name,
    this.rowCountEstimate,
    required this.dataBytes,
    required this.indexBytes,
    required this.totalBytes,
  });

  final String? schema;
  final String name;
  final int? rowCountEstimate;
  final int dataBytes;
  final int indexBytes;
  final int totalBytes;
}

class ActiveQueryModel {
  const ActiveQueryModel({
    required this.pid,
    required this.user,
    required this.state,
    this.durationSecs,
    required this.query,
  });

  final String pid;
  final String user;
  final String state;
  final int? durationSecs;
  final String query;
}

class ServerMonitorReportModel {
  const ServerMonitorReportModel({
    required this.engine,
    required this.serverVersion,
    this.databaseSizeBytes,
    this.tableSizes = const [],
    this.activeQueries = const [],
    required this.elapsedMs,
  });

  final DbEngineKind engine;
  final String serverVersion;
  final int? databaseSizeBytes;
  final List<TableSizeModel> tableSizes;
  final List<ActiveQueryModel> activeQueries;
  final int elapsedMs;
}

class QueryHistoryEntry {
  const QueryHistoryEntry({
    required this.id,
    required this.timestamp,
    required this.sql,
    required this.elapsedMs,
    this.rowCount,
    this.error,
    this.engineName,
    this.connectionName,
  });

  final String id;
  final DateTime timestamp;
  final String sql;
  final int elapsedMs;
  final int? rowCount;
  final String? error;
  final String? engineName;
  final String? connectionName;

  Map<String, dynamic> toJson() => {
    'id': id,
    'timestamp': timestamp.toIso8601String(),
    'sql': sql,
    'elapsedMs': elapsedMs,
    'rowCount': rowCount,
    'error': error,
    'engineName': engineName,
    'connectionName': connectionName,
  };

  factory QueryHistoryEntry.fromJson(Map<String, dynamic> json) {
    return QueryHistoryEntry(
      id: json['id'] as String? ?? '',
      timestamp:
          DateTime.tryParse(json['timestamp'] as String? ?? '') ??
          DateTime.now(),
      sql: json['sql'] as String? ?? '',
      elapsedMs: (json['elapsedMs'] as num?)?.toInt() ?? 0,
      rowCount: (json['rowCount'] as num?)?.toInt(),
      error: json['error'] as String?,
      engineName: json['engineName'] as String?,
      connectionName: json['connectionName'] as String?,
    );
  }
}
