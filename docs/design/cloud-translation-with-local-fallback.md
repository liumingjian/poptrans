# Cloud Translation with Local Fallback

## Objective

Provide continuous Chinese and English selection translation while limiting cloud usage. Prefer Google Cloud Translation Basic v2 to preserve the current translation experience. Use Apple Translation on the device when Google is unavailable or when a request would exceed the monthly allowance. Keep the existing selection capture, translation direction, and translation card interaction.

## User experience

Use one Google API Key. Add the following controls to the existing translation settings section.

| Control | Behavior |
| --- | --- |
| Google API Key and connection test | Keep the existing secure input and Keychain storage. |
| Monthly cloud allowance | Default to 480,000 characters. Accept integers from 0 to 500,000. A value of 0 disables Google requests. |
| Monthly usage | Show estimated used and remaining characters, a progress bar, and the next reset date in the user's local time zone. |
| Usage calibration (optional) | Start automatically at 0 on first launch and reset monthly; allow optional manual calibration of external billing-account usage in Settings at any time. |
| Apple Translation | Show system support and language availability for Simplified Chinese and English. Offer a language download action when needed. |

Show a short warning at 90% of the configured allowance. When the allowance is exhausted, show `本月 Google 额度已用完，已切换到 Apple 本地翻译`. Show this status in Settings and in the translation card after the first automatic switch in the billing month. Avoid repeated notifications.

Add a quiet engine label to the translation card footer. Use `Google 翻译` or `Apple 本地翻译`. Display `Google 翻译 · 缓存` or `Apple 本地翻译 · 缓存` when the result comes from the Translation Cache. Preserve the existing copy action and dismissal behavior.

## Allowance and usage

- Count Unicode code points in the exact source string in each Google request. Include whitespace, punctuation, and other symbols. Swift's `String.count` counts grapheme clusters and is unsuitable for this purpose.
- Store the current billing period, opening usage, reserved cloud characters, configured allowance, and migration status. Persist the counter without selected text or translations. Continue to keep the API Key in the Keychain.
- Use calendar months in the `America/Los_Angeles` time zone. Check the period before every possible cloud request and when Settings opens. If the period advances, reset usage for the new month. Preserve the configured allowance. Prevent a backwards clock change from resetting usage.
- Serialize cloud admission. Acquire a file lock that all app instances share. Read the current record with the lock held before changing usage, settings, or notice state. Reserve the full request size and persist the reservation before the request leaves the app. A failed persistence operation prevents the cloud request and permits Local Fallback.
- Keep the reservation for HTTP errors, timeouts, cancellations, and uncertain delivery. This conservative estimate can overcount usage, but avoids undercounting potentially billed requests. Cache hits and Apple requests consume zero allowance.
- If the remaining allowance is smaller than the source string, send the entire string to Apple. Do not split the text or send part of it to Google.
- Apply the same admission rules to connection tests and manual retries. An explicit Google connection test reports an exhausted allowance instead of sending an extra request. It reports Google connectivity separately from Apple readiness.
- Changing the allowance or the API Key preserves usage in the current period. Lowering the allowance below current usage disables cloud requests until the next period or an increase within the allowed range.
- Start automatically at 0 on fresh installs (and auto-upgrade legacy unconfirmed records) so users can test API connectivity and translate immediately without manual initialization. Keep an optional calibration control in Settings so users who also consume the same billing account from other tools can adjust prior/external usage for the current period without disturbing local reservations.

The local counter estimates usage from this Mac plus the opening usage entered by the user. Google grants a monthly credit at the billing-account level for eligible NMT translation, so other applications, devices, or projects can consume that credit. Label the counter as an estimate and link to Google Cloud Billing. The 20,000-character default buffer reduces risk, but cannot guarantee zero charges. Google Cloud remains the authority for actual charges.

## Translation routing

Use this order for each selection and retry.

1. Determine the Translation Direction. Return a matching cached result if present, with its original engine attribution.
2. Check Google credentials, configured allowance, current period, and remaining characters. If a requirement fails, go to Apple Translation.
3. Reserve cloud characters and issue one Google request. If successful, cache and display its result. If it fails because of connectivity, timeout, credentials, API limits, or service errors, go to Apple Translation. Treat selection cancellation as termination of the request.
4. If Apple Translation is available and the necessary language models are installed, translate locally once. Cache and display a successful result.
5. If both engines fail, show the specific reason and the relevant corrective action. If the allowance is exhausted, the error must state that fact. If the necessary models are missing, offer to open translation settings. Never issue an extra Google request after Apple fails.

A new selection after a transient cloud failure can attempt Google again if the allowance permits. An exhausted allowance stops repeated cloud requests. A new billing month restores Google priority without user intervention.

## Platform support

Keep macOS 14 as the minimum supported operating system. On macOS 14, show Apple Translation as unavailable and use Google only within the configured allowance. If Google cannot translate, display the reason.

On macOS 15 and later, check language readiness with `LanguageAvailability`. Request model downloads from an explicitly opened settings view using the system download consent UI. Do not prompt for a download over a selection in another application. On macOS 15, use the SwiftUI translation task to obtain a session. On macOS 26 and later, the installed-language `TranslationSession` initializer also supports translation outside the settings view. Verify both Chinese-to-English and English-to-Chinese on a supported Mac before release.

Apple processes translation content on the device. After the required languages are installed, the translation should work without an Internet connection. The local engine needs neither a Google account nor an API Key.

## Implementation shape

- Keep `GoogleTranslationClient` responsible for the Google HTTP request and error mapping. Distinguish quota errors from authentication errors.
- Add a local engine adapter around Apple Translation. Keep OS availability and language preparation in the app integration layer.
- Use a translation router to apply the cache, cloud allowance, and fallback policy. Use the same allowance store for translation and connection tests.
- Extend `TranslationResult` with engine attribution and expose the result in the existing translation card. Maintain the current session-only cache and its 100-entry limit.
- Keep the existing coordinator responsible for presentation, selection generations, and cancellation. Ignore results from superseded selections and do not start a fallback for a cancelled request.
- Update onboarding so an available local engine can satisfy translation setup without a Google API Key. Continue to require Accessibility and Input Monitoring permissions.

## Acceptance criteria

1. With a configured Key and sufficient allowance, an English or Chinese selection returns a Google result and consumes its source code-point count.
2. With 100 characters remaining, a 101-code-point request sends no Google request and returns an Apple result if the models are ready. A 100-code-point request is admitted.
3. A cloud timeout or invalid Key uses Apple without a second cloud request. A cancelled request does not start Apple and cannot replace a later selection's result.
4. A cached translation, local translation, disconnected cloud admission, or failed reservation sends no Google request. A connectivity test and manual retry cannot bypass the allowance.
5. The counter persists across app restarts. Concurrent admissions cannot exceed the allowance. Changing the Key or allowance cannot reset the counter. Test month boundaries and daylight saving time in Pacific Time.
6. New installations and legacy unconfirmed records start counting from 0 automatically without blocking cloud requests; optional manual calibration updates the current period's estimate reversibly and resets on the next billing month. Unreadable usage data prevents new cloud requests until the user resolves the issue.
7. An allowance of 0 allows local translation without cloud requests. On macOS 14, exhausted allowance produces a clear error with no unguarded cloud request.
8. On macOS 15 and later, the user can download the two language models in Settings. With the models installed, disconnect from the network and verify successful translation in both directions.
9. The translation card shows the engine used. The warning and exhausted status reflect the current period and configured allowance. Changing the allowance updates the display.
10. Preserve existing smoke tests for selection capture, dismissal, clipboard restoration, cache behavior, permissions, and exclusion list.

## References

- [Cloud Translation pricing](https://cloud.google.com/products/translate/pricing)
- [Google Cloud Free Tier](https://docs.cloud.google.com/free/docs/free-cloud-features)
- [Cloud Billing pricing tiers and calendar boundaries](https://docs.cloud.google.com/billing/docs/how-to/pricing-table)
- [Cloud Translation quotas and limits](https://docs.cloud.google.com/translate/quotas)
- [Apple TranslationSession](https://developer.apple.com/documentation/translation/translationsession)
- [Apple language preparation](https://developer.apple.com/documentation/translation/translating-text-within-your-app)

### Apple Translation integration and manual acceptance

The application uses Apple's language availability API on macOS 15 and newer. Settings shows readiness in both directions. Only an explicit download action in Settings calls `prepareTranslation()`. On macOS 26 and newer, the installed-language session cannot request downloads. On macOS 15, the attached Translation Card uses `translationTask` and checks the language pair immediately before translation. If the system removes a model between the check and translation, Apple's macOS 15 public API can still present a download prompt.

To verify this integration on a supported Mac:

1. Open Settings and click **下载英语和简体中文**. Accept the system download prompt.
2. Wait for both directions to display **已下载**.
3. Set the Cloud Translation Allowance to zero. Note the current usage.
4. Disconnect from the network.
5. Select an English sentence and translate it. Select a Chinese sentence and translate it.
6. Check both results for the **Apple 本地翻译** label. Check that cloud usage does not change.
7. Translate either Selection again. Check the cache label and try the copy action.
8. If the models are not installed, check that a Selection shows an error with a Settings action.

Automated coordinator tests cover the adapter boundary. Real system downloads and offline translation require a user-approved manual session. They have not been verified by these tests.

### Full routing and allowance acceptance

The Translation Card displays one automatic allowance fallback notice per billing month when Apple returns a successful result after Google admission rejects an oversized Selection or reports exhaustion. Settings continues to display exhausted status. The notice state persists with the allowance record and resets at the next Pacific billing month. Cache hits retain the Translation Engine label and omit the earlier notice.

The coordinator regression suite uses simulated Google responses, local results, persistent temporary allowance records, and an injected clock. It verifies the exact admission boundary, failed admission, network and service failures, cancellation, cache attribution, Retry, the Google-only connection test, and recovery when the billing month advances.

The following acceptance checks require a user-approved interactive session and remain pending.

- On a supported Mac, prepare the two language models in Settings. Disconnect the network and verify translation in both directions.
- Exercise an oversized Selection and an exhausted positive allowance. Verify the distinct first notice, engine attribution, and ongoing Settings status.
- Test missing-model recovery through the Settings action, followed by a successful local translation.
- With the local signing certificate, record the allowance usage and desktop permission state. Reinstall the signed app. Verify that the usage estimate and permissions persist.
- On macOS 14, verify that an exhausted allowance produces an actionable error.
