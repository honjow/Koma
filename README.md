<p align="center">
  <img src="assets/branding/app-icon-rounded.png" width="120" height="120" alt="Koma 应用图标">
</p>
<h1 align="center">Koma</h1>
<p align="center">HarmonyOS 漫画阅读器。导入本地漫画，连接自己的书库，在同一个书架继续阅读。</p>
<p align="center"><strong>简体中文</strong> · <a href="README_EN.md">English</a> · <a href="https://github.com/honjow/Koma/releases/latest">下载</a></p>

## 开始阅读

- 打开「书架」导入漫画文件或图片文件夹。支持 CBZ、ZIP、CBR、RAR、CB7、7z、CBT、TAR 和图片型 EPUB。CBZ 和 ZIP 可以直接打开，按页读取。
- 在「浏览 → 私有书库」连接 Komga、Kavita、OPDS 或 WebDAV。
- 开发版还支持 [Suwayomi-Server](https://github.com/Suwayomi/Suwayomi-Server)。在「私有书库」选择 Suwayomi，填入服务器地址，选择认证方式并测试连接。阅读进度、已读状态和章节书签双向同步。
  - 连接后直接打开服务器书库。手机书架和服务器书库各自管理收藏与分类。
  - 从书库右上角的更多菜单进入「扩展管理」，添加扩展仓库、按语言筛选并安装扩展。回到书库，从同一菜单打开「图源」找书。
  - 选择「下载到手机」可离线阅读。选择「下载到服务器」后，在「服务端下载」管理队列。

## 书架与阅读器

- 用手动分类或智能分类整理作品，按标题、作者和标签查找。书架提供简洁和现代两种布局，可捏合调整网格大小。
- 阅读时可选择单页、双页、横向阅读或纵向滚动，设置翻页方向和裁边。阅读设置可以按作品保存，从书架、历史或继续阅读栏回到上次的位置。
- 阅读器支持图像超分，作品封面也可以单独增强。已下载的章节可离线阅读，并可导出为 CBZ。
- 在设置中创建加密或定时备份，预览后再恢复。支持导入 Mihon 备份和通过 WebDAV 同步阅读数据。[隐私与权限说明](docs/PRIVACY_AND_PERMISSIONS.md)

## 截图

| 书架 | 漫画详情 | 阅读器 |
| :---: | :---: | :---: |
| ![书架](docs/screenshots/library.png) | ![漫画详情](docs/screenshots/manga-detail.png) | ![阅读器](docs/screenshots/reader.png) |
| **浏览** | **阅读设置** | **设置** |
| ![浏览](docs/screenshots/browse.png) | ![阅读设置](docs/screenshots/reader-settings.png) | ![设置](docs/screenshots/settings.png) |

<details>
<summary>深色模式</summary>

| 书架 | 漫画详情 | 阅读器 |
| :---: | :---: | :---: |
| ![深色书架](docs/screenshots/dark/library.png) | ![深色漫画详情](docs/screenshots/dark/manga-detail.png) | ![深色阅读器](docs/screenshots/dark/reader.png) |
| **浏览** | **阅读设置** | **设置** |
| ![深色浏览](docs/screenshots/dark/browse.png) | ![深色阅读设置](docs/screenshots/dark/reader-settings.png) | ![深色设置](docs/screenshots/dark/settings.png) |

</details>

## 安装

需要 **HarmonyOS 6.1（API 23）或更新版本**及 **arm64** 设备。下载 GitHub 的 HAP 后，安装前需自行签名。[发行版](https://github.com/honjow/Koma/releases/latest) · [版本日志](changelog/README.md)

## 构建

安装 DevEco Studio 和 **HarmonyOS SDK 26.0.0**，克隆仓库及其子模块，用 DevEco Studio 打开仓库根目录，同步依赖后构建。

```sh
git clone --recurse-submodules https://github.com/honjow/Koma.git
cd Koma
ohpm install --all
bash scripts/check_release_preflight.sh
bash scripts/hvigorw.sh assembleHap --mode module -p product=default -p buildMode=release --no-daemon
```

未签名 HAP 位于 `entry/build/default/outputs/default/entry-default-unsigned.hap`。[本地签名配置](scripts/setup-local-build-profile.sh) · [构建记录](https://github.com/honjow/Koma/actions/workflows/build.yml)

## 书源开发

[书源开发指南](docs/source-package-sdk.md) · [接口规范](docs/source-runtime-abi.md) · [可运行示例](examples/offline-source)

Koma 在本仓库维护书源接口和兼容规则。书源可独立开发和分发，具体站点的适配与问题反馈由相应的书源项目负责。

## 交流与反馈

- Koma 应用交流群 [QQ 450831362](https://qm.qq.com/q/BUnks44AV2)
- 提交应用问题时，请提供设备型号、Koma 版本和复现步骤。[Koma Issues](https://github.com/honjow/Koma/issues)

感谢 [LINUX DO](https://linux.do/) 社区。
