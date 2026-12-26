# Panduan Packaging **DBDeck** Semua Platform

Panduan lengkap langkah demi langkah untuk mem-build dan memaketkan aplikasi **DBDeck** (*Rust Core FFI + Flutter Native GPU UI*) untuk **Windows**, **Linux**, **macOS**, **Android Tablet**, dan **iPadOS (iPad)**.

---

## Ringkasan Semua Platform

| Platform | Mesin Host Build | Script Packaging | Output di `dist/` | Native Rust Core (`dbdeck_ffi`) |
| --- | --- | --- | --- | --- |
| **Windows (x64)** | Windows 10/11 | `packaging/windows/package-windows.ps1` | `.zip` Portable + `.exe` Setup (Inno Setup) | `dbdeck_ffi.dll` (di sebelah `dbdeck.exe`) |
| **Linux (x64 / arm64)** | Ubuntu / Debian | `packaging/linux/package-linux.sh` | `.tar.gz`, `.deb`, `.AppImage` | `lib/libdbdeck_ffi.so` (`$ORIGIN/lib`) |
| **macOS (arm64 / x64 / Universal)** | macOS + Xcode CLT | `packaging/macos/package-macos.sh` | `.app.zip` + `.dmg` | `Contents/Frameworks/libdbdeck_ffi.dylib` |
| **Android Tablet (`arm64-v8a` / `x86_64`)** | Windows / macOS / Linux | `packaging/android/package-android.bat` (Win) / `package-android.sh` (macOS/Linux) | `DBDeck-android-tablet-<abi>-v<ver>.apk` (atau `.aab`) | `jniLibs/<abi>/libdbdeck_ffi.so` (`cargo-ndk`) |
| **iPadOS (`arm64`)** | macOS + Xcode 16+ | `packaging/ios/package-ios.sh` | `.ipa` (signed) atau `.xcarchive.zip` (unsigned) | `Frameworks/dbdeck_ffi.framework` |

---

## Persiapan Umum (Semua Platform)

1. **Rust Toolchain** (`rustup`, `cargo`):
   ```bash
   rustc --version
   cargo --version
   ```
2. **Flutter SDK** (`>= 3.29`, Dart `>= 3.7`):
   ```bash
   flutter --version
   flutter doctor
   ```
3. **Pure-Rust Dependencies (Zero External Runtime)**:
   - Seluruh driver database (**PostgreSQL**, **MySQL/MariaDB**, **SQLite**), **SSH Tunnel (`russh`)**, dan **Backup/Restore Gzip (`flate2` `rust_backend`)** dikompilasi murni ke dalam satu library native `dbdeck_ffi` tanpa memerlukan `libpq`, `libmysqlclient`, `openssl`, atau `zlib` eksternal di perangkat tujuan.
   - Jika Anda mengubah API Rust di `rust/crates/dbdeck-ffi/src/api/`, jalankan dulu dari root repository sebelum packaging:
     ```bash
     flutter_rust_bridge_codegen generate
     ```

---

## 1. Windows (`.zip` Portable & `.exe` Installer)

### Prasyarat
- Windows 10 / 11 (64-bit)
- Rust target `x86_64-pc-windows-msvc` + Visual Studio Build Tools (*Desktop development with C++*)
- Flutter Windows desktop enabled (`flutter config --enable-windows-desktop`)
- *(Opsional untuk `.exe` installer)* [Inno Setup 6](https://jrsoftware.org/isinfo.php) (`ISCC.exe`)

### Cara Build
Jalankan dari root repository di PowerShell:
```powershell
powershell -ExecutionPolicy Bypass -File packaging\windows\package-windows.ps1 `
  -Version 0.1.0 `
  -BuildNumber 1
```

**Opsi tambahan berguna:**
- `-SkipRustBuild` — lewati `cargo build -p dbdeck_ffi --release` jika `target\release\dbdeck_ffi.dll` sudah terbaru.
- `-SkipFlutterBuild` — lewati `flutter build windows` jika bundle Flutter sudah terbaru.
- `-SkipInstaller` — hanya buat arsip `.zip` portable tanpa menjalankan Inno Setup.
- `-InnoSetupPath "D:\Tools\Inno Setup 6\ISCC.exe"` — tentukan lokasi `ISCC.exe` secara manual.

**Output di `dist/`:**
- `dist/DBDeck-windows-x64-v0.1.0-portable.zip`
- `dist/DBDeck-windows-x64-v0.1.0-setup.exe` *(jika Inno Setup 6 terpasang)*

---

## 2. Linux (`.tar.gz`, `.deb`, `.AppImage`)

### Prasyarat (Ubuntu / Debian)
```bash
sudo apt update
sudo apt install -y \
  build-essential pkg-config clang cmake ninja-build \
  libgtk-3-dev liblzma-dev libblkid-dev \
  libsecret-1-dev libjsoncpp-dev

flutter config --enable-linux-desktop
```
*(Catatan: `libsecret-1-dev` diperlukan oleh `flutter_secure_storage` untuk integrasi GNOME Keyring / Secret Service).*

### Cara Build
Jalankan dari root repository:
```bash
bash packaging/linux/package-linux.sh \
  --version 0.1.0 \
  --build-number 1
```

**Opsi tambahan:**
- `--arch x64` atau `--arch arm64` *(default deteksi otomatis dari `uname -m`)*
- `--skip-rust`, `--skip-flutter`, `--skip-deb`, `--skip-appimage`

**Output di `dist/`:**
- `dist/DBDeck-linux-x64-v0.1.0.tar.gz` *(portable)*
- `dist/dbdeck_0.1.0_amd64.deb` *(jika `dpkg-deb` tersedia)*
- `dist/DBDeck-linux-x64-v0.1.0.AppImage` *(jika `appimagetool` tersedia di PATH)*

---

## 3. macOS (`.app` Bundle & `.dmg`)

### Prasyarat (Jalankan di macOS)
```bash
xcode-select --install
rustup target add aarch64-apple-darwin
rustup target add x86_64-apple-darwin   # opsional, untuk Universal Binary
flutter config --enable-macos-desktop
```

### Cara Build
```bash
# Universal (Apple Silicon + Intel) — atau ganti --arch arm64 / x64
bash packaging/macos/package-macos.sh \
  --arch universal \
  --version 0.1.0 \
  --build-number 1
```

**Signing & Notarization:**
- Default memakai ad-hoc signing (`--sign-identity "-"`).
- Untuk distribusi publik dengan Apple Developer ID:
  ```bash
  bash packaging/macos/package-macos.sh \
    --arch universal \
    --version 0.1.0 \
    --sign-identity "Developer ID Application: NAMA ANDA (TEAMID)"
  ```
  Lalu notarize `.dmg` via `xcrun notarytool submit`.

**Output di `dist/`:**
- `dist/DBDeck-macos-universal-v0.1.0.app.zip`
- `dist/DBDeck-macos-universal-v0.1.0.dmg`

---

## 4. Android Tablet (`arm64-v8a` / `x86_64` Release `.apk` & `.aab`)

DBDeck Android Tablet menyimpan kredensial secara aman di **Android Keystore**, menggunakan Rust FFI native (`libdbdeck_ffi.so`), dan dioptimalkan untuk layar Tablet Android (minSdk 23+).

### Prasyarat (1× Setup)
1. **Android SDK & Android NDK (disarankan r27 / `27.0.12077973`)** — pasang lewat Android Studio *SDK Manager*.
2. **JDK 17 atau JDK 21** — pastikan `JAVA_HOME` mengarah ke JDK 17/21 (Gradle 8.x belum mendukung JDK 25+).
3. **Rust Android target & `cargo-ndk`**:
   ```bash
   rustup target add aarch64-linux-android
   rustup target add x86_64-linux-android   # opsional, untuk testing di Android Tablet Emulator
   cargo install cargo-ndk
   ```

### Konfigurasi File Lokal (Tidak Masuk Git)
Salin 2 file template berikut di dalam folder `packaging/android/`:

1. **`packaging/android/local.properties`** (dari `local.properties.example`):
   ```properties
   # Windows (escape : dan \ sesuai format Java .properties):
   sdk.dir=C\:\\Users\\NAMA_USER\\AppData\\Local\\Android\\Sdk
   ndk.version=27.0.12077973

   # macOS / Linux:
   # sdk.dir=/Users/NAMA_USER/Library/Android/sdk
   # ndk.version=27.0.12077973
   ```
2. **`packaging/android/keystore.properties`** (dari `keystore.properties.example`) untuk signing APK/AAB release:
   ```properties
   storeFile=E:/path/ke/dbdeck-release.jks
   storePassword=PASSWORD_KEYSTORE
   keyAlias=dbdeck-release
   keyPassword=PASSWORD_KEY
   ```
   > **Keamanan:** `local.properties`, `keystore.properties`, `*.jks`, dan `*.keystore` sudah masuk `.gitignore` sehingga kredensial tidak akan pernah ter-commit ke Git.
   > Anda juga dapat menimpa pengaturan keystore lewat environment variable `DBDECK_ANDROID_KEYSTORE_PATH`, `DBDECK_ANDROID_KEYSTORE_PASSWORD`, `DBDECK_ANDROID_KEY_ALIAS`, dan `DBDECK_ANDROID_KEY_PASSWORD` (berguna untuk CI/CD).

   Jika belum punya keystore release, buat sekali dengan `keytool`:
   ```bash
   keytool -genkeypair -v -keystore dbdeck-release.jks -keyalg RSA -keysize 2048 -validity 10000 -alias dbdeck-release
   ```

### Cara Build Release APK / AAB

**Di Windows (`CMD` / `PowerShell`):**
```bat
packaging\android\package-android.bat ^
  --version 0.1.0 ^
  --version-code 1 ^
  --abi arm64-v8a
```

**Di macOS / Linux / Git Bash:**
```bash
bash packaging/android/package-android.sh \
  --version 0.1.0 \
  --version-code 1 \
  --abi arm64-v8a
```

**Yang dilakukan script secara otomatis:**
1. Membaca `packaging/android/local.properties` & `keystore.properties` (mengekspor `ANDROID_HOME`, `ANDROID_NDK_HOME`, `DBDECK_ANDROID_NDK_VERSION`, dan variabel signing).
2. Mengompilasi Rust `libdbdeck_ffi.so` untuk ABI target (default `arm64-v8a`, atau `--abi x86_64` / `--abi universal`) ke `app/android/app/src/main/jniLibs/<abi>/`.
3. Menjalankan `flutter build apk --release` (atau `--format aab` untuk Google Play App Bundle) dan menyalin output final ke:
   - Default (`--abi arm64-v8a`): `dist/DBDeck-android-tablet-arm64-v0.1.0.apk`
   - Emulator (`--abi x86_64`): `dist/DBDeck-android-tablet-x86_64-v0.1.0.apk`
   - Gabungan (`--abi universal`): `dist/DBDeck-android-tablet-universal-v0.1.0.apk`
   - Play Store (`--format aab`): `dist/DBDeck-android-tablet-arm64-v0.1.0.aab`

**Build & Testing di Android Tablet Emulator (`x86_64`):**
```bat
packaging\android\package-android.bat --version 0.1.0 --abi x86_64
emulator -avd Pixel_Tablet_API_34
adb install -r dist\DBDeck-android-tablet-x86_64-v0.1.0.apk
```

**Install ke Tablet Android Fisik via USB (`adb`):**
```bash
adb install -r dist/DBDeck-android-tablet-arm64-v0.1.0.apk
```

---

## 5. iPadOS / iOS (iPad `arm64` — `.ipa` & `.xcarchive`)

DBDeck iPadOS menyimpan kredensial di **Apple Keychain**, menggunakan rendering Flutter Impeller (Metal) native, serta membundel Rust Core sebagai `dbdeck_ffi.framework`.

### Prasyarat (Wajib di macOS)
1. **macOS** dengan **Xcode 16+** terinstal (buka Xcode minimal 1× untuk menyetujui lisensi & pasang iOS Platform SDK).
2. **CocoaPods**:
   ```bash
   brew install cocoapods
   ```
3. **Rust target iOS `arm64`**:
   ```bash
   rustup target add aarch64-apple-ios
   ```
4. **Akun Apple Developer** (untuk signing `.ipa` ke perangkat iPad fisik, Ad-Hoc, TestFlight, atau App Store). Login akun Apple Anda di **Xcode → Settings → Accounts**.

### Cara Build di macOS

#### Opsi A: Build `.ipa` Signed Langsung (Development / Ad-Hoc / App Store Connect)
```bash
bash packaging/ios/package-ios.sh \
  --version 0.1.0 \
  --build-number 1 \
  --bundle-id com.dbdeck.dbdeck \
  --team-id YOUR_APPLE_TEAM_ID \
  --export-method development
```
Nilai `--export-method` yang didukung:
- `development` — instalasi langsung ke iPad yang terdaftar di akun Apple Developer.
- `ad-hoc` — distribusi `.ipa` ke daftar UDID iPad tertentu tanpa App Store.
- `app-store-connect` — unggah ke TestFlight / App Store.

**Output:** `dist/DBDeck-ipad-arm64-v0.1.0.ipa`.

#### Opsi B: Build Unsigned `.xcarchive` (Signing Manual lewat Xcode Organizer)
Jika `--team-id` tidak diisi, script akan membuat arsip unsigned:
```bash
bash packaging/ios/package-ios.sh \
  --version 0.1.0
```
**Output:** `dist/DBDeck-ipad-arm64-unsigned-v0.1.0.xcarchive.zip`.
Anda juga bisa membuka `app/ios/Runner.xcworkspace` langsung di Xcode, pilih iPad fisik via USB, pilih **Team** di tab *Signing & Capabilities*, lalu klik **Run (▶)** atau **Product → Archive**.

**Opsi berguna:**
- `--skip-rust` — lewati `cargo build --target aarch64-apple-ios` jika `target/aarch64-apple-ios/release/libdbdeck_ffi.dylib` sudah terbaru.
- `--skip-flutter` — lewati `flutter build ios` saat iterasi signing/export saja.

---

## Troubleshooting Packaging Cepat

| Platform | Masalah | Solusi |
| --- | --- | --- |
| **Semua** | Error FFI mismatch (`RustContentHash` / fungsi baru tidak ditemukan) | Jalankan `flutter_rust_bridge_codegen generate` dari root repo lalu build ulang tanpa `--skip-rust`. |
| **Windows** | `dbdeck_ffi.dll` tidak ketemu saat buka dari Start Menu | Pastikan build lewat `package-windows.ps1` sehingga `dbdeck_ffi.dll` tersalin tepat di sebelah `dbdeck.exe` (auto-resolved via `Platform.resolvedExecutable`). |
| **Android (Windows)** | `cargo-ndk is not installed` | Jalankan `rustup target add aarch64-linux-android` lalu `cargo install cargo-ndk`. |
| **Android (Windows)** | Error versi Java (`Unsupported class file major version` / JDK 25) | Set `JAVA_HOME` ke JDK 17 atau JDK 21 (mis. `C:\Program Files\Java\jdk-21`). `package-android.bat` otomatis memprioritaskan `%JAVA_HOME%\bin`. |
| **Android** | APK masih signed dengan debug key | Pastikan `packaging/android/keystore.properties` ada dan path `storeFile` menunjuk ke file `.jks` yang valid (cek warning di output Gradle). |
| **Android** | `INSTALL_FAILED_NO_MATCHING_ABIS` saat install ke Emulator | Gunakan emulator 64-bit (`x86_64`, mis. `Pixel_Tablet_API_34`) dan build dengan `--abi x86_64` (perlu `rustup target add x86_64-linux-android`). |
| **Linux** | Error compile `flutter_secure_storage` (`libsecret`) | Pasang `sudo apt install -y libsecret-1-dev libjsoncpp-dev`. |
| **macOS** | App tidak bisa connect ke DB setelah di-build | Pastikan `app/macos/Runner/Release.entitlements` tetap memuat `com.apple.security.network.client = true`. |
| **iPadOS** | Provisioning profile / signing error saat `xcodebuild` | Buka `app/ios/Runner.xcworkspace` di Xcode, aktifkan *Automatically manage signing*, pilih Team, pastikan UDID iPad terdaftar, lalu ulangi script. |
