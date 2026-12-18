# Koma 书源开发指南

Koma 在本仓库定义书源包格式、调用接口和兼容规则。任何人都可以独立编写、打包和分发书源，无需先加入某个书源库。

- [运行 ABI](source-runtime-abi.md) 是实现依据，规定 App 接受哪些声明、请求和响应。
- [离线示例](../examples/offline-source) 演示从分类、搜索到连续阅读的完整数据流。
- [运行职责](WASM_SOURCE_RUNTIME_DIRECTION.md) 说明 App 如何管理权限、会话、缓存和网络。

第三方仓库可以提供 SDK、模板和收录要求。编程语言、工程结构、站点适配及发布流程由各仓库自行选择。更新公共接口时，请同步修改本仓库的 ABI、相关示例和兼容说明。

## 从示例开始

准备 Python 3.7 及以上版本、Rustup 和 Node.js 18 及以上版本。在 Koma 仓库根目录执行以下命令，无需构建 HarmonyOS 应用。

```sh
rustup toolchain install stable --profile minimal
rustup target add --toolchain stable wasm32-unknown-unknown
cd examples/offline-source
python3 build.py
node verify.mjs
```

未缓存的 Rust 依赖需要联网下载。[打包脚本](../examples/offline-source/build.py) 生成 `target/offline-example.koma`。验证脚本直接执行编译生成的 WASM，输出《灯塔来信》的「晨雾」和「归航」，并检查搜索无结果、章序能力协商和缺少文字页能力时的响应。

在支持文字页的 Koma 中，从「浏览」打开书源管理，在「已安装」或「可安装」分段打开右上角的更多菜单，点「本地导入」并选择生成的文件。打开「离线书源示例」，在「短篇」或搜索“灯塔”找到作品。核对两章的先后关系、正文和返回后的续读位置。示例不访问任何漫画站点，也不随应用安装。

## 编写自己的书源

### 1. 定义身份和能力

从 [manifest.json](../examples/offline-source/manifest.json) 开始。为新项目设置独立的 `id`，填写名称、版本、语言、作者、简介、主页和内容分级，替换为有权使用的方形图标。更新同一书源时沿用 ID，递增版本。作品、章节和页也要使用稳定 ID，避免改名、重新排序或图片链接过期导致进度失联。

[示例代码](../examples/offline-source/src/lib.rs) 从清单读取身份信息，用 `source_info` 返回元数据和支持的操作。只声明实际实现的能力。加入网络访问、网页会话或身份验证时，按 [宿主边界](source-runtime-abi.md#宿主边界) 分别声明，不能用主页地址代替授权。

### 2. 把站点数据映射到操作

| 用户操作 | 书源收到的参数 | 应返回的数据 |
| --- | --- | --- |
| 查看分类 | `get_listings` | `data.listings`，每项包含稳定 ID 和显示名 |
| 浏览分类 | `get_manga_list` 的 `listingId`、`filters`、`page` | `data.items` 和分页信息 |
| 搜索 | `search` 的 `query`、`filters`、`page` | 与分类相同的作品结构，无匹配时返回空数组 |
| 查看详情 | `get_manga` 的 `mangaId` | `data.manga`，沿用列表里的作品 ID |
| 读取章节 | `get_chapters` 的 `mangaId`、`page` | `data.items` 和分页信息，每章有稳定 ID、标题和所属作品 ID |
| 阅读 | `get_pages` 的 `chapterId` | 按阅读顺序排列的 `data.pages`，每页包含 ID、从零开始的索引和图片描述 |
| 按页解析图片 | `get_image_request` 的 `pageId`、`url` 等 | 图片地址和请求头 `data.url`、`data.headers`，仅在需要时实现 |

`source_info` 是无参导出。表中各操作从 `args` 读取参数，从顶层 `hostFeatures` 读取宿主能力。下面省略了与本次调用无关的字段。

```json
{"type":"request","version":1,"operation":"get_chapters","sourceId":"org.example.koma.offline","hostFeatures":["chapter_reading_order_v1"],"args":{"mangaId":"book:signal","page":{"cursor":null,"limit":100}}}
```

分类作品、搜索和章节列表从 `args.page` 读取 `cursor` 和 `limit`。首页游标为空。还有下一页时将 `data.page.hasMore` 设为 `true`，通过 `data.page.nextCursor` 返回下一次请求的游标。附加信息优先取自当前列表响应，参见[列表卡片摘要](source-runtime-abi.md#列表卡片摘要)。

当 `hostFeatures` 包含 `chapter_reading_order_v1` 时，用 `readingGroup` 区分独立序列，用组内唯一的非负 `readingOrder` 表示正向阅读位置。仅允许手动打开的章节应明确返回 `continuationEligible: false`。未协商时保留原目录输出。示例按「晨雾」「归航」返回两章，协商后额外给出位置 0 和 1。只有方向统一的目录才在清单声明 `chapterOrder` 为 `oldest_first` 或 `newest_first`。

### 3. 接入正文和网络

示例确认宿主支持 `text_page_image_v1` 后返回文字和模板，由宿主渲染。普通图片可直接在 `get_pages` 的成功响应中返回下列 `data` 结构。

```json
{"pages":[{"id":"signal:east:1","index":0,"image":{"kind":"url","url":"https://example.org/pages/1.jpg"}}]}
```

章节接口已有全部图片 URL 时直接使用。若正文需要请求头或逐页解析地址，声明 `imageRequest` 能力，先返回有序页表，在 `get_image_request` 中返回当前页地址和请求头，由阅读器安排预载。不要为打开第一张图先逐页请求整章。

开发前请核对[站点规则归属](source-runtime-abi.md#站点规则归属)。正文可使用[声明式文字页](source-runtime-abi.md#正文与图片)或[随包图片处理器](source-runtime-abi.md#书源随包图片还原-v1)。

站点请求通过宿主提供的 `koma_host.http_request` 执行。HTML 可用 `html_parse`、`html_select`、`html_text` 等接口解析，用完释放句柄。站点的查询参数、分页规则、业务错误和数据转换由书源处理。接口定义见[宿主实现](../entry/src/main/cpp/wasm_runtime_adapter.cpp)。

### 4. 验证和分发

- **兼容性**　读取 [宿主特性](source-runtime-abi.md#宿主特性) 后再使用可选扩展。没有相应能力时保留可用的基础结果。基础功能需要的能力写进[安装能力声明](source-runtime-abi.md#安装能力声明)，调用时仍需检查，缺失时返回明确错误。
- **错误**　区分空结果、无权访问、额度耗尽、网络失败和解析失败。不要把失败包装成空的成功结果，也不要返回凭据、Cookie 或原始响应。
- **验收**　用实际生成的包验证首次安装、更新、搜索、翻页、详情、章节顺序、首末页、切章和续读。涉及登录或网页验证时检查会话失效与重试。
- **交付**　可直接分享 `.koma`，也可在自己的 HTTPS 服务提供订阅。[包和索引](source-runtime-abi.md#包和索引)规定了文件结构与摘要。发布时先上传包和图标，最后更新索引，避免用户读到尚不可下载的版本。
