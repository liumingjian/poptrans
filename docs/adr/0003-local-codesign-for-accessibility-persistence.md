# Fixed Local Code-Signing Identity for Accessibility Permission Stability

The local build and install script (`scripts/install.sh`) signs `/Applications/Poptrans.app` with a dedicated, stable local self-signed Code Signing certificate in the user's Login Keychain (guiding one-time creation if absent) rather than using ad-hoc signing (`codesign -s -`).

## Considered Options

- **Ad-hoc signing (`-`)**: Requires zero certificate setup, but macOS TCC binds Accessibility permission to the binary's designated code requirement; every rebuild looks like a new app and forces the user to toggle Accessibility permission off and back on in System Settings.
- **Paid Apple Developer ID signing**: Unnecessary cost and notarization overhead for a strictly personal, locally built utility.
