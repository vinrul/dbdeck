import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';

import '../../features/workspace/models/workspace_models.dart';
import '../../rust/api.dart' as rust_api;
import '../../rust/api/dto.dart' as dto;
import '../../rust/frb_generated.dart';
import 'dbdeck_backend.dart';

/// Production backend backed by the native Rust `dbdeck_ffi` library
/// through `flutter_rust_bridge`.
class RustFrbBackend implements DbDeckBackend {
  bool _initialized = false;

  @override
  Future<void> initialize() async {
    if (_initialized) return;
    await RustLib.init(externalLibrary: _resolveExternalLibrary());
    _initialized = true;
  }

  /// Resolves the native Rust library both in packaged release bundles
  /// (relative to `Platform.resolvedExecutable`) and during local development
  /// (`../target/{release,debug}`).
  ExternalLibrary? _resolveExternalLibrary() {
    final exeDir = File(Platform.resolvedExecutable).parent.path;

    if (Platform.isWindows) {
      // In local workspace dev, pick the newest compiled DLL among target/ & CWD.
      final devCandidates = <File>[];
      for (final candidate in const [
        '../target/release/dbdeck_ffi.dll',
        '../target/debug/dbdeck_ffi.dll',
        'dbdeck_ffi.dll',
      ]) {
        final f = File(candidate);
        if (f.existsSync()) devCandidates.add(f);
      }
      if (devCandidates.isNotEmpty) {
        devCandidates.sort(
          (a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()),
        );
        return ExternalLibrary.open(devCandidates.first.path);
      }
      // Packaged Windows release (.zip / Inno Setup): DLL sits next to dbdeck.exe.
      final bundled = File('$exeDir\\dbdeck_ffi.dll');
      if (bundled.existsSync()) {
        return ExternalLibrary.open(bundled.path);
      }
    } else if (Platform.isMacOS) {
      for (final candidate in [
        '../target/release/libdbdeck_ffi.dylib',
        '../target/debug/libdbdeck_ffi.dylib',
        '$exeDir/../Frameworks/libdbdeck_ffi.dylib',
        '$exeDir/../Frameworks/dbdeck_ffi.framework/dbdeck_ffi',
      ]) {
        if (File(candidate).existsSync()) {
          return ExternalLibrary.open(candidate);
        }
      }
    } else if (Platform.isLinux) {
      for (final candidate in [
        '../target/release/libdbdeck_ffi.so',
        '../target/debug/libdbdeck_ffi.so',
        '$exeDir/lib/libdbdeck_ffi.so',
        '$exeDir/libdbdeck_ffi.so',
      ]) {
        if (File(candidate).existsSync()) {
          return ExternalLibrary.open(candidate);
        }
      }
    } else if (Platform.isIOS) {
      final bundledFramework = File(
        '$exeDir/Frameworks/dbdeck_ffi.framework/dbdeck_ffi',
      );
      if (bundledFramework.existsSync()) {
        return ExternalLibrary.open(bundledFramework.path);
      }
    }
    return null;
  }

  @override
  Future<ActiveSessionModel> connectDemoSqlite() async {
    final res = await rust_api.connectDemoSqlite();
    return _mapSession(res);
  }

  @override
  Future<ActiveSessionModel> connectDatabase(ConnectionProfile profile) async {
    final res = await rust_api.connectDatabase(config: _toConfigDto(profile));
    return _mapSession(res);
  }

  @override
  Future<int> testConnection(ConnectionProfile profile) async {
    final ms = await rust_api.testConnection(config: _toConfigDto(profile));
    return ms.toInt();
  }

  @override
  Future<void> disconnectSession(String sessionId) {
    return rust_api.disconnectSession(sessionId: sessionId);
  }

  @override
  Future<int> pingSession(String sessionId) async {
    final ms = await rust_api.pingSession(sessionId: sessionId);
    return ms.toInt();
  }

  @override
  Future<DbAccessMode> setSessionAccessMode({
    required String sessionId,
    required DbAccessMode mode,
  }) async {
    final updated = await rust_api.setSessionAccessMode(
      sessionId: sessionId,
      mode: _toAccessModeDto(mode),
    );
    return _fromAccessModeDto(updated);
  }

  @override
  Future<List<SchemaNodeModel>> listSchemaTree(String sessionId) async {
    final nodes = await rust_api.listSchemaTree(sessionId: sessionId);
    return nodes.map(_mapSchemaNode).toList();
  }

  @override
  Future<TableDetailsModel> describeTable({
    required String sessionId,
    String? schema,
    required String table,
  }) async {
    final d = await rust_api.describeTable(
      sessionId: sessionId,
      schema: schema,
      table: table,
    );
    return TableDetailsModel(
      schema: d.schema,
      name: d.name,
      ddl: d.ddl,
      tableComment: d.tableComment,
      columns:
          d.columns
              .map(
                (c) => TableColumnModel(
                  name: c.name,
                  dataType: c.dataType,
                  nullable: c.nullable,
                  isPrimaryKey: c.isPrimaryKey,
                  defaultValue: c.defaultValue,
                  extra: c.extra,
                  comment: c.comment,
                ),
              )
              .toList(),
      indexes:
          d.indexes
              .map(
                (i) => TableIndexModel(
                  name: i.name,
                  columns: i.columns,
                  isUnique: i.isUnique,
                  isPrimary: i.isPrimary,
                ),
              )
              .toList(),
      foreignKeys:
          d.foreignKeys
              .map(
                (f) => TableForeignKeyModel(
                  name: f.name,
                  columns: f.columns,
                  refSchema: f.refSchema,
                  refTable: f.refTable,
                  refColumns: f.refColumns,
                  onUpdate: f.onUpdate,
                  onDelete: f.onDelete,
                ),
              )
              .toList(),
      constraints:
          d.constraints
              .map(
                (c) => TableConstraintModel(
                  name: c.name,
                  kind: c.kind,
                  definition: c.definition,
                ),
              )
              .toList(),
      triggers:
          d.triggers
              .map(
                (t) => TableTriggerModel(
                  name: t.name,
                  timing: t.timing,
                  event: t.event,
                  definition: t.definition,
                ),
              )
              .toList(),
      partitions:
          d.partitions
              .map(
                (p) => TablePartitionModel(
                  name: p.name,
                  method: p.method,
                  expression: p.expression,
                  bound: p.bound,
                  rowCountEstimate: p.rowCountEstimate?.toInt(),
                ),
              )
              .toList(),
    );
  }

  @override
  Future<QueryResultModel> previewTable({
    required String sessionId,
    String? schema,
    required String table,
    int limit = 200,
    int offset = 0,
  }) async {
    final res = await rust_api.previewTable(
      sessionId: sessionId,
      schema: schema,
      table: table,
      limit: limit,
      offset: offset,
    );
    return _mapQueryResult(res);
  }

  @override
  QuerySafetyModel analyzeQuerySafety({
    required String sql,
    required DbEngineKind engine,
  }) {
    final s = rust_api.analyzeQuerySafety(
      sql: sql,
      engineKind: _toEngineDto(engine),
    );
    return QuerySafetyModel(
      level: s.level,
      category: s.category,
      isWrite: s.isWrite,
      isDdlOrAdmin: s.isDdlOrAdmin,
      statementCount: s.statementCount,
      reasons: s.reasons,
    );
  }

  @override
  Future<QueryResultModel> executeQuery({
    required String sessionId,
    required String sql,
    int maxRows = 500,
  }) async {
    final res = await rust_api.executeQuery(
      sessionId: sessionId,
      sql: sql,
      maxRows: maxRows,
    );
    return _mapQueryResult(res);
  }

  @override
  Future<void> cancelQuery(String sessionId) {
    return rust_api.cancelQuery(sessionId: sessionId);
  }

  @override
  Future<TxStatusModel> beginTransaction({
    required String sessionId,
    DbIsolationLevel isolation = DbIsolationLevel.defaultLevel,
  }) async {
    final tx = await rust_api.beginTransaction(
      sessionId: sessionId,
      isolation: _toIsolationDto(isolation),
    );
    return _mapTx(tx);
  }

  @override
  Future<TxStatusModel> commitTransaction(String sessionId) async {
    return _mapTx(await rust_api.commitTransaction(sessionId: sessionId));
  }

  @override
  Future<TxStatusModel> rollbackTransaction(String sessionId) async {
    return _mapTx(await rust_api.rollbackTransaction(sessionId: sessionId));
  }

  @override
  Future<TxStatusModel> createSavepoint({
    required String sessionId,
    required String name,
  }) async {
    return _mapTx(
      await rust_api.createSavepoint(sessionId: sessionId, name: name),
    );
  }

  @override
  Future<TxStatusModel> rollbackToSavepoint({
    required String sessionId,
    required String name,
  }) async {
    return _mapTx(
      await rust_api.rollbackToSavepoint(sessionId: sessionId, name: name),
    );
  }

  @override
  Future<TxStatusModel> releaseSavepoint({
    required String sessionId,
    required String name,
  }) async {
    return _mapTx(
      await rust_api.releaseSavepoint(sessionId: sessionId, name: name),
    );
  }

  @override
  Future<TxStatusModel> getTransactionStatus(String sessionId) async {
    return _mapTx(await rust_api.getTransactionStatus(sessionId: sessionId));
  }

  @override
  Future<TablePageModel> queryTablePage({
    required String sessionId,
    String? schema,
    required String table,
    required int limit,
    required int offset,
    TableSortModel? sort,
    List<TableFilterModel> filters = const [],
  }) async {
    final page = await rust_api.queryTablePage(
      sessionId: sessionId,
      spec: dto.TableQuerySpecDto(
        schema: schema,
        table: table,
        limit: limit,
        offset: offset,
        sort:
            sort == null
                ? null
                : dto.TableSortDto(
                  column: sort.column,
                  ascending: sort.ascending,
                ),
        filters:
            filters
                .map(
                  (f) => dto.TableFilterDto(
                    column: f.column,
                    operator_: _toFilterOpDto(f.operator),
                    value: f.value,
                  ),
                )
                .toList(),
      ),
    );
    return TablePageModel(
      result: _mapQueryResult(page.result),
      totalRows: page.totalRows?.toInt(),
      executedSql: page.executedSql,
    );
  }

  @override
  Future<CommitChangesReportModel> applyStagedChanges({
    required String sessionId,
    String? schema,
    required String table,
    required List<List<ColumnValueEntry>> inserts,
    required List<({List<ColumnValueEntry> match, List<ColumnValueEntry> set})>
    updates,
    required List<List<ColumnValueEntry>> deletes,
  }) async {
    final rep = await rust_api.applyStagedChanges(
      sessionId: sessionId,
      changes: dto.StagedTableChangesDto(
        schema: schema,
        table: table,
        inserts:
            inserts
                .map(
                  (row) =>
                      row
                          .map(
                            (e) => dto.ColumnValueInputDto(
                              column: e.column,
                              value: e.value,
                            ),
                          )
                          .toList(),
                )
                .toList(),
        updates:
            updates
                .map(
                  (u) => dto.RowUpdateInputDto(
                    matchColumns:
                        u.match
                            .map(
                              (e) => dto.ColumnValueInputDto(
                                column: e.column,
                                value: e.value,
                              ),
                            )
                            .toList(),
                    setColumns:
                        u.set
                            .map(
                              (e) => dto.ColumnValueInputDto(
                                column: e.column,
                                value: e.value,
                              ),
                            )
                            .toList(),
                  ),
                )
                .toList(),
        deletes:
            deletes
                .map(
                  (d) => dto.RowDeleteInputDto(
                    matchColumns:
                        d
                            .map(
                              (e) => dto.ColumnValueInputDto(
                                column: e.column,
                                value: e.value,
                              ),
                            )
                            .toList(),
                  ),
                )
                .toList(),
      ),
    );
    return CommitChangesReportModel(
      inserted: rep.inserted.toInt(),
      updated: rep.updated.toInt(),
      deleted: rep.deleted.toInt(),
      elapsedMs: rep.elapsedMs.toInt(),
    );
  }

  @override
  Future<String> createTable({
    required String sessionId,
    String? schema,
    required String table,
    required List<ColumnDefModel> columns,
  }) {
    return rust_api.createTable(
      sessionId: sessionId,
      schema: schema,
      table: table,
      columns:
          columns
              .map(
                (c) => dto.ColumnDefInputDto(
                  name: c.name,
                  dataType: c.dataType,
                  nullable: c.nullable,
                  defaultValue: c.defaultValue,
                  isPrimaryKey: c.isPrimaryKey,
                  autoIncrement: c.autoIncrement,
                  autoUuid: c.autoUuid,
                  comment: c.comment,
                ),
              )
              .toList(),
    );
  }

  @override
  Future<String> dropTable({
    required String sessionId,
    String? schema,
    required String table,
  }) {
    return rust_api.dropTable(
      sessionId: sessionId,
      schema: schema,
      table: table,
    );
  }

  @override
  Future<String> truncateTable({
    required String sessionId,
    String? schema,
    required String table,
  }) {
    return rust_api.truncateTable(
      sessionId: sessionId,
      schema: schema,
      table: table,
    );
  }

  @override
  Future<String> addColumn({
    required String sessionId,
    String? schema,
    required String table,
    required ColumnDefModel column,
  }) {
    return rust_api.addColumn(
      sessionId: sessionId,
      schema: schema,
      table: table,
      column: dto.ColumnDefInputDto(
        name: column.name,
        dataType: column.dataType,
        nullable: column.nullable,
        defaultValue: column.defaultValue,
        isPrimaryKey: column.isPrimaryKey,
        autoIncrement: column.autoIncrement,
        autoUuid: column.autoUuid,
        comment: column.comment,
      ),
    );
  }

  @override
  Future<String> alterColumn({
    required String sessionId,
    String? schema,
    required String table,
    required AlterColumnModel alter,
  }) {
    return rust_api.alterColumn(
      sessionId: sessionId,
      schema: schema,
      table: table,
      alter: dto.AlterColumnInputDto(
        oldName: alter.oldName,
        newName: alter.newName,
        dataType: alter.dataType,
        nullable: alter.nullable,
        defaultValue: alter.defaultValue,
        autoIncrement: alter.autoIncrement,
        autoUuid: alter.autoUuid,
        comment: alter.comment,
      ),
    );
  }

  @override
  Future<String> dropColumn({
    required String sessionId,
    String? schema,
    required String table,
    required String columnName,
  }) {
    return rust_api.dropColumn(
      sessionId: sessionId,
      schema: schema,
      table: table,
      columnName: columnName,
    );
  }

  @override
  Future<String> createIndex({
    required String sessionId,
    String? schema,
    required String table,
    required CreateIndexModel input,
  }) {
    return rust_api.createIndex(
      sessionId: sessionId,
      schema: schema,
      table: table,
      input: dto.CreateIndexInputDto(
        name: input.name,
        columns: input.columns,
        isUnique: input.isUnique,
      ),
    );
  }

  @override
  Future<String> dropIndex({
    required String sessionId,
    String? schema,
    required String table,
    required String indexName,
  }) {
    return rust_api.dropIndex(
      sessionId: sessionId,
      schema: schema,
      table: table,
      indexName: indexName,
    );
  }

  @override
  Future<String> addForeignKey({
    required String sessionId,
    String? schema,
    required String table,
    required AddForeignKeyModel input,
  }) {
    return rust_api.addForeignKey(
      sessionId: sessionId,
      schema: schema,
      table: table,
      input: dto.AddForeignKeyInputDto(
        name: input.name,
        columns: input.columns,
        refSchema: input.refSchema,
        refTable: input.refTable,
        refColumns: input.refColumns,
        onDelete: input.onDelete,
        onUpdate: input.onUpdate,
      ),
    );
  }

  @override
  Future<String> dropForeignKey({
    required String sessionId,
    String? schema,
    required String table,
    required String fkName,
  }) {
    return rust_api.dropForeignKey(
      sessionId: sessionId,
      schema: schema,
      table: table,
      fkName: fkName,
    );
  }

  @override
  Future<String> addConstraint({
    required String sessionId,
    String? schema,
    required String table,
    required AddConstraintModel input,
  }) {
    return rust_api.addConstraint(
      sessionId: sessionId,
      schema: schema,
      table: table,
      input: dto.AddConstraintInputDto(
        name: input.name,
        kind: input.kind,
        columns: input.columns,
        checkExpression: input.checkExpression,
      ),
    );
  }

  @override
  Future<String> dropConstraint({
    required String sessionId,
    String? schema,
    required String table,
    required String constraintName,
  }) {
    return rust_api.dropConstraint(
      sessionId: sessionId,
      schema: schema,
      table: table,
      constraintName: constraintName,
    );
  }

  @override
  Future<String> createTrigger({
    required String sessionId,
    required String ddlSql,
  }) {
    return rust_api.createTrigger(sessionId: sessionId, ddlSql: ddlSql);
  }

  @override
  Future<String> dropTrigger({
    required String sessionId,
    String? schema,
    required String table,
    required String triggerName,
  }) {
    return rust_api.dropTrigger(
      sessionId: sessionId,
      schema: schema,
      table: table,
      triggerName: triggerName,
    );
  }

  @override
  Future<String> renameTable({
    required String sessionId,
    String? schema,
    required String table,
    required String newName,
  }) {
    return rust_api.renameTable(
      sessionId: sessionId,
      schema: schema,
      table: table,
      newName: newName,
    );
  }

  @override
  Future<String> duplicateTable({
    required String sessionId,
    String? schema,
    required String table,
    required String newName,
    required bool copyData,
  }) {
    return rust_api.duplicateTable(
      sessionId: sessionId,
      schema: schema,
      table: table,
      newName: newName,
      copyData: copyData,
    );
  }

  @override
  Future<String> setPrimaryKey({
    required String sessionId,
    String? schema,
    required String table,
    required List<String> columns,
  }) {
    return rust_api.setPrimaryKey(
      sessionId: sessionId,
      schema: schema,
      table: table,
      columns: columns,
    );
  }

  @override
  Future<String> setTableComment({
    required String sessionId,
    String? schema,
    required String table,
    String? comment,
  }) {
    return rust_api.setTableComment(
      sessionId: sessionId,
      schema: schema,
      table: table,
      comment: comment,
    );
  }

  @override
  Future<String> exportTableData({
    required String sessionId,
    String? schema,
    required String table,
    required String format,
    int limit = 10000,
  }) {
    return rust_api.exportTableData(
      sessionId: sessionId,
      schema: schema,
      table: table,
      format: format,
      limit: limit,
    );
  }

  @override
  Future<CommitChangesReportModel> importRows({
    required String sessionId,
    String? schema,
    required String table,
    required List<List<ColumnValueEntry>> rows,
  }) async {
    final rep = await rust_api.importRows(
      sessionId: sessionId,
      schema: schema,
      table: table,
      rows:
          rows
              .map(
                (r) =>
                    r
                        .map(
                          (e) => dto.ColumnValueInputDto(
                            column: e.column,
                            value: e.value,
                          ),
                        )
                        .toList(),
              )
              .toList(),
    );
    return CommitChangesReportModel(
      inserted: rep.inserted.toInt(),
      updated: rep.updated.toInt(),
      deleted: rep.deleted.toInt(),
      elapsedMs: rep.elapsedMs.toInt(),
    );
  }

  @override
  Future<SqlScriptReportModel> executeSqlScript({
    required String sessionId,
    required String script,
  }) async {
    final rep = await rust_api.executeSqlScript(
      sessionId: sessionId,
      script: script,
    );
    return SqlScriptReportModel(
      executedStatements: rep.executedStatements.toInt(),
      totalAffectedRows: rep.totalAffectedRows.toInt(),
      elapsedMs: rep.elapsedMs.toInt(),
      summary: rep.summary,
    );
  }

  @override
  Future<String> getViewDefinition({
    required String sessionId,
    String? schema,
    required String name,
    required bool isMaterialized,
  }) {
    return rust_api.getViewDefinition(
      sessionId: sessionId,
      schema: schema,
      name: name,
      isMaterialized: isMaterialized,
    );
  }

  @override
  Future<String> createOrReplaceView({
    required String sessionId,
    String? schema,
    required String name,
    required String querySql,
    required bool isMaterialized,
  }) {
    return rust_api.createOrReplaceView(
      sessionId: sessionId,
      schema: schema,
      name: name,
      querySql: querySql,
      isMaterialized: isMaterialized,
    );
  }

  @override
  Future<String> dropView({
    required String sessionId,
    String? schema,
    required String name,
    required bool isMaterialized,
  }) {
    return rust_api.dropView(
      sessionId: sessionId,
      schema: schema,
      name: name,
      isMaterialized: isMaterialized,
    );
  }

  @override
  Future<String> refreshMaterializedView({
    required String sessionId,
    String? schema,
    required String name,
    required bool concurrently,
  }) {
    return rust_api.refreshMaterializedView(
      sessionId: sessionId,
      schema: schema,
      name: name,
      concurrently: concurrently,
    );
  }

  @override
  Future<DatabaseObjectsModel> listDatabaseObjects(String sessionId) async {
    final objs = await rust_api.listDatabaseObjects(sessionId: sessionId);
    return DatabaseObjectsModel(
      enums:
          objs.enums
              .map(
                (e) => EnumTypeModel(
                  schema: e.schema,
                  name: e.name,
                  values: e.values,
                ),
              )
              .toList(),
      sequences:
          objs.sequences
              .map(
                (s) => SequenceModel(
                  schema: s.schema,
                  name: s.name,
                  lastValue: s.lastValue?.toInt(),
                  incrementBy: s.incrementBy.toInt(),
                ),
              )
              .toList(),
    );
  }

  @override
  Future<String> createEnumType({
    required String sessionId,
    String? schema,
    required String name,
    required List<String> values,
  }) {
    return rust_api.createEnumType(
      sessionId: sessionId,
      schema: schema,
      name: name,
      values: values,
    );
  }

  @override
  Future<String> addEnumValue({
    required String sessionId,
    String? schema,
    required String name,
    required String value,
  }) {
    return rust_api.addEnumValue(
      sessionId: sessionId,
      schema: schema,
      name: name,
      value: value,
    );
  }

  @override
  Future<String> dropEnumType({
    required String sessionId,
    String? schema,
    required String name,
  }) {
    return rust_api.dropEnumType(
      sessionId: sessionId,
      schema: schema,
      name: name,
    );
  }

  @override
  Future<String> setSequenceValue({
    required String sessionId,
    String? schema,
    required String name,
    required int value,
    required bool isCalled,
  }) {
    return rust_api.setSequenceValue(
      sessionId: sessionId,
      schema: schema,
      name: name,
      value: value,
      isCalled: isCalled,
    );
  }

  @override
  Future<String> createNamespace({
    required String sessionId,
    required String name,
  }) {
    return rust_api.createNamespace(sessionId: sessionId, name: name);
  }

  @override
  Future<String> dropNamespace({
    required String sessionId,
    required String name,
    bool cascade = false,
  }) {
    return rust_api.dropNamespace(
      sessionId: sessionId,
      name: name,
      cascade: cascade,
    );
  }

  @override
  Future<String> createPartition({
    required String sessionId,
    String? schema,
    required String parentTable,
    required String partitionName,
    required String boundClause,
  }) {
    return rust_api.createPartition(
      sessionId: sessionId,
      schema: schema,
      parentTable: parentTable,
      partitionName: partitionName,
      boundClause: boundClause,
    );
  }

  @override
  Future<String> detachPartition({
    required String sessionId,
    String? schema,
    required String parentTable,
    required String partitionName,
  }) {
    return rust_api.detachPartition(
      sessionId: sessionId,
      schema: schema,
      parentTable: parentTable,
      partitionName: partitionName,
    );
  }

  @override
  Future<String> dropPartition({
    required String sessionId,
    String? schema,
    required String parentTable,
    required String partitionName,
  }) {
    return rust_api.dropPartition(
      sessionId: sessionId,
      schema: schema,
      parentTable: parentTable,
      partitionName: partitionName,
    );
  }

  @override
  Future<ErDiagramModel> getSchemaErDiagram({
    required String sessionId,
    String? schemaFilter,
  }) async {
    final data = await rust_api.getSchemaErDiagram(
      sessionId: sessionId,
      schemaFilter: schemaFilter,
    );
    return ErDiagramModel(
      tables:
          data.tables
              .map(
                (t) => ErTableNodeModel(
                  schema: t.schema,
                  name: t.name,
                  columns:
                      t.columns
                          .map(
                            (c) => TableColumnModel(
                              name: c.name,
                              dataType: c.dataType,
                              nullable: c.nullable,
                              isPrimaryKey: c.isPrimaryKey,
                              defaultValue: c.defaultValue,
                              extra: c.extra,
                              comment: c.comment,
                            ),
                          )
                          .toList(),
                ),
              )
              .toList(),
      relations:
          data.relations
              .map(
                (r) => ErRelationEdgeModel(
                  name: r.name,
                  fromSchema: r.fromSchema,
                  fromTable: r.fromTable,
                  fromColumns: r.fromColumns,
                  toSchema: r.toSchema,
                  toTable: r.toTable,
                  toColumns: r.toColumns,
                  onDelete: r.onDelete,
                  onUpdate: r.onUpdate,
                ),
              )
              .toList(),
    );
  }

  @override
  Future<MaintenanceReportModel> runMaintenance({
    required String sessionId,
    String? schema,
    String? table,
    required String operation,
  }) async {
    final rep = await rust_api.runMaintenance(
      sessionId: sessionId,
      schema: schema,
      table: table,
      operation: operation,
    );
    return MaintenanceReportModel(
      operation: rep.operation,
      executedSql: rep.executedSql,
      output: rep.output,
      elapsedMs: rep.elapsedMs.toInt(),
    );
  }

  @override
  Future<BackupReportModel> backupDatabase({
    required String sessionId,
    required BackupConfigModel config,
  }) async {
    final rep = await rust_api.backupDatabase(
      sessionId: sessionId,
      config: dto.BackupConfigDto(
        schema: config.schema,
        tables: config.tables,
        mode: switch (config.mode) {
          DbBackupMode.structureAndData => dto.BackupModeDto.structureAndData,
          DbBackupMode.structureOnly => dto.BackupModeDto.structureOnly,
          DbBackupMode.dataOnly => dto.BackupModeDto.dataOnly,
          DbBackupMode.sqliteBinary => dto.BackupModeDto.sqliteBinary,
          DbBackupMode.duckDbBinary => dto.BackupModeDto.duckDbBinary,
        },
        includeDropTable: config.includeDropTable,
        wrapInTransaction: config.wrapInTransaction,
        disableFkChecks: config.disableFkChecks,
        compressGzip: config.compressGzip,
        batchSize: config.batchSize,
        outputPath: config.outputPath,
      ),
    );
    return BackupReportModel(
      outputPath: rep.outputPath,
      tablesBackedUp: rep.tablesBackedUp.toInt(),
      rowsBackedUp: rep.rowsBackedUp.toInt(),
      bytesWritten: rep.bytesWritten.toInt(),
      compressed: rep.compressed,
      elapsedMs: rep.elapsedMs.toInt(),
      summary: rep.summary,
      warnings: rep.warnings,
    );
  }

  @override
  Future<BackupFilePreviewModel> inspectBackupFile(String sourcePath) async {
    final p = await rust_api.inspectBackupFile(sourcePath: sourcePath);
    return BackupFilePreviewModel(
      path: p.path,
      fileSizeBytes: p.fileSizeBytes.toInt(),
      isGzip: p.isGzip,
      isSqliteBinary: p.isSqliteBinary,
      isDuckDbBinary: p.isDuckdbBinary,
      headerPreview: p.headerPreview,
      detectedEngine: p.detectedEngine,
    );
  }

  @override
  Future<RestoreReportModel> restoreBackup({
    required String sessionId,
    required String sourcePath,
  }) async {
    final rep = await rust_api.restoreBackup(
      sessionId: sessionId,
      sourcePath: sourcePath,
    );
    return RestoreReportModel(
      sourcePath: rep.sourcePath,
      executedStatements: rep.executedStatements.toInt(),
      totalAffectedRows: rep.totalAffectedRows.toInt(),
      elapsedMs: rep.elapsedMs.toInt(),
      summary: rep.summary,
    );
  }

  @override
  Future<DryRunReportModel> dryRunQuery({
    required String sessionId,
    required String sql,
  }) async {
    final rep = await rust_api.dryRunQuery(sessionId: sessionId, sql: sql);
    return DryRunReportModel(
      affectedRows: rep.affectedRows.toInt(),
      returnedRows: rep.returnedRows.toInt(),
      elapsedMs: rep.elapsedMs.toInt(),
      message: rep.message,
      rolledBack: rep.rolledBack,
    );
  }

  @override
  Future<ExplainPlanReportModel> explainQuery({
    required String sessionId,
    required String sql,
  }) async {
    final rep = await rust_api.explainQuery(sessionId: sessionId, sql: sql);
    return ExplainPlanReportModel(
      engine: _fromEngineDto(rep.engine),
      executedSql: rep.executedSql,
      steps:
          rep.steps
              .map(
                (s) => ExplainStepModel(
                  label: s.label,
                  detail: s.detail,
                  isFullScan: s.isFullScan,
                  isIndexScan: s.isIndexScan,
                  estimatedRows: s.estimatedRows?.toInt(),
                ),
              )
              .toList(),
      rawPlan: rep.rawPlan,
      hasFullScan: rep.hasFullScan,
      elapsedMs: rep.elapsedMs.toInt(),
    );
  }

  @override
  Future<ColumnStatsReportModel> getColumnStats({
    required String sessionId,
    String? schema,
    required String table,
    required String column,
  }) async {
    final rep = await rust_api.getColumnStats(
      sessionId: sessionId,
      schema: schema,
      table: table,
      column: column,
    );
    return ColumnStatsReportModel(
      column: rep.column,
      totalRows: rep.totalRows.toInt(),
      nonNullRows: rep.nonNullRows.toInt(),
      nullRows: rep.nullRows.toInt(),
      distinctCount: rep.distinctCount.toInt(),
      minValue: rep.minValue,
      maxValue: rep.maxValue,
      avgValue: rep.avgValue,
      topValues:
          rep.topValues
              .map((v) => ColumnTopValueModel(value: v.value, count: v.count.toInt()))
              .toList(),
      elapsedMs: rep.elapsedMs.toInt(),
    );
  }

  @override
  Future<ServerMonitorReportModel> getServerMonitor(String sessionId) async {
    final rep = await rust_api.getServerMonitor(sessionId: sessionId);
    return ServerMonitorReportModel(
      engine: _fromEngineDto(rep.engine),
      serverVersion: rep.serverVersion,
      databaseSizeBytes: rep.databaseSizeBytes?.toInt(),
      tableSizes:
          rep.tableSizes
              .map(
                (t) => TableSizeModel(
                  schema: t.schema,
                  name: t.name,
                  rowCountEstimate: t.rowCountEstimate?.toInt(),
                  dataBytes: t.dataBytes.toInt(),
                  indexBytes: t.indexBytes.toInt(),
                  totalBytes: t.totalBytes.toInt(),
                ),
              )
              .toList(),
      activeQueries:
          rep.activeQueries
              .map(
                (q) => ActiveQueryModel(
                  pid: q.pid,
                  user: q.user,
                  state: q.state,
                  durationSecs: q.durationSecs?.toInt(),
                  query: q.query,
                ),
              )
              .toList(),
      elapsedMs: rep.elapsedMs.toInt(),
    );
  }

  dto.FilterOperatorDto _toFilterOpDto(TableFilterOperator op) => switch (op) {
    TableFilterOperator.eq => dto.FilterOperatorDto.eq,
    TableFilterOperator.neq => dto.FilterOperatorDto.neq,
    TableFilterOperator.contains => dto.FilterOperatorDto.contains,
    TableFilterOperator.startsWith => dto.FilterOperatorDto.startsWith,
    TableFilterOperator.gt => dto.FilterOperatorDto.gt,
    TableFilterOperator.gte => dto.FilterOperatorDto.gte,
    TableFilterOperator.lt => dto.FilterOperatorDto.lt,
    TableFilterOperator.lte => dto.FilterOperatorDto.lte,
    TableFilterOperator.isNull => dto.FilterOperatorDto.isNull,
    TableFilterOperator.isNotNull => dto.FilterOperatorDto.isNotNull,
  };

  dto.ConnectionConfigDto _toConfigDto(ConnectionProfile p) {
    return dto.ConnectionConfigDto(
      id: p.id,
      name: p.name,
      engine: _toEngineDto(p.engine),
      environment: switch (p.environment) {
        DbEnvironmentTag.local => dto.EnvironmentTagDto.local,
        DbEnvironmentTag.development => dto.EnvironmentTagDto.development,
        DbEnvironmentTag.staging => dto.EnvironmentTagDto.staging,
        DbEnvironmentTag.production => dto.EnvironmentTagDto.production,
      },
      host: p.host,
      port: p.port,
      database: p.database,
      username: p.username,
      password: p.password,
      filePath: p.filePath,
      createIfMissing: p.createIfMissing,
      sslMode: switch (p.sslMode) {
        DbSslMode.disable => dto.SslModeDto.disable,
        DbSslMode.prefer => dto.SslModeDto.prefer,
        DbSslMode.require => dto.SslModeDto.require,
        DbSslMode.verifyFull => dto.SslModeDto.verifyFull,
      },
      sshTunnel:
          p.sshTunnel == null
              ? null
              : dto.SshTunnelConfigDto(
                host: p.sshTunnel!.host,
                port: p.sshTunnel!.port,
                username: p.sshTunnel!.username,
                usePrivateKey: p.sshTunnel!.usePrivateKey,
                password: p.sshTunnel!.password,
                privateKeyPem: p.sshTunnel!.privateKeyPem,
                passphrase: p.sshTunnel!.passphrase,
                expectedHostFingerprint: p.sshTunnel!.expectedHostFingerprint,
                keepaliveSecs: BigInt.from(p.sshTunnel!.keepaliveSecs),
              ),
      accessMode: _toAccessModeDto(p.accessMode),
      connectTimeoutSecs: BigInt.from(p.connectTimeoutSecs),
    );
  }

  dto.AccessModeDto _toAccessModeDto(DbAccessMode mode) => switch (mode) {
    DbAccessMode.read => dto.AccessModeDto.read,
    DbAccessMode.readWrite => dto.AccessModeDto.readWrite,
    DbAccessMode.full => dto.AccessModeDto.full,
  };

  DbAccessMode _fromAccessModeDto(dto.AccessModeDto mode) => switch (mode) {
    dto.AccessModeDto.read => DbAccessMode.read,
    dto.AccessModeDto.readWrite => DbAccessMode.readWrite,
    dto.AccessModeDto.full => DbAccessMode.full,
  };

  dto.EngineKindDto _toEngineDto(DbEngineKind kind) => switch (kind) {
    DbEngineKind.sqlite => dto.EngineKindDto.sqlite,
    DbEngineKind.duckDb => dto.EngineKindDto.duckDb,
    DbEngineKind.postgres => dto.EngineKindDto.postgres,
    DbEngineKind.mysql => dto.EngineKindDto.mysql,
    DbEngineKind.mariaDb => dto.EngineKindDto.mariaDb,
    DbEngineKind.mongoDb => dto.EngineKindDto.mongoDb,
    DbEngineKind.redis => dto.EngineKindDto.redis,
  };

  DbEngineKind _fromEngineDto(dto.EngineKindDto kind) => switch (kind) {
    dto.EngineKindDto.sqlite => DbEngineKind.sqlite,
    dto.EngineKindDto.duckDb => DbEngineKind.duckDb,
    dto.EngineKindDto.postgres => DbEngineKind.postgres,
    dto.EngineKindDto.mysql => DbEngineKind.mysql,
    dto.EngineKindDto.mariaDb => DbEngineKind.mariaDb,
    dto.EngineKindDto.mongoDb => DbEngineKind.mongoDb,
    dto.EngineKindDto.redis => DbEngineKind.redis,
  };

  dto.IsolationLevelDto _toIsolationDto(DbIsolationLevel lvl) => switch (lvl) {
    DbIsolationLevel.defaultLevel => dto.IsolationLevelDto.default_,
    DbIsolationLevel.readUncommitted => dto.IsolationLevelDto.readUncommitted,
    DbIsolationLevel.readCommitted => dto.IsolationLevelDto.readCommitted,
    DbIsolationLevel.repeatableRead => dto.IsolationLevelDto.repeatableRead,
    DbIsolationLevel.serializable => dto.IsolationLevelDto.serializable,
  };

  DbIsolationLevel? _fromIsolationDto(dto.IsolationLevelDto? lvl) =>
      switch (lvl) {
        null => null,
        dto.IsolationLevelDto.default_ => DbIsolationLevel.defaultLevel,
        dto.IsolationLevelDto.readUncommitted =>
          DbIsolationLevel.readUncommitted,
        dto.IsolationLevelDto.readCommitted => DbIsolationLevel.readCommitted,
        dto.IsolationLevelDto.repeatableRead => DbIsolationLevel.repeatableRead,
        dto.IsolationLevelDto.serializable => DbIsolationLevel.serializable,
      };

  ActiveSessionModel _mapSession(dto.SessionInfoDto s) {
    return ActiveSessionModel(
      sessionId: s.sessionId,
      connectionId: s.connectionId,
      connectionName: s.connectionName,
      engine: _fromEngineDto(s.engine),
      environment: switch (s.environment) {
        dto.EnvironmentTagDto.local => DbEnvironmentTag.local,
        dto.EnvironmentTagDto.development => DbEnvironmentTag.development,
        dto.EnvironmentTagDto.staging => DbEnvironmentTag.staging,
        dto.EnvironmentTagDto.production => DbEnvironmentTag.production,
      },
      accessMode: _fromAccessModeDto(s.accessMode),
      viaSshTunnel: s.viaSshTunnel,
      sshHostFingerprint: s.sshHostFingerprint,
      supportsTransactions: s.capabilities.supportsTransactions,
      supportsSavepoints: s.capabilities.supportsSavepoints,
      supportsForeignKeys: s.capabilities.supportsForeignKeys,
      supportsTriggers: s.capabilities.supportsTriggers,
      supportsPartitions: s.capabilities.supportsPartitions,
      supportsCancel: s.capabilities.supportsCancel,
      transaction: _mapTx(s.transaction),
    );
  }

  TxStatusModel _mapTx(dto.TransactionStatusDto t) {
    return TxStatusModel(
      active: t.active,
      startedAtUnixMs: t.startedAtUnixMs?.toInt(),
      statementCount: t.statementCount,
      savepoints: t.savepoints,
      isolationLevel: _fromIsolationDto(t.isolationLevel),
    );
  }

  SchemaNodeModel _mapSchemaNode(dto.SchemaNodeDto n) {
    return SchemaNodeModel(
      id: n.id,
      name: n.name,
      schema: n.schema,
      kind: n.kind,
      rowCountEstimate: n.rowCountEstimate?.toInt(),
      children: n.children.map(_mapSchemaNode).toList(),
    );
  }

  QueryResultModel _mapQueryResult(dto.QueryResultDto r) {
    return QueryResultModel(
      isTabular: r.isTabular,
      columns:
          r.columns
              .map(
                (c) => ColumnModel(
                  name: c.name,
                  dataType: c.dataType,
                  nullable: c.nullable,
                ),
              )
              .toList(),
      rows:
          r.rows
              .map(
                (row) =>
                    row
                        .map(
                          (cell) => CellModel(
                            kind: cell.kind,
                            displayText: cell.displayText,
                            isNull: cell.isNull,
                          ),
                        )
                        .toList(),
              )
              .toList(),
      truncated: r.truncated,
      affectedRows: r.affectedRows.toInt(),
      message: r.message,
      elapsedMs: r.elapsedMs.toInt(),
      warnings: r.warnings,
    );
  }
}
