# Poptrans

A lightweight macOS menu-bar utility that translates selected text across desktop applications via a floating trigger.

## Language

**Selection**:
Text highlighted by the user inside an active desktop application window via mouse drag, double-click, or triple-click.
_Avoid_: Highlight, snippet, query

**Selection Capture**:
The process of reading a **Selection** from the active application—preferring system accessibility lookup and falling back to a transient clipboard copy-and-restore when the application does not expose selected text directly.
_Avoid_: Scraping, grabbing, hooking

**Trigger Badge**:
The small floating logo icon with a directional pointer that appears near a **Selection** so the user can initiate translation with one click.
_Avoid_: Popover button, floating icon, FAB

**Dismissal Event**:
Any input or idle timeout (keypress, scroll, outside click, window switch, or 3.5 seconds of inactivity) that immediately hides an unclicked **Trigger Badge**.
_Avoid_: Cancel, blur, hide trigger

**Translation Card**:
The minimalist floating reading panel anchored to a **Selection** with a directional pointer, displaying the original text alongside its translation, supporting per-card edge and corner resizing, one-click copy, and automatic dismissal.
_Avoid_: Popup, modal, dialog, tooltip

**Exclusion List**:
The set of desktop applications (identified by application identity, pre-populated with standalone terminals) where Poptrans ignores every **Selection** and never shows a **Trigger Badge**.
_Avoid_: Blacklist, blocklist, ignore list

**Translation Direction**:
The automatically chosen target language for a **Selection**: English when the **Selection** is Chinese (Simplified or Traditional), and Simplified Chinese for any other language.
_Avoid_: Language pair, routing rule

**Source Language**:
The language of a **Selection** as identified for on-device routing or reported by the **Translation Engine**, shown on the **Translation Card** and retained in the **Translation Cache**.
_Avoid_: Input locale, origin language, detected code

**Translation Cache**:
An in-memory, session-only store of up to 100 recent **Selection** translations that avoids redundant API calls and persists nothing to disk.
_Avoid_: History, log, database

**Translation Engine**:
A service that translates a **Selection** in its **Translation Direction**. Poptrans supports Google Cloud Translation as the cloud engine and Apple Translation as the local engine.
_Avoid_: Account, API Key

**Cloud Translation Allowance**:
The monthly amount of source text that Poptrans permits the cloud **Translation Engine** to translate.
_Avoid_: Account balance, free words

**Local Fallback**:
The use of the local **Translation Engine** when the cloud **Translation Engine** fails or cannot admit a complete **Selection** under the **Cloud Translation Allowance**. A matching **Translation Cache** result takes priority. Each uncached **Selection** permits one attempt per engine. Cancellation stops the request.
_Avoid_: Account rotation, downgrade
