# Koma Privacy And Permissions

Koma is a private manga bookshelf and reader for local files, self-hosted libraries, and user-installed source packages. The app should stay honest about what it can access, when network requests happen, and where sensitive data is stored.

## Data Sources

- Local archive and folder imports are user-driven. Koma only reads file or folder URIs returned by the system picker.
- Komga, Kavita, Suwayomi, OPDS, and WebDAV requests go to servers you configure.
- If a configured Suwayomi address ends in `.local` and system DNS cannot resolve it, Koma can ask for that hostname over multicast DNS on the current Wi-Fi or Ethernet network. Nearby devices may see the hostname. The query excludes the URL path, port and credentials.
- Suwayomi syncs page positions, read status, and chapter bookmarks with your server. A cross-source search checks the Suwayomi library. When you search a specific server source, the server runs its extension, which may send the search terms to a third party. Install extensions only from repositories you trust. Server downloads stay on the server.
- Users choose the source packages they install. A package can make network requests only when its manifest declares network access and the runtime policy permits it.
- Adding or refreshing a source or image plugin subscription fetches its catalog. Installing or updating a source or plugin fetches the selected package.
- Tracker services such as AniList or MyAnimeList are optional. Koma must not upload reading progress until the user connects an account and chooses or confirms a mapping.
- Opening About reads public Koma releases from GitHub. Release notes are cached locally and refreshed in the background; no library, account credentials, or reading progress is sent with these requests.

## Permissions

- `ohos.permission.INTERNET` is used for private library servers, source runtime network requests, tracker APIs, remote image loading, and public application release metadata.
- `ohos.permission.GET_NETWORK_INFO` is used for network-aware behavior such as Wi-Fi-only download checks.
- `ohos.permission.KEEP_BACKGROUND_RUNNING` supports download tasks that continue after leaving the foreground.
- `ohos.permission.FILE_ACCESS_PERSIST` retains access to user-selected files or folders where the feature needs it.
- `ohos.permission.VIBRATE` is used only for local interaction feedback.
- Notification delivery is requested from Settings before Koma publishes download or library update notifications. Koma must report disabled or unavailable notification state honestly.
- Local import does not request broad media or filesystem permissions. The picker grants access to selected files or folders.

## Credentials And Secrets

- Private library credentials, tracker tokens, cookies, API keys, and OAuth authorization data must not be stored in plain JSON preferences, RDB rows, unencrypted backups, logs, screenshots, or `.hermes-artifacts`.
- Secure storage is the default location for account tokens. Logout or account removal must clear the secure entry and local account metadata.
- Build signing material and local build profiles are machine-local and must not be committed.

## Membership builds

The AppGallery membership build uses HUAWEI ID and Huawei In-App Purchases. Koma keeps the authorized account identifier, nickname, avatar, and verified membership status in secure storage on the device, outside backups. Huawei handles payment, purchase history, and subscription management. Signing out of Koma clears the local session and cached membership status. GitHub builds provide direct access to app features.

## Backups

- Plain backups may include library metadata, categories, reading progress, source package metadata, settings, and download queue state.
- Plain backups must not include passwords, API keys, bearer tokens, cookies, OAuth codes, or decrypted secure-storage payloads.
- Encrypted backups protect the exported payload with a user-provided passphrase. Manual passphrases stay in memory for that operation. Only a separately configured [automatic backup passphrase](backup-encryption-design.md#automatic-backup-passphrase) is kept in the local Asset Store.
- Opting into credentials in a passphrase-encrypted export can include saved private library, tracker, translation and source credentials. Suwayomi session cookies and access tokens stay out of the export. See [Sensitive configuration in encrypted exports](backup-encryption-design.md#sensitive-configuration-in-encrypted-exports).

## Logs And Artifacts

- Logs may include stable status codes, sanitized source keys, counts, and operation names.
- Logs must not include raw tokens, authorization headers, private server URLs with query secrets, user emails, local file paths not needed for restore, or raw provider responses.
- Test fixtures and `.hermes-artifacts` follow the same redaction rule as app logs.

## Release Checklist

- About shows application identity, version, updates, and release history. Permission requests remain at their feature entry points; third-party notices remain packaged with the app.
- `scripts/check-public-build-profile.sh --staged` passes before commits that touch build profiles.
- Exercise redaction, notification permissions, source network restrictions and the exclusion of secrets from plain backups.
- Inspect the final release package for source runtime smoke resources. The `rawfile/test` assets and embedded native smoke fixture are reserved for debug builds.
- Signed install smoke verifies the release and debug build lanes use `com.honjow.koma`.
