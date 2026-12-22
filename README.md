<p align="center">
  <img src="assets/branding/app-icon-rounded.png" width="120" height="120" alt="Koma 应用图标">
</p>
<h1 align="center">Koma</h1>
<p align="center">适用于 HarmonyOS 手机和平板的漫画阅读器</p>
<p align="center"><strong>简体中文</strong> · <a href="README_EN.md">English</a> · <a href="https://github.com/honjow/Koma/releases/latest">下载</a> · <a href="https://github.com/honjow/Koma/wiki">使用指南</a></p>

用 Koma 可以读本地单行本、通过书源追连载，也可以直接打开家里漫画服务器上的收藏。阅读进度和翻页方式可以按作品保存。读日漫时从右往左翻，换到条漫就上下滚动，再回到日漫时仍停在上次读到的那一页。

## 漫画与书库

**[本地漫画](https://github.com/honjow/Koma/wiki/本地漫画)**　可以导入单个文件、一组图片，或直接选择按作品和卷册整理好的文件夹。如果每卷各有一个压缩包或图片子目录，导入后就能在同一本漫画的目录里按卷阅读。导入时可以保存副本，也可以直接读取原文件。

支持 CBZ、ZIP、CBR、RAR、CB7、7z、CBT、TAR、PDF 和图片型 EPUB。CBZ 和 ZIP 支持按页读取，打开大文件时无需等待整本解压。

**[在线书源](https://github.com/honjow/Koma/wiki/书源)**　Koma 不内置第三方书源。通过订阅地址或 `.koma` 文件安装书源后，可以按书名跨站搜索，结果按书源分组，方便比较不同站点的版本。原站停更时，可以把收藏迁移到另一书源，保留分类和能匹配到的章节进度。

**[私有书库](https://github.com/honjow/Koma/wiki/私有书库)**　在「浏览」中连接 Komga、Kavita、[Suwayomi-Server](https://github.com/Suwayomi/Suwayomi-Server)、OPDS 或 WebDAV。Komga、Kavita 和 Suwayomi 可以与服务器双向同步阅读进度。通过 OPDS 或 WebDAV 打开的漫画，阅读进度保存在本机。

Suwayomi 书库和本机书架各自管理收藏与分类。Koma 可以管理服务器上的扩展和图源，同步已读状态和章节书签。下载到本机的章节可以离线阅读，下载到服务器的章节则留在服务器上。

## 书架、追更与下载

[书架](https://github.com/honjow/Koma/wiki/书架)提供简洁和现代两种布局，双指缩放可以调整每行显示的封面数量。可以按标题、作者或标签搜索作品，也可以按题材或系列手动分类。

智能分类会随阅读进度和下载状态变化。例如，把「已开始阅读」和「有未读章节」组合起来，追平的漫画会自动移出这个分类，有新章节时再出现。

[更新页](https://github.com/honjow/Koma/wiki/追更与下载)集中显示连载的新章节。检查更新和自动下载可以分别设置范围，例如检查所有连载，只自动下载「通勤」分类里的新章节。已经下载的章节也可以按自选顺序合并导出为 CBZ。

书架上的「继续阅读」卡片和底栏的小封面都能回到上次读到的那一页。只看过简介、没记住书名的作品，也能从「足迹」按日期回查。关联 Bangumi、AniList 等[追踪网站](https://github.com/honjow/Koma/wiki/阅读追踪)后，读完一话可以自动更新网站上的阅读进度。

## 阅读器

**[分页与连续阅读](https://github.com/honjow/Koma/wiki/阅读器)**　手机竖屏看单页，平板横屏看双页，自动分页会随窗口宽度调整。跨页插画被分到两组时，可以调整左右页的配对。阅读条漫时可以单独设置画面宽度和每次翻过的距离，让上一屏末尾的对白保留在下一屏顶部。

**裁边与滤镜**　扫描本的白边可以逐页裁切，页边一致时也可以将裁框应用到整章。阅读器提供独立亮度和纸纹滤镜，调节时能直接看到当前页的效果。

**[图像增强](https://github.com/honjow/Koma/wiki/图像增强)**　分辨率较低的漫画可以在设备上放大处理。不同模型对小字、排线和网点的保留程度不同，开启图像增强标识后，轻点 **HD** 就能在原图和增强图之间切换。作品封面也可以单独增强。[查看同一页漫画的整页与局部对比](https://github.com/honjow/Koma/wiki/图像增强效果对比)

**[漫画翻译](https://github.com/honjow/Koma/wiki/漫画翻译)**　配置翻译服务后，可以只翻译当前页，也可以随翻页自动翻译。译文会排回对白框，随时可以切回原图。选择端侧处理并关闭「上传图片辅助翻译」后，漫画图片留在设备上，识别出的文字仍会发送给翻译服务。 自部署请查看 [Manga Translator UI 部署指南](docs/manga-translation-self-hosted.md)。

## 多设备阅读与换机

同一书源的作品可以通过 WebDAV 或华为云同步读到的章节、页码和书签。只同步阅读记录、不同步阅读偏好，就能在平板上从手机读到的那一页继续看，同时保留平板的双页布局。华为云同步需要应用具备相应的云服务权限。

Koma 支持定时备份、加密备份和导入 Mihon 备份。恢复前可以预览内容，例如只恢复作品笔记，保留本机的阅读进度。本地漫画文件和已下载的漫画页需要单独转移。

[备份与同步](https://github.com/honjow/Koma/wiki/备份与同步) · [隐私与权限说明](docs/PRIVACY_AND_PERMISSIONS.md)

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

需要 **HarmonyOS 6.1（API 23）或更新版本**及 **arm64** 设备。从 GitHub 下载的 HAP 需自行签名后安装。[发行版](https://github.com/honjow/Koma/releases/latest) · [版本日志](https://github.com/honjow/Koma/releases)

## 构建

在 DevEco Studio 中安装[项目配置](build-profile.json5)里 `targetSdkVersion` 对应的 HarmonyOS SDK。克隆仓库及其子模块后，打开仓库根目录，同步依赖并构建。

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
