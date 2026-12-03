<p align="center">
  <img src="assets/branding/app-icon-rounded.png" width="120" height="120" alt="Koma app icon">
</p>
<h1 align="center">Koma</h1>
<p align="center">A manga library and reader for HarmonyOS</p>
<p align="center"><a href="README.md">简体中文</a> | <strong>English</strong></p>

## Getting started

- **Local manga.** Import CBZ / ZIP, CBR / RAR, CB7 / 7z, CBT / TAR, image-based EPUBs, and image folders from the library. Koma reads ZIP and CBZ archives one page at a time.
- **Private libraries.** Connect to Komga, Kavita, OPDS, or WebDAV in Settings. Your server determines what content you can access.
- **Online manga.** Find manga through an installed source in Browse, then open a title to read it, add it to your library, or download chapters. Koma ships without manga or source packages. See [Adding sources](#adding-sources) to get started.

## Features

### Library and search

- Choose Simple mode or Modern mode for your library. In Modern mode, swipe between categories and swipe through recently read titles at the top. Organize manga with manual or smart categories, keep personal notes, and check for new chapters.
- Pinch to resize cover grids in the library and in source browsing. The library also offers a compact grid and can display total chapter counts. Preview a custom accent color or change the home screen app icon in Appearance settings.
- Set the scope of a global search and browse results by source. Within a source, use the filters it provides or hide titles already in your library. Tap the source name on a manga's detail page to find other titles from that source in your library. Search history remembers the source scope.
- Search library fields with queries such as `source:"漫画160" 王牌`, `author:Oda`, `tag:action -tag:horror`, or `notes:reread unread>0`. Adjacent conditions must all match. Use `||` for OR, `-` to exclude a match, and parentheses to group conditions. The aliases `src`, `genre`, and `note` also work. Plain keywords search the selected scope.

### Reading and downloads

- Read in single-page, two-page, vertical paged, or continuous scrolling layouts. Horizontal continuous reading supports both left-to-right and right-to-left directions. Resume from the library, the mini bar, a title's detail page, or History. For manga from a source, HarmonyOS handoff can resume reading on a nearby device signed in to the same HUAWEI ID.
- Save reading settings per title or use the global defaults. Add frequently used settings to Favorites. The reader supports image upscaling. Long-press **HD** to toggle it for the current session. You can also preview, apply, and undo upscaling for an individual cover.
- Sort chapters by name or upload date, mark them as read in batches, or download several at once. Offline downloads default to one CBZ per chapter. Convert existing downloads in batches or export selected chapters as a single CBZ. Koma also supports library update checks, automatic downloads of new chapters, and moving titles between sources.
- Supported sources can use the built-in WebView for sign-in and website verification. When a source provides comments from its website, you can open them from the title's detail page, the chapter menu, or the reader.

## Screenshots

### Light mode

| Library | Manga details | Reader |
| :---: | :---: | :---: |
| ![Library](docs/screenshots/library.png) | ![Manga details](docs/screenshots/manga-detail.png) | ![Reader](docs/screenshots/reader.png) |
| **Browse** | **Sources** | **Settings** |
| ![Browse](docs/screenshots/browse.png) | ![Sources](docs/screenshots/source-manager.png) | ![Settings](docs/screenshots/settings.png) |

<details>
<summary>Dark mode</summary>

| Library | Manga details | Reader |
| :---: | :---: | :---: |
| ![Dark library](docs/screenshots/dark/library.png) | ![Dark manga details](docs/screenshots/dark/manga-detail.png) | ![Dark reader](docs/screenshots/dark/reader.png) |
| **Browse** | **Sources** | **Settings** |
| ![Dark browse](docs/screenshots/dark/browse.png) | ![Dark source manager](docs/screenshots/dark/source-manager.png) | ![Dark settings](docs/screenshots/dark/settings.png) |

</details>

## Installation

Requires **HarmonyOS 6.1 (API 23) or later**. Current builds support **arm64** devices.

Download a stable HAP from [GitHub Releases](https://github.com/honjow/Koma/releases/latest) or get a build from [GitHub Actions](https://github.com/honjow/Koma/actions/workflows/build.yml). Public HAPs are unsigned and require your own signature before installation. See the [changelog](changelog/README.md) for changes by version.

## Adding sources

Source packages are maintained in the source packages repository. Add one of these subscriptions or use another compatible subscription.

**GitHub subscription**

```text
[external project]
```

**GH-Proxy mirror**

```text
[external project]
```

1. Open **Browse → Sources → top-right menu → Subscriptions**. Tap **Add**, paste the address, and save. Leave the name blank to use the subscription's name.
2. Return to **Available** in Sources to read descriptions and install the sources you want. Open an installed source from **Browse**. You can expand or collapse language groups and filter by language or content rating.
3. Pull down in Sources to check for updates. Update sources individually or all at once. The Browse badge counts available updates for both sources and image plugins. Sources shows the two counts separately.

Both addresses point to the same release catalog. You can add both, and Koma merges duplicate entries and uses the other address if one catalog fails to load. Use the subscription menu to disable an address, edit, copy, or remove a subscription, or open its project page when one is provided.

You can also download an individual `.koma` source package from the source releases page and choose **Local import** from the top-right menu in Sources.

## Image processing plugins

Image processing plugins are installed separately and work on manga pages. For example, a plugin can detect and remove Baozi Manga banners in reposted images. Koma provides the runtime. You choose which subscriptions and plugins to add.

**GitHub subscription**

```text
[external project]
```

**GH-Proxy mirror**

```text
[external project]
```

1. In **Browse → Sources**, switch to **Plugins**. Open **Subscriptions → Add**, paste the address, and save. Sources and plugins share this screen, and Koma detects the subscription type automatically.
2. Return to the plugin list and install a plugin from **Available**. Turn on the plugin and the **Use image plugins** switch at the top. Tap an installed plugin to see what it does or adjust its settings, then save from the title bar.
3. Pull down to refresh the catalog and manually update plugins from **Updates available**. Disabling or removing a subscription preserves installed versions, settings, and on/off choices. The two addresses mirror the same catalog.

You can also open **Settings → Reader → Image plugins** or **Reading settings → Image plugins** from the reader. Turn off **Use global settings** in the reader to enable or disable image processing for that title. Individual plugin switches, settings, and uninstalls apply to all titles.

Plugins process pages during reading and preloading. Saving or sharing a single page from the reader uses the processed image. Covers, chapter downloads, and standard CBZ exports do not use these plugins. Backups include installed plugins and their settings. See the image plugin development guide to write a plugin.

## Privacy, backups, and sync

- **Private categories** use system authentication to unlock. If you use WebDAV sync, update every device that shares the sync directory before enabling private categories.
- **Incognito mode** can be enabled globally or for individual sources. Reading in incognito mode leaves history and saved progress untouched.
- **Local storage** uses the HarmonyOS relational database (RDB) for library data and reading records. Koma migrates existing data automatically on the first launch after an upgrade that changes the storage format.
- **Backup and restore** supports compressed `.komabk` backups, passphrase-encrypted exports, automatic local backups, restoration from supported older formats, and Mihon backup imports. Export a backup before switching devices. When restoring, preview the data and confirm which data to replace. Backups exclude credentials such as account passwords and tokens.
- **Multi-device sync** supports WebDAV. Huawei Cloud Sync is available when the device supports it and system cloud sync is enabled for Koma. Choose what to sync in Settings.

Automatic library checks, downloads, and backups depend on system scheduling and the relevant network and battery settings. See [Privacy and permissions](docs/PRIVACY_AND_PERMISSIONS.md) for details on data access, permissions, and logs.

## Building from source

Install DevEco Studio and **HarmonyOS SDK 26.0.0 (API 26)**, then clone the repository with its submodules.

```sh
git clone --recurse-submodules https://github.com/honjow/Koma.git
cd Koma
```

For an existing checkout, run `git submodule update --init --recursive` to fetch the dependencies. GitHub Actions builds against Reader Kit's `main` branch. To use the same branch locally, run `git submodule update --remote --checkout -- third_party/reader-kit`.

Open the repository root in DevEco Studio, let it sync dependencies, and build the project. For a command-line build, configure the DevEco tools and make sure `ohpm`, `node`, and `python3` are available in your terminal.

```sh
ohpm install --all
bash scripts/check_release_preflight.sh
bash scripts/hvigorw.sh assembleHap --mode module -p product=default -p buildMode=release --no-daemon
```

The unsigned HAP is written to `entry/build/default/outputs/default/entry-default-unsigned.hap`. See the [local signing setup script](scripts/setup-local-build-profile.sh) for signing configuration. With release signing configured, the [local release build script](scripts/build_release_artifact.sh) runs the same preflight checks and collects the artifacts.

## Reporting issues

Report app issues in [Koma Issues](https://github.com/honjow/Koma/issues) and source issues in the source repository's issue tracker. Include the app and relevant source versions, your device model, steps to reproduce, and the error you saw. In **Settings → Advanced → Diagnostic logs**, you can mark when the issue happened and save or share the redacted logs. Redact personal information in screenshots and omit passwords, cookies, and tokens.

## Developer documentation

- [Source package development](docs/source-package-sdk.md) and the [source runtime ABI](docs/source-runtime-abi.md)
- [Image plugin ABI](docs/image-processing-plugin-abi.md) and the [subscription protocol](docs/subscription-image-rules.md)
- [Current status and known issues](docs/CURRENT_STATUS.md)

Third-party licenses are available alongside their respective components in the repository.

## Acknowledgments

Thanks to the [LINUX DO](https://linux.do/) community for providing a place to connect and share.
