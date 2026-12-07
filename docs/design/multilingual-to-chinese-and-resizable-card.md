# Multi-Language Translation to Simplified Chinese and Resizable Translation Card

## Objective

Extend Poptrans so any non-Chinese **Selection** translates cleanly to Simplified Chinese across both Google Cloud Translation (130+ languages) and Apple Translation (on-device languages supported by macOS), while preserving Chinese-to-English translation and the zero-chrome automatic interaction model. In parallel, let users freely resize an open **Translation Card** from any edge or corner when reading longer text.

## Translation Direction and Source Language Detection

Preserve bidirectional automatic routing with no manual source or target language selectors:

- **Chinese (Simplified and Traditional)** routes to English (`en`).
- **Any other language** routes to Simplified Chinese (`zh-CN` on Google, `zh-Hans` on Apple). Target Chinese is fixed to Simplified Chinese.

Use a layered, deterministic detector in `PoptransCore` combining Unicode script signals with `NaturalLanguage.NLLanguageRecognizer`:

1. **Kana / non-Chinese East Asian scripts**: Selections containing Japanese Hiragana or Katakana route to Simplified Chinese, except when clearly an isolated quote inside Chinese-dominant prose. Hangul-bearing Korean selections naturally have non-CJK letters and route to Simplified Chinese (and Hanja-heavy Korean with Hangul or high-confidence `.korean` also routes to Simplified Chinese).
2. **CJK-dominant (> 50% CJK ideographs) without Kana**: Query `NLLanguageRecognizer` constrained to CJK/supported languages. If Japanese is identified with high confidence (covering common pure-Kanji terms such as `東京都渋谷区`, `経済産業省`, `新幹線`), route to Simplified Chinese; otherwise treat as Chinese (including Traditional Chinese such as `繁體中文介面設定`, and Chinese sentences containing English identifiers such as `今天学习了 Swift 的 async/await 并发模型`) and route to English.
3. **All other text (≤ 50% CJK ideographs)**: Route to Simplified Chinese (covers English, European languages, Cyrillic, Arabic, Thai, Vietnamese, and English-heavy code/technical snippets such as `URLSession timeoutIntervalForRequest 中文`).
4. **Inherent short homograph ambiguity**: Under automatic-only UX, isolated 2-character Kanji/Hanzi homographs (e.g., `手紙`) remain Chinese-by-default unless selected with surrounding context.

## Dual-Engine Behavior and Apple Local Model Management

### Google Cloud Translation

- Continue omitting `source` in the Google Cloud Translation API v2 request payload so Google auto-detects across 130+ languages and translates to `target` (`zh-CN` or `en`).
- Decode `detectedSourceLanguage` from `data.translations[0]` and attach it to `TranslationResult`.
- Keep existing Unicode code-point allowance accounting, billing-month boundaries, fallback notice cadence, and Google-only connectivity test unchanged.

### Apple Local Translation

- Upgrade `LocalTranslationEngine` and `AppleTranslationEngine` from hardcoded `en ↔ zh-Hans` to support any macOS-supported non-Chinese **Source Language** translating to `zh-Hans`, alongside `zh-Hans → en`.
- Before translating locally toward `zh-Hans`, resolve a concrete candidate **Source Language** using script cues plus `NLLanguageRecognizer` constrained to Apple's supported languages (and unconstrained check when distinguishing unsupported scripts/languages such as Greek or Swedish):
  1. Never emit `zh-Hans → zh-Hans` (or `zh-Hant → zh-Hans`, which Apple marks `unsupported`). If a `.zhCN`-routed mixed selection scores Chinese first, select the strongest non-Chinese candidate (or `en` when Latin text is present).
  2. **Short Latin safeguard**: When the top candidate is an uninstalled Latin-script language with low confidence (e.g., short English words like `"cat"` or `"menu"` scoring `tr` or `id`), fall back to `en → zh-Hans` if English is installed.
  3. **Supported but not installed**: When a supported source language (e.g., Japanese, French, Korean) is clearly identified and `LanguageAvailability().status(from: source, to: zhHans)` is `.supported`, do not trigger a download prompt over the active app; fail local fallback with a language-specific message (e.g., `Apple 本地翻译尚未下载日语模型，请在设置中下载。`) and keep the card's `设置…` action.
  4. **Unsupported by Apple**: When the identified source language is not supported by Apple Translation (e.g., Greek, Swedish), fail local fallback with a language-specific unsupported message (e.g., `Apple 本地翻译暂不支持希腊语，请检查 Google API Key 或额度设置。`) instead of feeding the text to `en → zh-Hans`.
- Use the same pre-checked explicit `source: Locale.Language` on both macOS 15 (`TranslationSession.Configuration(source:target:)`) and macOS 26+ (`TranslationSession(installedSource:target:)`).
- Keep macOS 14 behavior intact: Apple Translation stays unavailable, and Google handles all languages within the configured allowance.

### Settings and Onboarding

- Keep the top of the **Apple 本地翻译** section focused on the core pair (`英语 → 简体中文`, `简体中文 → 英语`) and its one-click download button (`下载英语和简体中文`).
- Keep `shouldShowOnboardingOnLaunch()` gated on core `en ↔ zh-Hans` readiness (plus Accessibility and Input Monitoring permissions), so users are never forced to download all offline language models on first run.
- Add a collapsible disclosure section below the core pair: **更多离线语言（译为简体中文）**.
  - Collapsed header displays how many additional offline languages are already installed (e.g., `已下载 2 / 17`).
  - Deduplicate `en` / `en-GB` (covered by the core pair) and omit unsupported targets (`zh`, `zh-TW`), listing the remaining macOS-supported languages (`→ zh-Hans`) with localized Chinese names, live status (`已下载` / `未下载`), and per-language `下载` action.
  - Serialize system download prompts (disable other download buttons while one `prepareTranslation()` sheet is active) and refresh statuses upon completion.

## Translation Card Source Labels and Cache

- Replace hardcoded `EN → 中文` / `中文 → EN` labels with localized Chinese language names:
  - **Loading / Error (before engine detection)**: `自动 → 中文` for `.zhCN`, `中文 → 英文` for `.en` (loading text: `正在翻译（自动 → 中文）…` / `正在翻译（中文 → 英文）…`).
  - **Translated result**: Format `<Source Language Chinese name> → 中文` for `.zhCN` (e.g., `英语 → 中文`, `日语 → 中文`, `法语 → 中文`, `俄语 → 中文`) and `中文 → 英文` for `.en`.
  - **Fallback edge case**: If the engine does not return a source language, cannot format a localized name, or returns Simplified Chinese (`zh` / `zh-CN` / `zh-Hans`) while the target is `.zhCN`, display `自动 → 中文` rather than `中文 → 中文`.
- Store the resolved **Source Language** (normalized BCP-47 / language code) on `TranslationResult` so session-only **Translation Cache** hits retain both the exact engine attribution (`Google 翻译 · 缓存` / `Apple 本地翻译 · 缓存`) and the source language badge (`日语 → 中文`).

## Translation Card Free Resizing

Enable free edge and corner resizing on the floating **Translation Card** without adding card dragging/repositioning:

- **Resize handles and cursors**: All 4 edges (top, bottom, left, right) and all 4 corners support drag-resizing along standard macOS resize semantics (dragging a side/corner pins the opposite side/corner). Hovering over an edge or corner shows the corresponding macOS resize cursor without interfering with text selection, scrolling, or button clicks inside the card.
- **Borderless panel hit testing**: Because the card renders inside a shadow-padded transparent `NSPanel` (`44pt` shadow inset), resize hit zones straddle the visible card border (narrow inner + outer strip, keeping content padding and controls unobstructed). `FloatingPanelController.containsScreenPoint(_:)` includes the outer resize strip so initiating a drag on the border never triggers `.outsideClick` dismissal, and releasing the mouse after shrinking never triggers a new Selection Capture.
- **Ephemeral per-card lifecycle**: Manual size applies only to the currently open card. Dismissing the card or triggering a new Selection resets back to default auto-fit sizing (`352pt` width, content-fitted height up to `360pt`). While the same card remains open, toggling `展开原文` / `收起`, transitioning `.loading → .translated`, or clicking `重试` preserves the user's manually resized dimensions.
- **Bounds and clamping**:
  - Minimum card body size: `260 × 120` pt (ensuring error banner, retry/settings actions, engine footer, and copy chip never clip or collide).
  - Maximum card body size: bounded by the active display's `visibleFrame` (minus screen padding), lifting the default `360pt` height cap during manual resize and preventing edges from leaving the screen.
- **Internal space allocation**:
  - Original and translated text reflow continuously to the live card width.
  - Extra vertical height goes primarily to the translation scroll area.
  - The source band stays collapsed to 3 lines by default with the `展开原文` toggle; when expanded on a resized card, its scroll cap grows proportionally to `max(148pt, cardHeight * 0.40)` so the source band never crowds out the translation.
- **Directional pointer arrow**: Keep the directional pointer visible on the card's anchored side (`above` or `below`), dynamically recomputing and clamping `arrowOffsetX` to `anchor.midX - frame.minX` within edge insets as the card resizes horizontally.

## Platform Support

- **macOS 14**: Google Cloud Translation supports all 130+ languages to Simplified Chinese and Chinese to English; Apple Translation remains unavailable; resizable Translation Card works identically.
- **macOS 15**: Full Google + Apple multi-language support via SwiftUI `.translationTask(TranslationSession.Configuration(source:target:))` with pre-flight `LanguageAvailability` checks.
- **macOS 26+**: Full Google + Apple multi-language support via non-downloading `TranslationSession(installedSource:target:)`.

## Implementation Shape

- `PoptransCore/TranslationDirectionDetector.swift`: Add script-aware + `NLLanguageRecognizer` layered direction detection and a reusable on-device **Source Language** identifier for Apple local fallback.
- `PoptransCore/Models.swift`: Extend `TranslationResult` with optional `detectedSourceLanguage: String?` (normalized code) and localized Chinese badge formatting helpers; extend `TranslationError` with language-aware local missing-model and unsupported-language cases (carrying localized language name or code).
- `PoptransCore/GoogleTranslationClient.swift`: Decode `detectedSourceLanguage` from Google v2 response JSON and propagate into `TranslationResult`.
- `PoptransCore/LocalTranslationEngine.swift` & `Sources/Poptrans/AppleTranslationEngine.swift`: Generalize readiness and translation interfaces from fixed `en ↔ zh-Hans` to support `en ↔ zh-Hans` core readiness plus dynamic per-language `source → zh-Hans` availability and translation; guard against low-confidence short Latin misclassifications and same-language pairs.
- `Sources/Poptrans/AppleTranslationSettingsView.swift`: Keep core `英语 ↔ 简体中文` controls at top and add the collapsible **更多离线语言（译为简体中文）** management list.
- `Sources/PoptransCore/CardResizeGeometry.swift` (or pure geometry helper in `PoptransCore`): Pure, unit-testable math for edge/corner drag deltas, min/max clamping against `visibleFrame`, opposite-edge pinning, and pointer `arrowOffsetX` recalculation.
- `Sources/Poptrans/FloatingPanelController.swift` & `Sources/Poptrans/TranslationCardView.swift`: Wire custom border/corner cursor + drag tracking over the visible card frame, preserve manual size across in-card state updates, reflow text dynamically, and scale expanded source height proportionally.

## Acceptance Criteria

### Automated Tests (`PoptransCoreTests`)

1. **Direction detection**:
   - Simplified Chinese (`你好，世界！`), Traditional Chinese (`繁體中文介面設定`), and Chinese sentences with English identifiers (`今天学习了 Swift 的 async/await 并发模型`) route to `.en`.
   - Kana-bearing Japanese (`日本語の翻訳`, `今日は天気がいい`), high-confidence pure-Kanji Japanese (`東京都渋谷区`, `経済産業省`, `新幹線`), Korean (`안녕하세요`), French, German, Russian, Arabic, Thai, English, and English-heavy code (`URLSession timeoutIntervalForRequest 中文`) route to `.zhCN`.
2. **Google client & cache**:
   - `GoogleTranslationClient` decodes `detectedSourceLanguage` into `TranslationResult` while keeping request payload unchanged (`source` omitted, `target` = `zh-CN` / `en`).
   - Badge formatting renders `日语 → 中文`, `法语 → 中文`, `英语 → 中文`, `中文 → 英文`, and falls back to `自动 → 中文` when source is absent or matches `zh-CN` on `.zhCN`.
   - `TranslationCache` preserves `detectedSourceLanguage` and engine attribution on cache hits.
3. **Local source identification & fallback routing**:
   - Clearly identified non-English installed language (e.g., `ja → zh-Hans`) translates locally when Google fails or allowance is zero/exhausted.
   - Supported-but-uninstalled language (e.g., `fr`) surfaces a French-specific missing-model error without invoking `en → zh-Hans`.
   - Unsupported language (e.g., `el` / Greek) surfaces a Greek-specific unsupported-language error without invoking `en → zh-Hans`.
   - Low-confidence uninstalled Latin guess on short English words (`"cat"`, `"menu"`) falls back to `en → zh-Hans` when English is installed; mixed `.zhCN` text never invokes `zh-Hans → zh-Hans`.
   - Onboarding readiness (`shouldShowOnboardingOnLaunch()`) stays satisfied once `en ↔ zh-Hans` and both desktop permissions are ready, even when additional offline languages are not downloaded.
4. **Card resize geometry**:
   - Dragging each of the 4 edges and 4 corners pins the opposite edge/corner, enforces minimum `260×120`, clamps strictly inside `visibleFrame`, allows exceeding default `360pt` height, and keeps `arrowOffsetX` clamped to `anchor.midX - frame.minX`.
   - Expanded source cap follows `max(148, cardHeight * 0.40)`.

### Manual On-Device Acceptance

1. With Google API Key configured, select Japanese (`日本語の翻訳`, `東京都渋谷区`), Korean, French, German, Russian, Traditional Chinese (`繁體中文介面設定`), and Simplified Chinese; verify accurate translations and localized Chinese source badges.
2. In Settings, expand **更多离线语言（译为简体中文）**, download Japanese, set Google allowance to `0`, disconnect from the network, and verify offline Japanese → Chinese translation with `Apple 本地翻译` and `日语 → 中文`.
3. Offline, select French (not downloaded) and verify the card shows the French-specific missing-model error with `设置…`; select Greek (unsupported by Apple) and verify the unsupported-language error; select `"cat"` and verify offline `en → zh-Hans` still succeeds.
4. Open a Translation Card on a long paragraph, drag all 4 edges and 4 corners to resize wider and taller beyond `360pt`, verify smooth text reflow, expanded source proportionality, live pointer alignment, partial text selection, and zero accidental dismissal on edge click; toggle `展开原文` / `收起` and verify manual size persists; dismiss and translate a single word to verify reset to compact auto-fit size.
