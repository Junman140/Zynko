# zynko_shared

Shared Dart primitives consumed by the camera app and control hub.

The package currently provides:

- `ContentAddressedAssetStore` for SHA-256 validated immutable files.
- `ZynkoResult<T>` and `ZynkoFailure` for expected service failures.
- `DiagnosticsService` and `ZynkoLogger` for bounded structured event capture.

Asset store callers select their existing application directory and file
extension. The store validates the hash before reading and verifies bytes after
reading; it never puts the source payload into diagnostics. Diagnostic fields
with secret-like keys (including tokens, PINs, fingerprints, credentials, and
authorization values) are redacted before buffering or logging.
