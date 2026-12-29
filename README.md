# DBDeck

A modern, native, modular database manager built with **Rust Core** + **Flutter (Impeller GPU, zero WebView)**, designed first for **Android Tablets & iPad** with full desktop support (Windows, macOS, Linux) and adaptive layouts for smartphones.

## Architecture

```text
dbdeck/
├── Cargo.toml                        # Rust workspace root
├── flutter_rust_bridge.yaml          # FFI codegen configuration
├── rust/crates/
│   ├── dbdeck-core/                  # Universal models, capability traits, DriverRegistry
│   ├── dbdeck-sql/                   # Dialect quoting, SQL builders & destructive query safeguard
│   ├── dbdeck-tunnel-ssh/            # Pure-Rust async SSH local port-forwarding (russh)
│   ├── dbdeck-driver-sqlite/         # SQLite (rusqlite bundled) + built-in demo DB
│   ├── dbdeck-driver-duckdb/         # DuckDB (bundled OLAP engine, local file & :memory:)
│   ├── dbdeck-driver-postgres/       # PostgreSQL (tokio-postgres + rustls)
│   ├── dbdeck-driver-mysql/          # MySQL & MariaDB (mysql_async + rustls)
│   ├── dbdeck-driver-mongodb/        # MongoDB (document & aggregation workspace)
│   ├── dbdeck-driver-redis/          # Redis (keyspace explorer, CLI & data-type editors)
│   ├── dbdeck-engine/                # Session orchestrator, pinned transactions, backup & diagnostics
│   └── dbdeck-ffi/                   # Thin flutter_rust_bridge facade
├── app/                              # Flutter native tablet/desktop/mobile UI (Clean Minimalist)
└── packaging/                        # Release packaging scripts for Android, iOS, Windows, macOS, Linux
```

## Key Capabilities

- **7 Native Database Engines:** PostgreSQL, MySQL, MariaDB, SQLite, DuckDB, MongoDB, and Redis — with local file creation/opening for SQLite & DuckDB, dedicated NoSQL workspaces for MongoDB & Redis, and 1-tap **Paste Connection URL** auto-import (`postgres://`, `mysql://`, `mariadb://`, `mongodb+srv://`, `redis://`, `sqlite://`, `duckdb://`).
- **Consistent Native UI (No WebView):** Rendered natively with Flutter's GPU engine (Metal on iPadOS/macOS, Vulkan on Android, native desktop). Light-first Clean Minimalist + Dark Mode across Desktop, Tablet, and Compact Smartphone breakpoints.
- **Smart Query Editor & Safety Guardrails:**
  - Dialect-aware syntax highlighting (SQL, Mongo Shell, Redis), schema-aware autocomplete (`Ctrl+Space`), touch symbol strip, and 1-tap **SQL/JSON Formatter** (`Ctrl+Shift+F`).
  - **Cancel / Stop Running Query** (`pg_cancel_backend`, MySQL `KILL QUERY`, SQLite & DuckDB interrupt handles).
  - Parameterized queries (`:param`), **Saved Snippets**, and **Persistent Query History** with search & error filtering across sessions.
  - Access Modes (`Read`, `Read-Write`, `Full`), Production auto-downgrade idle timer, Dry-Run preview, Visual EXPLAIN plan, and SQL AST destructive-query safeguards.
- **Spreadsheet-Grade Data Grid & Staged Editing:** Server-side pagination, sorting, filtering, quick search, auto-refresh, inline cell editing, editable custom query results, staged changes with undo/redo & SQL diff review, bulk edit/delete/copy, FK jump-to-row, Cell Inspector, Column Stats, and Quick Charts.
- **Full Schema, DDL & Operations Toolkit:** Create/alter/drop tables, columns, indexes, FKs, constraints, triggers, views/materialized views, enums, sequences, and partitions; Visual ER Diagram, DDL migration audit log, Maintenance (`VACUUM`/`ANALYZE`/`OPTIMIZE`), Server Monitor, CSV/JSON/SQL import/export, and streaming **Backup & Restore** (`.sql`, `.sql.gz`, SQLite `.db`, DuckDB `.duckdb`).
- **Session-Pinned Transactions & Resilience:** `BEGIN` (with isolation levels), `SAVEPOINT`, `ROLLBACK TO SAVEPOINT`, `RELEASE SAVEPOINT`, `COMMIT`, and `ROLLBACK` on a dedicated connection, plus automatic session health check & in-place reconnect on mobile/tablet resume or network drops without closing open tabs.
- **Pure-Rust SSH Tunneling & OS Credential Vault:** Password and private-key (`.pem`) SSH tunneling with keepalive and optional SHA-256 host-key fingerprint verification. Passwords, SSH keys, and passphrases are stored encrypted via `flutter_secure_storage` (Android Keystore, Apple Keychain, Windows DPAPI, Linux libsecret).

## Extending DBDeck

- **Adding a New Database Engine / Driver:** See [docs/ADDING_DATABASE_ENGINE.md](docs/ADDING_DATABASE_ENGINE.md) for the complete 5-layer checklist (Rust driver, FFI, sidebar object categories, object inspector/creator, syntax highlighting, editable custom queries, and dedicated workspace UI).

## Development Commands

### Test Rust Core Workspace
```bash
cargo test --workspace
```

### Regenerate Rust <-> Dart FFI Bindings
```bash
flutter_rust_bridge_codegen generate
```

### Build Native Rust Library (Windows & Android Tablets)
```powershell
# Windows desktop dev (copies target/debug/dbdeck_ffi.dll -> app/dbdeck_ffi.dll)
.\scripts\build-native.ps1 -Target windows

# Android tablets (arm64-v8a + x86_64 into app/android/app/src/main/jniLibs)
.\scripts\build-native.ps1 -Target android -Release
```

### Build Native Rust Library for iPadOS (on macOS)
```bash
rustup target add aarch64-apple-ios aarch64-apple-ios-sim
cargo build -p dbdeck_ffi --release --target aarch64-apple-ios
cargo build -p dbdeck_ffi --release --target aarch64-apple-ios-sim
```

### Run Flutter App & Tests
```bash
cd app
flutter pub get
flutter test
flutter run
```
