<p align="center">
  <img src="assets/branding/app-icon-rounded.png" width="120" height="120" alt="Koma app icon">
</p>
<h1 align="center">Koma</h1>
<p align="center">A manga reader for HarmonyOS phones and tablets</p>
<p align="center"><a href="README.md">简体中文</a> · <strong>English</strong> · <a href="https://github.com/honjow/Koma/releases/latest">Download</a> · <a href="https://github.com/honjow/Koma/wiki">User guide (Chinese)</a></p>

Read local files, follow series online, or connect to a manga server at home. Koma remembers your place and reading preferences for each title. Switch from a right-to-left manga to a vertically scrolling webtoon and back without changing your settings.

## Files, sources, and servers

**[Local manga](https://github.com/honjow/Koma/wiki/本地漫画)** — Import a file, a set of images, or a folder organized by series and volume. If each volume has its own archive or image subfolder, Koma lists the volumes as chapters of one title. You can keep a copy in Koma or read the original file in place.

Koma supports CBZ, ZIP, CBR, RAR, CB7, 7z, CBT, TAR, PDF, and image-based EPUB. CBZ and ZIP files open page by page without having to extract the entire archive first.

**[Online sources](https://github.com/honjow/Koma/wiki/书源)** — Koma ships without third-party sources. Add a subscription URL or import a `.koma` file to install sources. Search across sites and compare editions in results grouped by source. If a site stops updating a series, you can migrate it to another source and keep its categories and progress for matching chapters.

**[Private libraries](https://github.com/honjow/Koma/wiki/私有书库)** — Connect to Komga, Kavita, [Suwayomi-Server](https://github.com/Suwayomi/Suwayomi-Server), OPDS, or WebDAV from Browse. Reading progress syncs both ways with Komga, Kavita, and Suwayomi. For OPDS and WebDAV libraries, progress stays on the device.

Suwayomi keeps its collection and categories separate from your local library. You can manage server extensions and sources in Koma and sync read status and chapter bookmarks. Download chapters to your device for offline reading or manage the server’s own download queue.

## Library, updates, and downloads

Choose a Simple or Modern [library](https://github.com/honjow/Koma/wiki/书架) layout and pinch to change how many covers fit in each row. Search by title, author, or tag. Group titles by genre or series.

Smart categories change with your reading progress and download status. Combine “started” and “has unread chapters” to see just the series you’re still reading. When you catch up, a series drops out of the category until a new chapter arrives.

[Updates](https://github.com/honjow/Koma/wiki/追更与下载) collects new chapters in one place. Choose which series to check and which to download automatically. You can check every series but download new chapters only for your commute category. Combine downloaded chapters into a CBZ file in the order you choose.

Resume from the card at the top of your library or the small cover in the bottom bar. If you only glanced at a synopsis and forgot the title, browse your activity by date. Link a series to a [tracking service](https://github.com/honjow/Koma/wiki/阅读追踪) such as Bangumi or AniList to update your chapter count as you read.

## Reader

**[Pages and scrolling](https://github.com/honjow/Koma/wiki/阅读器)** — Automatic page layout adapts to the window, from a single page on a phone to a two-page spread on a tablet. Shift the page pairing to line up a spread. For webtoons, adjust the strip width and how far each tap scrolls to keep the last few lines of dialogue in view.

**Cropping and filters** — Crop uneven margins page by page or apply the same crop to a chapter. Adjust the reader’s brightness and preview paper textures directly on the page.

**[Image enhancement](https://github.com/honjow/Koma/wiki/图像增强)** — Enlarge low-resolution pages on your device. Models differ in how they handle small text, hatching, and screentones. Enable the image enhancement indicator and tap **HD** to compare the enhanced page with the original. You can also enhance covers separately. [Compare full pages and close-ups](https://github.com/honjow/Koma/wiki/图像增强效果对比)

**[Manga translation](https://github.com/honjow/Koma/wiki/漫画翻译)** — Configure a translation service to translate a single page or translate automatically as you turn pages. Translations appear inside speech bubbles, and you can switch back to the original. If you choose on-device processing and turn off image uploads, the artwork stays on your device while recognized text goes to the translation service. For self-hosting, see the [Manga Translator UI setup guide](docs/manga-translation-self-hosted.md).

## Sync and backups

Sync your current chapter, page position, and bookmarks for titles from the same online source through WebDAV or Huawei Cloud. Sync reading progress separately from preferences to resume on your tablet while keeping a different layout on your phone. Huawei Cloud sync requires the app to have the appropriate cloud service permissions.

Schedule backups, encrypt them, or import a Mihon backup. Preview the contents before restoring and choose what to restore. For example, you can recover notes without overwriting your reading progress. Transfer local files and downloaded pages separately.

[Backup and sync](https://github.com/honjow/Koma/wiki/备份与同步) · [Privacy and permissions](docs/PRIVACY_AND_PERMISSIONS.md)

## Screenshots

| Library | Manga details | Reader |
| :---: | :---: | :---: |
| ![Library](docs/screenshots/library.png) | ![Manga details](docs/screenshots/manga-detail.png) | ![Reader](docs/screenshots/reader.png) |
| **Browse** | **Reading settings** | **Settings** |
| ![Browse](docs/screenshots/browse.png) | ![Reading settings](docs/screenshots/reader-settings.png) | ![Settings](docs/screenshots/settings.png) |

<details>
<summary>Dark mode</summary>

| Library | Manga details | Reader |
| :---: | :---: | :---: |
| ![Dark library](docs/screenshots/dark/library.png) | ![Dark manga details](docs/screenshots/dark/manga-detail.png) | ![Dark reader](docs/screenshots/dark/reader.png) |
| **Browse** | **Reading settings** | **Settings** |
| ![Dark browse](docs/screenshots/dark/browse.png) | ![Dark reading settings](docs/screenshots/dark/reader-settings.png) | ![Dark settings](docs/screenshots/dark/settings.png) |

</details>

## Install

Requires **HarmonyOS 6.1 (API 23) or later** and an **arm64** device. Sign the HAP downloaded from GitHub before installing it. [Releases](https://github.com/honjow/Koma/releases/latest) · [Changelog](https://github.com/honjow/Koma/releases)

## Build

In DevEco Studio, install the HarmonyOS SDK specified by `targetSdkVersion` in the [build profile](build-profile.json5). Clone the repository with its submodules, open the root in DevEco Studio, and sync the dependencies before building.

```sh
git clone --recurse-submodules https://github.com/honjow/Koma.git
cd Koma
ohpm install --all
bash scripts/check_release_preflight.sh
bash scripts/hvigorw.sh assembleHap --mode module -p product=default -p buildMode=release --no-daemon
```

Find the unsigned HAP at `entry/build/default/outputs/default/entry-default-unsigned.hap`. [Local signing setup](scripts/setup-local-build-profile.sh) · [Build history](https://github.com/honjow/Koma/actions/workflows/build.yml)

## Source development

[Authoring guide](docs/source-package-sdk.md) · [Runtime ABI](docs/source-runtime-abi.md) · [Runnable example](examples/offline-source)

Koma defines the source format and compatibility rules here. Independent projects distribute their own sources and handle site-specific issues.

## Community and feedback

- Koma app discussion group [QQ 450831362](https://qm.qq.com/q/BUnks44AV2)
- When reporting an app issue, include your device model, Koma version, and steps to reproduce it. [Koma Issues](https://github.com/honjow/Koma/issues)

Thanks to the [LINUX DO](https://linux.do/) community.
