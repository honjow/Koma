# 书源、搜索与私有书库

## 宿主与安装

站点解析、特殊规则及包素材归具体书源。宿主只按声明的能力和已授予的权限运行，不从网址、私有字段或文案猜站点。变更接口时说明旧包、旧宿主和已有数据如何兼容。[站点规则归属](../source-runtime-abi.md#站点规则归属) · [安装能力](../source-runtime-abi.md#安装能力声明) · [宿主职责](../WASM_SOURCE_RUNTIME_DIRECTION.md)

- 安装以包和注册信息持久化为准。失败保留原包，成功后的列表或通知失败单独处理。部分订阅查更失败不抹掉已确认的结果。系统分享只带源包。
- 下载失败或摘要不匹配，先核对同一制品的已启用镜像。仍失败才按当前选择刷新索引一次，只有身份匹配、制品确实变化且版本不倒退的新候选可重新验兼容并重试。不能绕过验证。[索引缓存](../../scripts/test_source_index_cache.cjs) · [安装](../../scripts/test_source_install_worker.cjs)

## 浏览与检索

- 浏览与管理共用语言、评级筛选和列表样式，按窗口容纳标题与操作的实际空间决定分段位置。「最近使用」与普通列表的同一书源是两个入口。保留置顶顺序、语言分组、折叠和筛选，批量操作只处理当前范围。
- 仅浏览页书源筛选在「列表样式」下提供「显示最近使用」，默认开启。关闭时整组及间距一起隐藏，仍按原规则记录最近两个不同书源，无痕不更新。开关随应用设置备份，最近访问的书源 ID 只留本机。[书源列表回归](../../scripts/test_source_index_progressive.cjs)
- 源内按稳定书源身份记卡片样式和上次分类。筛选草稿确认后才生效，空关键词可否提交由声明决定。章节页表绑定实际请求的设置快照，设置变化后按章重取。失败保留旧表，迟到结果不能覆盖新设置。[目的地](../../scripts/test_source_browse_destination.cjs) · [筛选](../../scripts/test_source_filter_dispatch.cjs) · [设置](../../scripts/test_source_settings_cache.cjs)
- 跨源搜索区分请求范围和显示筛选。预填搜索不抢焦点。作者、画师按各自名字检索。更换封面只回传所选图片。单源无痕按作品所属源生效，包括书架、历史和离线入口。保留旧记录，不追加进度、足迹、统计或追踪。[搜索](../../scripts/test_search_runtime.cjs)
- [登录与验证](../source-runtime-abi.md#书源登录)按源隔离。合法地址才提供网页入口。登录、验证和返回须对应当前路由和原请求。健康检查走真实浏览和章节路径，失败不冒充没有内容。[网页会话](../../scripts/test_source_web_sessions.cjs) · [验证](../../scripts/test_source_web_challenges.cjs)

## 私有书库

Komga、Kavita、Suwayomi、WebDAV 和 OPDS 逐级导航。保留每级筛选、分页和滚动位置。直达时回原入口。续页失败保留已有列表，只重试失败部分。换词、换服务器或退出后丢弃旧结果，错误信息不暴露请求、地址和凭据。

- 书架、历史和足迹按服务器与作品身份回到原内容。OPDS 用可复核的目录、出版物或原搜索意图定位。WebDAV 在后台解析并自然排序，按需读图。[OPDS](../../scripts/test_opds_parser.mjs) · [WebDAV](../../scripts/test_webdav_propfind.mjs)
- Suwayomi 分清本机和服务端的书架、下载队列与操作。服务端移出失败只核对原作品归属，不顺带保存草稿或刷新图源。跨设备恢复不靠同名猜配。具体范围见[服务端接入](../plans/active/suwayomi-11-independent-acceptance.md)和[失败恢复测试](../../scripts/test_suwayomi_recovery.cjs)。
- Suwayomi 的接口和图片从首次请求起选 HTTP/1.1，保留 HTTPS 和证书校验。仅在系统无法解析 `.local` 时使用指定 IP 的 RCP 请求，API 23–25 在这条路径仍由系统协商。HTTP/2 帧错误无法判断写操作是否已执行，保留错误码，不据此重发。UI_LOGIN 仅用 JWT 到期时间缩短续期窗口。并发请求共用一次续期，图片只在原会话的 Bearer 请求被 401 拒绝后重取一次。只有确认刷新令牌被拒绝才重新提交登录信息。
