# Adding a New Database Engine / Driver to DBDeck

This guide is the canonical blueprint for adding a new database engine (relational SQL, analytical, document, key-value, search, graph, or time-series) to **DBDeck** — designed for both human developers and AI coding agents.

---

## 1. Architecture Overview & Decision Guide

Every database engine in DBDeck spans **5 layers**:

```text
Layer 1: Rust Core, SQL/Command Safety, Driver Crate, Engine Registry & FFI DTOs
Layer 2: Flutter Domain Enum, FRB Mapping, Engine Icon & Connection Dialog
Layer 3: Engine-Adaptive Sidebar Tree, Object Inspector & Create/Drop Object Dialogs
Layer 4: Query Console, Syntax Highlighting, Autocomplete & Editable Query Results
Layer 5: Workspace Pane UI (Reuse SQL Grid OR Build Dedicated NoSQL Workspace Pane)
```

### Do you need a dedicated Workspace Pane UI?

| Engine Type | Examples | Workspace UI Strategy |
| :--- | :--- | :--- |
| **Standard SQL / Relational / Analytical** | PostgreSQL, MySQL, MariaDB, SQLite, DuckDB, ClickHouse, SQL Server, Oracle, CockroachDB, Trino | **Reuse** `SqlEditorPane` + `ResultGridPane` + `TableDdlDialogs`. Only add dialect quoting, catalog queries, sidebar categories, object inspector/creator, and dialect-specific defaults/types. |
| **Document / Key-Value / Graph / Search (NoSQL)** | MongoDB, Redis, Elasticsearch, DynamoDB, Cassandra, Neo4j, InfluxDB | **Build a dedicated pane** (modeled after `MongoWorkspacePane` or `RedisWorkspacePane`) + custom `QuerySyntaxMode`, custom autocomplete tokens, and custom commit handler in `WorkspaceController`. |

> **Design Rule (Never Force Irrelevant UI):**
> Every engine must expose **only** the object categories, toolbar actions, and capabilities that genuinely belong to that database (e.g., PostgreSQL has Extensions/Sequences/Types/Aggregates, MySQL has Events, SQLite has Indexes/Triggers, DuckDB has Macros/Extensions, MongoDB has Collections/Views, Redis has Databases/Key Namespaces/Modules/Lua Functions).

---

## 2. Reference Matrix of Existing 7 Engines

Pick the closest existing engine below as your implementation template:

| Engine | Category | Driver Crate | Sidebar Object Categories | Workspace UI |
| :--- | :--- | :--- | :--- | :--- |
| **PostgreSQL** | Relational | `dbdeck-driver-postgres` | Per Schema: Tables, Views, Materialized Views, Functions, Procedures, Aggregate Functions, Sequences, Types, Triggers · Root: Extensions | `SqlEditorPane` + `ResultGridPane` |
| **MySQL** | Relational | `dbdeck-driver-mysql` | Per DB: Tables, Views, Functions, Procedures, Triggers, Events | `SqlEditorPane` + `ResultGridPane` |
| **MariaDB** | Relational | `dbdeck-driver-mysql` | Same as MySQL + Sequences | `SqlEditorPane` + `ResultGridPane` |
| **SQLite** | Lightweight (File) | `dbdeck-driver-sqlite` | Tables, Views, Indexes, Triggers | `SqlEditorPane` + `ResultGridPane` |
| **DuckDB** | Lightweight (File) | `dbdeck-driver-duckdb` | Per Schema: Tables, Views, Macros & Functions, Sequences, Types · Root: Extensions | `SqlEditorPane` + `ResultGridPane` |
| **MongoDB** | NoSQL (Document) | `dbdeck-driver-mongodb` | Per DB: Collections, Views | `MongoWorkspacePane` + `SqlEditorPane` (CLI) |
| **Redis** | NoSQL (Key-Value) | `dbdeck-driver-redis` | Populated DBs (`db0..N`), Key Namespaces (`*`, `prefix:*`) · Root: Modules, Lua Functions | `RedisWorkspacePane` + `SqlEditorPane` (CLI) |

---

## 3. Step-by-Step Implementation Checklist

### Layer 1: Rust Core, Driver Crate, Registry & FFI

1. **Register engine enum in Core** — `rust/crates/dbdeck-core/src/model.rs`
   - Add variant to `EngineKind` (e.g., `ClickHouse`, `SqlServer`, `Elasticsearch`).
   - Update `EngineKind::display_name(&self)` and any helper methods.
   - If the engine introduces a brand-new sidebar object kind not yet in `SchemaNodeKind` (`Database`, `Schema`, `Folder`, `Table`, `View`, `MaterializedView`, `Collection`, `Index`, `Trigger`, `Function`, `Procedure`, `Aggregate`, `Sequence`, `DataType`, `Extension`, `Event`, `Macro`, `Module`, `KeyNamespace`), add the new variant to `SchemaNodeKind`.

2. **Dialect quoting & Access Mode guardrails** — `rust/crates/dbdeck-sql/src/lib.rs` & `rust/crates/dbdeck-sql/src/builders.rs`
   - Add identifier quoting rules in `quote_identifier` / `quote_table_ref` (e.g., `"ident"`, `` `ident` ``, `[ident]`).
   - Update `analyze_query_safety` and `enforce_access_mode` so **Read** blocks writes/DDL, **Read-Write** allows DML (`INSERT`/`UPDATE`/`DELETE` or NoSQL mutations) while blocking DDL/admin, and **Full** allows everything.
   - Update DDL / export / maintenance SQL builders in `builders.rs` if the engine is SQL-based.

3. **Create the new Driver Crate** — `rust/crates/dbdeck-driver-<engine>/`
   - Add the crate to root `Cargo.toml` (`[workspace].members`) and add it as a dependency in `rust/crates/dbdeck-engine/Cargo.toml`.
   - Implement `DatabaseDriver` and `DatabaseSession` traits from `rust/crates/dbdeck-core/src/traits.rs`:
     - `capabilities()`: declare accurate `DriverCapabilities` (`transactions`, `savepoints`, `foreign_keys`, `triggers`, `partitions`, etc.).
     - `list_schema_tree()`:
       - Return schema/database roots (`SchemaNodeKind::Schema` or `SchemaNodeKind::Database`) with flat typed children (`Table`, `View`, `Function`, `Procedure`, `Sequence`, etc.).
       - For database/server-level global groups (like Extensions or Modules), return a root node with `kind: SchemaNodeKind::Folder`, `id: "folder.<group>"`, and typed child nodes.
       - **Wrap optional catalog queries in `if let Ok(...)`** so restricted DB roles or older server versions degrade gracefully without failing `list_schema_tree()`.
       - Keep primary browsable items (tables/collections/namespaces) using `SchemaNodeKind::Table` (or `Collection`/`KeyNamespace`) so existing table-browsing flows work out of the box.
     - `describe_table()`, `preview_table()`, `execute()`, `ping()`, `access_mode()`, `set_access_mode()`, and transaction methods (or return `DbError::UnsupportedCapability` if not transactional).
   - Add Rust unit tests inside `#[cfg(test)] mod tests`.

4. **Wire into Engine Orchestrator** — `rust/crates/dbdeck-engine/src/`
   - `lib.rs`: register the driver in `DbDeckEngine::new()` via `registry.register(<Engine>Driver::new())`.
   - Check engine-specific branches in `lib.rs` (`query_table_page`, `apply_staged_changes`, `list_database_objects`), `backup.rs` (logical/binary backup & restore), and `diagnostics.rs` (`explain_query`, `get_column_stats`, `get_server_monitor`).

5. **Expose via FFI DTOs & Regenerate Bindings** — `rust/crates/dbdeck-ffi/src/api/dto.rs`
   - Add the new variant to `EngineKindDto` + `From<EngineKind>` / `From<EngineKindDto>`.
   - If you added a new `SchemaNodeKind` variant, map it to a snake_case string in `impl From<SchemaNode> for SchemaNodeDto`.
   - Run FFI codegen whenever `EngineKindDto` or any FFI function signature changes:
     ```bash
     flutter_rust_bridge_codegen generate
     ```
   - *(Note: adding only new `SchemaNodeKind` variants maps onto `SchemaNodeDto.kind: String` and does not change the FFI ABI, whereas adding a new `EngineKindDto` variant DOES require regenerating bindings.)*

---

### Layer 2: Flutter Domain, Backend Bridge & Connection Setup

1. **Domain Model** — `app/lib/src/features/workspace/models/workspace_models.dart`
   - Add the new enum value to `DbEngineKind`.
   - Update `label`, `category` (`DbEngineCategory.relational`, `lightweight`, or `nosql`), `defaultPort`, `isFileBased`, and `isSql`.

2. **Rust FRB Backend Mapper** — `app/lib/src/core/services/rust_frb_backend.dart`
   - Map the new `DbEngineKind` ↔ `rust_dto.EngineKindDto` in `_toRustEngine` and `_fromRustEngine`.

3. **Engine Icon & Brand Color** — `app/lib/src/core/widgets/db_engine_icon.dart`
   - Add icon styling, monogram/vector glyph, and accent color for the new engine.

4. **Connection Dialog & Local Storage** — `app/lib/src/features/workspace/presentation/widgets/connection_dialog.dart`
   - Verify the engine appears in the Step 0 category picker (`DbEngineCategory.engines`).
   - Configure Step 1 fields:
     - Network engine: default host, default port, database/namespace field, username/password, SSL mode, SSH tunnel support.
     - File-based engine (`isFileBased == true`): update `app/lib/src/core/services/local_db_storage.dart` (default file extension, allowed picker extensions).

---

### Layer 3: Engine-Adaptive Sidebar, Object Inspector & Create/Drop Objects

1. **Sidebar Grouping, Icons & Create Menu** — `app/lib/src/features/workspace/presentation/widgets/connection_sidebar.dart`
   - `_isPrimaryItem()`: define what counts as the primary expanded item (Tables / Collections / Key Namespaces / Measurements / etc.).
   - `_buildCategoryFolders()`: map every `SchemaNodeModel.kind` returned by your Rust driver into an ordered folder bucket with label, icon, and color.
   - `_iconForNode()`: icon + color for each object row.
   - Global root folders (`root.kind == 'folder'`): handle icon, color, and optional `+` quick-create button.
   - Header create buttons (`sidebar_create_table_btn` / `sidebar_create_menu_btn`): show engine-appropriate create menu entries in `Full` mode.

2. **Object Inspector (Click-to-Inspect DDL / Metadata)** — `app/lib/src/features/workspace/presentation/widgets/database_object_inspector_dialog.dart`
   - `buildObjectInspectQuery()`: add safe **read-only** catalog/show queries for each non-tabular object kind supported by your engine.
   - `buildObjectEditorTemplate()`: return a convenient `SELECT` / `CALL` / command template when the user taps **Open in Editor**.
   - `_kindBadge`: map any new `kind` string to an uppercase badge label.

3. **Create & Drop Object Dialogs** — `app/lib/src/features/workspace/presentation/widgets/create_database_object_dialog.dart`
   - Add any new object type to `CreateDatabaseObjectKind` (avoid Dart `Enum` reserved names like `index` or `name`).
   - Update `supportedCreateObjectKindsForEngine(DbEngineKind)` so the sidebar menu lists **only** objects valid for this engine.
   - Update `createKindForSidebarFolder(engine, folderKey)` so folder `+` buttons launch the right create dialog.
   - Implement dialect-accurate DDL/command generation in `buildCreateObjectStatements(...)` and `buildDropObjectStatements(...)` + `canDropObjectKind(...)`.
   - If the engine has custom SQL DDL previews or table column types/defaults, also update:
     - `app/lib/src/features/workspace/presentation/widgets/ddl_sql_preview.dart`
     - `app/lib/src/features/workspace/presentation/widgets/table_ddl_dialogs.dart`

---

### Layer 4: Query Console, Syntax Highlighting, Autocomplete & Editable Custom Queries

1. **Syntax Highlighting** — `app/lib/src/features/workspace/services/query_syntax_highlighter.dart`
   - If SQL-based: reuse `QuerySyntaxMode.sql` (optionally add dialect-specific keywords/functions to `_sqlKeywords` / `_sqlFunctions`).
   - If non-SQL: add a new `QuerySyntaxMode` and tokenizer implementing `QuerySyntaxToken` spans, then wire it in `SqlEditorPane._syntaxMode`.

2. **Autocomplete** — `app/lib/src/features/workspace/services/query_autocomplete.dart`
   - For SQL: schemas, tables, views, and columns work automatically from `schemaTree` + `tableColumnsCache`. Add engine-specific keywords/functions if needed.
   - For non-SQL: add a keyword/command matcher (following `_noSqlKeywords.matchMongo` / `matchRedis`).

3. **Editable Custom Query Results** — `app/lib/src/features/workspace/services/query_edit_target.dart` & `workspace_controller.dart`
   - SQL single-table `SELECT` queries work automatically via `resolveSqlEditTarget` + `backend.applyStagedChanges`.
   - For non-SQL engines: add a resolver in `query_edit_target.dart`, add any new `QueryEditTargetKind` in `workspace_models.dart`, and handle its commit command generation in `WorkspaceController._commitCustomNoSqlQueryChanges` and `buildStagedChangesSqlPreview` (`read_write_dialogs.dart`).

4. **SQL / Command Editor Pane** — `app/lib/src/features/workspace/presentation/widgets/sql_editor_pane.dart`
   - Update console header title (e.g., `SQL EDITOR`, `MONGODB QUERY`, `REDIS CONSOLE`), hint text, and `_activeTouchSymbols` quick-insert strip for mobile/tablet touch users.

---

### Layer 5: Workspace Pane & Shell Integration

1. **Workspace Shell Routing** — `app/lib/src/features/workspace/presentation/workspace_shell.dart`
   - For SQL engines: no custom pane needed — `ResultGridPane` handles Data, Structure, Chart, Filters, Pagination, Inline Edits, Export/Import, Explain, Column Stats, and ER Diagram automatically.
   - For non-SQL engines with a dedicated UI (like `MongoWorkspacePane` or `RedisWorkspacePane`):
     - Create `app/lib/src/features/workspace/presentation/widgets/<engine>_workspace_pane.dart`.
     - Add routing in `WorkspaceShell` (`is<Engine>Tab` branch) and pass `cliVisible` / `onToggleCli` if the console is toggleable.
     - Add any specialized quick-create dialogs (e.g., `nosql_dialogs.dart`).

2. **Backup / Restore & Toolbar Capability Gating**
   - `app/lib/src/features/workspace/presentation/widgets/backup_restore_dialog.dart`: add engine backup modes (logical dump or binary snapshot) if supported.
   - `app/lib/src/features/workspace/presentation/widgets/result_grid_pane.dart`: verify SQL-only actions are hidden when `!session.engine.isSql`.

---

## 4. Verification & Testing Checklist

Before considering a new database engine complete, run and pass **all** checks:

1. **Rust Workspace Tests**
   ```bash
   cd rust
   cargo test --workspace
   ```
   - Must include unit tests for query parsing/quoting, access-mode guardrails (`Read` / `ReadWrite` / `Full`), and schema/result mapping.

2. **Flutter Static Analysis**
   ```bash
   cd app
   flutter analyze
   ```
   - Zero errors and zero warnings.

3. **Flutter Unit & Widget Tests**
   ```bash
   cd app
   flutter test
   ```
   Add test cases in:
   - `app/test/sidebar_database_objects_test.dart`: sidebar category grouping, object inspector query builder, `supportedCreateObjectKindsForEngine`, `buildCreateObjectStatements`, `buildDropObjectStatements`.
   - `app/test/query_syntax_and_editable_result_test.dart`: syntax highlighting tokens + editable custom query resolution & commit flow.
   - `app/test/widget_test.dart` (or a dedicated `<engine>_workspace_test.dart`): end-to-end session UI smoke test.

4. **Rebuild Native Rust Libraries for Target Platforms**
   - Windows: `.\scripts\build-native.ps1 -Target windows`
   - Android: `.\scripts\build-native.ps1 -Target android -Release`
   - iOS / iPadOS (on macOS): `./packaging/ios/package-ios.sh`

---

## 5. Prompt Template for AI Agents

When asking an agent to add a new database engine later, you can paste this prompt:

```text
Follow `docs/ADDING_DATABASE_ENGINE.md` to add full support for <ENGINE_NAME>:
1. Determine whether <ENGINE_NAME> should reuse the SQL workspace UI or needs a dedicated NoSQL pane.
2. Implement Layer 1 (Rust driver crate `dbdeck-driver-<slug>`, `EngineKind`, `dbdeck-sql` dialect & guardrails, `DriverRegistry`, `dbdeck-ffi` DTOs + FRB codegen).
3. Implement Layer 2 (Flutter `DbEngineKind`, FRB mapping, `DbEngineIcon`, `ConnectionDialog`).
4. Implement Layer 3 (engine-native sidebar object categories in `list_schema_tree` + `ConnectionSidebar`, `DatabaseObjectInspectorDialog` queries, and `CreateDatabaseObjectDialog` / Drop DDL builders).
5. Implement Layer 4 (syntax highlighting, autocomplete, and editable custom query results if applicable).
6. Implement Layer 5 (dedicated workspace pane if non-SQL, plus `WorkspaceShell` wiring).
7. Add Rust and Flutter tests and verify `cargo test --workspace`, `flutter analyze`, and `flutter test` all pass.
```
