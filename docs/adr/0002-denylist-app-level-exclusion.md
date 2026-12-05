# Denylist Scope at Application Bundle Granularity

Poptrans is enabled globally by default and suppresses triggers using an **Exclusion List** matched by application bundle identifier, pre-populated with standalone terminal apps (Terminal, iTerm2, Ghostty, Warp, Kitty, Alacritty, WezTerm) and editable via one-click toggle in the menu bar. We deliberately do not attempt fragile AX-tree heuristics to distinguish integrated terminals inside editors like VS Code or Antigravity from code buffers.

## Considered Options

- **Allowlist mode**: Eliminates unwanted triggers in unfamiliar apps, but adds ongoing configuration friction whenever the user opens a new reader, browser, or editor—violating the "configure once and forget" goal.
- **Deep AX inspection for integrated terminals**: Could suppress triggers inside VS Code's terminal pane, but relies on brittle Electron/Chromium accessibility internals that frequently break across editor updates.
