# Backup Encryption Design

Koma writes indexed `.komabk` files and continues to read the earlier containers and JSON schemas. The file version and the business document schema are independent.

## Current State

- New manual and automatic backup files use container version 2. Standard snapshots use business schema v3 for plain files and v4 for encrypted files. Selective snapshots use v5. Encrypted files authenticate their sections with PBKDF2-HMAC-SHA-256 and AES-256-GCM.
- Reading a v2 preview opens the index and summary section. An encrypted backup can ask for a passphrase using the public header. Its private preview appears after the summary is authenticated.
- Ordinary source settings continue to filter credential-like values. When enabled, passphrase-encrypted backups separately capture committed sensitive configuration from its owning stores.

## Selective backup and restore

### 第一阶段 · 内容选择

用户从「备份与恢复」进入，按实际目的区分写入范围。

- 修改今后的备份。自动备份开关下的「默认备份内容」显示已保存范围。打开选择页，勾选后点确认才保存。自动备份和后台任务使用这份范围，手动创建也从它开始。自动备份关闭时仍可编辑。没有新偏好时读取原有三个开关，未设置时沿用原默认值。周期、保留份数、目录、云备份和加密独立管理。
- 只备份一次。创建时「本次备份内容」只修改当前草稿。单独带走手选图片可以直接点「导出自定义封面」，预选文件和自定义封面，包含其他书源选图。已有记录导出仍复制原快照。
- 恢复。选择文件并按需解密，再从「本次恢复内容」选择要写入的数据，回到预览并二次确认。单选自定义封面时，预览和确认均说明只匹配本机已有作品，不列出整份文件的书架和进度数。Mihon 仍使用自己的导入规则。

选择页的分组行仅展开和收起，复选框增减单项。创建和设置的「快速选择」菜单可一次换成自定义封面、轻量书架、作品个性化与书签、书源与规则或标准范围。轻量书架包含书架与分类、进度与已读状态、书签和笔记。关闭选择页不提交改动，返回时保留文件、保存位置和加密输入。仅在确认编辑默认范围时写入内容偏好。

| 分组 | 可选择内容 | 恢复边界 |
| --- | --- | --- |
| 书架与阅读 | 书架与分类、进度与已读状态、书源与远程历史、阅读时长、章节书签、作品笔记 | 选择书架会替换书架，原机独有的作品会移出。只恢复书签时按作品和章节补入，保留已有书签、页位和已读状态。 |
| 封面 | 自定义封面、增强封面 | 来自其他书源的手选图和本机手选图共用自定义封面。保存已选图片内容，不依赖原站或原路径。未选书架时仅给本机相同作品 ID 写入封面和笔记，不按标题猜测，不新建作品。 |
| 作品个性化 | 单书阅读设置、手动裁边、章节列表设置、横幅过滤 | 分别筛选值和清除标记，未选择的设置不重置。 |
| 书源与规则 | 已安装书源、书源设置、书源筛选、订阅地址、图片规则 | 选择书源不会自动附带书架。普通源设置沿用原敏感字段过滤。 |
| 偏好设置 | 应用、阅读器、常用设置、外观、书架与更新、下载、备份、续读迷你栏与浏览起始页 | 最后一项默认排除。备份目录授权、自动备份口令和本机细分选择不随偏好迁移。仅应用选中字段的值及明确清除标记。 |
| 服务与任务 | 远程书库配置、追踪绑定、追踪设置、下载队列、凭据 | 队列只包含任务信息。凭据仅用于加密导出，不通过选择性恢复写入账户。 |

`BackupSelection.ets` 统一定义文件标识、范围过滤和合并规则。容器仍为 v2。与标准范围不同的文件使用业务版本 v5，必须有非空、无重复且可识别的 `parts`。旧客户端拒绝未知版本，避免把未选书架或进度的空占位当成清库指令。只选封面或笔记时，`personalItems` 只带作品 ID、选中笔记或附件标记。索引摘要保留匹配所需 ID，预览显示匹配及跳过的作品数。恢复取得独占写入权后重新核对本机作品，沿用原检查点及回滚。旧文件没有细分清单，按原格式提供选择，实际写入以文件包含的字段为准。

### 第二阶段 · 待评估，未纳入第一阶段

候选内容包括已下载漫画、本地导入原文件、普通封面缓存、模型和翻译结果。先明确哪些需要长期保存，哪些可以重新获取。若需要独立资源包，再评估按作品选取、体积预估、去重、可用空间、分卷和中断续传、完整性校验、重名及缺失文件处理、路径重新授权和失败清理。未决定加入自动备份，不随每日快照重复打包。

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

When credentials are selected, a new manual or automatic passphrase-encrypted backup adds `sensitiveData` inside the authenticated payload. The exporting code reads from the owners of each domain.

- Model and translation profiles include API keys, persisted Codex OAuth tokens, Torii and sidecar credentials and Koharu tokens.
- Configured Komga, Kavita, Suwayomi, WebDAV and OPDS connections include their associated saved credentials. Suwayomi exports the saved username and password when required. Runtime cookies and tokens are transient. Saved WebDAV sync connection drafts include their address, username and password.
- Tracker accounts include saved access and refresh tokens and Bangumi authorization. In-progress OAuth verifiers are transient.
- Installed source identities include their committed private values and web tokens. Browser cookies are read from saved grants for the installed source's exact authorized origin and known login URLs.

The ordinary document builder, automatic backup template and outer envelope contain no copy of this section. The export holds it in memory until encryption. Secure-store read failures abort the export and expose only a fixed error code. Encrypting a copy of an existing snapshot preserves that snapshot's contents.

Authenticated restores apply selected credentials after ordinary data and before checkpoint commit. Rollback of credentials uses only in-memory values. See [backup scope](agent-guides/data-and-sync.md#备份与恢复). System sign-in credentials, device identity, pending OAuth challenges, temporary request data and global browser storage are outside the domain.

## Migration Path

- Read container v1 and v2, earlier `.koma-backup` envelopes and plain JSON business schemas v1/v2/v3. The file picker continues to detect and import Mihon gzip backups.
- Older single-stream files remain readable. Preview streams their content and keeps only fields used for the summary. Current legacy encrypted containers can ask for a passphrase after reading a bounded prefix, then verify the captured prefix and authenticate the ciphertext on decrypt.
- Existing snapshots stay in their original format. Exporting an unchanged copy preserves the original bytes. Creating a new backup uses the indexed container.
- Koma 1.7.0 and other readers limited to container v1 reject newly written v2 files at the header, even when the ordinary document uses the same business schema v3. Restore a v2 file with a build that includes the indexed reader. Keep a pre-upgrade backup when a rollback to a v1-only build is required.

## Foreground and Scheduled Export

The foreground owner captures committed settings and flushes pending reading progress. A low-priority TaskPool job reads the persisted shelf, reading and selected download rows in a deferred RDB snapshot, then prepares attachments and encodes the file. The deferred transaction only covers reads. The worker releases it before processing file attachments and compression. Foreground automatic catch-up defers while the reader is open or entering or leaving it, and checks again when the reader closes. An export already admitted can finish on the worker.

Foreground automatic catch-up persists its start time before admitting the export. It clears the marker after an ordinary success, failure, or admission cancellation. When a previous process left the marker behind, foreground catch-up skips reentry until the configured backup interval has elapsed since that attempt. A scheduled background backup and explicit retry remain available. The marker does not advance the time of the last successful backup or travel in backup data. See issue #466 for the cold-start crash evidence.

Export and preview TaskPool jobs share the portable settings validators and source package snapshot code. Those modules work on saved data without loading ArkUI state. The foreground owner attaches the observable locale reader to `AppStrings`; a worker can load its resource code without loading that state. Cover selection and editing stay with the foreground owner, and legacy metadata checks for listings and retention use the file reader directly.

Koma keeps local backups under the app's [system DOWNLOAD directory](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/save-user-file). The returned URI already has persistent access. Koma never persists, activates or revokes a separate grant for this directory. A successful picker response confirms the location only. Before encoding, check an existing backup folder for write access and keep its contents readable if that check fails. A false result and a permission error both surface as a local write failure. Keep the native error code in diagnostics. Neither result establishes that a grant expired.

Atomic publication opens a unique sibling with create and read/write access before renaming it. A file explicitly selected in the system picker uses the permission on that file. Only a separately selected destination can be selected again. Report a failed extra copy separately when the local backup has already been published. See issue #471 for the observed write failures.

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
