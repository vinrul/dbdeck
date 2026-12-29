# Panduan & Checklist Lengkap Upload **DBDeck** ke Apple App Store Connect (iOS & iPadOS)

Dokumen ini berisi seluruh daftar isian **App Store Connect**, teks metadata siap salin (*copy-paste*) dalam **English (`en-US`)** dan **Indonesian (`id`)**, jawaban **App Privacy (Nutrition Labels)**, **Export Compliance**, **App Review Notes**, langkah build & upload `.ipa` dari macOS, serta peta lokasi seluruh aset grafis di folder `packaging/ios/appstore/`.

---

## 1. Inventaris Aset Grafis App Store Connect (Siap Upload)

Apple App Store Connect **sangat ketat soal dimensi piksel tepat** dan **melarang transparansi (alpha channel)** pada App Icon. Seluruh aset di folder ini sudah sesuai standar resmi Apple:

| Aset App Store Connect | Lokasi File | Dimensi & Format | Keterangan Slot Apple |
| --- | --- | --- | --- |
| **App Icon (Marketing / Xcode)** | `icon/appstore-icon-1024x1024.png` | `1024 × 1024` px · PNG 24-bit RGB (**tanpa alpha**) | Dipakai otomatis oleh Xcode Asset Catalog / App Store |
| **iPhone 6.9" / 6.7" Screenshots** (5 file) | `screenshots/iphone-6.7-6.9/01..05-*.png` | `1290 × 2796` px · Portrait | Upload di slot **6.9" Display** *(otomatis dipakai untuk 6.7", 6.5", 6.3", 6.1", 5.5")* |
| **iPad 13" / 12.9" Screenshots** (5 file) | `screenshots/ipad-13-12.9/01..05-*.png` | `2732 × 2048` px · Landscape (4:3) | **Wajib** karena DBDeck mendukung iPad (`TARGETED_DEVICE_FAMILY = 1,2`). Upload di slot **13" Display** *(otomatis dipakai untuk 12.9" & semua iPad)* |

> **Catatan:** Berbeda dari Google Play, Apple App Store **tidak menggunakan Feature Graphic**. Yang wajib diupload hanya **iPhone Screenshots** dan **iPad Screenshots** (App Icon `1024×1024` sudah otomatis dibundle di dalam `.ipa` dari `app/ios/Runner/Assets.xcassets/AppIcon.appiconset/`).

---

## 2. Langkah Persiapan di Apple Developer & App Store Connect

### A. Daftarkan App ID (Identifiers) — *developer.apple.com*
1. Buka **Certificates, Identifiers & Profiles → Identifiers → + (App IDs)**.
2. **Description:** `DBDeck`
3. **Bundle ID (Explicit):** `com.dbdeck.dbdeck` *(harus sama persis dengan `PRODUCT_BUNDLE_IDENTIFIER` di `app/ios/Runner.xcodeproj`)*
4. **Capabilities:** Tidak perlu capability khusus berbayar (Keychain sharing bawaan iOS sudah aktif otomatis untuk `flutter_secure_storage`, dan `NSLocalNetworkUsageDescription` sudah ditambahkan di `app/ios/Runner/Info.plist`).

### B. Buat Record Aplikasi Baru — *appstoreconnect.apple.com*
1. Buka **Apps → + (New App)**.
2. **Platforms:** centang **iOS** *(mencakup iPhone & iPadOS)*.
3. **Name:** `DBDeck - Database Manager` *(maks. 30 karakter)*
4. **Primary Language:** `English (U.S.)`
5. **Bundle ID:** pilih `com.dbdeck.dbdeck`
6. **SKU:** `dbdeck-ios-001` *(ID internal bebas, tidak tampil ke publik)*
7. **User Access:** `Full Access`

---

## 3. Metadata App Store Connect — Siap Salin

### A. Bagian **App Information** (Berlaku Lintas Versi)

| Field | Isi yang Disarankan | Batas Karakter |
| --- | --- | --- |
| **Name** | `DBDeck - Database Manager` | Maks. 30 (25 karakter) |
| **Subtitle** *(EN)* | `SQL, NoSQL & SSH DB Client` | Maks. 30 (26 karakter) |
| **Subtitle** *(ID)* | `Client SQL, NoSQL & SSH Native` | Maks. 30 (30 karakter) |
| **Primary Category** | **Developer Tools** | Wajib |
| **Secondary Category** | **Productivity** | Opsional (disarankan) |
| **Content Rights** | `No, it does not contain, show, or access third-party content` | Wajib |
| **Age Rating** | Jawab **None** untuk semua kategori → hasil: **4+** | Wajib |

---

### B. Bagian **iOS App Version 1.0.0** — English (`en-US` · Primary)

- **Promotional Text** *(maks. 170 karakter — bisa diedit kapan saja tanpa review ulang!)*:
  ```text
  Manage PostgreSQL, MySQL, MariaDB, SQLite, DuckDB, MongoDB & Redis natively on iPhone and iPad with SSH tunneling, Keychain vault, SQL formatter, and visual ER diagrams.
  ```
  *(169 karakter)*

- **Keywords** *(maks. 100 karakter — pisahkan dengan koma TANPA spasi, jangan ulang kata dari Name/Subtitle)*:
  ```text
  postgres,postgresql,mysql,mariadb,sqlite,duckdb,mongodb,redis,query,table,erd,admin,dba,editor
  ```
  *(94 karakter)*

- **Description** *(maks. 4000 karakter)*:
  ```text
  DBDeck is a fast, native database manager built with a Rust core engine and GPU-accelerated UI (Metal on iOS & iPadOS, zero WebView) — crafted for developers, DBAs, and engineers on iPad and iPhone.

  7 NATIVE DATABASE ENGINES
  • Relational SQL: PostgreSQL, MySQL, MariaDB
  • Local & Analytical: SQLite, DuckDB (create local files, open existing databases, or run :memory:)
  • NoSQL & Key-Value: MongoDB (dedicated document workspace) & Redis (keyspace explorer & CLI)

  FAST & SECURE CONNECTIONS
  • 1-Tap Paste Connection URL: Import postgres://, mysql://, mariadb://, mongodb+srv://, redis://, sqlite://, and duckdb:// connection strings automatically.
  • Pure-Rust SSH Tunneling: Connect via bastion hosts using password or PEM private keys, with keepalive and optional SHA-256 host-key fingerprint verification.
  • Apple Keychain Credential Vault: Passwords, SSH private keys, and passphrases are stored encrypted in iOS/iPadOS Keychain — never in plain text.
  • Resilient Sessions: Automatic connection health check and in-place reconnect after backgrounding or network switches without losing open tabs.

  SMART QUERY EDITOR & PRODUCTION SAFEGUARDS
  • Dialect-aware syntax highlighting, schema-aware autocomplete, touch SQL symbol strip, and 1-tap SQL/JSON Formatter.
  • Cancel / Stop long-running queries safely on PostgreSQL, MySQL/MariaDB, SQLite, and DuckDB.
  • Parameterized queries (:param), Saved Snippets, and Persistent Query History with search and error filtering.
  • Production Guardrails: Read, Read-Write, and Full access modes, automatic Production idle downgrade timer, Dry-Run previews, Visual EXPLAIN query plans, and destructive SQL warnings (DROP, TRUNCATE, DELETE/UPDATE without WHERE).

  SPREADSHEET DATA GRID & FULL SCHEMA ADMINISTRATION
  • Pagination, server-side sorting, multi-column filtering, quick search, auto-refresh, inline cell editing, and editable custom query results.
  • Staged edits with visual row highlights, Undo/Redo, SQL diff review, bulk edit/delete/copy, Foreign Key jump-to-row, JSON Cell Inspector, Column Stats, and Quick Charts.
  • Full DDL Toolkit: Create/alter/drop tables, columns, indexes, foreign keys, constraints, triggers, views, enums, sequences, and partitions.
  • Visual ER Diagram, Server Monitor, Maintenance (VACUUM/ANALYZE/OPTIMIZE), CSV/JSON/SQL export/import, and streaming Backup & Restore (.sql, .sql.gz, .db, .duckdb).

  PRIVACY-FIRST & NO ADS
  DBDeck connects directly from your device to your databases. No tracking, no ads, no third-party telemetry, and no account required. Includes a built-in offline Demo SQLite workspace so you can explore every feature right away.
  ```

- **What's New in This Version** *(untuk versi 1.0.0 boleh dikosongkan / diisi saat update berikutnya)*:
  ```text
  Initial release of DBDeck with 7 native Rust database drivers (PostgreSQL, MySQL, MariaDB, SQLite, DuckDB, MongoDB, Redis), SSH tunneling, Keychain vault, SQL formatter, query cancellation, ER diagrams, and adaptive iPad/iPhone UI.
  ```

- **Support URL (Wajib):** `https://domain-anda.com/dbdeck/privacy/` *(atau halaman website/GitHub Issues Anda)*
- **Marketing URL (Opsional):** `https://domain-anda.com/`
- **Copyright:** `© 2026 [Nama Anda / Perusahaan]`

---

### C. Lokalisasi Opsional — Indonesian (`id`)

- **Name:** `DBDeck - Pengelola Database`
- **Subtitle:** `Client SQL, NoSQL & SSH Native`
- **Promotional Text:**
  ```text
  Kelola PostgreSQL, MySQL, MariaDB, SQLite, DuckDB, MongoDB & Redis langsung dari iPad dan iPhone dengan SSH Tunnel, Apple Keychain, SQL Formatter, dan Diagram ER visual.
  ```
- **Keywords:**
  ```text
  postgres,mysql,mariadb,sqlite,duckdb,mongodb,redis,query,tabel,database,server,admin,dba,editor
  ```
- **Description:** *(Gunakan versi Bahasa Indonesia dari `packaging/android/playstore/PLAY_STORE_GUIDE.md` — cukup ganti kata "Android Keystore" menjadi "Apple Keychain" dan "Android" menjadi "iPhone & iPad")*.

---

## 4. App Privacy (Privacy Nutrition Labels) — Wajib Diisi

1. Buka menu **App Privacy** di App Store Connect.
2. **Privacy Policy URL:** Tempel URL HTTPS Privacy Policy di VPS Anda (file `packaging/android/playstore/privacy-policy/index.html` yang sudah dibuat sebelumnya — sudah mencakup iOS/iPadOS Apple Keychain!).
3. Klik **Get Started** pada kuesioner data:
   - *"Do you or your third-party partners collect data from this app?"* → Pilih: **`No, we do not collect data from this app`**.
4. Klik **Save** lalu **Publish**!
   - Halaman App Store Anda akan otomatis menampilkan badge bersih: **"Data Not Collected"**.

---

## 5. App Review Information & Export Compliance (Sangat Penting!)

### A. App Review Information (Agar Lolos Review Apple Sekali Jalan)
- **Sign-in required:** **TIDAK DICENTANG** *(Uncheck "Sign-in required")* — DBDeck tidak memerlukan akun.
- **Contact Information:** Isi Nama Depan, Nama Belakang, Nomor Telepon, dan Email aktif Anda jika reviewer Apple perlu menghubungi.
- **Notes for App Review (Salin persis):**
  ```text
  DBDeck is a local-first database management client for developers and DBAs. No login or external server is required to review the app.

  To test all features immediately offline:
  1. Launch DBDeck and tap "Open Demo SQLite" on the welcome screen (or in the sidebar).
  2. Browse the built-in SQLite database (tables: orders, users, workspaces, plus views and triggers).
  3. Test inline cell editing, SQL editor with syntax highlighting & formatting, transactions (Begin / Savepoint / Rollback), Structure & DDL designer, Visual ER Diagram, EXPLAIN plan, Column Stats, Quick Chart, and Backup/Restore.
  4. Tap "New Connection" (or Paste URL) to inspect connection setup for PostgreSQL, MySQL, MariaDB, SQLite, DuckDB, MongoDB, Redis, and optional SSH tunneling.

  All credentials are stored locally in Apple Keychain. No user data is collected or sent to any developer server.
  ```

### B. Export Compliance (Kriptografi TLS & SSH)
Saat build `.ipa` selesai diproses di App Store Connect, Apple akan menanyakan status **Export Compliance**:
- Karena DBDeck menggunakan pustaka enkripsi standar (`rustls` untuk TLS database & `russh` untuk SSH tunnel):
  1. *"Does your app use encryption?"* → Pilih **`Yes`**.
  2. *"Does your app qualify for any of the exemptions provided in Category 5, Part 2 of the U.S. Export Administration Regulations?"* → Pilih **`Yes`** *(karena hanya menggunakan algoritma enkripsi standar/publik untuk komunikasi aman TLS/SSH, bukan enkripsi proprietary, dan tidak menyertakan fitur enkripsi khusus militer/non-standar)*.
  3. Setelah itu build akan langsung berubah status menjadi **Ready to Submit / Ready to Test** (tanpa perlu dokumen CCATS/BIS tambahan; cukup lapor tahunan jika diminta standar Apple).
  - *(Opsional)* Jika Anda hanya menggunakan enkripsi standar yang exempt dan tidak mau menjawab pertanyaan ini di setiap build, Anda bisa menambahkan key `ITSAppUsesNonExemptEncryption = false` di `app/ios/Runner/Info.plist` **setelah** memastikan penggunaan enkripsi Anda memenuhi kriteria pengecualian Apple (Apple menyarankan verifikasi resmi di menu Export Compliance App Store Connect terlebih dahulu).

---

## 6. Cara Build & Upload `.ipa` ke App Store Connect (di macOS)

Karena iOS memerlukan **macOS + Xcode**, jalankan langkah berikut di Mac Anda:

### Prasyarat 1× di Mac
```bash
rustup target add aarch64-apple-ios
flutter precache --ios
```

### Build Signed `.ipa` untuk App Store Connect
```bash
bash packaging/ios/package-ios.sh \
  --version 1.0.0 \
  --build-number 1 \
  --bundle-id com.dbdeck.dbdeck \
  --team-id YOUR_APPLE_TEAM_ID \
  --export-method app-store-connect
```
*(Ganti `YOUR_APPLE_TEAM_ID` dengan 10-karakter Team ID Anda di developer.apple.com → Membership Details).*

Output akan dihasilkan di:
`dist/DBDeck-ipad-v1.0.0.ipa` *(berisi universal iPhone + iPad arm64 build)*.

### Upload ke App Store Connect (Pilih Salah Satu Cara)
1. **Via Apple Transporter App (Paling Mudah):**
   - Download gratis **Transporter** dari Mac App Store.
   - Login dengan Apple Developer ID Anda → drag & drop `dist/DBDeck-ipad-v1.0.0.ipa` → klik **Deliver**.
2. **Via CLI (`xcrun altool` / App-Specific Password):**
   ```bash
   xcrun altool --upload-app \
     -f dist/DBDeck-ipad-v1.0.0.ipa \
     -t ios \
     -u "apple-id-anda@email.com" \
     -p "xxxx-xxxx-xxxx-xxxx"
   ```
3. **Via Xcode Organizer:**
   - Buka `dist/staging/DBDeck-ipad-v1.0.0.xcarchive` di Xcode → **Distribute App → App Store Connect → Upload**.

---

## 7. Checklist Final Sebelum Klik "Add for Review"

- [ ] Build `.ipa` terbaru di macOS (tanpa `--skip-rust`) agar `dbdeck_ffi.framework` membawa FFI `cancel_query` terbaru dan `MinimumOSVersion = 15.0`.
- [ ] Uji install via **TestFlight** pada 1 iPhone & 1 iPad asli (cek Demo SQLite, Local Network prompt, SSH tunnel, orientasi Portrait/Landscape iPad, Light/Dark mode).
- [ ] Upload 5 file di `screenshots/iphone-6.7-6.9/` (`1290×2796`) ke slot **iPhone 6.9" Display**.
- [ ] Upload 5 file di `screenshots/ipad-13-12.9/` (`2732×2048`) ke slot **iPad 13" Display**.
- [ ] Isi Name, Subtitle, Promotional Text, Description, Keywords, Support URL, Copyright.
- [ ] Pastikan **Privacy Policy URL** di VPS sudah live HTTPS & sudah di-Publish di tab **App Privacy** (`Data Not Collected`).
- [ ] Isi **App Review Information** (uncheck Sign-in required + tempel catatan Demo SQLite).
- [ ] Selesaikan **Export Compliance** pada build yang sudah diupload, lalu klik **Add for Review → Submit to App Review**!
