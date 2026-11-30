<p align="center">
  <img src="assets/branding/app-icon-rounded.png" width="120" height="120" alt="Koma 应用图标">
</p>
<h1 align="center">Koma</h1>
<p align="center">面向 HarmonyOS 的漫画书架与阅读器</p>
<p align="center"><strong>简体中文</strong> | <a href="README_EN.md">English</a></p>

## 开始阅读

- **本地漫画**可从书架导入。支持 CBZ / ZIP、CBR / RAR、CB7 / 7z、CBT / TAR、图片型 EPUB 和图片文件夹。ZIP 和 CBZ 可直接从压缩包按页读取。
- **私有书库**可在设置中连接，支持 Komga、Kavita、OPDS 和 WebDAV。可用内容和访问权限由服务器决定。
- **在线漫画**可在浏览页从已安装的书源查找，在作品详情中阅读、加入书架或下载章节。Koma 不附带漫画内容或书源包，使用前请[添加书源](#添加书源)。

## 主要功能

### 书架与搜索

- 在简洁模式和现代模式之间切换。现代模式支持左右滑动切换分类，也可在顶部滑动查看最近阅读的作品。可用手动分类或智能分类整理作品，记录笔记和检查新章。
- 书架和书源浏览网格都支持双指缩放，书架还可使用紧凑网格、显示总章节数。可在外观设置中预览和自定义主题色、更换桌面应用图标。
- 全局搜索可通过筛选选择搜索范围，并按来源查看结果。书源内可用该源提供的筛选条件，支持隐藏已加入书架的作品。点击漫画详情中的书源名称，可查找书架中来自该源的作品，搜索历史会记住来源范围。
- 书架支持字段查询，例如 `source:"漫画160" 王牌`、`author:尾田`、`tag:热血 -tag:恐怖`、`notes:补番 unread>0`。相邻条件需同时满足，`||` 表示「或」，`-` 排除条件，括号可组合条件。来源、标签和笔记也可写作 `src`、`genre` 和 `note`。普通关键词按所选范围搜索。

### 阅读与下载

- 支持单页、双页、纵向分页、纵向连续滚动，以及从左到右或从右到左的横向连续阅读。可从书架、迷你栏、作品详情或历史继续阅读，书源漫画可在登录同一华为账号的附近设备间使用鸿蒙跨设备续读。
- 阅读设置可按作品保存或跟随全局设置，常用设置可收藏。阅读器支持图片超分，长按 **HD** 可切换本次阅读的超分。也可单独增强作品封面，预览并撤销效果。
- 可按章名或上传日期排序，批量标记已读或下载章节。离线下载默认按章保存为 CBZ，已有下载可批量转换，也可选择章节导出为作品 CBZ。支持书架更新检查、新章自动下载与跨源迁移。
- 已适配的书源可通过内置 WebView 登录或完成网页验证。书源提供原站评论时，可从作品详情、章节菜单或阅读器查看。

## 截图

| 书架 | 漫画详情 | 阅读器 |
| :---: | :---: | :---: |
| ![书架](docs/screenshots/library.png) | ![漫画详情](docs/screenshots/manga-detail.png) | ![阅读器](docs/screenshots/reader.png) |
| **浏览** | **书源管理** | **设置** |
| ![浏览](docs/screenshots/browse.png) | ![书源管理](docs/screenshots/source-manager.png) | ![设置](docs/screenshots/settings.png) |

## 安装

需要 **HarmonyOS 6.1（API 23）或更高版本**，当前构建支持 **arm64** 设备。

可从 [GitHub Releases](https://github.com/honjow/Koma/releases/latest) 查看正式版本并下载 HAP，也可从 [GitHub Actions](https://github.com/honjow/Koma/actions/workflows/build.yml) 获取源码构建产物。公开 HAP 未签名，安装前需自行签名。各版本的功能与修复见[版本日志](changelog/README.md)。

## 添加书源

书源独立维护在 [koma-sources 书源库](https://github.com/honjow/koma-sources)。可添加下列订阅，也可使用其他兼容订阅。

**GitHub 订阅**

```text
https://github.com/honjow/koma-sources/releases/latest/download/index.json
```

**GH-Proxy 备用订阅**

```text
https://gh-proxy.org/github.com/honjow/koma-sources/releases/latest/download/index.json
```

1. 打开 **浏览 → 书源管理 → 右上角菜单 → 订阅地址**，点击 **添加** 并保存地址。名称可留空，由订阅提供。
2. 回到书源管理的 **可安装** 页签，查看简介并安装所需书源，再从 **浏览** 打开。浏览页按语言分组，可展开或收起，并可按语言和内容分级筛选。
3. 在书源管理下拉检查更新，可单独更新或全部更新书源。浏览页角标显示书源和图片插件的可更新总数，管理页分别显示两类数量。

两个地址指向同一发行目录，可同时添加，Koma 会合并重复条目，并在一个目录地址加载失败时使用另一个。订阅菜单可停用单个地址、编辑、复制或移除订阅，也可打开订阅提供的项目主页。

也可从[书源发行页](https://github.com/honjow/koma-sources/releases/latest)下载单个 `.koma` 书源包，再从书源管理的右上角菜单选择 **本地导入**。

## 图片插件

图片插件是独立安装的正文图像处理算法，例如识别并去除转载图片中的包子漫画横幅。Koma 提供插件运行环境，订阅和插件由用户自行添加。

**GitHub 订阅**

```text
https://github.com/honjow/koma-sources/releases/download/image-plugins-v1/index.json
```

**GH-Proxy 备用订阅**

```text
https://gh-proxy.org/github.com/honjow/koma-sources/releases/download/image-plugins-v1/index.json
```

1. 在 **浏览 → 书源管理** 切换到 **图片插件**，打开 **订阅地址 → 添加** 并保存地址。此入口与书源共用，Koma 会自动识别订阅类型。
2. 回到插件页，从 **可安装** 中安装插件。打开对应插件及顶部 **使用图片插件** 开关。点击已安装插件可查看说明或调整参数，改好后在标题栏保存。
3. 下拉刷新目录，再从 **可更新** 中手动更新插件。停用或移除订阅地址会保留已安装的版本、配置和开关。两个地址指向同一目录，可作为备用。

也可从 **设置 → 阅读 → 图片插件** 或阅读器的 **阅读设置 → 图片插件** 进入。阅读中关闭 **使用全局设置** 后，可单独为这部作品启停整套插件。管理页中各插件的开关、参数和卸载对所有作品生效。

插件用于正文阅读和预载，阅读器保存或分享单张图片时会使用处理结果。封面、章节下载和普通 CBZ 导出不应用这些插件。已安装插件及配置随备份保存。开发新算法可参阅[图片插件开发指南](https://github.com/honjow/koma-sources/blob/master/image-rules/plugins/README.md)。

## 隐私、备份与同步

- **隐私分类**使用系统认证解锁。若使用 WebDAV 同步，请先升级同一同步目录下的所有设备，再启用隐私分类。
- **无痕模式**可全局开启，也可针对单个书源开启。无痕阅读不会新增历史或覆盖已有进度。
- **本地存储**使用 HarmonyOS 关系型数据库（RDB）保存书架与阅读记录。升级后首次启动会自动迁移已有数据。
- **备份与恢复**支持压缩的 `.komabk` 备份、密码加密导出、自动本地备份，并可恢复受支持的旧格式或导入 Mihon 备份。换机前可先导出备份，恢复时预览并确认要替换的数据。账号密码、令牌等凭据不会写入备份。
- **多设备同步**支持 WebDAV。在系统支持并为 Koma 启用云同步的设备上，也可使用华为云同步。可在设置中选择同步的数据。

自动检查书架更新、下载和备份的后台执行受系统调度以及相关网络、电量设置约束。权限、数据访问和日志规则见[隐私与权限说明](docs/PRIVACY_AND_PERMISSIONS.md)。

## 源码构建

安装 DevEco Studio 和 **HarmonyOS SDK 26.0.0（API 26）**，然后递归克隆仓库。

```sh
git clone --recurse-submodules https://github.com/honjow/Koma.git
cd Koma
```

已克隆的仓库可执行 `git submodule update --init --recursive` 补齐依赖。GitHub Actions 会将共享阅读器同步到 `main`，本地如需对齐，可执行 `git submodule update --remote --checkout -- third_party/reader-kit`。

用 DevEco Studio 打开仓库根目录并同步依赖后构建。命令行构建需要在终端中配置 DevEco 工具，并确保 `ohpm`、`node` 和 `python3` 可用。

```sh
ohpm install --all
bash scripts/check_release_preflight.sh
bash scripts/hvigorw.sh assembleHap --mode module -p product=default -p buildMode=release --no-daemon
```

未签名 HAP 位于 `entry/build/default/outputs/default/entry-default-unsigned.hap`。本机签名配置可参考[签名配置脚本](scripts/setup-local-build-profile.sh)。配置发行签名后，可用[本地发行构建脚本](scripts/build_release_artifact.sh)执行同一套预检并整理产物。

## 问题反馈

App 问题请提交到 [Koma Issues](https://github.com/honjow/Koma/issues)，书源问题请提交到[书源库 Issues](https://github.com/honjow/koma-sources/issues)。请附上 App 和相关书源的版本、设备型号、复现步骤和错误提示。可在 **设置 → 高级 → 诊断日志** 标记问题发生时间并保存或分享已脱敏的日志。发送前请遮住截图中的个人信息，勿附密码、Cookie 或令牌。

## 开发文档

- [书源开发](docs/source-package-sdk.md)和[书源运行 ABI](docs/source-runtime-abi.md)
- [图片插件 ABI](docs/image-processing-plugin-abi.md)和[订阅协议](docs/subscription-image-rules.md)
- [当前进度与已知问题](docs/CURRENT_STATUS.md)

第三方组件的许可见仓库内各组件的许可文件。

## 致谢

感谢 [LINUX DO](https://linux.do/) 社区提供的交流与分享平台。
