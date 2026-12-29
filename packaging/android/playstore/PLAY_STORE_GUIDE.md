# Panduan & Checklist Lengkap Upload **DBDeck** ke Google Play Store

Dokumen ini berisi seluruh daftar isian Google Play Console, teks siap salin (*copy-paste*) dalam **Bahasa Inggris (Default / Global)** dan **Bahasa Indonesia**, jawaban form **Data Safety**, **Privacy Policy**, serta peta lokasi seluruh aset grafis yang sudah disiapkan di folder ini.

---

## 1. Inventaris Aset Grafis (Siap Upload)

Seluruh file di folder `packaging/android/playstore/` sudah sesuai spesifikasi resmi Google Play Console:

| Aset Play Store | Lokasi File | Dimensi & Format | Syarat Google Play |
| --- | --- | --- | --- |
| **App Icon** | `icon/playstore-icon-512x512.png` | `512 × 512` px · PNG (< 1 MB) | Wajib · 512×512 PNG, max 1 MB |
| **Feature Graphic** | `feature-graphic/feature-graphic-1024x500.png` | `1024 × 500` px · PNG | Wajib · 1024×500 PNG/JPG |
| **Phone Screenshots** (5 file) | `screenshots/phone/01..05-*.png` | `1170 × 2160` px (Portrait ~9:16.6) | Min 2, max 8 · 320–3840px, rasio ≤ 2:1 |
| **7-inch Tablet Screenshots** (4 file) | `screenshots/tablet-7inch/01..04-*.png` | `1920 × 1200` px (Landscape 16:10) | Disarankan (min 2–4) untuk kategori Tablet |
| **10-inch Tablet Screenshots** (4 file) | `screenshots/tablet-10inch/01..04-*.png` | `2560 × 1600` px (Landscape 16:10) | Disarankan (min 2–4) untuk Large Screen / Tablet |

---

## 2. Build & Upload Bundle `.aab` (Prasyarat Teknis)

Google Play **mewajibkan format `.aab` (Android App Bundle)** untuk rilis aplikasi baru (bukan `.apk`).

```bat
REM 1. Build Release AAB (rekomendasi: universal agar mencakup ARM64 + Chromebook/x86_64, atau arm64-v8a untuk ukuran lebih kecil)
packaging\android\package-android.bat --version 1.0.0 --version-code 1 --abi universal --format aab

REM 2. (Opsional) Build APK untuk testing langsung di device sebelum upload
packaging\android\package-android.bat --version 1.0.0 --version-code 1 --abi arm64-v8a --format apk --skip-rust
```

Output `.aab` akan muncul di `dist/DBDeck-android-tablet-universal-v1.0.0.aab`.

**Catatan Teknis Penting Play Console:**
1. **Application ID:** `com.dbdeck.dbdeck` (cek di `app/android/app/build.gradle.kts` — pastikan tidak diubah setelah rilis pertama!).
2. **Play App Signing:** Saat pertama kali upload `.aab`, aktifkan **Play App Signing** (wajib untuk semua app baru). Upload keystore lokal (`app/android/keystore.properties`) berfungsi sebagai *Upload Key*.
3. **Version Code:** Setiap kali upload build baru ke Play Console (Internal / Closed / Production), `--version-code` **harus selalu naik** (`1`, `2`, `3`, dst.).
4. **Akun Developer Personal Baru (Aturan Google Play):** Akun personal yang dibuat setelah Nov 2023 wajib menyelesaikan **Closed Testing minimal 12 tester aktif selama 14 hari berturut-turut** sebelum tombol *Apply for Production* terbuka.

---

## 3. Store Listing — Teks Siap Salin

### A. Default Language: English (United States — `en-US`)

- **App Name** *(maks. 30 karakter — 27 karakter)*:
  ```text
  DBDeck - Database Manager
  ```
  *(Alternatif singkat: `DBDeck`)*

- **Short Description** *(maks. 80 karakter — 79 karakter)*:
  ```text
  Native SQL & NoSQL manager for Postgres, MySQL, SQLite, DuckDB, MongoDB & Redis
  ```

- **Full Description** *(maks. 4000 karakter)*:
  ```text
  DBDeck is a fast, native, cross-platform database manager built with a Rust core engine and GPU-accelerated Flutter UI — engineered from the ground up for Android tablets, smartphones, and desktop workflows with zero WebView overhead.

  SUPPORTED DATABASE ENGINES (7 NATIVE DRIVERS)
  • Relational SQL: PostgreSQL, MySQL, MariaDB
  • Local & Analytical: SQLite, DuckDB (create new files, open local files, or run :memory:)
  • NoSQL & Key-Value: MongoDB (dedicated document workspace) & Redis (keyspace explorer & CLI)

  CONNECT FAST & SECURELY
  • 1-Tap Paste Connection URL: Import postgres://, mysql://, mariadb://, mongodb+srv://, redis://, sqlite://, and duckdb:// connection strings instantly.
  • Pure-Rust SSH Tunneling: Connect through bastion hosts with password or PEM private keys, keepalive, and optional SHA-256 host-key fingerprint verification.
  • OS-Native Credential Vault: Passwords, SSH private keys, and passphrases are encrypted in Android Keystore — never stored in plain text.
  • Resilient Sessions: Automatic connection health check and in-place reconnect after mobile sleep or network interruptions without losing open tabs.

  POWERFUL SQL EDITOR & PRODUCTION SAFEGUARDS
  • Dialect-aware syntax highlighting, schema-aware autocomplete, touch SQL accessory bar, and 1-tap SQL/JSON Formatter.
  • Cancel / Stop long-running queries safely on PostgreSQL, MySQL/MariaDB, SQLite, and DuckDB.
  • Parameterized queries (:param), Saved Snippets, and Persistent Query History with instant search and error filtering.
  • Production Guardrails: Read, Read-Write, and Full access modes, automatic Production idle downgrade timer, Dry-Run previews, Visual EXPLAIN query plans, and destructive SQL warnings (DROP, TRUNCATE, DELETE/UPDATE without WHERE).

  SPREADSHEET-GRADE DATA GRID & SCHEMA DESIGNER
  • Server-side pagination, sorting, multi-column filtering, quick search, auto-refresh, and inline cell editing.
  • Staged edits with visual row diffs, Undo/Redo, SQL diff review, bulk edit/delete/copy, Foreign Key jump-to-row, JSON Cell Inspector, Column Stats, and Quick Charts.
  • Full DDL & Administration: Create/alter/drop tables, columns, indexes, foreign keys, constraints, triggers, views, enums, sequences, and partitions.
  • Visual ER Diagram, Server Monitor, Maintenance (VACUUM/ANALYZE/OPTIMIZE), CSV/JSON/SQL export/import, and streaming Backup & Restore (.sql, .sql.gz, .db, .duckdb).

  PRIVACY-FIRST & NO ADS
  DBDeck connects directly from your device to your databases. No tracking, no ads, no third-party telemetry servers, and no account required. Built-in demo SQLite workspace lets you explore every feature immediately offline.
  ```

---

### B. Terjemahan: Bahasa Indonesia (`id`)

- **Nama Aplikasi** *(maks. 30 karakter)*:
  ```text
  DBDeck - Pengelola Database
  ```

- **Deskripsi Singkat** *(maks. 80 karakter — 78 karakter)*:
  ```text
  Client database native untuk Postgres, MySQL, SQLite, DuckDB, MongoDB & Redis.
  ```

- **Deskripsi Lengkap**:
  ```text
  DBDeck adalah aplikasi pengelola database native yang cepat dan modern, dibangun dengan mesin inti Rust dan antarmuka Flutter (tanpa WebView) — dirancang khusus untuk Tablet Android dan Smartphone.

  MENDUKUNG 7 ENGINE DATABASE NATIVE
  • Relasional SQL: PostgreSQL, MySQL, MariaDB
  • Lokal & Analitik: SQLite, DuckDB (buat file baru, buka file lokal, atau mode :memory:)
  • NoSQL & Key-Value: MongoDB (workspace dokumen khusus) & Redis (explorer keyspace & CLI)

  KONEKSI CEPAT & AMAN
  • Paste Connection URL 1-Klik: Otomatis mengisi host, port, user, password, dan SSL dari URL postgres://, mysql://, mongodb+srv://, redis://, sqlite://, dan duckdb://.
  • Pure-Rust SSH Tunnel: Mendukung autentikasi password & private key (.pem), keepalive, serta verifikasi fingerprint host SHA-256.
  • Penyimpanan Kredensial Aman: Password dan kunci SSH disimpan terenkripsi menggunakan Android Keystore.
  • Auto-Reconnect Tangguh: Deteksi otomatis koneksi terputus setelah perangkat sleep/pindah jaringan dan sambungkan ulang tanpa menutup tab query yang sedang terbuka.

  EDITOR SQL CERDAS & PENGAMAN PRODUCTION
  • Syntax highlighting, autocomplete berbasis skema tabel, toolbar simbol sentuh, dan 1-tap Format SQL/JSON.
  • Tombol Stop / Cancel Query untuk menghentikan query berat secara aman.
  • Parameter query (:param), Saved Snippets, serta Riwayat Query persisten dengan pencarian dan filter error.
  • Pengaman Production: Mode akses Read / Read-Write / Full, timer penurunan akses otomatis, Dry-Run, Visual EXPLAIN, serta peringatan query destruktif.

  DATA GRID, DDL & ADMINISTRASI LENGKAP
  • Edit sel langsung, staged changes dengan Undo/Redo & review diff SQL, bulk edit/delete, lompat relasi Foreign Key, JSON Cell Inspector, Statistik Kolom, dan Quick Chart.
  • Kelola tabel, kolom, index, foreign key, constraint, trigger, view, enum, sequence, partisi, Diagram ER visual, Server Monitor, Maintenance, Export/Import, serta Backup & Restore (.sql, .sql.gz, .db, .duckdb).

  PRIVASI TERJAGA & TANPA IKLAN
  Semua koneksi berjalan langsung dari perangkat Anda ke server database Anda. Tanpa iklan, tanpa pelacakan, dan tersedia Demo SQLite offline bawaan.
  ```

---

## 4. Pengaturan Detail di Google Play Console (Yang Wajib Diisi)

### A. Store Settings (Categorization & Contact)
- **App or game:** `App`
- **Category:** `Tools` *(pilihan paling tepat untuk developer/DBA utility; alternatif: `Productivity`)*
- **Tags (maks. 5):** `Tools`, `Developer tools`, `Productivity`, `Utilities`
- **Email address:** *(Isi email support aktif Anda — akan tampil publik di halaman Play Store)*
- **Website / GitHub:** *(Opsional, sangat disarankan diisi link repo/landing page)*

### B. App Content — Semua Deklarasi Wajib

1. **Privacy Policy URL (Wajib):**
   - Harus berupa URL publik HTTPS (bisa di-host gratis di GitHub Pages, Notion public page, atau halaman website Anda).
   - **Poin isi Privacy Policy DBDeck:**
     - DBDeck adalah aplikasi client database *local-first* yang berjalan langsung di perangkat pengguna.
     - Kredensial koneksi (password database, password SSH, private key SSH) disimpan **hanya secara lokal dan terenkripsi** di Android Keystore perangkat pengguna.
     - DBDeck **tidak mengumpulkan, menyimpan, atau mengirimkan** data pribadi, query SQL, isi database, maupun analitik ke server pihak ketiga mana pun.
     - Semua lalu lintas jaringan hanya terjadi langsung antara perangkat pengguna dengan server database / bastion SSH yang dikonfigurasi sendiri oleh pengguna.
     - Izin akses file (melalui Android Storage Access Framework / file picker) hanya digunakan ketika pengguna secara eksplisit memilih file database lokal (`.db`/`.duckdb`), kunci SSH (`.pem`), atau file backup/restore (`.sql`/`.sql.gz`).
     - Hubungi `[email-support-anda]` untuk pertanyaan privasi.

2. **App Access (Akses Review Google Play):**
   - Pilih: **`All functionality in my app is available without any access restrictions`**
   - *(Catatan: DBDeck memiliki tombol **"Open Demo SQLite"** langsung di layar awal tanpa perlu akun/login atau server eksternal, sehingga tim reviewer Google Play bisa langsung mengetes seluruh fitur! Jika diminta instruksi tambahan, tulis: "Tap 'Open Demo SQLite' on the welcome screen to immediately explore all database management, SQL editor, transaction, and analytics features offline without credentials.")*

3. **Ads:**
   - Pilih: **`No, my app does not contain ads`**

4. **Content Rating (IARC Questionnaire):**
   - Category: **`Utility, Productivity, Communication, or Other`**
   - Jawab **No** untuk seluruh pertanyaan kekerasan, seksual, bahasa kasar, zat terlarang, perjudian, berbagi lokasi/konten antar pengguna.
   - Hasil yang diharapkan: **Everyone / Rated for 3+ (IARC 3+)**.

5. **Target Audience and Content:**
   - Target age group: **`18 and over`** *(atau `13-15, 16-17, 18 and over` — pilih `18 and over` agar tidak terkena kewajiban Families Policy!)*
   - Appeal to children: **`No`**

6. **News App / COVID-19 / Financial Features / Health / Government Apps:**
   - Jawab **`No`** / **`My app doesn't have any of these features`** untuk semuanya.

7. **Data Safety Form (Penting — harus akurat!):**
   - *"Does your app collect or share any of the required user data types?"* → **`No`**
   - Alasan:
     - Semua konfigurasi koneksi & kredensial disimpan **secara lokal di perangkat** (`SharedPreferences` + `flutter_secure_storage` Android Keystore).
     - Tidak ada SDK analytics, crashlytics, ads, maupun backend milik developer yang menerima data pengguna.
     - Komunikasi langsung ke server milik pengguna sendiri (seperti SSH/SQL client) bukan pengumpulan data oleh developer.

8. **Advertising ID:**
   - *"Does your app use advertising ID?"* → **`No`**

---

## 5. Release Notes ("What's new") untuk v1.0.0

**English (`en-US`):**
```text
Initial v1.0.0 release of DBDeck!
• 7 native Rust database drivers: PostgreSQL, MySQL, MariaDB, SQLite, DuckDB, MongoDB, and Redis
• 1-tap Paste Connection URL auto-import & pure-Rust SSH tunneling
• Syntax-highlighted SQL/NoSQL editor with autocomplete, 1-tap Formatter, Cancel Running Query, and Persistent Query History
• Spreadsheet data grid with inline & staged editing, Visual ER Diagram, EXPLAIN plans, Server Monitor, and Backup/Restore
• Adaptive Clean Minimalist Light & Dark UI for Android tablets and phones
```

**Bahasa Indonesia (`id`):**
```text
Rilis perdana DBDeck v1.0.0!
• 7 driver database native Rust: PostgreSQL, MySQL, MariaDB, SQLite, DuckDB, MongoDB, dan Redis
• Import otomatis via Paste Connection URL & SSH Tunnel murni Rust
• Editor SQL/NoSQL dengan syntax highlighting, autocomplete, Format Query 1-klik, Stop/Cancel Query, dan Riwayat Query persisten
• Data grid interaktif, Diagram ER visual, EXPLAIN plan, Server Monitor, serta Backup & Restore
• Desain adaptif Light & Dark Mode khusus Tablet dan Smartphone Android
```

---

## 6. Checklist Final Sebelum Klik "Send for Review"

- [ ] Jalankan build `.aab` terbaru **tanpa** `--skip-rust` agar `libdbdeck_ffi.so` menyertakan simbol FFI terbaru (`cancel_query`).
- [ ] Uji install APK hasil build release di 1 HP Android & 1 Tablet Android asli (cek konek Demo SQLite, buka/buat file lokal, SSH tunnel, rotate layar).
- [ ] Upload `icon/playstore-icon-512x512.png` di bagian **App icon**.
- [ ] Upload `feature-graphic/feature-graphic-1024x500.png` di bagian **Feature graphic**.
- [ ] Upload 5 file di `screenshots/phone/` ke bagian **Phone screenshots**.
- [ ] Upload 4 file di `screenshots/tablet-7inch/` ke bagian **7-inch tablet screenshots**.
- [ ] Upload 4 file di `screenshots/tablet-10inch/` ke bagian **10-inch tablet screenshots**.
- [ ] Host halaman **Privacy Policy** di HTTPS publik dan tempel URL-nya di Play Console.
- [ ] Lengkapi seluruh item **App Content** (Privacy Policy, App Access, Ads, Content Rating, Target Audience, Data Safety).
- [ ] Upload `.aab` ke **Internal Testing** terlebih dahulu (verifikasi pre-launch report Play Console), lalu lanjut **Closed Testing** → **Production**.
