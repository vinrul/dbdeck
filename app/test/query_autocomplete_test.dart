import 'package:flutter_test/flutter_test.dart';

import 'package:dbdeck/src/features/workspace/models/workspace_models.dart';
import 'package:dbdeck/src/features/workspace/services/query_autocomplete.dart';

void main() {
  final engine = QueryAutocompleteEngine();

  const schemaTree = [
    SchemaNodeModel(
      id: 'public',
      name: 'public',
      schema: 'public',
      kind: 'schema',
      children: [
        SchemaNodeModel(
          id: 'public.table.personel',
          name: 'personel',
          schema: 'public',
          kind: 'table',
        ),
        SchemaNodeModel(
          id: 'public.table.absensi',
          name: 'absensi',
          schema: 'public',
          kind: 'table',
        ),
      ],
    ),
  ];

  const columnsCache = {
    'personel': [
      TableColumnModel(
        name: 'id',
        dataType: 'uuid',
        nullable: false,
        isPrimaryKey: true,
      ),
      TableColumnModel(
        name: 'nama',
        dataType: 'text',
        nullable: false,
        isPrimaryKey: false,
      ),
      TableColumnModel(
        name: 'satker_id',
        dataType: 'uuid',
        nullable: true,
        isPrimaryKey: false,
      ),
    ],
  };

  test('Typing "se" suggests SELECT first in Read mode', () {
    final res = engine.complete(
      const CompletionContext(
        text: 'se',
        cursorOffset: 2,
        engine: DbEngineKind.postgres,
        accessMode: DbAccessMode.read,
        schemaTree: schemaTree,
        tableColumnsCache: columnsCache,
      ),
    );
    expect(res.isNotEmpty, isTrue);
    expect(res.items.first.label, 'SELECT');
    expect(res.items.first.kind, CompletionKind.keyword);
  });

  test('Typing "SELECT * FROM pe" prioritizes table "personel"', () {
    const sql = 'SELECT * FROM pe';
    final res = engine.complete(
      const CompletionContext(
        text: sql,
        cursorOffset: sql.length,
        engine: DbEngineKind.postgres,
        accessMode: DbAccessMode.read,
        schemaTree: schemaTree,
        tableColumnsCache: columnsCache,
      ),
    );
    expect(res.isNotEmpty, isTrue);
    expect(res.items.first.label, 'personel');
    expect(res.items.first.kind, CompletionKind.table);
    expect(res.replaceStart, sql.length - 2);
  });

  test('Typing "SELECT * FROM personel whe" suggests WHERE', () {
    const sql = 'SELECT * FROM personel whe';
    final res = engine.complete(
      const CompletionContext(
        text: sql,
        cursorOffset: sql.length,
        engine: DbEngineKind.postgres,
        accessMode: DbAccessMode.read,
        schemaTree: schemaTree,
        tableColumnsCache: columnsCache,
      ),
    );
    expect(res.isNotEmpty, isTrue);
    expect(res.items.first.label, 'WHERE');
    expect(res.items.first.kind, CompletionKind.keyword);
  });

  test('Dot-qualified table alias "p." lists columns of personel', () {
    const sql = 'SELECT * FROM personel p WHERE p.';
    final res = engine.complete(
      const CompletionContext(
        text: sql,
        cursorOffset: sql.length,
        engine: DbEngineKind.postgres,
        accessMode: DbAccessMode.read,
        schemaTree: schemaTree,
        tableColumnsCache: columnsCache,
      ),
    );
    expect(res.items.map((e) => e.label), containsAll(['id', 'nama', 'satker_id']));
    expect(res.items.every((e) => e.kind == CompletionKind.column), isTrue);
  });

  test('Reports missingTablesToFetch when FROM table columns are not cached', () {
    const sql = 'SELECT * FROM absensi WHERE ';
    final res = engine.complete(
      const CompletionContext(
        text: sql,
        cursorOffset: sql.length,
        engine: DbEngineKind.postgres,
        accessMode: DbAccessMode.read,
        schemaTree: schemaTree,
        tableColumnsCache: columnsCache,
        manualTrigger: true,
      ),
    );
    expect(res.missingTablesToFetch, contains('absensi'));
  });

  test('NoSQL engines (MongoDB & Redis) and DuckDB complete live queries', () {
    final mongoRes = engine.complete(
      const CompletionContext(
        text: 'db.users.fi',
        cursorOffset: 11,
        engine: DbEngineKind.mongoDb,
        accessMode: DbAccessMode.read,
        schemaTree: schemaTree,
      ),
    );
    expect(mongoRes.items.any((m) => m.label == 'find'), isTrue);

    final mongoOp = engine.complete(
      const CompletionContext(
        text: 'db.users.find({\$whe',
        cursorOffset: 19,
        engine: DbEngineKind.mongoDb,
        accessMode: DbAccessMode.read,
        schemaTree: schemaTree,
      ),
    );
    expect(mongoOp.items.any((m) => m.label == r'$where'), isTrue);

    final redisRes = engine.complete(
      const CompletionContext(
        text: 'hge',
        cursorOffset: 3,
        engine: DbEngineKind.redis,
        accessMode: DbAccessMode.read,
        schemaTree: schemaTree,
      ),
    );
    expect(redisRes.items.any((m) => m.label == 'HGETALL'), isTrue);

    final duckRes = engine.complete(
      const CompletionContext(
        text: 'sum',
        cursorOffset: 3,
        engine: DbEngineKind.duckDb,
        accessMode: DbAccessMode.read,
        schemaTree: schemaTree,
      ),
    );
    expect(duckRes.items.any((m) => m.label == 'SUMMARIZE'), isTrue);
  });
}
