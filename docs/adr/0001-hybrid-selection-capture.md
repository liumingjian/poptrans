# Hybrid Selection Capture with Mouse-Up Transient Clipboard Fallback

We read selected text using macOS Accessibility (`AXSelectedText`) first, and only when that returns nothing on a mouse drag (> 5px), double-click, or triple-click do we silently back up the pasteboard, send `⌘C`, read the text, and restore the pasteboard tagged with `org.nspasteboard.TransientType` and `org.nspasteboard.ConcealedType`.

## Considered Options

- **Accessibility-only**: Zero clipboard interaction, but fails silently on the user's primary editors (VS Code, Antigravity/Electron, Sublime Text) where `AXSelectedText` is often unavailable or incomplete.
- **Blind Trigger Badge + copy on badge click**: Avoids touching the pasteboard on mouse-up, but causes false-positive badges whenever dragging scrollbars, resizing panes, or dragging empty canvas.
- **Global hotkey fallback for non-AX apps**: Zero false positives, but breaks the single-click floating-badge workflow across editors.

## Consequences

- Editors with empty-selection line copy enabled (such as VS Code's `editor.emptySelectionClipboard`) can occasionally copy a line on accidental tiny drags; we mitigate this with drag-distance thresholds and noise filters (length, URL, numeric guards).
- Tagging restored clipboard entries as transient/concealed prevents polluting third-party clipboard managers (Raycast, Alfred, Paste).
