<p align="center">
  <img src="assets/branding/app-icon-rounded.png" width="120" height="120" alt="Koma app icon">
</p>
<h1 align="center">Koma</h1>
<p align="center">A manga reader for HarmonyOS. Import manga from your device, connect to your own library, and pick up where you left off.</p>
<p align="center"><a href="README.md">简体中文</a> · <strong>English</strong> · <a href="https://github.com/honjow/Koma/releases/latest">Download</a></p>

## Start reading

- Open the library to import manga files or folders of images. Koma supports CBZ, ZIP, CBR, RAR, CB7, 7z, CBT, TAR, and image-based EPUB. Open CBZ and ZIP files and read them one page at a time.
- Open Browse → Private libraries to connect to Komga, Kavita, OPDS, or WebDAV.
- Development builds also support [Suwayomi-Server](https://github.com/Suwayomi/Suwayomi-Server). Choose Suwayomi under **Private libraries**, enter your server address, select an authentication method, and test the connection. Reading progress, read status, and chapter bookmarks sync both ways.
  - Connecting opens the server library. Collections and categories stay separate from your device library.
  - Open **Extensions** from the server library’s top-right menu to add a repository, filter by language, and install extensions. Choose **Sources** from the same menu to find titles.
  - Choose **Download to device** for offline reading. If you choose **Download to server**, manage the queue under **Server downloads**.

## Library and reader

- Organize manga with manual or smart categories and search by title, author, or tag. Choose the Simple or Modern library layout and pinch to resize the cover grid.
- Choose single pages, spreads, horizontal reading, or vertical scrolling. Set the reading direction and crop settings for each title. Resume from the library, History, or the continue-reading bar.
- Upscale pages in the reader or enhance a title’s cover. Read downloaded chapters offline and export them as CBZ files.
- Schedule backups or create an encrypted export in Settings, and preview a backup before restoring it. Import Mihon backups or sync reading data through WebDAV. [Privacy and permissions](docs/PRIVACY_AND_PERMISSIONS.md)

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

Requires **HarmonyOS 6.1 (API 23) or later** and an **arm64** device. Sign the HAP downloaded from GitHub before installing it. [Releases](https://github.com/honjow/Koma/releases/latest) · [Changelog](changelog/README.md)

## Build

Install DevEco Studio and **HarmonyOS SDK 26.0.0**. Clone the repository with its submodules, open the root in DevEco Studio, and sync the dependencies before building.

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
