#!/usr/bin/env bash
set -euo pipefail

# DBDeck Android Tablet Packager (arm64-v8a / x86_64 / universal — APK & AAB)
# Usage:
#   bash packaging/android/package-android.sh --version 0.1.0 --version-code 1 --abi arm64-v8a

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
APP_DIR="${REPO_ROOT}/app"
DIST_DIR="${REPO_ROOT}/dist"
JNILIBS_DIR="${APP_DIR}/android/app/src/main/jniLibs"

VERSION=""
VERSION_CODE="1"
ABI="arm64-v8a"     # arm64-v8a | x86_64 | universal
FORMAT="apk"        # apk | aab
SKIP_RUST=0
SKIP_FLUTTER=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --version) VERSION="$2"; shift 2 ;;
    --version-code) VERSION_CODE="$2"; shift 2 ;;
    --abi) ABI="$2"; shift 2 ;;
    --format) FORMAT="$2"; shift 2 ;;
    --skip-rust) SKIP_RUST=1; shift ;;
    --skip-flutter) SKIP_FLUTTER=1; shift ;;
    -h|--help)
      echo "Usage: bash packaging/android/package-android.sh [--version 0.1.0] [--version-code 1] [--abi arm64-v8a|x86_64|universal] [--format apk|aab] [--skip-rust] [--skip-flutter]"
      exit 0
      ;;
    *) echo "Unknown option: $1" >&2; exit 1 ;;
  esac
done

if [[ -z "${VERSION}" ]]; then
  VERSION="$(grep -E '^\s*version:' "${APP_DIR}/pubspec.yaml" | head -n1 | sed -E 's/.*version:\s*([0-9]+\.[0-9]+\.[0-9]+).*/\1/' || echo "0.1.0")"
fi

read_prop() {
  local file="$1"
  local key="$2"
  if [[ -f "${file}" ]]; then
    grep -E "^[[:space:]]*${key}=" "${file}" | tail -n1 | cut -d'=' -f2- | tr -d '\r' | sed 's/\\:/:/g; s/\\\\/\\/g'
  fi
}

# 1. Load local.properties (SDK & NDK)
LOCAL_PROPS="${SCRIPT_DIR}/local.properties"
if [[ -f "${LOCAL_PROPS}" ]]; then
  SDK_DIR_PROP="$(read_prop "${LOCAL_PROPS}" "sdk.dir")"
  NDK_VER_PROP="$(read_prop "${LOCAL_PROPS}" "ndk.version")"
  if [[ -n "${SDK_DIR_PROP}" ]]; then
    export ANDROID_HOME="${SDK_DIR_PROP}"
    export ANDROID_SDK_ROOT="${SDK_DIR_PROP}"
  fi
  if [[ -n "${NDK_VER_PROP}" ]]; then
    export DBDECK_ANDROID_NDK_VERSION="${NDK_VER_PROP}"
    if [[ -n "${ANDROID_HOME:-}" && -d "${ANDROID_HOME}/ndk/${NDK_VER_PROP}" ]]; then
      export ANDROID_NDK_HOME="${ANDROID_HOME}/ndk/${NDK_VER_PROP}"
    fi
  fi
fi

# Auto-detect ANDROID_HOME & newest installed NDK if not configured
if [[ -z "${ANDROID_HOME:-}" && -n "${ANDROID_SDK_ROOT:-}" ]]; then
  export ANDROID_HOME="${ANDROID_SDK_ROOT}"
fi
if [[ -z "${ANDROID_HOME:-}" ]]; then
  for cand in "${HOME}/Library/Android/sdk" "${HOME}/Android/Sdk"; do
    if [[ -d "${cand}" ]]; then
      export ANDROID_HOME="${cand}"
      export ANDROID_SDK_ROOT="${cand}"
      break
    fi
  done
fi
if [[ -z "${ANDROID_NDK_HOME:-}" && -n "${ANDROID_HOME:-}" && -d "${ANDROID_HOME}/ndk" ]]; then
  LATEST_NDK="$(ls -1 "${ANDROID_HOME}/ndk" | sort -V | tail -n1 || true)"
  if [[ -n "${LATEST_NDK}" && -d "${ANDROID_HOME}/ndk/${LATEST_NDK}" ]]; then
    export ANDROID_NDK_HOME="${ANDROID_HOME}/ndk/${LATEST_NDK}"
    export DBDECK_ANDROID_NDK_VERSION="${LATEST_NDK}"
  fi
fi

# 2. Load keystore.properties if env vars are not already set
KEYSTORE_PROPS="${SCRIPT_DIR}/keystore.properties"
if [[ ! -f "${KEYSTORE_PROPS}" && -f "${APP_DIR}/android/keystore.properties" ]]; then
  KEYSTORE_PROPS="${APP_DIR}/android/keystore.properties"
elif [[ ! -f "${KEYSTORE_PROPS}" && -f "${APP_DIR}/android/key.properties" ]]; then
  KEYSTORE_PROPS="${APP_DIR}/android/key.properties"
fi
if [[ -f "${KEYSTORE_PROPS}" ]]; then
  [[ -z "${DBDECK_ANDROID_KEYSTORE_PATH:-}" ]] && export DBDECK_ANDROID_KEYSTORE_PATH="$(read_prop "${KEYSTORE_PROPS}" "storeFile")"
  [[ -z "${DBDECK_ANDROID_KEYSTORE_PASSWORD:-}" ]] && export DBDECK_ANDROID_KEYSTORE_PASSWORD="$(read_prop "${KEYSTORE_PROPS}" "storePassword")"
  [[ -z "${DBDECK_ANDROID_KEY_ALIAS:-}" ]] && export DBDECK_ANDROID_KEY_ALIAS="$(read_prop "${KEYSTORE_PROPS}" "keyAlias")"
  [[ -z "${DBDECK_ANDROID_KEY_PASSWORD:-}" ]] && export DBDECK_ANDROID_KEY_PASSWORD="$(read_prop "${KEYSTORE_PROPS}" "keyPassword")"
fi

# Prioritize JAVA_HOME (JDK 17/21) and pin Flutter's jdk-dir so Android Studio JBR 25+ doesn't break Gradle 8.x
if [[ -n "${JAVA_HOME:-}" && -d "${JAVA_HOME}/bin" ]]; then
  export PATH="${JAVA_HOME}/bin:${PATH}"
  flutter config --jdk-dir="${JAVA_HOME}" >/dev/null 2>&1 || true
fi

echo "============================================================"
echo "  DBDeck Android Tablet (${ABI}, ${FORMAT}) — v${VERSION}+${VERSION_CODE}"
echo "============================================================"

command -v cargo >/dev/null 2>&1 || { echo "Error: cargo not found in PATH" >&2; exit 1; }
command -v flutter >/dev/null 2>&1 || { echo "Error: flutter not found in PATH" >&2; exit 1; }

# Determine ABI targets & Flutter target-platform
CARGO_NDK_ARGS=()
FLUTTER_PLATFORM_ARGS=()
ABI_LABEL=""

case "${ABI}" in
  arm64-v8a|arm64)
    CARGO_NDK_ARGS=(-t arm64-v8a)
    BUNDLE_ABIS=(arm64-v8a)
    FLUTTER_PLATFORM_ARGS=(--target-platform android-arm64)
    ABI_LABEL="arm64"
    ;;
  x86_64)
    CARGO_NDK_ARGS=(-t x86_64)
    BUNDLE_ABIS=(x86_64)
    FLUTTER_PLATFORM_ARGS=(--target-platform android-x64)
    ABI_LABEL="x86_64"
    ;;
  universal)
    CARGO_NDK_ARGS=(-t arm64-v8a -t x86_64)
    BUNDLE_ABIS=(arm64-v8a x86_64)
    FLUTTER_PLATFORM_ARGS=(--target-platform android-arm64,android-x64)
    ABI_LABEL="universal"
    ;;
  *)
    echo "Error: Unsupported --abi '${ABI}' (expected arm64-v8a, x86_64, or universal)." >&2
    exit 1
    ;;
esac

# 3. Compile Rust libdbdeck_ffi.so via cargo-ndk
if [[ "${SKIP_RUST}" -eq 0 ]]; then
  if ! cargo ndk --version >/dev/null 2>&1; then
    echo "Error: cargo-ndk is not installed. Run: cargo install cargo-ndk" >&2
    exit 1
  fi
  echo "[1/3] Compiling Rust Core FFI (libdbdeck_ffi.so) for ${ABI}..."
  rm -rf "${JNILIBS_DIR}"
  mkdir -p "${JNILIBS_DIR}"
  (cd "${REPO_ROOT}" && cargo ndk "${CARGO_NDK_ARGS[@]}" -o "${JNILIBS_DIR}" build -p dbdeck_ffi --release)
else
  echo "[1/3] Skipping Rust build (--skip-rust)."
fi

# 3b. Bundle libc++_shared.so from Android NDK (required by embedded DuckDB C++ in libdbdeck_ffi.so)
if [[ -z "${ANDROID_NDK_HOME:-}" ]]; then
  echo "Error: ANDROID_NDK_HOME not found. Cannot bundle required libc++_shared.so." >&2
  exit 1
fi
NDK_HOST_DIR="$(ls -1d "${ANDROID_NDK_HOME}/toolchains/llvm/prebuilt"/* 2>/dev/null | head -n1 || true)"
NDK_SYSROOT_LIB="${NDK_HOST_DIR}/sysroot/usr/lib"
for target_abi in "${BUNDLE_ABIS[@]}"; do
  case "${target_abi}" in
    arm64-v8a) triple="aarch64-linux-android" ;;
    x86_64) triple="x86_64-linux-android" ;;
    *) triple="" ;;
  esac
  src_cpp="${NDK_SYSROOT_LIB}/${triple}/libc++_shared.so"
  if [[ ! -f "${src_cpp}" ]]; then
    echo "Error: libc++_shared.so not found at ${src_cpp}" >&2
    exit 1
  fi
  mkdir -p "${JNILIBS_DIR}/${target_abi}"
  cp -f "${src_cpp}" "${JNILIBS_DIR}/${target_abi}/libc++_shared.so"
  echo "    Bundled libc++_shared.so (${target_abi})"
done

# 4. Build Flutter Release APK or AppBundle (AAB)
if [[ "${SKIP_FLUTTER}" -eq 0 ]]; then
  echo "[2/3] Building Flutter Android Release (${FORMAT})..."
  (
    cd "${APP_DIR}"
    flutter pub get
    if [[ "${FORMAT}" == "aab" ]]; then
      flutter build appbundle --release \
        --build-name="${VERSION}" \
        --build-number="${VERSION_CODE}" \
        "${FLUTTER_PLATFORM_ARGS[@]}"
    else
      flutter build apk --release \
        --build-name="${VERSION}" \
        --build-number="${VERSION_CODE}" \
        "${FLUTTER_PLATFORM_ARGS[@]}"
    fi
  )
else
  echo "[2/3] Skipping Flutter build (--skip-flutter)."
fi

# 5. Copy final artifact into dist/
echo "[3/3] Copying output to dist/..."
mkdir -p "${DIST_DIR}"

if [[ "${FORMAT}" == "aab" ]]; then
  SRC_ARTIFACT="${APP_DIR}/build/app/outputs/bundle/release/app-release.aab"
  OUT_ARTIFACT="${DIST_DIR}/DBDeck-android-tablet-${ABI_LABEL}-v${VERSION}.aab"
else
  SRC_ARTIFACT="${APP_DIR}/build/app/outputs/flutter-apk/app-release.apk"
  OUT_ARTIFACT="${DIST_DIR}/DBDeck-android-tablet-${ABI_LABEL}-v${VERSION}.apk"
fi

[[ -f "${SRC_ARTIFACT}" ]] || { echo "Error: Expected artifact not found at ${SRC_ARTIFACT}" >&2; exit 1; }
cp -f "${SRC_ARTIFACT}" "${OUT_ARTIFACT}"

echo ""
echo "Build Complete! Artifact:"
echo "  -> ${OUT_ARTIFACT}"
if command -v sha256sum >/dev/null 2>&1; then
  sha256sum "${OUT_ARTIFACT}" | awk '{print "  SHA256: " $1}'
elif command -v shasum >/dev/null 2>&1; then
  shasum -a 256 "${OUT_ARTIFACT}" | awk '{print "  SHA256: " $1}'
fi
