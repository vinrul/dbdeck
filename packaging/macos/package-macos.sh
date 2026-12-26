#!/usr/bin/env bash
set -euo pipefail

# DBDeck macOS Packager (.app Bundle + .dmg Disk Image)
# Must be run on macOS with Xcode Command Line Tools & Flutter macOS enabled.
# Usage:
#   bash packaging/macos/package-macos.sh --arch universal --version 0.1.0 --build-number 1

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
APP_DIR="${REPO_ROOT}/app"
DIST_DIR="${REPO_ROOT}/dist"
STAGING_ROOT="${DIST_DIR}/staging"

VERSION=""
BUILD_NUMBER="1"
ARCH="universal" # arm64 | x64 | universal
SIGN_IDENTITY="-"
SKIP_RUST=0
SKIP_FLUTTER=0
SKIP_DMG=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --version) VERSION="$2"; shift 2 ;;
    --build-number) BUILD_NUMBER="$2"; shift 2 ;;
    --arch) ARCH="$2"; shift 2 ;;
    --sign-identity) SIGN_IDENTITY="$2"; shift 2 ;;
    --skip-rust) SKIP_RUST=1; shift ;;
    --skip-flutter) SKIP_FLUTTER=1; shift ;;
    --skip-dmg) SKIP_DMG=1; shift ;;
    -h|--help)
      echo "Usage: bash packaging/macos/package-macos.sh [--version 0.1.0] [--build-number 1] [--arch arm64|x64|universal] [--sign-identity \"-\"] [--skip-rust] [--skip-flutter] [--skip-dmg]"
      exit 0
      ;;
    *) echo "Unknown option: $1" >&2; exit 1 ;;
  esac
done

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "Error: packaging/macos/package-macos.sh must be run on macOS." >&2
  exit 1
fi

if [[ -z "${VERSION}" ]]; then
  VERSION="$(grep -E '^\s*version:' "${APP_DIR}/pubspec.yaml" | head -n1 | sed -E 's/.*version:\s*([0-9]+\.[0-9]+\.[0-9]+).*/\1/' || echo "0.1.0")"
fi

echo "============================================================"
echo "  DBDeck macOS (${ARCH}) Packager — v${VERSION}+${BUILD_NUMBER}"
echo "============================================================"

command -v cargo >/dev/null 2>&1 || { echo "Error: cargo not found in PATH" >&2; exit 1; }
command -v flutter >/dev/null 2>&1 || { echo "Error: flutter not found in PATH" >&2; exit 1; }

mkdir -p "${DIST_DIR}" "${STAGING_ROOT}"
FINAL_DYLIB="${STAGING_ROOT}/libdbdeck_ffi-${ARCH}.dylib"

# 1. Build Rust FFI dylib (arm64, x64, or universal via lipo)
if [[ "${SKIP_RUST}" -eq 0 ]]; then
  echo "[1/4] Building Rust Core FFI (${ARCH})..."
  case "${ARCH}" in
    arm64)
      (cd "${REPO_ROOT}" && cargo build -p dbdeck_ffi --release --target aarch64-apple-darwin)
      cp -f "${REPO_ROOT}/target/aarch64-apple-darwin/release/libdbdeck_ffi.dylib" "${FINAL_DYLIB}"
      ;;
    x64)
      (cd "${REPO_ROOT}" && cargo build -p dbdeck_ffi --release --target x86_64-apple-darwin)
      cp -f "${REPO_ROOT}/target/x86_64-apple-darwin/release/libdbdeck_ffi.dylib" "${FINAL_DYLIB}"
      ;;
    universal)
      (cd "${REPO_ROOT}" && cargo build -p dbdeck_ffi --release --target aarch64-apple-darwin)
      (cd "${REPO_ROOT}" && cargo build -p dbdeck_ffi --release --target x86_64-apple-darwin)
      lipo -create \
        "${REPO_ROOT}/target/aarch64-apple-darwin/release/libdbdeck_ffi.dylib" \
        "${REPO_ROOT}/target/x86_64-apple-darwin/release/libdbdeck_ffi.dylib" \
        -output "${FINAL_DYLIB}"
      ;;
    *)
      echo "Error: Unsupported --arch '${ARCH}' (expected arm64, x64, or universal)." >&2
      exit 1
      ;;
  esac
  install_name_tool -id "@rpath/libdbdeck_ffi.dylib" "${FINAL_DYLIB}"
else
  echo "[1/4] Skipping Rust build (--skip-rust)."
fi

[[ -f "${FINAL_DYLIB}" ]] || { echo "Error: ${FINAL_DYLIB} not found." >&2; exit 1; }

# 2. Build Flutter macOS Release
if [[ "${SKIP_FLUTTER}" -eq 0 ]]; then
  echo "[2/4] Building Flutter macOS Release..."
  (cd "${APP_DIR}" && flutter pub get && flutter build macos --release --build-name="${VERSION}" --build-number="${BUILD_NUMBER}")
else
  echo "[2/4] Skipping Flutter build (--skip-flutter)."
fi

BUILT_APP="$(find "${APP_DIR}/build/macos/Build/Products/Release" -maxdepth 1 -name '*.app' | head -n 1)"
[[ -n "${BUILT_APP}" && -d "${BUILT_APP}" ]] || { echo "Error: Built .app bundle not found." >&2; exit 1; }

# 3. Embed libdbdeck_ffi.dylib & Code Sign .app
echo "[3/4] Embedding libdbdeck_ffi.dylib & signing DBDeck.app..."
STAGE_APP_DIR="${STAGING_ROOT}/macos-dmg-${ARCH}"
rm -rf "${STAGE_APP_DIR}"
mkdir -p "${STAGE_APP_DIR}"

TARGET_APP="${STAGE_APP_DIR}/DBDeck.app"
cp -R "${BUILT_APP}" "${TARGET_APP}"
mkdir -p "${TARGET_APP}/Contents/Frameworks"
cp -f "${FINAL_DYLIB}" "${TARGET_APP}/Contents/Frameworks/libdbdeck_ffi.dylib"

if [[ "${SIGN_IDENTITY}" == "-" ]]; then
  codesign --force --sign - "${TARGET_APP}/Contents/Frameworks/libdbdeck_ffi.dylib"
  codesign --force --deep --sign - "${TARGET_APP}"
else
  codesign --force --timestamp --options runtime --sign "${SIGN_IDENTITY}" "${TARGET_APP}/Contents/Frameworks/libdbdeck_ffi.dylib"
  codesign --force --deep --timestamp --options runtime --sign "${SIGN_IDENTITY}" "${TARGET_APP}"
fi

# Zip .app archive as well
APP_ZIP="${DIST_DIR}/DBDeck-macos-${ARCH}-v${VERSION}.app.zip"
rm -f "${APP_ZIP}"
ditto -c -k --sequesterRsrc --keepParent "${TARGET_APP}" "${APP_ZIP}"
echo "  -> Created ${APP_ZIP}"

# 4. Create .dmg with Applications symlink
DMG_PATH=""
if [[ "${SKIP_DMG}" -eq 0 ]]; then
  echo "[4/4] Creating macOS .dmg installer..."
  ln -s /Applications "${STAGE_APP_DIR}/Applications"
  DMG_PATH="${DIST_DIR}/DBDeck-macos-${ARCH}-v${VERSION}.dmg"
  rm -f "${DMG_PATH}"
  hdiutil create \
    -volname "DBDeck ${VERSION}" \
    -srcfolder "${STAGE_APP_DIR}" \
    -ov \
    -format UDZO \
    "${DMG_PATH}"
  if [[ "${SIGN_IDENTITY}" != "-" ]]; then
    codesign --force --timestamp --sign "${SIGN_IDENTITY}" "${DMG_PATH}"
  fi
  echo "  -> Created ${DMG_PATH}"
else
  echo "[4/4] Skipping .dmg creation (--skip-dmg)."
fi

echo ""
echo "Build Complete! Artifacts in dist/:"
for artifact in "${APP_ZIP}" "${DMG_PATH}"; do
  if [[ -n "${artifact}" && -f "${artifact}" ]]; then
    shasum -a 256 "${artifact}" | awk '{print "  - " $2 "  SHA256: " $1}'
  fi
done
