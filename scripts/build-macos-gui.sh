#!/usr/bin/env bash
set -euo pipefail

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "error: build-macos-gui.sh requires macOS (Darwin)" >&2
  exit 1
fi

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="RunidbgInspector"
APP_BUNDLE="${ROOT_DIR}/dist/${APP_NAME}.app"
CONFIG="${1:-release}"
case "${CONFIG}" in
  debug|release) ;;
  *)
    echo "error: invalid config '${CONFIG}' (expected 'debug' or 'release')" >&2
    exit 1
    ;;
esac

export CARGO_TARGET_DIR="${ROOT_DIR}/target"
STATICLIB="${CARGO_TARGET_DIR}/release/librunidbg_ffi.a"

echo "[1/4] Building Rust FFI staticlib (crates/runidbg-ffi, release, MACOSX_DEPLOYMENT_TARGET=14.0)..."
(cd "${ROOT_DIR}" && MACOSX_DEPLOYMENT_TARGET=14.0 cargo build -p runidbg-ffi --release)

if [[ ! -f "${STATICLIB}" ]]; then
  echo "error: expected staticlib not found at ${STATICLIB}" >&2
  exit 1
fi

BIN_DIR="$(cd "${ROOT_DIR}/apps/macos" && swift build -c "${CONFIG}" --show-bin-path)"
BIN_PATH="${BIN_DIR}/${APP_NAME}"
if [[ ! -f "${BIN_PATH}" || "${STATICLIB}" -nt "${BIN_PATH}" ]]; then
  touch "${ROOT_DIR}/apps/macos/Sources/CRunidbgFFI/shim.c"
fi

echo "[2/4] Building SwiftPM macOS app (apps/macos, config=${CONFIG})..."
(cd "${ROOT_DIR}/apps/macos" && swift build -c "${CONFIG}")

if [[ ! -f "${BIN_PATH}" ]]; then
  echo "error: expected binary not found at ${BIN_PATH}" >&2
  exit 1
fi

echo "[3/4] Assembling ${APP_BUNDLE}..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS" "${APP_BUNDLE}/Contents/Resources"
cp "${BIN_PATH}" "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"

cat > "${APP_BUNDLE}/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>zh_CN</string>
  <key>CFBundleDisplayName</key>
  <string>Runidbg Inspector</string>
  <key>CFBundleExecutable</key>
  <string>RunidbgInspector</string>
  <key>CFBundleIdentifier</key>
  <string>dev.runidbg.inspector</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>RunidbgInspector</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>0.6.3</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSRequiresAquaSystemAppearance</key>
  <false/>
  <key>CFBundleDocumentTypes</key>
  <array>
    <dict>
      <key>CFBundleTypeName</key>
      <string>runidbg Trace Archive</string>
      <key>CFBundleTypeRole</key>
      <string>Viewer</string>
      <key>LSHandlerRank</key>
      <string>Owner</string>
      <key>LSItemContentTypes</key>
      <array>
        <string>dev.runidbg.rtrace</string>
      </array>
    </dict>
    <dict>
      <key>CFBundleTypeName</key>
      <string>runidbg Trace Index</string>
      <key>CFBundleTypeRole</key>
      <string>Viewer</string>
      <key>LSHandlerRank</key>
      <string>Alternate</string>
      <key>LSItemContentTypes</key>
      <array>
        <string>dev.runidbg.idx</string>
      </array>
    </dict>
  </array>
  <key>UTExportedTypeDeclarations</key>
  <array>
    <dict>
      <key>UTTypeIdentifier</key>
      <string>dev.runidbg.rtrace</string>
      <key>UTTypeDescription</key>
      <string>runidbg ARM64 Execution Trace Archive</string>
      <key>UTTypeConformsTo</key>
      <array>
        <string>public.data</string>
      </array>
      <key>UTTypeTagSpecification</key>
      <dict>
        <key>public.filename-extension</key>
        <array>
          <string>rtrace</string>
        </array>
      </dict>
    </dict>
    <dict>
      <key>UTTypeIdentifier</key>
      <string>dev.runidbg.idx</string>
      <key>UTTypeDescription</key>
      <string>runidbg Execution Trace Index</string>
      <key>UTTypeConformsTo</key>
      <array>
        <string>public.data</string>
      </array>
      <key>UTTypeTagSpecification</key>
      <dict>
        <key>public.filename-extension</key>
        <array>
          <string>idx</string>
        </array>
      </dict>
    </dict>
  </array>
</dict>
</plist>
EOF

echo "[4/4] Ad-hoc signing ${APP_BUNDLE}..."
codesign --force --sign - "${APP_BUNDLE}"

echo "Done! Built ${APP_BUNDLE}"
echo "Launch with: open \"${APP_BUNDLE}\" --args /path/to/trace.rtrace"
