# Backup Encryption Design

Koma writes indexed `.komabk` files and continues to read the earlier containers and JSON schemas. The file version and the business document schema are independent.

## Current State

- New manual and automatic backup files use container version 2. The ordinary business schema stays v3. New passphrase-encrypted snapshots use business schema v4 and authenticate their sections with PBKDF2-HMAC-SHA-256 and AES-256-GCM.
- Reading a v2 preview opens the index and summary section. An encrypted backup can ask for a passphrase using the public header. Its private preview appears after the summary is authenticated.
- Ordinary source settings continue to filter credential-like values. New passphrase-encrypted backups separately capture committed sensitive configuration from its owning stores.

## Indexed Container v2

The filename extension remains `.komabk`. The format uses three independent [RFC 1952 gzip](https://www.rfc-editor.org/rfc/rfc1952.html) sections.

| Section | Contains | When read |
| --- | --- | --- |
| Summary | Preview counts and stable work/progress IDs for comparison with the current library | On preview, after authentication for encrypted files |
| Data | Original Koma business document fields, plus saved credentials in new encrypted exports | After restore confirmation |
| Attachments | Source package records, custom covers and enhanced covers | After restore confirmation |

The attachment section encodes a JSON object, including when all attachment lists are empty. Some earlier v2 files stored an empty gzip member there. Restore treats that exact member as an empty attachment object after checking the digest or authenticating the encrypted section.

The streaming writer serializes data and attachments in bounded UTF-16 chunks, including individual source packages and covers with large Base64 fields. Each chunk goes directly to gzip to avoid duplicating attachments as full JSON strings in the Ark shared heap. The writer feeds all input before finalizing with an empty buffer and checks the gzip trailer against the input byte count before publishing the backup.

All integers in the index use network byte order. The file begins with a 164-byte index. It contains the original 16-byte `KOMA` header with byte 4 set to 2, a 32-byte salt at offset 16, an 8-byte nonce seed at offset 48 and three contiguous 36-byte entries starting at offset 56. Each entry contains a four-byte stored length followed by a 32-byte SHA-256 digest for an ordinary file. Sections follow the index in table order without gaps or trailing data. Readers bound lengths before allocation and check that their sum matches the file size. The decompressed summary is capped at 8 MiB.

For an encrypted file the digest fields are zero. PBKDF2-HMAC-SHA-256 derives a single 256-bit file key using the 32-byte random salt and 600,000 iterations. Each section uses AES-256-GCM with its own nonce made from the eight-byte random seed and the four-byte section ordinal. The 164-byte index and four-byte ordinal are authenticated as associated data. The stored bytes are ciphertext followed by the 16-byte tag. This binds each section to its file and slot, as required when using [AES-GCM associated data](https://csrc.nist.gov/pubs/sp/800/38/d/final). An ordinary file verifies each section against its digest.

Restore reopens the selected file and verifies the same index. Plain sections are hashed and inflated in blocks. An encrypted section is authenticated before it is inflated in blocks. The restore reader stages individual source packages and covers in the private cache. Before installing them, the recovery checkpoint records the two directories for this restore. Startup recovery rolls back live data from a prepared checkpoint and deletes only those directories. A committed checkpoint preserves the installed assets. The cache is cleaned on completion, failure, or the next launch after an interrupted restore. The authenticated selection holds the derived key until the user closes that preview or completes restore.

## Legacy Encrypted Envelope

The first encrypted format wrapped a schema v4 payload in envelope version 1. With container v1, envelope version 2 compressed the same payload before encryption.

```json
{
  "kind": "koma.backup.encrypted",
  "envelopeVersion": 1,
  "contentSchemaVersion": 4,
  "createdAt": 1760000000000,
  "algorithm": "AES-256-GCM",
  "kdf": {
    "id": "PBKDF2-HMAC-SHA-256",
    "iterations": 600000,
    "salt": "base64url-16-or-32-random-bytes"
  },
  "nonce": "base64url-12-random-bytes",
  "tag": "base64url-16-byte-gcm-tag",
  "aad": {
    "kind": "koma.backup.encrypted",
    "envelopeVersion": 1,
    "contentSchemaVersion": 4,
    "algorithm": "AES-256-GCM",
    "kdfId": "PBKDF2-HMAC-SHA-256"
  },
  "payload": "base64url-ciphertext"
}
```

Rules:

- `payload` is the encrypted canonical JSON bytes for the schema v4 backup document.
- AES-GCM associated data is the canonical UTF-8 JSON encoding of `aad`. Import must rebuild the canonical AAD from parsed metadata and compare it with the serialized field before decrypting.
- `createdAt`, `salt`, `nonce`, `tag`, and `payload` are public envelope metadata. Library rows, reading progress, server URLs, source index URL, source package manifests/bytes, source settings, and reader settings stay inside the encrypted payload.
- `salt` must be unique per export and generated with a CSPRNG. `nonce` must be unique per derived key and generated with a CSPRNG; never reuse a nonce for the same passphrase-derived key.
- `tag` authentication failure is a hard import failure. The app must not write any restored data until the tag verifies and the decrypted schema validates.
- `algorithm` and `kdf.id` are closed allowlists. Unknown values are unsupported, not silently downgraded.
- KDF parameters must be stored in the envelope. Iterations should be calibrated before implementation on target devices, with 600,000 PBKDF2-HMAC-SHA-256 iterations as the initial floor unless device QA proves it unusable. Argon2id may replace PBKDF2 only after a reviewed HarmonyOS-compatible implementation exists and has memory/cancellation behavior covered by tests.

## Passphrase UX

- Export requires entering a passphrase twice in the same flow before writing a file.
- The confirmation field must match exactly. Mismatch blocks export before any backup document is serialized to a picker target.
- The app must explain that Koma cannot recover a lost passphrase. There is no escrow, reset, or cloud recovery.
- Passphrases must contain at least 8 characters.
- Passphrases are never saved in preferences, RDB, backup files, artifacts, logs, crash reports, or analytics.
- The one-time manual passphrase stays in memory for encryption or decryption. Clear mutable buffers where the platform API allows it.
- Import asks for the passphrase only after detecting an encrypted envelope. Wrong passphrase, wrong file, and tampering should share a neutral user-facing failure category so the app does not reveal which part failed.
- The restore confirmation stays separate from decryption. Successful decryption may show a preview, but the user must still explicitly confirm restore before data is written.

## Automatic Backup Passphrase

The automatic-backup section includes a separate passphrase dialog. Enabling encryption or changing the passphrase requires matching entries. The app stores one local Asset Store record accessible after the device's first unlock. The record's presence enables encryption. Removing it turns encryption off for future automatic backups. Existing backups keep their original passphrases.

Foreground and scheduled jobs read this record at execution and recheck it before publication. An unreadable passphrase or a change during encoding cancels publication. The background template remains an ordinary settings snapshot and never includes this passphrase or the sensitive export section. Credential owners are read directly when the scheduled worker creates the encrypted file, and the sensitive section is kept in memory for encryption.

Dedicated automatic names count toward automatic retention. Manually encrypted and renamed local backups remain protected.

## Import Preview Boundary

Unencrypted v1/v2/v3 JSON:

- The current preview behavior remains valid: schema, export time, unencrypted state, and counts can be parsed before restore.

Encrypted envelope v1:

- Before decryption, preview may show only public envelope fields: encrypted backup marker, envelope version, content schema version, export time if present, algorithm id, KDF id, and whether the file shape is parseable.
- Before decryption, preview must not show library item counts, reading progress counts, source package counts, source settings counts, server URLs, source index URL, titles, paths, or any settings derived from the encrypted payload.
- After passphrase entry and successful authentication, the app may build the same safe counts preview from the decrypted schema v4 payload.
- If decryption or authentication fails, no decrypted preview is available and no restore action is enabled.
- After successful authentication, report unsupported backup versions, damaged contents, and failures reading the local data for preview at their respective stages.
- Once the restore checkpoint commits, report the restore as completed. A subsequent reload or cleanup error can qualify that result, while the committed backup remains in place.

## Sensitive Configuration in Encrypted Exports

Creating a new passphrase-encrypted backup, manually or through automatic backup, adds `sensitiveData` inside the authenticated payload. The exporting code reads from the owners of each domain.

- Model and translation profiles include API keys, persisted Codex OAuth tokens, Torii credentials and sidecar credentials.
- Configured Komga, Kavita, WebDAV and OPDS connections include their associated saved credentials. Saved WebDAV sync connection drafts include their address, username and password.
- Tracker accounts include saved access and refresh tokens and Bangumi authorization. In-progress OAuth verifiers are transient.
- Installed source identities include their committed private values and web tokens. Browser cookies are read from saved grants for the installed source's exact authorized origin and known login URLs.

The ordinary document builder, automatic backup template and outer envelope contain no copy of this section. The export holds it in memory until encryption. Secure-store read failures abort the export and expose only a fixed error code. Encrypting a copy of an existing snapshot preserves that snapshot's contents.

This change adds an export domain. The restore path continues to handle its existing fields. System sign-in credentials, device identity, pending OAuth challenges, temporary request data and global browser storage are outside the domain.

## Migration Path

- Read container v1 and v2, earlier `.koma-backup` envelopes and plain JSON business schemas v1/v2/v3. The file picker continues to detect and import Mihon gzip backups.
- Older single-stream files remain readable. Preview streams their content and keeps only fields used for the summary. Current legacy encrypted containers can ask for a passphrase after reading a bounded prefix, then verify the captured prefix and authenticate the ciphertext on decrypt.
- Existing snapshots stay in their original format. Exporting an unchanged copy preserves the original bytes. Creating a new backup uses the indexed container.
- Koma 1.7.0 and other readers limited to container v1 reject newly written v2 files at the header, even when the ordinary document uses the same business schema v3. Restore a v2 file with a build that includes the indexed reader. Keep a pre-upgrade backup when a rollback to a v1-only build is required.

## Foreground and Scheduled Export

The foreground owner captures committed settings and flushes pending reading progress. A low-priority TaskPool job reads the persisted shelf, reading and selected download rows in a deferred RDB snapshot, then prepares attachments and encodes the file. The deferred transaction only covers reads. The worker releases it before processing file attachments and compression. Foreground automatic catch-up defers while the reader is open or entering or leaving it, and checks again when the reader closes. An export already admitted can finish on the worker.

Foreground automatic catch-up persists its start time before admitting the export. It clears the marker after an ordinary success, failure, or admission cancellation. When a previous process left the marker behind, foreground catch-up skips reentry until the configured backup interval has elapsed since that attempt. A scheduled background backup and explicit retry remain available. The marker does not advance the time of the last successful backup or travel in backup data. See issue #466 for the cold-start crash evidence.

Export and preview TaskPool jobs share the portable settings validators and source package snapshot code. Those modules work on saved data without loading ArkUI state. The foreground owner attaches the observable locale reader to `AppStrings`; a worker can load its resource code without loading that state. Cover selection and editing stay with the foreground owner, and legacy metadata checks for listings and retention use the file reader directly.

App-managed public backups reactivate the existing directory grant where supported. Creating a backup checks an existing destination for write access before encoding, while reads of existing backups continue with the retained read grant. Atomic publication opens a unique sibling with create and read/write access before renaming it. Saving to a file explicitly selected in the system picker uses the permission on that file. See issue #471 for the read-only directory observed on device.

The scheduler receives the settings template and reads current business data on its own run. The template carries the download-queue inclusion choice without serializing queue rows or reading history as the UI moves to the background. The scheduled backup checks foreground state before preparing source services and before publication.

## Verification Gates

When changing the backup format or flow, verify the affected boundaries:

- Known-answer tests for KDF, AES-GCM encryption, AES-GCM decryption, AAD binding, and envelope canonicalization.
- Round-trip tests proving encrypted export followed by import restores the same schema payload.
- Wrong-passphrase tests proving authentication fails, no partial plaintext preview is returned, no restore writes occur, and the error is neutral.
- Tamper tests for changed `payload`, `tag`, `nonce`, `salt`, `algorithm`, `kdf`, `contentSchemaVersion`, and `aad`.
- Legacy tests proving v1/v2/v3 unencrypted imports still work and plaintext v3 exports are marked unencrypted.
- Integration checks proving OAuth tokens, cookies and credentials appear only in authenticated encrypted payloads. Verify plaintext outputs, public previews, logs and exceptions omit secret contents and backup passphrases.
- Picker/export tests proving plaintext schema v4 is never written to the destination before encryption succeeds.
- Device performance tests for KDF latency, cancellation behavior, memory pressure, and repeated wrong-passphrase attempts.
