#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

CLT_FW="/Library/Developer/CommandLineTools/Library/Developer/Frameworks"
CLT_LIB="/Library/Developer/CommandLineTools/Library/Developer/usr/lib"

exec swift test --build-system native --disable-xctest \
  -Xswiftc -F -Xswiftc "$CLT_FW" \
  -Xlinker -F -Xlinker "$CLT_FW" -Xlinker -rpath -Xlinker "$CLT_FW" \
  -Xlinker -L -Xlinker "$CLT_LIB" -Xlinker -rpath -Xlinker "$CLT_LIB" \
  "$@"
