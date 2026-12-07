# Agent Installation Guide — Poptrans

Executable runbook for coding agents (Claude Code, Codex, Antigravity, Cursor) installing [Poptrans](https://github.com/liumingjian/poptrans) on a user's Mac.

Respond in the user's language. Keep Keychain trust and macOS Privacy & Security permissions under human control; pause and guide the user whenever macOS requires interactive authentication.

## 1. Preflight

Run read-only environment checks before mutating `/Applications`:

```bash
sw_vers -productVersion          # require >= 14.0
uname -m                         # require arm64 (Apple Silicon)
swift --version 2>/dev/null || true
security find-identity -p codesigning
```

- Stop and report if the host is not macOS 14.0+ on Apple Silicon (`arm64`).
- Pick the install branch by trigger (ask the user once only when the choice is genuinely ambiguous):
  - **Branch A — Release `.dmg`**: Swift 6+ is unavailable, **or** the user wants the fastest zero-certificate install. Note that public `.dmg` releases use ad-hoc signing (`-`), so future upgrades may require re-toggling Accessibility and Input Monitoring in System Settings.
  - **Branch B — Signed source install (`./scripts/install.sh`)**: Swift 6+ is available and the user wants latest `main` or TCC permission persistence across upgrades (ADR 0003). If a valid `"Poptrans Local Code Sign"` identity already exists under `Valid identities only`, default directly to Branch B.

Completion criterion: macOS >= 14.0 on `arm64` confirmed, and install branch (A or B) chosen.

## 2. Install

### Branch A — Release `.dmg` (zero certificate)

1. Download the latest `Poptrans-*-arm64.dmg` and `.sha256` from `https://github.com/liumingjian/poptrans/releases/latest` into a temporary directory (prefer `gh release download -R liumingjian/poptrans -p 'Poptrans-*-arm64.dmg*'`, fallback to GitHub Releases API + `curl -fL`).
2. Verify checksum in that directory:
   ```bash
   shasum -a 256 -c Poptrans-*-arm64.dmg.sha256
   ```
3. Mount, replace `/Applications/Poptrans.app`, detach, clear quarantine, launch, and clean up:
   ```bash
   MOUNT_DIR="$(mktemp -d)"
   hdiutil attach Poptrans-*-arm64.dmg -nobrowse -readonly -mountpoint "$MOUNT_DIR"
   osascript -e 'tell application id "com.liumingjian.poptrans" to quit' >/dev/null 2>&1 || true
   rm -rf /Applications/Poptrans.app
   ditto "$MOUNT_DIR/Poptrans.app" /Applications/Poptrans.app
   hdiutil detach "$MOUNT_DIR"
   xattr -cr /Applications/Poptrans.app
   open /Applications/Poptrans.app
   ```

### Branch B — Signed source install (`./scripts/install.sh`)

1. Obtain a clean `main` checkout of `https://github.com/liumingjian/poptrans` (reuse an existing checkout if the user has one; if dirty, ask before pulling).
2. Inspect the `security find-identity -p codesigning` output from Preflight (checking both `Matching identities` and `Valid identities only`):
   - **Valid `"Poptrans Local Code Sign"` (or another user-approved valid identity)**: proceed to step 3.
   - **Matching `"Poptrans Local Code Sign"` marked `CSSMERR_TP_NOT_TRUSTED`**: pause and ask the user to open **Keychain Access (`钥匙串访问`)** → Login keychain → double-click **`Poptrans Local Code Sign`** → expand **Trust (`信任`)** → set **Code Signing (`代码签名`)** to **Always Trust (`始终信任`)** → close and authenticate. Re-check `security find-identity -v -p codesigning` after the user confirms.
   - **No matching identity**: pause and ask the user to create a certificate in **Keychain Access (`钥匙串访问`) → Certificate Assistant (`证书助理`) → Create a Certificate… (`创建证书…`)** with Name `Poptrans Local Code Sign`, Identity Type `Self-Signed Root` (`自签名根证书`), Certificate Type `Code Signing` (`代码签名`), and set Code Signing trust to **Always Trust (`始终信任`)**. Re-check `security find-identity -v -p codesigning` after the user confirms.
3. Run the repository install script (it handles `--build-system native` for CLT-only Macs, Release packaging, signing, verification, replacing `/Applications/Poptrans.app`, and launch; run `./scripts/install.sh --help` for flags):
   ```bash
   ./scripts/install.sh
   # If using a different valid certificate name:
   # POPTRANS_SIGN_IDENTITY="<Certificate Name>" ./scripts/install.sh
   ```
   - Always sign source installs with a trusted Keychain identity via `./scripts/install.sh` (switch to Branch A or `./scripts/package-dmg.sh` only when the user explicitly chooses ad-hoc signing; leave `--identity -` unused).
   - If `codesign` opens a macOS Keychain prompt on screen, ask the user to click **Always Allow (`始终允许`)**.

Completion criterion: Branch A or Branch B finishes with exit code `0`.

## 3. Verify

All three checks must pass before reporting success:

```bash
test -d /Applications/Poptrans.app
codesign --verify --deep --strict /Applications/Poptrans.app
pgrep -fl "/Applications/Poptrans.app/Contents/MacOS/Poptrans"
```

Completion criterion: bundle exists at `/Applications/Poptrans.app`, signature verifies cleanly, and a running `Poptrans` PID is reported.

## 4. Human Handoff

Report the installed version/commit, signing mode, and give only the interactive steps the user must finish in macOS:

1. **Permissions**: System Settings → Privacy & Security (`系统设置 → 隐私与安全性`) → enable **Accessibility (`辅助功能`)** and **Input Monitoring (`输入监控`)** for Poptrans (relaunch Poptrans if macOS prompts).
2. **Translation Engine** (in Poptrans Settings):
   - **macOS 15+ (offline, no API key)**: click **Download English and Simplified Chinese (`下载英语和简体中文`)** under Apple Translation; wait until both directions show Downloaded (`已下载`). To translate additional languages offline (such as Japanese, Korean, French, or German), optionally expand **更多离线语言（译为简体中文）** underneath and download them on demand.
   - **Google Cloud Translation v2 (optional; required on macOS 14)**: paste an API Key, click **Save (`保存`)**, then **Test Connection (`测试连接`)**. Monthly allowance starts automatically at `0` and resets on the 1st of each month (Pacific Time).
3. **Quick test**: drag or double-click text in any non-terminal app (7 standalone terminals are excluded by default) and click the floating Trigger Badge.
