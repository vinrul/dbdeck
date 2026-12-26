#!/usr/bin/env bash
set -euo pipefail

# DBDeck Linux Packager (.tar.gz portable, .deb package, .AppImage)
# Usage:
#   bash packaging/linux/package-linux.sh --version 0.1.0 --build-number 1

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
APP_DIR="${REPO_ROOT}/app"
DIST_DIR="${REPO_ROOT}/dist"
STAGING_ROOT="${DIST_DIR}/staging"

VERSION=""
BUILD_NUMBER="1"
ARCH=""
SKIP_RUST=0
SKIP_FLUTTER=0
SKIP_DEB=0
SKIP_APPIMAGE=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --version) VERSION="$2"; shift 2 ;;
    --build-number) BUILD_NUMBER="$2"; shift 2 ;;
    --arch) ARCH="$2"; shift 2 ;;
    --skip-rust) SKIP_RUST=1; shift ;;
    --skip-flutter) SKIP_FLUTTER=1; shift ;;
    --skip-deb) SKIP_DEB=1; shift ;;
    --skip-appimage) SKIP_APPIMAGE=1; shift ;;
    -h|--help)
      echo "Usage: bash packaging/linux/package-linux.sh [--version 0.1.0] [--build-number 1] [--arch x64|arm64] [--skip-rust] [--skip-flutter] [--skip-deb] [--skip-appimage]"
      exit 0
      ;;
    *) echo "Unknown option: $1" >&2; exit 1 ;;
  esac
done

if [[ -z "${VERSION}" ]]; then
  VERSION="$(grep -E '^\s*version:' "${APP_DIR}/pubspec.yaml" | head -n1 | sed -E 's/.*version:\s*([0-9]+\.[0-9]+\.[0-9]+).*/\1/' || echo "0.1.0")"
fi

if [[ -z "${ARCH}" ]]; then
  case "$(uname -m)" in
    x86_64|amd64) ARCH="x64" ;;
    aarch64|arm64) ARCH="arm64" ;;
    *) ARCH="$(uname -m)" ;;
  esac
fi

if [[ "${ARCH}" == "arm64" ]]; then
  FLUTTER_ARCH="arm64"
  DEB_ARCH="arm64"
else
  FLUTTER_ARCH="x64"
  DEB_ARCH="amd64"
fi

echo "============================================================"
echo "  DBDeck Linux (${ARCH}) Packager — v${VERSION}+${BUILD_NUMBER}"
echo "============================================================"

command -v cargo >/dev/null 2>&1 || { echo "Error: cargo not found in PATH" >&2; exit 1; }
command -v flutter >/dev/null 2>&1 || { echo "Error: flutter not found in PATH" >&2; exit 1; }

# 1. Build Rust FFI (libdbdeck_ffi.so)
RUST_SO="${REPO_ROOT}/target/release/libdbdeck_ffi.so"
if [[ "${SKIP_RUST}" -eq 0 ]]; then
  echo "[1/5] Building Rust Core FFI (dbdeck_ffi --release)..."
  (cd "${REPO_ROOT}" && cargo build -p dbdeck_ffi --release)
else
  echo "[1/5] Skipping Rust build (--skip-rust)."
fi

[[ -f "${RUST_SO}" ]] || { echo "Error: ${RUST_SO} not found." >&2; exit 1; }

# 2. Build Flutter Linux Release
BUNDLE_DIR="${APP_DIR}/build/linux/${FLUTTER_ARCH}/release/bundle"
if [[ "${SKIP_FLUTTER}" -eq 0 ]]; then
  echo "[2/5] Building Flutter Linux Release..."
  (cd "${APP_DIR}" && flutter pub get && flutter build linux --release --build-name="${VERSION}" --build-number="${BUILD_NUMBER}")
else
  echo "[2/5] Skipping Flutter build (--skip-flutter)."
fi

[[ -x "${BUNDLE_DIR}/dbdeck" ]] || { echo "Error: ${BUNDLE_DIR}/dbdeck not found." >&2; exit 1; }

# 3. Stage portable directory & .tar.gz
echo "[3/5] Staging portable bundle & creating .tar.gz..."
mkdir -p "${DIST_DIR}" "${STAGING_ROOT}"
STAGE_DIR="${STAGING_ROOT}/DBDeck-linux-${ARCH}-v${VERSION}"
rm -rf "${STAGE_DIR}"
mkdir -p "${STAGE_DIR}"

cp -a "${BUNDLE_DIR}/." "${STAGE_DIR}/"
mkdir -p "${STAGE_DIR}/lib"
cp -f "${RUST_SO}" "${STAGE_DIR}/lib/libdbdeck_ffi.so"
cp -f "${APP_DIR}/assets/icon/dbdeck_mark.png" "${STAGE_DIR}/dbdeck.png"

cat > "${STAGE_DIR}/dbdeck.desktop" <<EOF
[Desktop Entry]
Name=DBDeck
Comment=Modular Native Database Manager
Exec=dbdeck
Icon=dbdeck
Terminal=false
Type=Application
Categories=Development;Database;
StartupWMClass=dbdeck
EOF

TAR_PATH="${DIST_DIR}/DBDeck-linux-${ARCH}-v${VERSION}.tar.gz"
rm -f "${TAR_PATH}"
tar -czf "${TAR_PATH}" -C "${STAGING_ROOT}" "$(basename "${STAGE_DIR}")"
echo "  -> Created ${TAR_PATH}"

# 4. Build .deb package via dpkg-deb (if available)
DEB_PATH=""
if [[ "${SKIP_DEB}" -eq 0 ]] && command -v dpkg-deb >/dev/null 2>&1; then
  echo "[4/5] Building Debian package (.deb)..."
  DEB_ROOT="${STAGING_ROOT}/deb-dbdeck-${VERSION}-${DEB_ARCH}"
  rm -rf "${DEB_ROOT}"
  mkdir -p \
    "${DEB_ROOT}/DEBIAN" \
    "${DEB_ROOT}/opt/dbdeck" \
    "${DEB_ROOT}/usr/local/bin" \
    "${DEB_ROOT}/usr/share/applications" \
    "${DEB_ROOT}/usr/share/icons/hicolor/512x512/apps"

  cp -a "${STAGE_DIR}/." "${DEB_ROOT}/opt/dbdeck/"
  ln -sf "/opt/dbdeck/dbdeck" "${DEB_ROOT}/usr/local/bin/dbdeck"
  cp -f "${APP_DIR}/assets/icon/dbdeck_mark.png" "${DEB_ROOT}/usr/share/icons/hicolor/512x512/apps/dbdeck.png"

  cat > "${DEB_ROOT}/usr/share/applications/dbdeck.desktop" <<EOF
[Desktop Entry]
Name=DBDeck
Comment=Modular Native Database Manager
Exec=/opt/dbdeck/dbdeck
Icon=dbdeck
Terminal=false
Type=Application
Categories=Development;Database;
StartupWMClass=dbdeck
EOF

  INSTALLED_KB="$(du -sk "${DEB_ROOT}/opt/dbdeck" | awk '{print $1}')"
  cat > "${DEB_ROOT}/DEBIAN/control" <<EOF
Package: dbdeck
Version: ${VERSION}
Section: database
Priority: optional
Architecture: ${DEB_ARCH}
Installed-Size: ${INSTALLED_KB}
Depends: libgtk-3-0, libsecret-1-0, libblkid1, liblzma5
Maintainer: DBDeck Team <dev@dbdeck.app>
Description: DBDeck — Modular native database manager
 Native Rust + Flutter database manager for PostgreSQL, MySQL, MariaDB, and SQLite
 with SSH tunneling, transactions, staged editing, backup/restore, and analytics.
EOF

  DEB_PATH="${DIST_DIR}/dbdeck_${VERSION}_${DEB_ARCH}.deb"
  rm -f "${DEB_PATH}"
  dpkg-deb --build --root-owner-group "${DEB_ROOT}" "${DEB_PATH}"
  echo "  -> Created ${DEB_PATH}"
else
  echo "[4/5] Skipping .deb build (dpkg-deb unavailable or --skip-deb)."
fi

# 5. Build .AppImage (if appimagetool is available)
APPIMAGE_PATH=""
if [[ "${SKIP_APPIMAGE}" -eq 0 ]] && command -v appimagetool >/dev/null 2>&1; then
  echo "[5/5] Building AppImage..."
  APPDIR="${STAGING_ROOT}/DBDeck.AppDir"
  rm -rf "${APPDIR}"
  mkdir -p "${APPDIR}/usr/bin"
  cp -a "${STAGE_DIR}/." "${APPDIR}/usr/bin/"
  cp -f "${APP_DIR}/assets/icon/dbdeck_mark.png" "${APPDIR}/dbdeck.png"
  cp -f "${STAGE_DIR}/dbdeck.desktop" "${APPDIR}/dbdeck.desktop"

  cat > "${APPDIR}/AppRun" <<'EOF'
#!/usr/bin/env bash
HERE="$(dirname "$(readlink -f "${0}")")"
export LD_LIBRARY_PATH="${HERE}/usr/bin/lib:${LD_LIBRARY_PATH:-}"
exec "${HERE}/usr/bin/dbdeck" "$@"
EOF
  chmod +x "${APPDIR}/AppRun"

  APPIMAGE_PATH="${DIST_DIR}/DBDeck-linux-${ARCH}-v${VERSION}.AppImage"
  rm -f "${APPIMAGE_PATH}"
  appimagetool "${APPDIR}" "${APPIMAGE_PATH}"
  echo "  -> Created ${APPIMAGE_PATH}"
else
  echo "[5/5] Skipping AppImage build (appimagetool not installed or --skip-appimage)."
fi

echo ""
echo "Build Complete! Artifacts in dist/:"
for artifact in "${TAR_PATH}" "${DEB_PATH}" "${APPIMAGE_PATH}"; do
  if [[ -n "${artifact}" && -f "${artifact}" ]]; then
    sha256sum "${artifact}" | awk '{print "  - " $2 "  SHA256: " $1}'
  fi
done
