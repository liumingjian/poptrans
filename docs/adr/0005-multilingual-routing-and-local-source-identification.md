# Multi-Language Routing and On-Device Source Identification

Keep bidirectional automatic routing—Chinese (Simplified and Traditional) to English, and any other language to Simplified Chinese—across both Google Cloud Translation and Apple Translation, without adding manual language pickers. Use layered script-plus-`NLLanguageRecognizer` detection for direction routing and explicit on-device **Source Language** identification before invoking Apple Translation.

## Considered Options

- **Keep multi-language on Google Cloud only and leave Apple Translation `en ↔ zh-Hans` only**: Avoids multi-language model management, but breaks ADR 0004's local fallback promise whenever non-English users are offline, without an API key, or out of monthly cloud allowance.
- **Rely solely on CJK ideograph ratio (> 50%)**: Misroutes Kanji-heavy Japanese selections (e.g., `日本語の翻訳`, `東京都渋谷区`, `経済産業省`) to English instead of Simplified Chinese.
- **Rely solely on `NLLanguageRecognizer` for direction routing**: Misclassifies Chinese sentences containing English code identifiers (e.g., `今天学习了 Swift 的 async/await 并发模型` scores `en: 0.51`) as English, breaking existing mixed technical prose.
- **Use Apple's `LanguageAvailability.status(for: text, to:)` for source detection**: Empirical testing on macOS shows `status(for:)` throws `unableToIdentifyLanguage` even on short English phrases like `"Hello world"`, making it unsuitable for word- and phrase-level Selection translation.
- **Route Traditional Chinese (`zh-Hant`) to Simplified Chinese**: Apple Translation reports `zh-TW → zh-Hans` as `unsupported`, which would diverge between cloud and local engines and fail offline; treating both Simplified and Traditional Chinese as Chinese keeps dual-engine behavior uniform.
- **Strict top-1 `NLLanguageRecognizer` for Apple local fallback without Latin fallback**: Empirical testing shows short English words (`"cat"`, `"menu"`) can score higher for uninstalled Latin languages (`tr`, `id`), which would regress offline English word lookup into spurious missing-model errors.

## Consequences

- **Direction routing**: Route Kana-bearing Japanese selections to Simplified Chinese (unless clearly an isolated quote inside Chinese-dominant prose). When CJK ideographs exceed 50% without Kana, route to Simplified Chinese only when `NLLanguageRecognizer` identifies Japanese with high confidence; otherwise treat as Chinese and route to English. Accept inherent ambiguity on isolated 2-character Kanji/Hanzi homographs (e.g., `手紙`) under automatic-only UX.
- **Explicit local source identification**: Resolve a concrete `Locale.Language` before calling `LanguageAvailability.status(from:to:)` and Apple Translation on both macOS 15 and macOS 26+ (where `TranslationSession(installedSource:target:)` requires a non-optional source). Never pass `zh-Hans → zh-Hans`, and never prompt for model downloads during a Selection.
- **Short Latin safeguard**: When local identification yields a low-confidence uninstalled Latin language while `en → zh-Hans` is installed, fall back to `en → zh-Hans`. For clearly identified installed-missing languages, report the specific missing language with a Settings action; for languages Apple does not support, report that directly instead of misrouting through English.
- **Incremental onboarding**: Keep `en ↔ zh-Hans` installed as the local onboarding readiness gate in Settings, and expose the remaining Apple-supported languages (`→ zh-Hans`) inside a collapsible on-demand download list.

See the [feature design](../design/multilingual-to-chinese-and-resizable-card.md) for behavior and acceptance criteria.
