# Cloud Translation with Local Fallback

Prefer Google Cloud Translation and switch to Apple Translation when the cloud allowance is insufficient or Google is unavailable. This preserves the existing translation experience and allows continued translation without cloud API charges. A local allowance reduces the risk of additional charges, but the Google Cloud billing account remains the authority on actual charges.

## Considered Options

- Rotate Google accounts or projects to combine free allowances. Google Cloud [terms](https://cloud.google.com/terms) restrict such use to avoid fees or usage limits.
- Use only Apple Translation. This removes cloud usage fees but changes the existing translation experience for every request.

## Consequences

- Use a default allowance of 480,000 source characters per billing month. Allow a user-defined limit from zero to 500,000.
- Retain macOS 14 support. On that version, Google operates within the allowance and Local Fallback is unavailable.

See the [feature design](../design/cloud-translation-with-local-fallback.md) for behavior and acceptance criteria.
