# Cloud Translation with Local Fallback

Prefer Google Cloud Translation and switch to Apple Translation when the cloud allowance is insufficient or Google is unavailable. This preserves the existing translation experience and allows continued translation without cloud API charges. A local allowance reduces the risk of additional charges, but the Google Cloud billing account remains the authority on actual charges.

## Considered Options

- Rotate Google accounts or projects to combine free allowances. Google Cloud [terms](https://cloud.google.com/terms) restrict such use to avoid fees or usage limits.
- Use only Apple Translation. This removes cloud usage fees but changes the existing translation experience for every request.

## Consequences

- Use a default allowance of 480,000 source characters per billing month. Allow a user-defined limit from zero to 500,000.
- Apply the same routing rules to the Trigger Badge and Retry. Check the Translation Cache first. Reserve the full source character count before one Google request. On any Google translation failure, try Apple once. Cancellation stops the request. The Settings connection test checks Google alone and uses the same allowance.
- Show the first successful Apple fallback due to insufficient characters or exhausted allowance in the Translation Card each billing month. Persist this notice with the usage record. Keep exhausted status visible in Settings. An oversized Selection can leave characters for a smaller Selection.
- Retain engine attribution in the session-only Translation Cache. If neither engine can translate, show both failure reasons and provide a Settings action.
- Retain macOS 14 support. On that version, Google operates within the allowance and Local Fallback is unavailable.

See the [feature design](../design/cloud-translation-with-local-fallback.md) for behavior and acceptance criteria.
