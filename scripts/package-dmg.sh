#!/usr/bin/env bash
set -euo pipefail

# Builds a distributable compressed .dmg (Poptrans.app + /Applications symlink) and .sha256 checksum.
# Public .dmg releases default to ad-hoc signing (`-`) so personal local self-signed certificates
# are never leaked into public artifacts. For local development/reinstalls that preserve macOS
# Accessibility permissions across rebuilds (ADR 0003), use `./scripts/install.sh` instead.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INFO_PLIST_SRC="$ROOT_DIR/Resources/Info.plist"
PACKAGE_APP_SCRIPT="$ROOT_DIR/scripts/package-app.sh"

VERSION=""
ARCH="$(uname -m)"
OUTPUT_PATH=""
PREBUILT_APP=""
SIGN_IDENTITY="-"

usage() {
  cat <<'EOF'
Usage: ./scripts/package-dmg.sh [options]

Builds Poptrans (or uses a prebuilt .app), signs it for distribution, and packages
a compressed read-only macOS .dmg with an Applications drag-and-drop symlink plus
a companion .sha256 checksum file.

Options:
  --version <ver>        Version string for filename & volume name (default: Info.plist CFBundleShortVersionString)
  --arch <arch>          Architecture label for filename (default: uname -m, e.g. arm64)
  --app <path>           Use an existing Poptrans.app bundle instead of invoking package-app.sh
  --output <path>        Output .dmg path (default: .build/release/Poptrans-<ver>-<arch>.dmg)
  --sign-identity <id>   Code signing identity (default: '-' ad-hoc; set Developer ID when notarizing)
  -h, --help             Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --version)
      VERSION="${2:-}"
      shift 2
      ;;
    --arch)
      ARCH="${2:-}"
      shift 2
      ;;
    --app)
      PREBUILT_APP="${2:-}"
      shift 2
      ;;
    --output)
      OUTPUT_PATH="${2:-}"
      shift 2
      ;;
    --sign-identity)
      SIGN_IDENTITY="${2:-}"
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

if [[ -z "$VERSION" ]]; then
  if [[ ! -f "$INFO_PLIST_SRC" ]]; then
    echo "error: missing $INFO_PLIST_SRC and no --version provided" >&2
    exit 1
  fi
  VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$INFO_PLIST_SRC")"
fi

if [[ -z "$VERSION" ]]; then
  echo "error: version must not be empty" >&2
  exit 1
fi

if [[ -z "$SIGN_IDENTITY" ]]; then
  echo "error: --sign-identity must not be empty" >&2
  exit 1
fi

if [[ -z "$OUTPUT_PATH" ]]; then
  OUTPUT_PATH="$ROOT_DIR/.build/release/Poptrans-${VERSION}-${ARCH}.dmg"
fi

STAGING_DIR="$(mktemp -d "${TMPDIR:-/tmp}/poptrans-dmg.XXXXXX")"
trap 'rm -rf "$STAGING_DIR"' EXIT

DMG_ROOT="$STAGING_DIR/dmg-root"
mkdir -p "$DMG_ROOT"
STAGED_APP="$DMG_ROOT/Poptrans.app"

if [[ -n "$PREBUILT_APP" ]]; then
  if [[ ! -d "$PREBUILT_APP" ]]; then
    echo "error: prebuilt app bundle not found at $PREBUILT_APP" >&2
    exit 1
  fi
  ditto "$PREBUILT_APP" "$STAGED_APP"
else
  echo "==> Packaging Release Poptrans.app..."
  bash "$PACKAGE_APP_SCRIPT" --configuration release --output "$STAGED_APP"
fi

# Strip quarantine / Finder metadata before signing
xattr -cr "$STAGED_APP" 2>/dev/null || true

echo "==> Signing Poptrans.app for distribution (identity: $SIGN_IDENTITY)..."
if [[ "$SIGN_IDENTITY" == "-" ]]; then
  codesign --force --deep --sign - "$STAGED_APP"
else
  codesign --force --deep --options runtime --timestamp --sign "$SIGN_IDENTITY" "$STAGED_APP"
fi
codesign --verify --deep --strict "$STAGED_APP"

ln -s /Applications "$DMG_ROOT/Applications"

mkdir -p "$(dirname "$OUTPUT_PATH")"
rm -f "$OUTPUT_PATH" "${OUTPUT_PATH}.sha256"

echo "==> Creating compressed disk image $OUTPUT_PATH..."
hdiutil create \
  -volname "Poptrans ${VERSION}" \
  -srcfolder "$DMG_ROOT" \
  -ov \
  -format UDZO \
  -imagekey zlib-level=9 \
  "$OUTPUT_PATH" >/dev/null

OUTPUT_DIR="$(cd "$(dirname "$OUTPUT_PATH")" && pwd)"
OUTPUT_FILE="$(basename "$OUTPUT_PATH")"
(cd "$OUTPUT_DIR" && shasum -a 256 "$OUTPUT_FILE") > "${OUTPUT_DIR}/${OUTPUT_FILE}.sha256"

echo "==> Created ${OUTPUT_DIR}/${OUTPUT_FILE}"
echo "==> Created ${OUTPUT_DIR}/${OUTPUT_FILE}.sha256"
