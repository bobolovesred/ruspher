#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

CONFIG="release"
INSTALL=0
for arg in "$@"; do
  case "$arg" in
    --install) INSTALL=1 ;;
    debug|release) CONFIG="$arg" ;;
    *) echo "Unknown option: $arg" >&2; exit 1 ;;
  esac
done
APP_NAME="Ruspher"
APP="dist/${APP_NAME}.app"

echo "==> swift build -c ${CONFIG}"
swift build -c "${CONFIG}"

BIN_DIR="$(swift build -c "${CONFIG}" --show-bin-path)"
BIN="${BIN_DIR}/${APP_NAME}"

if [[ ! -f "${BIN}" ]]; then
  echo "Binary not found at ${BIN}" >&2
  exit 1
fi

echo "==> assembling ${APP}"
rm -rf "${APP}"
mkdir -p "${APP}/Contents/MacOS"
mkdir -p "${APP}/Contents/Resources"
mkdir -p "${APP}/Contents/Frameworks"

cp "${BIN}" "${APP}/Contents/MacOS/${APP_NAME}"
cp Resources/Info.plist "${APP}/Contents/Info.plist"

if [[ -f Resources/AppIcon.icns ]]; then
  cp Resources/AppIcon.icns "${APP}/Contents/Resources/AppIcon.icns"
fi

if [[ -d Resources/Shaders ]]; then
  echo "==> bundling Metal shaders"
  rm -rf "${APP}/Contents/Resources/Shaders"
  ditto Resources/Shaders "${APP}/Contents/Resources/Shaders"
  if [[ -f Resources/Shaders/Crystal.metal ]] && xcrun -sdk macosx metal --version >/dev/null 2>&1; then
    echo "==> precompiling Crystal.metallib"
    AIR_TMP="$(mktemp -t crystal.XXXXXX.air)"
    if xcrun -sdk macosx metal -std=metal3.0 -ffast-math -c Resources/Shaders/Crystal.metal -o "${AIR_TMP}" \
      && xcrun -sdk macosx metallib "${AIR_TMP}" -o "${APP}/Contents/Resources/Shaders/Crystal.metallib"; then
      rm -f "${AIR_TMP}"
    else
      rm -f "${AIR_TMP}" "${APP}/Contents/Resources/Shaders/Crystal.metallib"
      echo "==> metallib precompile skipped (will compile at runtime)"
    fi
  fi
fi

if [[ -d Resources/ThirdParty ]]; then
  echo "==> bundling third-party licenses"
  rm -rf "${APP}/Contents/Resources/ThirdParty"
  ditto Resources/ThirdParty "${APP}/Contents/Resources/ThirdParty"
fi

for lproj in Resources/*.lproj; do
  if [[ -d "${lproj}" ]]; then
    name="$(basename "${lproj}")"
    echo "==> bundling localization ${name}"
    rm -rf "${APP}/Contents/Resources/${name}"
    ditto "${lproj}" "${APP}/Contents/Resources/${name}"
  fi
done

# transcribe.cpp ships as a dynamic framework; bundle it.
FRAMEWORK_SRC=".build/artifacts/transcribe-cpp-swift/CTranscribe/TranscribeCpp.xcframework/macos-arm64_x86_64/CTranscribe.framework"
if [[ -d "${FRAMEWORK_SRC}" ]]; then
  echo "==> bundling CTranscribe.framework"
  ditto "${FRAMEWORK_SRC}" "${APP}/Contents/Frameworks/CTranscribe.framework"
fi

BIN_PATH="${APP}/Contents/MacOS/${APP_NAME}"
if ! otool -l "${BIN_PATH}" | grep -q "@executable_path/../Frameworks"; then
  echo "==> adding Frameworks rpath"
  install_name_tool -add_rpath "@executable_path/../Frameworks" "${BIN_PATH}"
fi

IDENTITY="${RUSPHER_CODESIGN_IDENTITY:-Ruspher Dev}"
if security find-identity -v -p codesigning 2>/dev/null | grep -q "\"${IDENTITY}\""; then
  SIGN_ID="${IDENTITY}"
  echo "==> signing with '${IDENTITY}'"
else
  SIGN_ID="-"
  echo "==> signing ad-hoc (identity '${IDENTITY}' not found)"
fi

# Sign nested code first, then the app. Avoid --deep: it hides signing order
# mistakes and is discouraged by Apple.
if [[ -d "${APP}/Contents/Frameworks/CTranscribe.framework" ]]; then
  codesign --force --sign "${SIGN_ID}" "${APP}/Contents/Frameworks/CTranscribe.framework" >/dev/null
fi
codesign --force --sign "${SIGN_ID}" "${APP}" >/dev/null

echo "==> done: ${APP}"

if [[ "${INSTALL}" -eq 1 ]]; then
  echo "==> installing to /Applications/${APP_NAME}.app"
  pkill -x "${APP_NAME}" 2>/dev/null || true
  rm -rf "/Applications/${APP_NAME}.app"
  ditto "${APP}" "/Applications/${APP_NAME}.app"
  echo "==> installed: /Applications/${APP_NAME}.app"
fi
