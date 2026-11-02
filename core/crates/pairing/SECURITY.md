# Zynko Pairing Protocol — Security Review

Scope: `core/crates/pairing` (C05). Reviewed against the technical documentation Part 6.2
(six-digit-PIN pairing, token handover, pinned certificate fingerprint) on 2026-10-28.

## Protocol summary

1. Hub sends `PairingHello { hub_id }`.
2. Camera starts SPAKE2 as role B with the six-digit PIN as password and the identities
   `(hub_id, camera_id)`, replies `PairingWelcome { camera_id, share }`, and applies the
   pairing lockout policy (`lock.rs`) before accepting the hello.
3. Hub starts SPAKE2 as role A with the same PIN/identities, finishes with the camera
   share, and returns `(PairingShare { share }, PairingConfirm)` in one step.
4. Camera finishes SPAKE2, verifies the hub's HMAC confirm, and returns its own confirm
   plus `PairingFinish { nonce, ciphertext }` — the token and certificate fingerprint
   encrypted with ChaCha20-Poly1305.
5. Hub verifies the camera confirm and decrypts the payload.

## Key schedule

- SPAKE2 (curve25519/ed25519 group, `spake2` 0.4) yields a shared secret that is never
  sent on the wire. The PIN itself is used only locally and never serialized.
- HKDF-SHA256: salt = SHA-256 transcript (length-prefixed `hub_id`,
  `camera_id`, `camera_share`, `hub_share`), IKM = SPAKE2 secret,
  info = `zynko-pairing-v1` → 64 bytes → `k_confirm` (32) + `k_encrypt` (32).
- Confirm tags: HMAC-SHA256(`k_confirm`, label ∥ transcript) with distinct labels for
  hub and camera, verified with constant-time comparison (`Mac::verify_slice`).
- Payload encryption: ChaCha20-Poly1305, random 96-bit nonce per message,
  AAD = full transcript hash. Secret keys are held in `zeroize::Zeroizing` wrappers.

## Threats addressed

| Threat | Mitigation |
| --- | --- |
| Passive eavesdropper recovers PIN or token | PIN never leaves SPAKE2; token only inside AEAD ciphertext bound to the transcript |
| Active MITM during pairing | SPAKE2 resistance to passive/active attack; both sides confirm over the transcript, so a MITM cannot agree on keys with both parties |
| Brute-forcing the 6-digit PIN | Five failed confirmations lock pairing for 60 seconds (`PairingLock`, Part 6.2) |
| Token replay after unpair | `TokenLedger::revoke` invalidates the token; validity is checked against the ledger, not the token contents |
| Attacker substitutes its camera identity | Hub receives and pins the camera certificate fingerprint (`PinnedIdentity`, constant-time compare); later TLS sessions must present a matching certificate (C06 enforces this on the wss handshake) |
| Secrets retained in memory/logs | `Zeroizing` for derived keys and SPAKE2 secret; serialized pairing messages contain only ciphertext (covered by `ciphertext_never_contains_token_or_fingerprint_plaintext` and `wrong_pin_fails_confirmation_without_leaking_pin` tests) |
| Out-of-order/aborted sessions | Explicit stage machines (`CameraStage`/`HubStage`) reject unexpected messages with protocol errors and reset cleanly |

## Known limitations / follow-ups

- The PIN is six digits and is displayed on the camera screen; an attacker who can read
  the screen or who is on the LAN during the exact pairing window could complete
  pairing. The 60-second lockout bounds online guessing; this matches the product
  design in Part 6.2.
- The pairing exchange is expected to run over the unauthenticated wss bootstrap channel
  per the documentation; message-layer cryptography above makes the exchange safe even
  if that channel is intercepted. Certificate pinning of the subsequent wss connection is
  C06's responsibility and is what binds the long-term connection to this pairing.
- `MemorySecureStore` is for tests/embedded targets only. Production targets must use
  the platform store: Keychain (iOS/macOS), Keystore/EncryptedSharedPreferences
  (Android), DPAPI/keyring (Windows/Linux) — wired up with the mobile FFI slices;
  `desktop::KeyringStore` (feature `desktop-store`) covers desktop OS keyrings.
- Session resumption, token rotation cadence and camera-side unpair UX are specified
  later (H01/M22) and must keep the ledger + secure-store interfaces from this crate.
