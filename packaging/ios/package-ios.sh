#!/usr/bin/env bash
set -euo pipefail

# DBDeck iPadOS / iOS Packager (arm64 — Signed .ipa or Unsigned .xcarchive.zip)
# Must be run on macOS with Xcode 16+, CocoaPods, Flutter, and Rust `aarch64-apple-ios`.
#
# Examples:
#   # Signed .ipa (release-testing / debugging / app-store-connect):
#   bash packaging/ios/package-ios.sh \
#     --version 0.1.0 --build-number 1 \
#     --bundle-id com.dbdeck.dbdeck \
#     --team-id YOUR_APPLE_TEAM_ID \
#     --export-method release-testing
#
#   # Unsigned .xcarchive.zip (for manual signing in Xcode Organizer):
#   bash packaging/ios/package-ios.sh --version 0.1.0

# Flutter 3.50 / Xcode 27 require iOS 15.0+. Keep Rust/cc and Xcode aligned so
# C objects and the Rust linker target the same minimum iOS version.
export IPHONEOS_DEPLOYMENT_TARGET="${IPHONEOS_DEPLOYMENT_TARGET:-15.0}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
APP_DIR="${REPO_ROOT}/app"
IOS_DIR="${APP_DIR}/ios"
DIST_DIR="${REPO_ROOT}/dist"
STAGING_ROOT="${DIST_DIR}/staging"

VERSION=""
BUILD_NUMBER="1"
BUNDLE_ID="com.dbdeck.dbdeck"
TEAM_ID=""
EXPORT_METHOD="release-testing" # release-testing | debugging | app-store-connect (ad-hoc/development are deprecated in Xcode 27)
SKIP_RUST=0
SKIP_FLUTTER=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --version) VERSION="$2"; shift 2 ;;
    --build-number) BUILD_NUMBER="$2"; shift 2 ;;
    --bundle-id) BUNDLE_ID="$2"; shift 2 ;;
    --team-id) TEAM_ID="$2"; shift 2 ;;
    --export-method) EXPORT_METHOD="$2"; shift 2 ;;
    --skip-rust) SKIP_RUST=1; shift ;;
    --skip-flutter) SKIP_FLUTTER=1; shift ;;
    -h|--help)
      echo "Usage: bash packaging/ios/package-ios.sh [--version 0.1.0] [--build-number 1] [--bundle-id com.dbdeck.dbdeck] [--team-id TEAMID] [--export-method release-testing|debugging|app-store-connect|ad-hoc|development] [--skip-rust] [--skip-flutter]"
      exit 0
      ;;
    *) echo "Unknown option: $1" >&2; exit 1 ;;
  esac
done

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "Error: packaging/ios/package-ios.sh must be run on macOS." >&2
  exit 1
fi

if [[ -z "${VERSION}" ]]; then
  VERSION="$(grep -E '^\s*version:' "${APP_DIR}/pubspec.yaml" | head -n1 | sed -E 's/.*version:\s*([0-9]+\.[0-9]+\.[0-9]+).*/\1/' || echo "0.1.0")"
fi

echo "============================================================"
echo "  DBDeck iPadOS (arm64) Packager — v${VERSION}+${BUILD_NUMBER}"
echo "============================================================"

command -v cargo >/dev/null 2>&1 || { echo "Error: cargo not found in PATH" >&2; exit 1; }
command -v flutter >/dev/null 2>&1 || { echo "Error: flutter not found in PATH" >&2; exit 1; }
command -v xcodebuild >/dev/null 2>&1 || { echo "Error: xcodebuild not found. Install Xcode." >&2; exit 1; }

mkdir -p "${DIST_DIR}" "${STAGING_ROOT}"

# 1. Build Rust FFI for iOS arm64 & package as dbdeck_ffi.framework
IOS_DYLIB="${REPO_ROOT}/target/aarch64-apple-ios/release/libdbdeck_ffi.dylib"
if [[ "${SKIP_RUST}" -eq 0 ]]; then
  echo "[1/4] Building Rust Core FFI (aarch64-apple-ios --release)..."
  (cd "${REPO_ROOT}" && cargo build -p dbdeck_ffi --release --target aarch64-apple-ios)
else
  echo "[1/4] Skipping Rust build (--skip-rust)."
fi

[[ -f "${IOS_DYLIB}" ]] || { echo "Error: ${IOS_DYLIB} not found. Run: rustup target add aarch64-apple-ios" >&2; exit 1; }

FRAMEWORK_DIR="${IOS_DIR}/Frameworks/dbdeck_ffi.framework"
rm -rf "${FRAMEWORK_DIR}"
mkdir -p "${FRAMEWORK_DIR}"
cp -f "${IOS_DYLIB}" "${FRAMEWORK_DIR}/dbdeck_ffi"
install_name_tool -id "@rpath/dbdeck_ffi.framework/dbdeck_ffi" "${FRAMEWORK_DIR}/dbdeck_ffi"

cat > "${FRAMEWORK_DIR}/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleExecutable</key>
  <string>dbdeck_ffi</string>
  <key>CFBundleIdentifier</key>
  <string>${BUNDLE_ID}.ffi</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>dbdeck_ffi</string>
  <key>CFBundlePackageType</key>
  <string>FMWK</string>
  <key>CFBundleShortVersionString</key>
  <string>${VERSION}</string>
  <key>CFBundleVersion</key>
  <string>${BUILD_NUMBER}</string>
  <key>MinimumOSVersion</key>
  <string>${IPHONEOS_DEPLOYMENT_TARGET}</string>
  <key>CFBundleSupportedPlatforms</key>
  <array>
    <string>iPhoneOS</string>
  </array>
</dict>
</plist>
EOF

# 2. Prepare Flutter iOS build artifacts & CocoaPods
if [[ "${SKIP_FLUTTER}" -eq 0 ]]; then
  echo "[2/4] Preparing Flutter iOS Release artifacts..."
  (
    cd "${APP_DIR}"
    flutter pub get
    flutter build ios --release --no-codesign \
      --build-name="${VERSION}" \
      --build-number="${BUILD_NUMBER}"
  )
else
  echo "[2/4] Skipping Flutter build (--skip-flutter)."
fi

# 3. Archive with xcodebuild
ARCHIVE_PATH="${STAGING_ROOT}/DBDeck-ipad-v${VERSION}.xcarchive"
rm -rf "${ARCHIVE_PATH}"

WORKSPACE_ARGS=()
if [[ -d "${IOS_DIR}/Runner.xcworkspace" ]]; then
  WORKSPACE_ARGS=(-workspace "${IOS_DIR}/Runner.xcworkspace")
else
  WORKSPACE_ARGS=(-project "${IOS_DIR}/Runner.xcodeproj")
fi

if [[ -n "${TEAM_ID}" ]]; then
  echo "[3/4] Creating signed Xcode Archive (Team: ${TEAM_ID}, Bundle: ${BUNDLE_ID})..."
  xcodebuild archive \
    "${WORKSPACE_ARGS[@]}" \
    -scheme Runner \
    -configuration Release \
    -destination "generic/platform=iOS" \
    -archivePath "${ARCHIVE_PATH}" \
    PRODUCT_BUNDLE_IDENTIFIER="${BUNDLE_ID}" \
    DEVELOPMENT_TEAM="${TEAM_ID}" \
    CODE_SIGN_STYLE=Automatic \
    TARGETED_DEVICE_FAMILY="1,2" \
    -allowProvisioningUpdates

  # Embed dbdeck_ffi.framework inside archived Runner.app/Frameworks and sign with archive identity
  APP_BUNDLE="${ARCHIVE_PATH}/Products/Applications/Runner.app"
  mkdir -p "${APP_BUNDLE}/Frameworks"
  rm -rf "${APP_BUNDLE}/Frameworks/dbdeck_ffi.framework"
  cp -R "${FRAMEWORK_DIR}" "${APP_BUNDLE}/Frameworks/dbdeck_ffi.framework"

  SIGN_ID="$(codesign -dvv "${APP_BUNDLE}" 2>&1 | grep -m1 '^Authority=' | sed 's/^Authority=//' || true)"
  if [[ -n "${SIGN_ID}" ]]; then
    codesign --force --sign "${SIGN_ID}" --timestamp=none "${APP_BUNDLE}/Frameworks/dbdeck_ffi.framework"
    # Re-sign Runner.app preserving its entitlements
    ENT_TMP="${STAGING_ROOT}/runner_entitlements.plist"
    codesign -d --entitlements :- "${APP_BUNDLE}" > "${ENT_TMP}" 2>/dev/null || true
    if [[ -s "${ENT_TMP}" ]]; then
      codesign --force --sign "${SIGN_ID}" --entitlements "${ENT_TMP}" --timestamp=none "${APP_BUNDLE}"
    else
      codesign --force --sign "${SIGN_ID}" --timestamp=none "${APP_BUNDLE}"
    fi
  fi

  # 4. Export .ipa
  echo "[4/4] Exporting .ipa (${EXPORT_METHOD})..."
  EXPORT_DIR="${STAGING_ROOT}/ipa-export"
  rm -rf "${EXPORT_DIR}"
  EXPORT_PLIST="${STAGING_ROOT}/ExportOptions.plist"
  sed -e "s/__EXPORT_METHOD__/${EXPORT_METHOD}/g" \
      -e "s/__TEAM_ID__/${TEAM_ID}/g" \
      "${SCRIPT_DIR}/ExportOptions.plist.template" > "${EXPORT_PLIST}"

  xcodebuild -exportArchive \
    -archivePath "${ARCHIVE_PATH}" \
    -exportPath "${EXPORT_DIR}" \
    -exportOptionsPlist "${EXPORT_PLIST}" \
    -allowProvisioningUpdates

  BUILT_IPA="$(find "${EXPORT_DIR}" -maxdepth 1 -name '*.ipa' | head -n 1)"
  [[ -n "${BUILT_IPA}" && -f "${BUILT_IPA}" ]] || { echo "Error: Exported .ipa not found in ${EXPORT_DIR}" >&2; exit 1; }

  OUT_IPA="${DIST_DIR}/DBDeck-ipad-arm64-v${VERSION}.ipa"
  cp -f "${BUILT_IPA}" "${OUT_IPA}"
  echo ""
  echo "Build Complete! Signed .ipa:"
  echo "  -> ${OUT_IPA}"
  shasum -a 256 "${OUT_IPA}" | awk '{print "  SHA256: " $1}'
else
  echo "[3/4] Creating unsigned Xcode Archive (no --team-id provided)..."
  xcodebuild archive \
    "${WORKSPACE_ARGS[@]}" \
    -scheme Runner \
    -configuration Release \
    -destination "generic/platform=iOS" \
    -archivePath "${ARCHIVE_PATH}" \
    PRODUCT_BUNDLE_IDENTIFIER="${BUNDLE_ID}" \
    CODE_SIGNING_ALLOWED=NO \
    CODE_SIGNING_REQUIRED=NO \
    CODE_SIGN_IDENTITY="" \
    TARGETED_DEVICE_FAMILY="1,2"

  APP_BUNDLE="${ARCHIVE_PATH}/Products/Applications/Runner.app"
  mkdir -p "${APP_BUNDLE}/Frameworks"
  rm -rf "${APP_BUNDLE}/Frameworks/dbdeck_ffi.framework"
  cp -R "${FRAMEWORK_DIR}" "${APP_BUNDLE}/Frameworks/dbdeck_ffi.framework"

  echo "[4/4] Archiving unsigned .xcarchive.zip..."
  OUT_ZIP="${DIST_DIR}/DBDeck-ipad-arm64-unsigned-v${VERSION}.xcarchive.zip"
  rm -f "${OUT_ZIP}"
  ditto -c -k --sequesterRsrc --keepParent "${ARCHIVE_PATH}" "${OUT_ZIP}"
  echo ""
  echo "Build Complete! Unsigned archive (sign manually in Xcode Organizer):"
  echo "  -> ${OUT_ZIP}"
  shasum -a 256 "${OUT_ZIP}" | awk '{print "  SHA256: " $1}'
fi
