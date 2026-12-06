#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

DEFAULT_IDENTITY="Poptrans Local Code Sign"
DEST_DIR="/Applications"
IDENTITY_ARG=""
NO_LAUNCH=0

usage() {
  cat <<'EOF'
Usage: ./scripts/install.sh [options]

Builds a release Poptrans.app bundle, signs it with a fixed local Code Signing
certificate from the Login Keychain (per ADR 0003), verifies the signature, and
installs it into /Applications.

Options:
  --dest <dir>         Destination directory (default: /Applications)
  --identity <name>    Code Signing identity name or SHA-1 hash
                       (overrides POPTRANS_SIGN_IDENTITY; default: "Poptrans Local Code Sign")
  --no-launch          Install without launching Poptrans afterward
  -h, --help           Show this help message

Environment:
  POPTRANS_SIGN_IDENTITY   Code Signing certificate common name or SHA-1 hash.
                           Ad-hoc signing ("-") is rejected because macOS TCC
                           invalidates Accessibility permission on every rebuild.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dest)
      DEST_DIR="${2:-}"
      shift 2
      ;;
    --identity)
      IDENTITY_ARG="${2:-}"
      shift 2
      ;;
    --no-launch)
      NO_LAUNCH=1
      shift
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

if [[ -z "$DEST_DIR" ]]; then
  echo "error: --dest must not be empty" >&2
  exit 1
fi

REQUESTED_IDENTITY="${IDENTITY_ARG:-${POPTRANS_SIGN_IDENTITY:-$DEFAULT_IDENTITY}}"

print_cert_guide() {
  cat >&2 <<'EOF'

Why a fixed local certificate is required (ADR 0003):
  macOS TCC binds Accessibility permission to the app's designated code-signing
  requirement. Ad-hoc signing ("-") changes identity on every rebuild and breaks
  Accessibility authorization, so this script never falls back to "-".

One-time certificate creation (takes ~30 seconds):
  1. Open Keychain Access (钥匙串访问)
  2. Menu: Keychain Access → Certificate Assistant → Create a Certificate…
     (钥匙串访问 → 证书助理 → 创建证书…)
  3. Fill in:
       Name:             Poptrans Local Code Sign
       Identity Type:    Self-Signed Root (自签名根证书)
       Certificate Type: Code Signing (代码签名)
  4. Click Create (saved to your Login Keychain), then re-run:
       ./scripts/install.sh
EOF
}

if [[ "$REQUESTED_IDENTITY" == "-" ]]; then
  echo "error: ad-hoc signing (\"-\") is disallowed by ADR 0003." >&2
  print_cert_guide
  exit 1
fi

# Query valid Code Signing identities in user keychains (including Login Keychain).
RAW_IDENTITIES="$(security find-identity -v -p codesigning 2>/dev/null || true)"

MATCHED_IDENTITY=""
AVAILABLE_NAMES=()

while IFS= read -r line; do
  if [[ "$line" =~ ^[[:space:]]*[0-9]+\)[[:space:]]+([0-9A-Fa-f]{40})[[:space:]]+\"([^\"]+)\" ]]; then
    hash="${BASH_REMATCH[1]}"
    name="${BASH_REMATCH[2]}"
    AVAILABLE_NAMES+=("$name ($hash)")

    if [[ "$name" == "$REQUESTED_IDENTITY" ]]; then
      MATCHED_IDENTITY="$hash"
      break
    fi

    req_upper="$(printf '%s' "$REQUESTED_IDENTITY" | tr '[:lower:]' '[:upper:]')"
    hash_upper="$(printf '%s' "$hash" | tr '[:lower:]' '[:upper:]')"
    if [[ "$hash_upper" == "$req_upper" ]]; then
      MATCHED_IDENTITY="$hash"
      break
    fi
  fi
done <<< "$RAW_IDENTITIES"

if [[ -z "$MATCHED_IDENTITY" ]]; then
  echo "error: no valid Code Signing identity matching \"$REQUESTED_IDENTITY\" was found in Keychain." >&2

  if [[ ${#AVAILABLE_NAMES[@]} -gt 0 ]]; then
    echo "" >&2
    echo "Valid Code Signing identities currently available:" >&2
    for entry in "${AVAILABLE_NAMES[@]}"; do
      echo "  - $entry" >&2
    done
    echo "" >&2
    echo "To sign with one of the identities above, run:" >&2
    echo "  POPTRANS_SIGN_IDENTITY=\"<Certificate Name>\" ./scripts/install.sh" >&2
  fi

  print_cert_guide
  exit 1
fi

STAGING_APP="$ROOT_DIR/.build/Poptrans.app"
DEST_APP="${DEST_DIR%/}/Poptrans.app"

"$SCRIPT_DIR/package-app.sh" --configuration release --output "$STAGING_APP"

echo "==> Signing $STAGING_APP with \"$REQUESTED_IDENTITY\" ($MATCHED_IDENTITY)..."
codesign --force --deep --sign "$MATCHED_IDENTITY" "$STAGING_APP"

echo "==> Verifying signature..."
codesign --verify --deep --strict --verbose=2 "$STAGING_APP"

# Gracefully quit any existing Poptrans instance running from the target bundle
TARGET_EXEC="$DEST_APP/Contents/MacOS/Poptrans"
if pgrep -f "$TARGET_EXEC" >/dev/null 2>&1; then
  echo "==> Stopping running Poptrans instance at $DEST_APP..."
  osascript -e 'tell application id "com.liumingjian.poptrans" to quit' >/dev/null 2>&1 || true
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    if ! pgrep -f "$TARGET_EXEC" >/dev/null 2>&1; then
      break
    fi
    sleep 0.2
  done
  if pgrep -f "$TARGET_EXEC" >/dev/null 2>&1; then
    pkill -f "$TARGET_EXEC" >/dev/null 2>&1 || true
    sleep 0.3
  fi
fi

echo "==> Installing to $DEST_APP..."
mkdir -p "$DEST_DIR"
rm -rf "$DEST_APP"
ditto "$STAGING_APP" "$DEST_APP"

codesign --verify --deep --strict "$DEST_APP"

echo "==> Installed signed bundle: $DEST_APP"
codesign -dv --verbose=1 "$DEST_APP" 2>&1 | grep -E '^(Identifier|Authority|Signature|TeamIdentifier)=' || true

if [[ "$NO_LAUNCH" -eq 0 ]]; then
  echo "==> Launching Poptrans..."
  open "$DEST_APP"
fi
