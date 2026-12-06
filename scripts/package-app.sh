#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIGURATION="release"
OUTPUT_PATH="$ROOT_DIR/.build/Poptrans.app"
PREBUILT_BINARY=""

usage() {
  cat <<'EOF'
Usage: ./scripts/package-app.sh [options]

Builds Poptrans and assembles a clean, self-contained macOS .app bundle.

Options:
  --configuration <release|debug>  Swift build configuration (default: release)
  --binary <path>                  Use a prebuilt executable instead of invoking swift build
  --output <path>                  Output .app path (default: .build/Poptrans.app)
  -h, --help                       Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --configuration)
      CONFIGURATION="${2:-}"
      shift 2
      ;;
    --binary)
      PREBUILT_BINARY="${2:-}"
      shift 2
      ;;
    --output)
      OUTPUT_PATH="${2:-}"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "error: unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

if [[ -z "$PREBUILT_BINARY" && "$CONFIGURATION" != "release" && "$CONFIGURATION" != "debug" ]]; then
  echo "error: --configuration must be 'release' or 'debug' (got '$CONFIGURATION')" >&2
  exit 1
fi

if [[ -z "$OUTPUT_PATH" ]]; then
  echo "error: --output path must not be empty" >&2
  exit 1
fi

INFO_PLIST_SRC="$ROOT_DIR/Resources/Info.plist"
ICON_GENERATOR="$ROOT_DIR/scripts/generate-icon.swift"

if [[ ! -f "$INFO_PLIST_SRC" ]]; then
  echo "error: missing $INFO_PLIST_SRC" >&2
  exit 1
fi

plutil -lint "$INFO_PLIST_SRC" >/dev/null

cd "$ROOT_DIR"

if [[ -n "$PREBUILT_BINARY" ]]; then
  BINARY_PATH="$PREBUILT_BINARY"
else
  echo "==> Building Poptrans ($CONFIGURATION)..."
  swift build -c "$CONFIGURATION" --build-system native --product Poptrans

  BIN_DIR="$(swift build -c "$CONFIGURATION" --build-system native --show-bin-path)"
  BINARY_PATH="$BIN_DIR/Poptrans"
fi

if [[ ! -x "$BINARY_PATH" ]]; then
  echo "error: executable binary not found at $BINARY_PATH" >&2
  exit 1
fi

STAGING_DIR="$(mktemp -d "${TMPDIR:-/tmp}/poptrans-package.XXXXXX")"
trap 'rm -rf "$STAGING_DIR"' EXIT

STAGED_APP="$STAGING_DIR/Poptrans.app"
mkdir -p "$STAGED_APP/Contents/MacOS" "$STAGED_APP/Contents/Resources"

cp "$INFO_PLIST_SRC" "$STAGED_APP/Contents/Info.plist"
printf 'APPL????' > "$STAGED_APP/Contents/PkgInfo"
cp "$BINARY_PATH" "$STAGED_APP/Contents/MacOS/Poptrans"
chmod 755 "$STAGED_APP/Contents/MacOS/Poptrans"

echo "==> Generating Logo 2 AppIcon.icns..."
swift "$ICON_GENERATOR" "$STAGED_APP/Contents/Resources/AppIcon.icns"

# Strip any quarantine or Finder metadata before moving into place
xattr -cr "$STAGED_APP" 2>/dev/null || true

mkdir -p "$(dirname "$OUTPUT_PATH")"
rm -rf "$OUTPUT_PATH"
mv "$STAGED_APP" "$OUTPUT_PATH"

echo "==> Packaged $OUTPUT_PATH"
