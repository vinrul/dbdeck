# DBDeck

A modern, native, modular database manager built with **Rust Core** + **Flutter (Impeller GPU, zero WebView)**, designed first for **Android Tablets & iPad** with desktop support and adaptive breakpoints ready for phones.

## Architecture

```text
database-manager/
├── Cargo.toml                        # Rust workspace root
├── flutter_rust_bridge.yaml          # FFI codegen configuration
├── rust/crates/
│   ├── dbdeck-core/                  # Universal models, capability traits, DriverRegistry
│   ├── dbdeck-sql/                   # Dialect quoting & destructive query safeguard
│   ├── dbdeck-tunnel-ssh/            # Pure-Rust async SSH local port-forwarding (russh)
│   ├── dbdeck-driver-sqlite/         # SQLite (rusqlite bundled) + built-in demo DB
│   ├── dbdeck-driver-postgres/       # PostgreSQL (tokio-postgres + rustls)
│   ├── dbdeck-driver-mysql/          # MySQL & MariaDB (mysql_async + rustls)
│   ├── dbdeck-engine/                # Session orchestrator, pinned transactions & tunnels
│   └── dbdeck-ffi/                   # Thin flutter_rust_bridge facade
└── app/                              # Flutter native tablet/desktop UI (Clean Minimalist)
```

## Key Capabilities

- **Consistent Native UI (No WebView):** Rendered natively with Flutter's GPU engine (Metal on iPadOS, Vulkan on Android, native desktop).
- **Clean Minimalist Light-first + Dark Mode:** 3-zone adaptive tablet layout (`Expanded` for tablet landscape/desktop, `Medium` for portrait/split-view, `Compact` scaffold for future phone layout).
- **Modular Drivers:** Capability-based `DatabaseDriver` + `DatabaseSession` traits supporting PostgreSQL, MySQL, MariaDB, and SQLite today, and ready for MongoDB, Redis, and other engines via `DriverRegistry`.
- **Session-Pinned Transactions:** `BEGIN` (with isolation levels), `SAVEPOINT`, `ROLLBACK TO SAVEPOINT`, `RELEASE SAVEPOINT`, `COMMIT`, and `ROLLBACK` on a dedicated connection per workspace tab.
- **Pure-Rust SSH Tunneling:** Password and private-key (`.pem`) authentication with keepalive and optional SHA-256 host-key fingerprint verification.
- **OS-Native Credential Vault:** Passwords, SSH private keys, and passphrases are stored encrypted via `flutter_secure_storage` (Android Keystore AES-GCM/RSA-OAEP, iPadOS/iOS & macOS Keychain, Windows DPAPI, Linux libsecret) separately from connection metadata, enabling 1-tap reconnect without re-entering secrets.
- **Production Safeguards:** SQL AST analysis warns before executing `DROP`, `TRUNCATE`, or `DELETE`/`UPDATE` without `WHERE`.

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

### Run Flutter App
```bash
cd app
flutter pub get
flutter run
```
