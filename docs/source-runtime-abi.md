# Koma 源包与运行 ABI

本文规定 Koma 如何安装书源包、调用 WASM 模块和解释响应。接口由 Koma 主项目维护。书源可独立选择开发语言、SDK 和分发方式。

[包和索引](#包和索引) · [调用约定](#wasm-调用约定) · [能力协商](#宿主特性) · [浏览与搜索](#浏览与搜索) · [目录](#作品与章节身份) · [网络](#站点规则声明) · [登录](#书源登录) · [正文](#正文与图片)

## 包和索引

从零开始可先阅读[书源开发指南](source-package-sdk.md)。[离线示例](../examples/offline-source)可以生成下列两种交付物。

1. **本地安装包**　将清单、WASM 和图标直接放在 ZIP 根目录，使用 `.koma` 扩展名。清单的 `icon` 指向包内图标。填写 `wasmSha256` 时，对归档前的 `source.wasm` 字节计算 SHA-256。
2. **订阅目录**　以 HTTPS 提供 UTF-8 的 `index.json`，根为条目数组。也接受含 `sources` 数组的对象。每项的 `id`、`name`、`version`、`lang`、分级和最低版本应与对应包一致。`pkg` 指向相对路径下的 `.koma`，`icon` 指向可单独下载的图标，`sha256` 是整个安装包的 SHA-256（64 个十六进制字符）。可在同目录放置 `repo.json`，例如 `{"meta":{"name":"示例订阅","website":"https://example.org/"}}`，供客户端显示名称和主页。

包内使用 `manifest.json`、`source.wasm` 和一个与 `icon` 同名的图标。清单填写稳定的 `id`、`name`、`version`，并以 `lang`、`nsfw`、`contentRating`、`author`、`description` 等描述内容。包结构和声明分别由[导入器](../entry/src/main/ets/sourceRuntime/SourcePackageImporter.ets)和[元数据校验器](../entry/src/main/ets/sourceRuntime/SourcePackageMetadata.ets)检查。

语言代码 `all` 表示“多语言”分类，不是“全部语言”筛选总开关；语言枚举与源身份保持原值，筛选按各语言项独立选择。

### 安装能力声明

索引条目与包内清单声明相同的依赖。例如某源必须使用随包图片处理器，但可以在缺少文字布局时返回旧模板。

```json
{
  "requiredHostFeatures": ["source_required_image_decode_wasm_v1", "source_image_input_v1"],
  "optionalHostFeatures": ["source_text_layout_v1"]
}
```

- `requiredHostFeatures` 非空时，宿主逐项核对[安装时可确认的能力](../entry/src/main/ets/sourceRuntime/SourceHostFeatures.ets)（`sourceHostFeatures()`）。缺任一项或遇到未知必需项时，阻止安装或替换，保留现有包。索引负责预判，导入、恢复及冷启动还会核对本地声明。能力不授予权限。
- `optionalHostFeatures` 只描述可降级的扩展。未知可选项不影响安装。书源须按[本次调用](#宿主特性)决定是否使用，缺少时隐藏相应选项或返回基础结果。登录、会话、请求环境、交互续接等动态条件不能作为安装依赖。
- 两个字段均可省略。每个数组最多 128 项，标识匹配 `^[a-z][a-z0-9_]{0,95}$`，数组内及两组之间不允许重复。非法声明拒绝解析。
- `minAppVersion` 使用 `MAJOR.MINOR.PATCH`。没有必需项时沿用版本比较（含 `-pre` 规则），只声明可选项也不改变原门槛。有必需项时，数值仅供不识别能力声明的旧 App 拦截，生成包时统一填写首个支持该协议的稳定版门槛。迁移前须覆盖原门槛保护的全部必要行为，仍依赖未建模修复的包继续用原版本规则。

## 站点规则归属

站点的 URL、接口路径、响应结构、占位图、业务错误、正文文案、排版参数及图片还原算法由书源解析或声明。宿主验证声明，执行通用网络、缓存、排版、解码和权限检查。

禁止宿主按书源名称、ID、包版本、站点域名、URL 片段、文件名、私有字段或固定文案识别站点并改变行为。此要求同样适用于诊断、重试、缓存命中和离线下载。不得在公共请求层为某个地址额外解析业务响应或记录其内容。源 ID 和版本仍用于身份校验、缓存隔离和权限管理。

新增能力须定义可复用的输入、限制、失败语义和旧宿主回退方式。已有协议值仅用于读取旧包和历史数据，禁止新增以站点命名的模板或处理器。验收时对照不同书源的同类输入、旧包和旧缓存，确保一个站点的规则不会改变其他站点的结果。

## 扩展与兼容

订阅索引用于发现和安装，运行时读取已安装包的清单和操作返回值。书源 ID 用于区分身份、缓存和会话，不授予额外权限。

可选包扩展按职责放在独立字段，定义本扩展的版本、字段语义和缺省行为。宿主跳过无法识别的可选扩展，基础操作沿用现有格式。可选运行时能力使用已有请求信封和能力协商。影响基础使用的依赖见[安装能力声明](#安装能力声明)。

新增字段要定义版本、缺省行为及兼容方式。发布前用最低支持版本和支持新增能力的版本分别验证安装、更新和实际调用。

## 调用路径和操作

### WASM 调用约定

模块导出线性内存 `memory`。以下地址和长度均为 32 位整数，长度以字节计。实现可参考[示例的导出和缓冲区管理](../examples/offline-source/src/lib.rs)。

- `koma_source_init(ptr, len) -> i32` 接收宿主提供的初始化数据，返回 0 表示成功。
- `koma_source_info() -> i32` 无参数。其余下表操作使用 `(ptr, len) -> i32`，输入是宿主借出的 UTF-8 JSON 请求，不能在调用结束后继续使用该内存。请求包含 `type: "request"`、`version: 1`、`operation`、`sourceId` 和 `args`。读取宿主能力时使用顶层 `hostFeatures`。
- 返回值是非零结果地址。起始 16 字节依次为四个小端 u32，分别为魔数 `0x4B4F4D41`、标志（成功 1，失败 0）、JSON 字节数（1 至 1 MiB）、保留位 0。紧接 UTF-8 JSON，无需结尾空字符。
- 响应包含 `type: "response"`、`version: 1`、对应的 `operation` 和布尔值 `ok`。成功时返回 `data`，失败时返回 `error` 对象，包含 `code` 和可安全公开的 `message`。宿主复制结果后调用 `koma_source_free(ptr)`，由模块释放结果。详见[原生适配器](../entry/src/main/cpp/wasm_runtime_adapter.cpp)。

### 操作与导出名

| operation | WASM 导出 |
| --- | --- |
| source_info | koma_source_info |
| search | koma_source_search |
| get_manga | koma_source_get_manga |
| get_chapters | koma_source_get_chapters |
| get_pages | koma_source_get_pages |
| get_comments（可选） | koma_source_get_comments |
| get_listings | koma_source_get_listings |
| get_manga_list | koma_source_get_manga_list |
| get_home | koma_source_get_home |
| get_filters | koma_source_get_filters |
| get_settings | koma_source_get_settings |
| get_image_request | koma_source_get_image_request |
| get_authentication（可选） | koma_source_get_authentication |
| refresh_authentication（可选） | koma_source_refresh_authentication |
| authenticate（可选） | koma_source_authenticate |
| logout（可选） | koma_source_logout |

宿主依据包声明、模块导出及本次调用的授权决定操作能否执行。仅导出函数不能取得相应权限。

## 宿主特性

以**本次请求**的 `hostFeatures` 数组为准。它描述可用的协议扩展，不是授权列表。没有该数组或缺少某个标识时，书源应省略对应字段和选项，使用兼容路径。若必要能力缺失，返回 `host_feature_required`。操作本身不支持时使用 `unsupported`。

[能力生成逻辑](../entry/src/main/ets/sourceRuntime/SourceHostFeatures.ets)根据操作、运行环境和书源声明生成列表。以下条件会影响调用结果。

| 条件 | 宿主提供的能力 |
| --- | --- |
| 有效的语言环境 | `source_localization_v1` |
| 评论请求 | `source_comment_replies_v1` |
| 支持当前调用内的数据引用 | `source_body_v1`、`source_http_body_v1`、`source_image_body_v1` |
| 支持独立 HTTP 连接配置的系统 | `source_http_profiles_v1` |
| 操作可追踪触发验证的请求 | `source_http_challenge_cause_v1` |
| 同时支持交互续接的前台搜索 | `source_interaction_resume_v1` |
| 调用可在详情和目录间共享数据 | `source_detail_chapter_context_v1` |
| 安装包声明了有效的限速窗口 | `source_request_limits_v1` |

容量限制读取 `hostCapabilities`，具体字段见[可组合数据通道](#可组合数据通道-v1)。只有无参数的 `source_info` 不接收请求环境。

### 书源界面语言

支持本地化的请求包含以下顶层字段。

```json
{
  "hostFeatures": ["source_localization_v1"],
  "environment": {"version": 1, "uiLocale": "zh-Hant-HK", "localeFallbacks": ["zh-Hant-HK", "zh-Hant", "zh"]}
}
```

只有有效的 v1 环境才协商 `source_localization_v1`。`localeFallbacks` 先核原始项数最多16，规范化后必须逐项等于 `uiLocale` 生成的完整候选链，拒绝额外项、重复项及换序，不先去重后放行。此能力只提供 UI 语言，不改变作品内容语言、HTTP `Accept-Language`、Cookie、UA 或权限。翻译只改变显示文字，不改变设置键、默认值、选项值、筛选 ID、作品或章节身份与排序。没有可用环境时使用书源指定的默认语言，再回退到字段原文。

在包清单和订阅索引中，可通过 `presentation: { version: 1, defaultLocale, texts }` 提供离线译文。`texts` 按字段保存语言代码与译文的映射。支持的字段包括 `name`、`description`、`author`、`authentication.usernameLabel` 和 `authentication.passwordLabel`。旧包的 `localizedNames` 仍然有效。导入、备份恢复和分享均保留译文，显示时才选择语言，不修改原始字段或认证声明。

宿主先精确匹配请求语言，再按地区、文字系统和语言回退。无法匹配时对 `defaultLocale` 重复该过程，最后使用原文。中文优先使用显式指定的文字系统，未指定时根据 HK、TW、MO 推导 Hant，根据 CN、SG 推导 Hans。不能按对象中译文的排列顺序选择语言。

语言代码最长 63 个字符，每个字段最多 16 项。名称、作者和认证标签最长 128 个字符，简介受包和字段大小限制。无效译文仅影响相应字段，宿主仍可导入书源包。译文无需额外的 ZIP 文件或可执行代码。

切换语言后，宿主按稳定 ID 更新设置、栏目和筛选的显示文字，保留用户草稿和已有选项。语言不参与图片缓存、阅读记录或授权身份。

## 浏览与搜索

`home` 表示源的独立首页内容，不能仅把已有热门、最新等列表的第一页包装成同义首页。只有列表的源声明 `home: false`，由宿主直接进入既有默认列表；为兼容 ABI 保留的 `get_home` 导出返回 `not_implemented`，宿主不调用该导出。真实首页及其分区与完整列表的关系仍由源约定决定，宿主不能因为部分卡片相同就隐藏首页。

- 单源搜索允许某一页因语言等既有筛选而没有条目，但仍返回有效的下一页游标。宿主保持已有结果，沿仍有效的同一次查询继续取页，直到增加条目或源明确结束；不依赖没有行变化时不会再次触发的列表到底事件。每个成功游标分别提交，失败及验证只重试随后失败的一页；查询、源包或设置改变后不得继续。重复游标按响应错误处理，不伪造搜索结束，也不改变请求通道的限速、期限或权限。

### 列表卡片摘要

`search`、`get_manga_list` 及首页分区的作品项可在协商
`source_manga_list_info_v1` 后返回可选的有序 `listInfo`，不改变 JSON 信封版本：

```json
{"id":"manga:123","title":"作品名称","listInfo":[
  {"type":"text","label":"更新","text":"第123话"},
  {"type":"text","text":"作者名 · 连载中"},
  {"type":"tags","items":["奇幻","冒险"]}
]}
```

源决定实际信息、文案及顺序；最新章节、更新时间、评分等均用文字项表达，
无需逐项新增宿主字段。每张卡片最多三项；文字不超过512个UTF-8字节，
可选标签不超过96字节；标签数组最多八项，每项不超过96字节。所有内容是
纯文本，不接受 HTML、任意颜色、字号或可执行动作。宿主在列表模式统一排版，
标题最多两行，各摘要项一行，超宽省略；网格与原点击行为保持。

只有列表响应本来取得的信息才用于摘要，不为展示逐本追加详情请求。
缺省时宿主依次利用原有 `subtitle`、作者及已知状态、明确的内容 `tags`；
旧 `sourceTags` 可能只是源名等来源标记，仍保留原数据，但不自动作为题材摘要展示。
没有内容不留空行。显式空数组表示源不要自动摘要。未知类型或坏的可选项
单独忽略，不能让整页作品消失。旧宿主未声明能力时，源保留原输出；
此增强不能使原本可浏览的源提高最低 App 版本。

### 筛选

`get_filters` 的每个筛选项可选 `scope: "browse" | "search"`：默认按查询内容区分，空白查询属于 browse，非空查询属于 search；缺省在两者均有效，兼容旧源。`type: "header"` 只携带源原文的 `name`/`label` 与可选 `description`，不产生请求值、默认值、计数或持久化值。宿主只向源提交当前作用域的值，并保留另一作用域的已保存选择；切换查询不删除选择。仅当请求顶层 `hostFeatures` 包含 `source_filter_scope_header_v1` 时，源才能返回依赖作用域或 Header 的新版 schema；未声明时必须返回该源原有 schema，旧宿主不得误暴露或消费新项。

声明 `source_filter_fetching_v1` 的宿主支持可选动态筛选数据：初次 `get_filters` 返回基础 schema 和 `supportsFilterFetching: true`，不为可选标签数据阻塞目录。实际打开筛选时，宿主以 `args.fetchFilterData: true` 再调用 `get_filters`；成功返回包含基础项的完整 schema，失败保留原目录、基础筛选及已存选择，并允许下次打开时重试。稳定动态字段须在基础 schema 声明其 ID，省略 `options` 表示选项尚未加载，不能用空数组冒充。迟到响应受源包、设置版本和页面生命周期约束，不能覆盖别的源。

`source_filter_tristate_v1` 支持 `type: "tristate"`：一个字段表示一组标签，`options` 使用原站 ID/名称，ID 不能以 `!` 开头。值为字符串数组，`id` 表示包含、`!id` 表示排除、缺省表示忽略；同一 ID 只能有一个状态。宿主复用原生多选菜单循环切换，清除此项移除整组选择。选项未加载时保留已存状态，不能因打开页面先收到基础 schema 而丢掉筛选。源未取得对应 Host 特性时，仍返回原 schema。

`source_filter_search_without_query_v1` 允许书源用 `get_filters` 的 `data.useSearchForFilters: true` 将筛选交给 `search`。筛选项声明 `scope: "search"`，基础与延迟 schema 保持同一作用域。用户选择或提交筛选时，宿主可发送 `args.query: ""`，分页、重试和网页验证仍使用同一搜索上下文。普通热门、最近更新等列表继续各用原入口。清空关键词或重置空词筛选时返回未筛选状态。旧宿主没有此声明，源保留原 schema。

`source_listing_filter_scope_v1` 支持 `get_listings` 的栏目声明 `supportsFilters: false`。宿主在该栏目不显示浏览筛选，并发送空 `args.filters`，同时保留已保存的其他栏目筛选。关键词搜索和专用筛选搜索独立生效。省略此属性的栏目沿用原行为。

### 书源设置

#### source_settings_v2（第一版线协议）

沿用 v1 请求包络和 get_settings。manifest 在 requiredHostFeatures 或 optionalHostFeatures 中列一次 source_settings_v2（各最多 128 个互异的小写特性名，最长 96）。可选 capabilities.operations 如存在须含 settings 或 get_settings。source_info 的 capabilities.settings 必须为 true 且有函数导出 koma_source_get_settings。未声明时保持原入口，缺导出或探测失败禁用相应设置，记录 source_settings_export_missing。缺必需特性返回 app_version_unsupported，安装前拒绝并保留旧包。未知可选字段忽略。旧宿主没有该 hostFeatures 项时新包返回原扁平 settings；新宿主可以读取旧包，两种宿主均不得将未知键当删除指令。

双方协商后，空对象、null 和缺版本的扁平响应均按 source_settings_invalid_schema 拒绝。合法响应 data 为 {"settingsVersion":2,"settings":[{"id":"general","kind":"section","label":"通用","children":["count"]},{"id":"count","kind":"stepper","label":"数量","minValue":1,"maxValue":9,"step":2,"default":3}]}。字符串上限以 UTF-16 计。data 序列化至多 131072，1–128 个字段，每项 id 唯一（字母开头，后接字母数字、点、下划线或短横，最多 64），label 1–128，description 及 disabledReason 最多 512。下列规则整体校验，非法类型、缺省值非法、未知 kind 或未知版本返回 source_settings_invalid_schema，不渲染部分表单。读写均不执行包表达式。

* section、subpage 的 children 为 1–64 个已定义 ID，每个孩子全局只属于一个父节点，按数组顺序展示；未引用项按声明顺序组成根。树含叶最多 6 层。status_card、notice 只展示公开标题和说明。这四种节点无 default，不产生设置值。
* 普通字段必须有同类型 default。string 最多 2048，沿用现有 validation。boolean、select、multiselect、range 保持原类型。options 为 1–128 个唯一 {id,label}，id 最多 128，label 最多 128；单选允许显式空 ID。number、slider、stepper、range 使用有限数 minValue < maxValue、正 step 和可选 unit（最多 16），绝对值至多一亿，区间最多十万步，按 minValue 对齐（步数误差至多 1e-8）。旧数值不钳位。
* url 和可选 options 预设 id 只允许不含用户信息、查询、片段、转义或控制字符的 HTTPS 主机和路径，最长 2048。只作为偏好，绝不扩展网络和重定向权限。
* token_list 明示 storageFormat 为 array 或 delimited_string，后者 delimiter 从 , ; | 、 ， ； 中选一个，caseSensitive 为布尔，itemValidator 为 text 或 identifier（字母数字点下划线短横）。最多 128 项，单项 1–128，不含分隔符或首尾空白。按比较方式去重，保留首个原值。可选 options 的 displayLabel 或 label 仅显示。args.settingObservations 同 ID 项仅作建议。无法无损往返的旧值保留原文，用户确认后才转换。
* priority_list 的 options 定义全部已知项。default 为按默认顺序排列的字符串数组，每项 p1:+ID 或 p1:-ID，正负表示启停，ID 符合字段 ID 规则。旧裸 ID 视为启用，缺项按默认追加，重置保留未知项及启停。旧 ID 不合法、重复或补齐后超过 128 项时，保留原文并禁用排序与重置，不影响其他字段保存。key_value_list 为字符串数组，每项 k1:小写键=值，按第一个等号拆分，最多 3 个不同键。仅接受 accept、accept-language、cache-control，值为 1–128 个字符，按键分别校验媒体类型列表、语言范围列表（均可附 q 权重）或 no-cache、no-store、no-transform、only-if-cached 和带整数秒的 max-age、min-fresh、max-stale，禁止 Cookie、Authorization、Host、Origin 及变体、凭据和换行。非法旧头隔离，禁止发送、导出和重存。未识别的非敏感旧编码原样保留。沿用原设置记录和 RDB 数组顺序，不写对象或额外列。
* visibleWhen、enabledWhen 各允许一个条件，分别为 {settingId,equals:boolean}、{settingId,values:string[]}（单选）、{settingId,contains:string}（多选）或 {authenticated:boolean}。认证只读宿主当前会话。recomputeOnChange 为最多 16 个不同输入 ID，变化时仅在本地重算显示、可用性与摘要。子页和状态说明按依赖顺序显示选中项标签、有效数值或列表计数，最多 8 段共 512 字符，不拼接自由输入。依赖含条件和父级，拒绝环、悬空、错类型或超过 16 层。每次编辑最多遍历 128 个节点，不递归写值或调用源。
* 打开表单时复制已保存值和默认值。恢复默认只改该字段草稿，隐藏和禁用保留值，取消不落盘。校验失败 source_settings_invalid_value，过期编辑 source_settings_stale，保留原记录。单次原子提交，仅覆盖用户更改；恢复只合并备份中存在的安全字段，缺失的源、未知安全键和与只读节点同名的旧值均保留，凭据仅走安全会话。错误只传固定码，不记录输入。


- 源设置须有真实 schema 及实际消费。schema 空/失败不显示空入口，也不污染已保存设置的全局状态；存储读取失败保留有效入口并报告具体阶段，不使用“设置验证失败”泛化提示。cookies、userId、token 不因存在导出而开放普通明文持久。
- 文本输入设置的 `description` 是源提供的格式说明，表单在输入框下完整显示；已有输入值时仍保留，不用 placeholder 替代。没有说明的字段沿用原布局。

源设置可声明 `visibleWhen: {settingId, values}`，按指定普通单选字段的当前草稿值控制该行是否显示，隐藏后保留用户值。单选项显式声明空字符串并提供标签时，空字符串是可选择的值。文本项可声明 `validation: {kind:"non_blank", message}`，保存前拒绝去除首尾空白后为空的输入。旧宿主按已有字段渲染，源请求仍以当前选项决定实际行为。

`source_setting_uuid_list_v1` 支持文本设置 `validation: {kind:"uuid_list", message:"..."}`。用逗号分隔，每项去除首尾空白后必须为小写 UUID（版本 1–5，variant 8/9/a/b）。整体为空白有效，空项或尾逗号无效。

`source_setting_positive_integer_v1` 支持 `validation: {kind:"positive_integer", message:"..."}`。值为 1 至 2147483647 的整数，允许前导 `+`、前导零及基本多文种平面内的十进制数字。保留输入原文，不去除空白。空串、浮点、溢出和补充平面数字无效。

`source_settings_context_v1` 允许 `get_settings` 通过 `args.settingValues` 读取本源已保存的公开设置，供设置键或类型变化时继承原选择。顶层 `settings` 仍为空，`network:false`。成功读取但没有已保存的值时传 `{}`，读取失败则省略该字段。书源仅在宿主声明能力且提供上下文时启用新设置结构，缺少任一条件时保留旧设置及请求方式。读取不会修改设置或版本号，也不会带入凭据或其他源的数据。

`source_setting_observations_v1` 允许书源从章节目录收集公开的设置候选值，例如扫描组名称。`get_chapters` 成功时可返回 `data.settingObservations: { key: string[] }`。宿主核对安装和设置仍有效后，按源合并去重，在 `get_settings` 的 `args.settingObservations` 中回传。宿主跳过全空白项，保留其他字符串原文。书源负责排序、去除首尾空白和大小写比较。候选值不得包含凭据、Cookie、HTML 或执行指令。

候选值独立保存，不改变用户选择、设置版本、页表缓存或书源列表。写入失败时保留旧候选，目录仍然可用。清除设置时保留候选，卸载时删除。原版候选随备份恢复，兼容缺少该字段的旧备份。声明 source_settings_v2 的包新增候选仅在本进程的同源观测仓合并，卸载、恢复或失效时清理，不写入旧候选备份，既有备份内容不因升级删除。

### 作品详情

`get_manga` 的 `data.manga.description` 仍使用字符串。纯文本保留原有换行。简介可使用原生 Markdown 渲染支持的链接、加粗、斜体、列表等格式，折叠预览和展开均支持长按复制。只有用户点击 HTTP(S) 链接时才交给外部浏览器。

`source_related_manga_v1` 允许 `get_manga` 在 `data.manga.relatedManga` 返回可选的同源作品卡片数组，使用现有列表卡片的身份、标题、封面及公开图片请求字段。宿主保留原顺序，跳过本作、重复和无效条目，最多读取前 100 项。详情仅在有有效条目时通过现有更多菜单显示「相关作品」，用同一书源的普通详情入口打开卡片。缺省或空数组不改变现有详情与阅读，宿主不会为此发起额外的源调用。

`source_detail_chapter_context_v1` 允许详情页、书架检查等调用方在同一次作品读取中共享详情和目录数据。源可在成功详情的 `data.chapterContext` 返回非敏感 JSON 对象，宿主仅在同一仍有效的事务中将其原样传入随后的 `get_chapters` 的 `args.chapterContext`，分页共用；不写缓存或日志，不跨刷新、源包或设置变更、其他作品或精确章恢复使用。源须核对上下文的版本和作品身份，缺失或不完整时沿用原请求路径处理；旧宿主不声明该特性。

### 原站评论

源包可声明 `comments: {version: 1, scopes: ["manga", "chapter"]}`，按站点实际支持选择作用域。它独立于旧 `operationCapabilities`。旧宿主忽略该字段，新宿主跳过未知版本。书源可继续沿用原有最低 App 版本和章末文字页。

宿主声明 `source_comments_v1` 并调用 `get_comments` 时，`args` 包含 `scope`、当前源的 `mangaId`、章节作用域下的实际 `chapterId`，以及可选的 `cursor`。第一页省略 cursor。源使用自己的会话和站点访问规则，保留原站评论顺序。

成功响应的 `data` 包含 `items` 和可选 `nextCursor`。每条提供当前列表中稳定的 `id`、纯文本 `author` 和 `content`。可选 `createdAt` 使用 ISO 8601 或原站时间文本。源已明确标为删除的条目可传 `deleted: true`，此时作者和正文均为空。没有评论返回空数组，未提供下一页时省略 cursor。站点拒绝、网络及数据错误按原错误约定返回。

评论独立于 `get_pages`。用户打开面板后才读取，末项可见时加载下一页。关闭面板或源身份、设置变化后，过时响应由宿主丢弃。此扩展只有读取操作。

支持楼中楼的宿主在 `get_comments` 请求同时声明 `source_comment_replies_v1`。源可在顶层评论返回非负整数 `replyCount`，正数表示可读取该楼的公开回复，缺省时宿主不显示展开入口。包继续声明原 `comments.version` 和作品／章节作用域，无需额外声明。旧宿主仍收到原来的顶层列表与分页。

展开某楼时沿用 `get_comments`、原作用域和作品／章节 ID，增加 `args.parentCommentId`，值为该顶层评论的 `id`。响应的 `items` 只包含该楼的回复，`nextCursor` 仅供该楼续页。顶层列表和各楼分别保存游标，首读各自省略 `cursor`，源应拒绝混用。回复加载在现有评论面板内由用户触发，读取失败可重试同一游标。

## 作品与章节身份

书源负责提供稳定的作品和章节标识。身份声明按所属书源、作品及可区分的章节版本解释。外部平台的标识接入复用这一职责，外部备份的解析、书库合并和续读位置由宿主功能处理。

### 章节身份兼容

在清单的 `websitePolicy.chapterIdentity` 中声明旧章节 ID 的匹配规则。按 `workPrefix/workSuffix`、`chapterPrefix/chapterSeparator/chapterSuffix` 拆分作品和章节槽位，再由 `titleSeparator` 或 `encodedLegacy` 处理完整标题或旧编码。旧 ID 匹配继续保护已有页表、下载和阅读进度。缺标题或存在歧义时保留原目录。

`source_chapter_identity_v1` 支持以完整标题区分章节。只有同一作品、章节位置和完整标题唯一匹配时才复用旧 ID、页表、进度及下载。无法消除歧义时保留原目录。使用此扩展的设置仅在宿主声明能力时启用。

### 迁移外部备份

订阅索引可用 `mihonSourceIds` 列出十进制来源编号字符串。恢复时即使没有安装任何书源，也能按唯一编号定位安装项。旧索引缺少编号时可按唯一同名项提示安装。这个提示不写入作品关联。安装或启用后先按包内声明处理当前作品，再做后台搜索。只有无法定位来源或无法关联作品时才需要手动查找作品。

通过清单的 `mihonImport` 声明兼容的来源编号及地址转换规则。编号按字符串保存。宿主按唯一声明的来源及转换后的作品 ID 关联书架，防止不同语种的版本因同名或共用封面被合并。联网匹配只在已启用的对应书源进行。转换规则可以处理裸 ID、站内路径或固定 HTTPS 前缀，宿主只把转换后的标识交给现有源接口。章节规则默认对照完整 ID，源还可用 `targetIdSegment` 指定按冒号拆分后从 0 开始的稳定标识位置，例如章节 ID 附带可变页数时。只采用同一作品目录内唯一的匹配。只有书源同时声明 `samePageOrder: true` 且章节通过明确规则匹配时才恢复原页。规则随安装包加载，旧安装包及旧客户端继续使用已有接口。

当备份地址有 `/作品/ID/` 和 `/作品/ID/标题` 两种形态时，作品规则可在原 `pathSuffix: "/"` 的基础上声明 `pathTitleAfterId: true`。支持此选项的宿主只使用第一个路径段的作品 ID，旧宿主仍按原前后缀规则处理。可直接确认的作品 ID 和备份数据一起保存，打开该作品时再获取当前目录并迁移章页进度。

备份章地址含有多个路径段时，章节规则可用 `pathIdSegment` 指定去除固定前后缀后按 `/` 拆分的稳定标识位置。`0` 指第一段，`-1` 指最后一段。前缀为空时允许省略开头的斜杠，未声明固定后缀时允许一个结尾斜杠。目标章节仍只在当前作品目录内查找。

备份章地址同时带有作品 ID 和章节 ID 时，章节规则可在固定的 `pathPrefix` 之后用 `pathWorkIdSeparator` 分开两个 ID。前一个 ID 按作品规则的 `idPrefix` 和 `idSuffix` 验证必须属于当前作品，后一个 ID 按章节规则转换，标题片段 `#…` 不参与比较。此规则可和 `targetIdSegment` 一起使用。旧宿主仍按原有规则处理，基础浏览和阅读能力兼容。

宿主独立保存已确认的书源对应关系，便于查询失败后按原地址重试。历史续读优先用已确认书源的地址规则。缺少规则或直查失败时，仅在该源内核对候选身份。确认作品及可用目录后再写入作品关联。

### 章节顺序与分组

章节可选 `readingOrder` 表示同一阅读序列中的位置，独立于展示用 `chapterNumber`／`volumeNumber`。源提供有限、非负的 `readingOrder` 时优先使用该值，并保留 `readingGroup`／`continuationEligible` 分组许可。同组显式阅读位置重复须由源区分，或按源声明的替代版本处理。未提供阅读位置的旧目录按下述兼容规则处理。依赖此字段的源仅在 `hostFeatures` 含 `chapter_reading_order_v1` 时输出对应续读约定，旧宿主保留原章节输出。仅供手动选择的章节 必须输出 `continuationEligible:false`，不能省略后混入旧目录推序；普通单章和未协商的旧输出保持原有约定。宿主的详情快照、入库、目录更新、持久化和 Reader 会话使用同一字段。

`chapter_reading_variants_v1` 支持源以 `readingVariantGroup` 声明同一话的多个可读版本。每组必须使用同一阅读序列和显式 `readingOrder`，且组名在该序列中只对应一个位置。可选 `readingVariantSequence` 指定可跨译本续读的序列，此时 `readingGroup` 继续标识原译本组，阅读器优先选同组。缺省时，序列仍由 `readingGroup` 标识，阅读器在替代版本中优先匹配 `scanlator`。自动前后章和预载保留当前手选版本，其他位置无同组时按稳定章节 ID 选取。所有版本保有独立章节 ID、阅读记录和手动入口，批量已读和导出仍按原组处理。源在宿主未声明能力时只发原有的章节顺序和分组。

- 新作品默认按图源倒序展示；已有作品沿用已保存的图源目录展示方向；菜单的「正序／倒序」表示阅读时间方向，不能把网站原数组一律称为正序。源声明 `newest_first`（或完整阅读位置递减）时，原数组展示是倒序，正序展示需反转；旧保存的 `forward/reverse` 仍代表原数组方向，只换算菜单含义，不翻转用户已保存的列表。方向来源只使用源声明或同组阅读位置，不能用章节号或名称给显示方向下结论。章节编号、上传日期、名称排序分别使用源提供的 `chapterNumber`、`publishedAt` 或兼容的 `dateUpload`、`title`。缺少编号或日期时保留缺失语义。选用其它依据时，开始阅读和同一已核实阅读组内的上下章也使用该依据的正向顺序。同值保留原有阅读关系，列表的正反序只改变显示。章节 ID、读态、版本分组以及手选限制继续沿用。
- 完整目录到齐后，宿主按目录位置为无显式阅读位置的普通目录和旧分组生成 `readingOrder`。声明了 `chapterOrder` 就用该方向。旧源未声明时，同组有效卷／话号的相邻变化只用于识别目录整体正反向，平局或没有证据时沿用源返回方向。每章保留在目录里的相对位置，话号缺失、重复或个别跳号均不会重排章节。已有显式阅读位置、替代版本或明确排除的条目遵守源约定。旧库合并数组、详情显示顺序和未完成的分页都不用于生成位置，已从新目录消失的旧章保留原页表和进度。
- 从作品入口开始阅读时，先恢复有效进度。没有进度时，单一阅读组已给出完整且不重复的位置，就按这些位置取第一个未读章节。多组、替代版本或缺少位置时沿既有来源方向及兼容规则选择，目录的显示排序不参与。

`source_chapter_exclusions_v1` 用于源主动筛掉章节时的显示语义。成功 `get_chapters` 可返回 `data.excludedChapterIds: string[]`，仅列经过完整身份/权限/元数据校验、确因当前设置被排除的完整章ID。只有完整目录的排除集合才能影响当前显示和同设置快照；失败、取消、缺页或旧身份的结果不能隐藏章节。宿主不再把这些明确排除的本地旧章节补回列表，但保留所有库章节、下载和进度；仅未出现在远端的旧章仍沿用原保护显示。全部章节均被明确排除时，宿主显示空目录，不从缓存补回旧章节。旧宿主不声明时，源不得提供或消费依赖此能力的筛选。精确章ID续读恢复允许取得被目录筛选隐藏的原章，仍须原作品归属和权限，不改变已有进度。

## 宿主边界

模块通过 `koma_host` 导入宿主函数。可用签名见[原生注册表](../entry/src/main/cpp/wasm_runtime_adapter.cpp)中的 `g_komaHostSymbols`。网络请求使用 `http_request`，HTML 解析结果用完后调用 `html_close`。

宿主管理运行时间、内存、取消和并发调度。调用之间不保证共享 WASM 内存，书源不得依赖全局变量保存会话，也不能直接操作宿主文件或接管缓存。 包体、请求和响应均受宿主大小限制。未声明能力、身份无效或操作不受支持时，宿主拒绝相应调用。

## 网络请求

### 站点规则声明

清单通过 `requestLimits` 和 `websitePolicy` 描述访问规则。安装与重载时校验，声明不替代账号授权、网页会话授权或 TLS 验证。 宿主从安装目录读取清单并核对书源身份、版本和 WASM 声明。清单缺失或无效时保留安装项，但阻止请求。重新导入字节一致的原包可以修复清单，保留订阅归属、设置和会话身份。

- `requestLimits` 最多8个滑动窗口，每项声明唯一 `group`、`permits` 和 `periodMs`。可用精确 `hosts` 或带 `prefix` 的 `firstLabels` 匹配主机，可要求指定 `requestHeaders` 存在。默认同源包同组共享，`perOrigin` 将HTTPS origin分开计数，`oncePerRequest` 使同一次HTTP调用的匹配重定向只占一次。可选 `setting.key` 覆盖次数，`windowValue` 读取「次数/秒」，`keepUntilRestart` 采用该安装首次读取的值，`maxPermits` 限制设置值。缓存命中不入队，排队可取消且不占网络超时。`source_request_limits_v1` 仅对声明有效窗口的安装包提供。

限速组由匹配的元数据、封面与正文网络请求共享。主站和图片服务可声明不同分组。

- `httpProfiles[{origin,pathPrefix?,profile}]` 对当前包的精确HTTPS origin选择现有 `firefox133`、`chrome145`、`chrome116`、`chrome131_android` 或 `fresh_http11`。前四者是空正文GET的传输兼容配置，不是验证页UA；实际请求继续复用宿主授权的UA/Cookie，并保留系统代理和TLS校验。系统代理存在或原生依赖不可用时按原网络预算回退。兼容库的版本与构建见[固定构建配方](../scripts/prepare-source-browser-http.sh)。`source_http_profiles_v1` 表示系统支持 `fresh_http11`（API 26起），该模式要求无正文、Cookie及授权头的GET，使用系统代理、证书验证和HTTP/1.1，禁止连接复用及缓存，仅跟随合法HTTPS重定向，继续使用同传输限制。

- `source_anonymous_http_v1` 使用 `websitePolicy.guestHttp` 和 `guestSearch:true`。仅该精确HTTPS origin可访问声明的 `exactPaths`、`numberedPaths` 或只允许重定向的 `redirectNumberedPaths`。数字路径声明 `prefix`、`suffix` 及可选 `numberSeparator`，数字必须为正整数。该模式只发送声明的公共Cookie，不使用账号头或系统Web会话。仅声明的响应路径可通过 `guestSearchCookie` 回传指定的公共Cookie，`guestSearchUrl` 返回实际到达地址。

- `source_dns_bootstrap_v1` 仅能由具备凭据声明的已安装包在网络操作中使用。按 `websitePolicy.dnsBootstrap` 选择域名、已提交的模式/地址设置、默认URL、公共UA和响应字段。独立请求 `{type:"source_dns_bootstrap",version:1,timeoutMs?}` 不接收源提供的任意URL、头、正文或账号材料。最多20次重定向，响应限64 KiB，取消、包替换、设置变化或精确凭据授权失效时停止。成功返回进程内 `dnsOverride:{kind:"dns_bootstrap_v1",proof:"…"}`。API和图片只可用同安装的有效proof为声明的HTTPS域及子域选首地址，保留原URL、SNI、系统证书验证和代理。不同安装不能复用proof。proof不写普通设置、备份或日志。

- `preserveRouteCover` 允许详情沿用进入时的有效封面，`routeCoverPlaceholderSuffix` 排除占位图。`publicWorkUrlDomains` 仅用于下载记录公开来源地址，继续过滤账号信息、查询和片段。

### HTTP 请求与响应

JSON POST 使用 HTTP 信封的 `body` 字段传入已经序列化的正文字符串。历史字段 `bodyBase64` 优先取值，宿主也会原样发送这个字符串。源的本地回放必须使用同样的原样正文，不自行解码或重写请求。

`source_http_batch_v1` 在原 `http_request` import 上支持 `{version:1,requests:[单请求对象]}`，每组1至5个且不能嵌套，只用于彼此独立的请求；存在响应或会话依赖时仍逐个发送。宿主先校验整组基本请求格式，再并行复用原单请求通道；每项保留源身份、会话、限速、重定向及网络超时。响应为 `{ok:true,responses:[单请求响应对象]}`，顺序与输入一致；外层 `ok` 只表示组格式有效，每项仍可能是原HTTP或传输失败，源必须逐项检查。宿主不自动重试、不缓存组结果、不扩大网络权限；未声明此特性的旧宿主沿用原逐个请求路径，无需额外的 WASM 导入。

- `source_http_response_url_v1` 供试读等需要最终有效地址的入口使用。书源在 `websitePolicy.responseUrlOrigins` 声明 1–8 个精确 HTTPS origin，并在无正文 GET 中设置 `includeResponseUrl:true`。宿主逐跳校验，沿用网络期限、限速及取消，成功信封的 `responseUrl` 保留最终地址的查询串。已授权的网页会话只用于初始 origin，其他 origin 只收到公开请求头。该请求使用实际网络响应或绑定同一请求的网络回放。普通请求及未改版书源保持原有约定。
- `source_http_response_metadata_v1` 使请求可独立选择要读取的响应信息。`responseMetadata.finalUrl:true` 返回 `responseUrl`，沿用上条的来源声明、权限与跳转检查，也支持源自行提交表单后读取最终地址；旧 `includeResponseUrl:true` 仍限无正文 GET。它可与 `wantChallengeRequestId` 一起使用。若原路径采用已声明的一次性文档接续，且可见文档通过源、会话、操作及原请求校验，回包仍返回该文档的实际地址。旧宿主可继续使用先前的请求选项和解析方式。

- `source_http_bytes_v1` 在原 `http_request` 上接受 `responseKind:"bodyBytes"`。真实网络响应按原始字节接收，成功信封保留真实 `status`，以 `bodyBase64` 携带正文，`bodyText` 为空。单次最多 1 MiB，源的输出缓冲区还须容纳 Base64 信封。默认使用原生传输。若已协商 `source_web_http_v1`，还可通过 `webFetch:{version:1}` 请求同源字节。

- `source_http_cookie_session_v1` 接受 `session:"source"`，宿主在内存中保存并复用本源实际 HTTP 响应设置的 Cookie。按书源、安装包身份、精确 HTTPS origin 隔离，遵守 Path、过期、删除和 Secure 前缀；不把 Domain 扩散到兄弟域或子域，不读取系统 WebView 或账号授权 Cookie。显式请求 Cookie 同名时优先。单 origin 最多 64 项、每项最多 4096 字符，最多 128 个 origin；无过期属性的 Cookie 最长保存 24 小时，进程退出即失效。逐跳手动处理重定向，跨 origin 去除敏感头，再匹配目标独立会话；普通原生请求保留源显式完整 Referer、缓存控制及合法浏览器公共头，不转发 Cookie、Authorization 或 Proxy-Authorization。源的显式 Referer 不是宿主授权凭据；Web grant、待完成验证及读取最终地址的请求仍沿用原 Accept/Accept-Language/User-Agent 三项过滤。沿用请求总期限、限速、取消及当前源包校验。二进制与此会话可独立或组合使用，仅限当前已启用的真实安装身份，不能与账号凭据、`nativeSession`、网页令牌、游客专用、DNS 覆盖或验证探针混用。两项能力都不新增 WASM 导入；旧源保持原行为，新源先按 `hostFeatures` 判断再使用。

### 可组合数据通道 v1

这些能力复用 `koma_host.http_request`。引用只在本次调用中有效，不可跨调用保存。

- `source_http_headers_v1`：请求 `responseMetadata.headers:true`，返回 `headers`，名称小写、值为字符串数组，保留多值，不把 Set-Cookie 交给源。它仍由原授权会话或源 Cookie jar 接收。头部总字符数最多 65536。
- `source_http_request_bytes_v1`：`requestBytes` 为严格 Base64，解码后最多 1 MiB，作为 POST/PUT/PATCH 的真实二进制正文发出，不能同时带旧正文。也可用 requestBodyRef 引用本次调用的 BodyRef（native最大128 MiB，WebHTTP上传统一最多1 MiB），宿主在发送阶段读取为二进制；这不是流式上传，两种形式互斥。旧 `bodyBase64` 字段的历史文本语义保持不变。跳转受原准入，二进制请求额外拒绝跨 origin 跳转；303 及 POST 301/302 转 GET 时清掉正文。
- `source_http_body_v1`：`responseKind:"bodyRef"` 返回 `bodyRef:{id,length}`，取代内联 bodyBase64。成功和 HTTP 错误正文都可读取，HTTP 状态不自动变成传输失败。使用原请求/限速/会话/跳转/取消检查，普通二进制请求已有的不兼容传输组合仍拒绝。
- `source_body_v1`：复用 `http_request` 调本地 RPC：`{type:"source_body",version:1,op,...}`。create 返回 bodyRef；read 使用 id/offset/length，返回 base64；write 使用 id/offset/base64，返回 ok；close 使用 id。读块最大 65536 字节，写块同限；offset 是文件中的字节位置，允许在已存在范围内覆盖或在末尾追加，禁止空洞。
- 数据限制由调用的 `hostCapabilities:{version:1,body:{chunkBytes,maxBytes,callBytes,callObjects},http:{inlineBytes,requestBytes}}` 告知，缺失表示未知，不能推断支持。当前单体 128 MiB、单调用 256 MiB/16 项、进程 512 MiB/64 项。引用仅属于创建它的源/安装/调用，不可序列化保存给后一次调用。进程启动复用专属目录并清理上次遗留的暂存文件；初始化失败时保持普通 App 路径可用，并从该次 Worker 的能力中省略数据和图片引用能力。
- `source_image_body_v1`：成功 `get_image_request` 可返回 `data:{image:{kind:"body",ref:id}}`，内容必须是已完成处理的标准可解码图片。不能和 requiredImageDecode 同用。宿主在调用退役前交接所有权，消费方只能认领一次，且核对当前安装身份；未认领 60 秒自动删除。源产物缓存绑定实际包和设置身份，阅读、预载、封面和下载复用现有图片缓存/解码/离线路径。旧 URL 描述及必需还原处理器继续按原有约定执行。

源可通过 HTTP 引用读取图片，分块处理后交付输出引用，由普通图片消费者认领。没有声明相关能力时，保持已有的图片直连或小字节正文路径。

## 网页会话

### 主页与备用站

清单的 `homepage` 用于普通导航，`webSessionOrigins` 限定网页授权范围。主页不会扩大网络权限。

`source_homepage_choices_v1` 支持 `websitePolicy.homepageChoices`，按 `setting` 中保存的值匹配 `options[{value,url}]`，最多 16 项。缺少选择或没有匹配时使用包首页。手动进入网页使用当前选择，自动验证关联发起操作的实际请求。各站点会话按精确来源隔离。

`source_public_cookie_override_v1` 支持 `websitePolicy.publicCookieOverrides[{origin,name,values}]`。只允许在同一已授权来源替换唯一匹配的公共 Cookie 项，每次跳转重新校验。

- 普通空正文 GET 携原站会话后，可跟随到当前源包明确声明的另一 HTTPS origin。逐跳核对包身份、启用状态和目标声明。跨 origin 时只保留通用请求头，目标有独立会话时使用目标会话，其余匿名读取。

- 验证页的系统 WebView UA 由宿主从当前 ArkWeb 默认 UA 派生，在 OpenHarmony 平台标记内追加 `; Android 10`，保留原有引擎与移动标识。声明网页验证的同源作品页也沿用这一派生方式，网页验证授权仍由验证入口管理。旧包精确 `systemWebAgentOrigins` 及独立的 `mobileWebAndroidAgentOrigins` 普通网页兼容规则保持旧行为。书源作者应遵循所属项目的验证页 UA 制作规范。旧包的 `webSessionAndroidAgent` 和 `webSessionUserAgent` 字段仍可读取。普通 HTTP 请求的 UA 和显式网页登录的 `authentication.userAgent` 各自适用。

### 网页验证

- 普通导航不创建验证会话、不自动重试源请求。验证/登录沿现有网页控件，绑定源、版本、安装身份、设置/查询及精确 origin。
- 浏览及单源搜索的账号按钮打开书源声明的官网账号入口。该地址可由原站按会话提供用户设置或登录；主动管理官网账号时用「完成」，遇账号要求时显示登录指引。手动网页验证只用于处理站点验证，复用同一个半模态。网页验证通过只代表站点可访问，不能据此自动结束登录。
- 明确挑战按源独立认领并串行展示，其它源继续返回；完成候选不等于站点成功，只有原请求真实成功且无挑战才可回流。关闭、取消、再次挑战、切换请求/设置/源身份或离开页面不得循环弹出及重放旧操作。

`source_http_challenge_cause_v1` 由宿主为带操作生命周期的读请求声明，包括受跟踪的统一搜索、单源搜索、浏览、详情及阅读页表。源在单个 GET 中设置 `wantChallengeRequestId: true` 后，宿主仅为该源允许的网页 origin 上返回 401、403 或 503 的实际请求附加短 `challengeRequestId`。只有源最终由该次响应产生 challenge/auth 错误时，才可将同一个 ID 放在 `error.challengeRequestId`；不得推测其他请求的 ID。宿主按 ID、源和本次页面请求身份匹配原 GET，验证后的响应仅由该次请求的重试消费；多条不同失败 GET 缺乏明确 ID 时不能猜测。验证页在加载前选择系统 WebView UA。成功后会话保存实际 Web UA，后续获准的同源原生请求随 Cookie 一起复用该 UA。取消或请求失效清除关联。旧源不使用此字段，保留单个候选的既有兼容行为，旧宿主不声明该特性。

站点的验证文档可能以不同 HTTP 状态返回。书源对可能呈现验证文档的 GET 设置 `wantChallengeRequestId: "document"`，宿主为实际收到的响应附加短 ID，不按状态码判断验证。书源识别表单后才把同一个 ID 附加到挑战错误，宿主校验本源声明的网页域和当前操作后，以该次实际请求地址打开网页。源可在 `websitePolicy.webSessionReadySelector` 声明验证成功页面的 CSS 选择器。宿主在当前仍有效的同源主文档匹配选择器后，保存会话、关闭半模态并发出原请求。选择器只判断是否就绪，重试仍由原生网络执行。缺少标志时继续保留网页和手动完成入口。普通请求继续使用原策略。旧宿主忽略新增声明，保留原网页入口。

允许自动重试的验证会话也可用 `webSessionReadySelector` 判断同源主文档是否就绪，包括没有 GET 请求标识的 POST。若已声明 `renderedDocumentFallback.readySelector`，优先使用文档交接规则。选择器匹配后，宿主仅在操作、页面和授权仍有效时保存会话并重试一次。Cookie 本身不能证明验证成功。此判断不交接 HTML，不适用于 `autoRetryOnClearance:false` 的登录和令牌授权。

- `websitePolicy.renderedDocumentFallback` 可声明 `true`（手动完成）或 `{"readySelector":"..."}`（就绪后自动完成）。仅该安装包声明且用户已在验证半模态打开站点时，宿主读取当前可见文档，并与原 GET 的源、操作 guard 和请求文本绑定；声明 `readySelector` 时，主文档可见后在有界的同一文档任务内检查已解析状态（interactive/complete）和该选择器，满足才暂存文档、关闭验证半模态并重试原 GET，无需等待第三方图片或广告全部完成。跳转、关闭或主文档失败使旧检查失效；未满足则保持验证页。文档以一次性 200 `bodyText`（`networkPerformed=false`）交给源解析。不新增 WASM ABI，不后台自动打开 WebView，也不扩大 Cookie、UA 或网络权限；未声明的源保持原路径。宿主能力名 `source_web_document_handoff_v1`。

### 网页请求

`source_web_fetch_bridge_v1` 允许声明 `websitePolicy.webFetchBridge:true` 的书源在已授权的同源网页环境中读取无正文 GET。宿主按书源、包、来源、实际 UA 及授权版本隔离会话，在需要时重建文档。每个 URL 独立请求。成功的文本结果以 200 和 `bodyText` 返回。未授权时不自动获取网页权限，取消、导航或授权变化后不交付过时结果。

`source_web_http_v1` 扩展上述通道。每次请求须明确传入 `webFetch:{version:1}`，并使用已授权的精确来源。支持 GET、HEAD、POST、PUT、PATCH、DELETE，GET 和 HEAD 不接受正文。未选择该通道时，普通请求继续使用原生传输，无正文 GET 仍可使用基础桥接。

- 上传沿用原 `body`（UTF-8文本）、`requestBytes`（严格Base64）、`requestBodyRef`（本次调用的引用ID）互斥选择。二进制上传仍仅POST/PUT/PATCH，Web上传三种正文统一最多1 MiB；引用在分配读取前检查大小，文本按UTF-8字节计数，超限在fetch前返回`request_too_large`，不得转native规避预算。引用不扩大网页权限；原native上传引用预算不变。
- 响应沿用原 `responseKind`：缺省/`bodyText`返回`bodyText`（最多4 MiB）；`bodyBytes`返回`bodyBase64`且`bodyText`为空（最多1 MiB）；`bodyRef`返回`bodyRef:{id,length}`且`bodyText`为空。BodyRef复用`source_http_body_v1/source_body_v1`的可用性、当前源/安装/调用作用域及128 MiB单体、256 MiB单调用、512 MiB全局预算。浏览器原始字节按最多65536字节分块，mailbox最多四块并对reader施加背压，宿主有数据时立即继续排空，不将整图转成一个Base64字符串。失败/取消/超时清除未完成的正文引用；只有完整且仍有效的响应交付引用。引用可直接沿既有`source_image_body_v1`交给图片缓存、阅读及下载，无需再次请求同一图片。
- 浏览器可见响应头最多64 KiB。最终URL选项、源私有Cookie session、nativeSession、webToken、游客专用、DNS覆盖及账号凭据仍不混入此通道；显式 `webFetch` 与这些组合返回 `invalid_request`。缺少BodyHost的宿主不声明相应引用能力；旧native路径原有能力不变。
- 普通 headers 与文本正文由源提供，Cookie、User-Agent、Origin、Host、连接相关和 `Sec-/Proxy-` 等浏览器禁止头由Web引擎生成，不从原生会话手动灌入。源 `Referer` 仅允许同一精确授权 origin，映射到 Fetch `referrer` 及 `referrerPolicy:'same-origin'`，跨 origin 或含控制字符明确拒绝；不静默改成隐藏页地址。依据[Fetch Request构造约定](https://fetch.spec.whatwg.org/#dom-request)。隐藏页只作同源上下文；首次准备导航 origin 根文档，不能以 GET 预取待提交的 POST 地址。
- fetch 使用 `mode:'same-origin'`、`credentials:'include'` 和 `redirect:'error'`。即使目标同源也不跟随重定向：浏览器隐藏手动重定向的状态/Location，不能猜地址或重复提交。实际收到的非重定向响应按真实 `status`、`headers`（仅浏览器可见且排除 Set-Cookie）和所选正文类型返回；空正文、HEAD/204及HTTP错误均是有效响应，不会自动切换原生通道或重发。重定向、网络、超时及大小限制错误如实返回失败，不伪造状态或正文。

- 只有确认请求尚未发出且网页通道不可用时才可回退。提交后不得因超时、空响应、取消或 HTTP 错误重放，结果标为 `retryable:false`。请求沿用原有权限、限速和取消规则。 取消或超时会使请求失效，迟到的响应不能写入缓存。诊断不得记录请求地址、请求头、正文或凭据。

- WebHTTP响应沿用原native规则登记实际拒绝URL及操作内GET因果ID；仅浏览器可见的精确`cf-mitigated: challenge`生成`accessSignal:"challenge_required"`，普通403不猜CF。匹配的已验证文本GET／可见文档一次性交接在再次Web发送前消费，仍按原请求、源包、guard及会话隔离；BodyRef不进入跨调用文本重放，POST不伪造GET探测。字节通道可用不代表站点GET访问已恢复，须按同一真实网页授权身份另验。

### 书源登录

有包声明的源明确返回 `auth_required` 时，宿主在打开该源时显示统一的登录提示和登录按钮。源声明登录方式、官方入口和字段标签，宿主负责账号表单或网页跳转、取消和返回。仅在部分作品需要登录的源可在受限操作返回同一状态，公开入口照常工作。无登录声明的旧源保留原网页验证入口。

`source_authentication_v1` 由Host公共入口消费包声明 `authentication`。`kind:"credentials"` 要求精确HTTPS `loginUrl`、`credentialStorage:"private"|"memory"`，可给 `usernameLabel/passwordLabel`。表单复用公共Modal/输入/按钮，显示真实HTTPS域与账号材料保存用途；private表示源依原协议将账号密码与token安全存入本源Asset以续登录，memory表示账号密码仅本次输入。凭据不属于普通settings、备份或诊断。`kind:"web"` 不带原生凭据保存声明，登录origin必须在包明确的 `webSessionOrigins`；复用既有Web会话、实际UA与显式完成授权。

`source_authentication_refresh_v1` 允许原生 Cookie 书源在账号页按需续期。书源只在宿主支持且所选域存在待续期凭据时，随本地状态返回 `refreshNeeded:true`。宿主确认描述与镜像、释放只读授权后，单独调用一次 `refresh_authentication`。仅允许当前登录域，不提供表单凭据。该操作返回 `data.authenticated`，不递归续期。临时网络错误不得清除原会话或将状态检查失败当作未登录。旧宿主和未声明续期的书源沿用原流程。

`get_authentication` 不访问网络。输入为本源设置和公开的 `settingObservations`，返回 `data:{authentication:descriptor,authenticated:boolean}`。凭据登录的描述必须与包声明一致。网页登录可返回当前镜像的 `loginUrl`，但类型不可变且 HTTPS 来源必须已在包内声明。`authenticate` 和 `logout` 返回 `data.authenticated`，不得附带令牌或原始私有响应。

网页登录可声明 `authentication.userAgent`，仅web类型、1至1024字符且拒HTTP控制字符；动态get_authentication必须原样回送包内值。仅该显式登录begin使用它，WebView实际加载和完成时UA必须一致，后续HTTP沿已授权会话UA。无字段包保原默认路径，不改变全局或普通源请求头。

支持 `source_interaction_resume_v1` 的前台源内搜索可以在 `auth_required` 或 `challenge_required` 的 `error.interactionState` 提供一个 1–128 字符的源内处理标记，字符限字母、数字、下划线、点、冒号和连字符。App 在现有登录或验证流程确认完成后，原查询、原筛选和原搜索页的重调收到 `hostHints.interactionResume:{kind,state}`。宿主根据原交互填入 `kind`（`authentication` 或 `verification`），原样带回 `state`。标记只随这次重调，后续分页、取消、切换来源、安装或设置变更都不能收到它。标记从不被当作会话凭据，源按当前会话和网站响应判断是否能继续。旧宿主沿用原操作重试，未声明该特性的入口仍按原有约定。

### 令牌与原生会话

`source_web_token_v1` 供登录后由官网网页存放访问令牌的书源显式使用。包的 `authentication.webToken` 声明 `version:1`、单个 `storageKey`、精确 `apiOrigin`、只读 `verifyPath` 和 `verifyIdentityPath`。用户在原网页登录入口点完成后，宿主只从已声明的 HTTPS 顶层页面读取该键，通过同站 API 确认账户及令牌有效期，然后提交到本源私密会话。允许同一 origin 或同域的 `www` 与 `api` 配对。

当前源调用使用私有 RPC `op:"web_token"` 获取会话状态和当前代标识；空会话或过期仍可按源的游客路径处理。无正文 GET 可用 `webTokenGeneration` 请求宿主仅向声明的 API origin 注入 Bearer，禁止重定向；401 只撤销实际发出该请求的一代，403 保留为服务端的权限结果。会话替换或断开后不得发布旧代的成功结果。可选的 `imageKeyDerivation:"sha512_cbc"` 仅向本次 `get_image_request` 提供 SHA-512 派生的解包参数，作品页表、图片 URL、普通设置、备份和日志均不携带原始令牌。

`source_native_cookie_session_v1` 允许原生表单和账号请求使用所选站点的私有 Cookie。凭据声明可同时增加 `loginUrls`（最多 8 个精确 HTTPS URL，每个 origin 一项，包含包内默认 `loginUrl`）和 `sessionCookieNames`（最多 16 个 ASCII 名称）。`get_authentication` 可从该列表选当前 `loginUrl`，其余声明逐项相同。Host 在读取状态后显示实际域，并只给所选 origin 发放此次凭据授权；设置变化或取消仍使原授权失效。旧凭据声明与网页会话保持兼容。

源在相关 HTTP 请求传 `nativeSession:true`。Host 要求已安装包、当前调用、声明的精确 HTTPS origin 和白名单内的请求 Cookie，每次只发一跳。此请求不读写网页 Cookie，也不进入网页验证结果交接。正常 HTTP 响应附 `sessionSetCookies` 数组，只返回声明名称的同域或 host-only `Set-Cookie`，保留每条的 Path、Expires 等属性，不按逗号拆分。取消、安装变化和跳转不交付 Cookie。源负责遵守有效期及路径，按 origin 隔离会话，官网确认身份后才通过私有 Asset 提交新代；账号材料、会话和 CDN 图片凭证不得混入公开结果。

用户在宿主表单确认登录后，宿主将随机授权引用放入原生请求上下文。账号密码不进入 WASM 请求的 `args`。只有本次 `authenticate` 调用可通过 `private_session` 的 `credential_input` 读取 `{ok:true,credentials:{username,password}}`。每一跳请求都受授权的精确 API origin 限制。取消、换包、设置变化或页面失效后不得继续请求、保存凭据或重试原操作。

书源负责签名、登录、令牌续期和 401 处理。宿主不会仅凭 401、403 或网页挑战启动账号登录，也不会自动授权 Cookie。登录成功后，只有页面仍然可见且查询、筛选、作品和章节仍然匹配时才重试原操作一次。取消时保留原错误。未声明认证方式的旧包沿用网页验证流程。

账号材料和令牌不得写入普通设置、日志或备份。宿主按安装身份和精确来源隔离会话，书源不得跨站复用凭据。

### 书源私有会话

`source_private_session_v1` 复用 `koma_host.http_request`，以 `{type:"private_session",version:1,op:...}` 区分本地 RPC；它不发送 HTTP，也不增加 WASM import。网站的游客初始化、请求签名、令牌解析及业务失效处理仍由源实现，Host 只提供不透明私有缓存、安全随机和 RSA 原语。必须依赖该能力的包应声明必需项并保护旧宿主；旧 Host 不得误走新协议。

| op | 请求及响应 |
| --- | --- |
| `begin` | 已有值返回 `state:"ready"`、`value` 和 `versionTag`；尚无值时仅一个调用返回 `state:"owner"`、`lease` 和 48 字节安全随机数的 `randomHex`，其它调用等待该初始化结束。两种结果均提供 `nowMs`、`gts`。 |
| `commit` | 提交同次调用的 `lease` 和字符串 `value`，成功返回新 `versionTag`。 |
| `abort` | 以同次调用的 `lease` 放弃初始化并释放等待者。 |
| `invalidate` | 仅删除与 `versionTag` 相等的一代值；Host 不重发源的业务请求。 |
| `clock` | 返回 `nowMs`、`gts` 和 16 字节安全随机数的 `randomHex`。 |
| `rsa_pkcs1` | 对 X.509 base64 `publicKey` 和 UTF-8 `plaintext` 做 RSA2048/PKCS1 加密，返回 base64 `value`。 |

RPC 成功返回 `ok:true`，失败只返回 `ok:false,error:{code}`。`nowMs` 为毫秒字符串，`gts` 为本地时间 `yyyy-MM-dd+HH:mm:ss`。缓存由可信 Native 调用上下文限定为当前启用的源及安装身份，源不能在请求中指定别源、命名空间或资产别名；探测和无有效调用身份的请求不得访问。调用结束或异常时宿主释放初始化权限。

私有值只向本源有效调用提供，由宿主通过 Asset 分块保存，不进入公开设置、备份或诊断。安装身份决定当前调用能否执行，会话身份决定能否复用已保存的登录。来自已启用且已绑定的 HTTPS 订阅的同包名更新，只有整包 SHA-256 与订阅一致，登录地址、授权域、Cookie 名称和凭据策略均未变化时，才可在安装提交后接续会话。已校验相同包的镜像可复用该会话。来源或授权范围变化时隔离存储，旧包的在途调用失效。清单不能自行指定存储身份。

退出仅影响当前书源会话。卸载时宿主停止对应安装的调用，只删除其私有索引及已核实的当前分块。书源无权任意删除资产。提交失败时回滚，存储错误须明确报告，禁止清空全部资产或改用明文。

该能力同时提供同源安装范围的私有 RPC `op:"peek"`。返回当前已提交的 `{ok:true,state:"ready",value,versionTag,nowMs}`，无值返回 `{ok:true,state:"empty"}`。它不认领初始化、不等待登录或续期提交，游客和已登录的普通图片请求都可以直接读取当前代。只有实际登录、续期和退出需要认领写入。

`source_private_session_replace_v1` 为原 `begin` 增加可选 `replaceVersionTag`：在同一有效源/安装/call内只认领当前仍匹配的旧代，旧值和索引保留到成功commit；提交前再次核对代际，旧代变化返回stale_version。取消、abort、分块/索引写失败保留旧代。旧无字段begin/invalidate约定不变；显式authenticate不得先invalidate，须以此替换，logout仍可明确invalidate。它不增加账号输入权，也不另建缓存命名空间。

`source_private_session_process_v1` 允许具有有效授权的调用通过私有 RPC `op:"process_scope"` 获取 `{ok:true,processTag}`。该随机值仅在当前宿主进程内稳定，重启后重新生成，不能用作设备标识。宿主不持久化或记录该值。`get_authentication` 和 `get_settings` 仍不能发起网络请求。

## 正则表达式

`source_java_regex_v1` 复用 `koma_host.http_request` 的本地 RPC：`{type:"java_regex",version:1,op:"validate"|"remove",pattern,text?|texts?}`。校验返回 `data.valid`；替换使用空串并返回对应的 `text` 或 `texts`。仅明确的语法错误返回 `ok:true,valid:false`；资源限制、执行错误或已取消操作返回 `ok:false`，源必须保留原文。该能力不发送网络请求、不新增 WASM import；旧宿主不得展示或消费依赖它的设置。匹配运行有批次预算，复杂表达式失败不冒称不匹配。

宿主使用 ICU 正则引擎。输入、设置或页面变化时丢弃过期的校验结果，不修改用户草稿。

## 正文与图片

### 封面和图片请求

公开封面的 GET 地址和请求头在列表或搜索操作内已知时，应随结果在 `cover: {kind:"url", url, headers}` 一次给出。无额外头用空对象。允许 `Accept`、`Referer`，宿主声明 `source_public_cover_user_agent_v1` 后也可提供原站要求的 `User-Agent`，声明 `source_public_cover_client_headers_v1` 后也可提供公开客户端标记 `Version`、`Webp`、`Platform`。宿主按完整描述并行发起请求，沿用书源限速、缓存身份和同图合并。镜像随生成卡片的列表操作确定。需要票据、认证、Cookie、专用传输或其他动态行为的封面仍通过 `get_image_request`，应省略 `cover.headers`。旧宿主沿用原解析路径，书源应保留该路径。

正文需要 `Referer`、`User-Agent` 等请求头时，书源声明 `imageRequest` 能力，并通过 `get_image_request` 返回 `data: {url, headers}`。阅读器从此结果读取正文请求头。页表中的 `image.url` 用来定位图片，封面请求头使用 `cover.headers`。

当站点给同一张正文图提供了同域的查询参数变体，可在 `websitePolicy.imageQueryFallbacks` 声明 `{origin, pathPrefix, status, parameter, value}`。宿主先请求原图，遇到指定状态才追加该参数并重试一次。该规则要求精确 HTTPS origin 和目录前缀，只用于没有既存查询参数或片段的正文地址，保留原页身份、请求头、加载进度与下载链路。支持 404、410、429、502、503、504。若收到验证挑战、`Retry-After` 或对应状态有源声明的业务错误，则继续按原错误处理。旧版宿主忽略此可选声明；既有 `imageUrlFallbacks` 继续用于 404 时替换域名。

`websitePolicy.imageUrlFallbacks` 的条目为 `{from,to}`，两个字段使用不同的主机名。

`source_image_response_errors_v1` 允许正文的 `get_image_request` 在 `data.responseErrors`
声明实际原图 GET 的状态含义。例如 `{"402":"image_quota_exhausted","429":"rate_limited"}`。
宿主仅消费 401 的 `auth_required`、403 的 `permission_denied`、429 的 `rate_limited`，
以及 402、403、429 上明确声明的 `image_quota_exhausted`。未知映射忽略。声明只属于这份正文请求，
不进入缓存或封面，不从响应正文猜原因，也不预请求一次图片。宿主负责实际 GET、错误本地化和
安全诊断。书源自己发出的 API 请求仍由书源解释业务失败，可直接返回结构化错误。
未声明此能力的宿主按既有行为加载，源可为新增业务错误提供旧宿主认识的降级原因。

### 文字页

直接文字页使用 `image:{kind:"text",text:{template,heading?,paragraphs,layout?}}`。先检查 `text_page_image_v1`。支持 `source_text_layout_v1` 时，书源可用 `layout_v1` 声明布局。标题由源提供，省略或传空字符串时不绘制。正文最多 1000 段，标题与正文合计 1 至 64000 个 UTF-16 代码单元。

```json
{
  "kind": "text",
  "text": {
    "template": "layout_v1",
    "heading": "后记",
    "paragraphs": ["感谢阅读。"],
    "layout": {
      "width": 1000, "paddingX": 50, "paddingY": 25,
      "headingSize": 36, "fontSize": 30, "gap": 0,
      "minHeight": 0, "maxHeight": 16384,
      "flow": "joined", "overflow": "fail"
    }
  }
}
```

布局字段均必填。尺寸是整数像素。宽度 320–1080，左右各留 `paddingX`，正文宽度至少 128。上下内边距 1–128，标题与正文字号各 12–96，段间距 0–128。最大高度 320–16384，最小高度可为 0，不能超过最大高度。

- `joined` 将正文按换行连接为一个段落，超高时仅允许 `fail`。
- `blocks` 按整段排版。超过高度时，`fail` 报错，`stop` 截止于上一段，`skipMultiline` 跳过放不下的多行段落，单行也放不下时停止。不会截断段落内文字。
- 旧包的 `webtoon-author-notes`、`dm5-chapter-comments` 保留原排版，`zaimanhua-chapter-comments` 仍需 `text_page_image_zaimanhua_comments_v1`。旧宿主未提供布局能力时，已有书源沿用原协议。

需要延迟请求的页面另需 `source_text_page_request_v1`。新页表返回 `image:{kind:"text_request",textRequest:{template:"layout_v1"}}`，宿主解析该页时发送 `args.textTemplate:"layout_v1"`。旧的延迟页使用 `zaimanhua-chapter-comments`，不发送此参数。即使宿主已更新，书源也要按原页表选择返回格式。

外层 page.id 是唯一页身份；宿主沿现有 `get_image_request` 发送该 pageId，源成功返回 `data.image: { kind: "text", text: { template, heading?, paragraphs, layout? } }`，模板必须与声明相同。`get_pages` 只发布描述，不为该页请求网络或生成图片；Reader 原图准备、预载、缩略图、分享与离线下载共用逐页准备和 PNG 缓存。此页失败走已有页面失败和显式重试，只重试该页原请求，不拒绝整章有效正文、不伪造网络图片地址、不静默略掉失败页。已下载本地页优先且离线缺页不触网。缓存按源安装身份、页、模板和设置摘要区分；旧源/设置的迟到结果不得交回当前页。

文字为普通 Unicode，书源负责 HTML 实体解码和 JSON 转义。宿主渲染 `text` 页，`text_request` 页随单页加载或预载解析，不在获取页表时逐页联网。

### 正文图片气泡

`source_page_text_overlay_v1` 是正文气泡的加法能力：仅在请求顶层 `hostFeatures` 明确声明时，源可在正文页的 `image` 对象中附加 `textOverlay: { version: 1, balloons: [{ text, x, y, width }] }`。`image.kind` 仍为 `url`，原页 ID 和 HTTPS 图片 URL 保持不变；无气泡时不输出该字段。文本为源提取的 Unicode 纯文本，不解析 HTML 或其他资源。每页最多 128 个气泡，单条 UTF-8 文本小于 4096 字节、总文本最多 65536 字节；坐标均为图像像素、有限非负且不超过 65535，width 为 1 至 65535 的整数。任何气泡不能完整解析时，源必须使整次页表失败；旧宿主未声明能力时仍返回 `unsupported_chapter_overlay`，不得退回缺字原图。

坐标和宽度均按图像像素提供。宿主按原图定位并渲染文字，派生图缓存区分气泡描述。渲染失败时不可将缺少必要对白的原图作为成功结果。

### 必需正文解码

`requiredImageDecodes` 声明必需的图片还原方式。宿主依据声明处理，不按站点推断。未知类型无法安装。若旧缓存缺少必需的还原描述，须重新取得描述。

`source_required_image_decode_jm_stripes_v1` 支持 `Page.image.requiredImageDecode:{kind:"jm_stripes_v1",rows:N}` 与 `get_image_request` 成功 `data.requiredImageDecode`。N为2至20的偶数；两处都有时必须一致，不可覆写/丢弃冲突。URI/PID保持原样。Host对实际字节先处理gzip，GIF87a/GIF89a魔数透传保动画，其他图按固定参考纵条带还原；不按URL扩展判断。读取输入遇到短读时继续读完，提前到达文件末尾则报错，不能处理不完整字节。原wire缓存保留，canonical派生按安装/页身份/算法缓存，在气泡、裁边与其它可选插件之前执行，不受“关闭图片处理”控制，封面不参与。下载写canonical并记录已解码标记，离线/导出不能二次解扰。非法hint、解码/格式/资源错误保持失败，不以原乱码冒可读图。

### 书源随包图片还原 v1

源包声明 `requiredImageDecodes: ["wasm_image_v1"]`、[安装能力声明](#安装能力声明)及旧宿主版本门槛 和完整 `wasmSha256`。在 `source.wasm` 中增加唯一的 `koma.image-processor.v1` 自定义段，段内容为独立处理器的完整 WASM。整份 `source.wasm` 由现有安装、分享和备份恢复流程验证并保留。每个声明只使用一种还原协议。使用 `jm_stripes_v1` 的包可继续使用原字段和缓存。

仅当请求的 `hostFeatures` 含 `source_required_image_decode_wasm_v1` 时，源在 `get_image_request` 对需要还原的正文或封面输出 `data.requiredImageDecode`。例如 `{"kind":"wasm_image_v1","bytes":"{}","pixels":"{\"order\":[1,0]}"}`。`bytes` 与 `pixels` 二者择一或同时提供，分别在解码前与解码后执行。每项是非空、最多 64 KiB 的 UTF-8 配置，宿主原样传入 `config_read`。省略的阶段跳过，普通图片返回原请求描述。配置只携带还原参数，放在实际图片请求中，避免把逐图材料写入章页快照。缺少能力时，源返回不兼容错误。此能力要求源为封面和正文提供完整的 `get_image_request` 请求描述，包含相应 HTTP 请求头。

同时支持 `source_image_input_v1` 时，`requiredImageDecode` 可增加两个可选字段。缺省时保持原始字节和像素处理流程。

- `autoGzip: true` 在字节阶段前根据 gzip 文件头解压一次，输入与解压结果各限 128 MiB。
- `skipPixelFormats` 仅与 `pixels` 一起使用。按字节阶段后的实际文件格式匹配，可选 `gif`、`png`、`jpg`、`webp`、`bmp`、`tif`、`avif`、`heic`、`heif`。命中时仍校验格式、尺寸与可解码性，保留编码字节和动画。不得根据 URL 后缀决定是否跳过。未命中的多帧图片不支持像素变换。

安装新版本后，宿主重新核对这类书源的封面请求。同一作品的封面仍是原地址、使用相同公开请求头且无需还原或专用传输时，可以复用原缓存。源提供的图片字节、需还原的封面和需要鉴权或专用传输的请求仍按当前安装包隔离。

执行沿用 [图片插件 ABI](image-processing-plugin-abi.md) 的导出、像素格式、沙箱和执行限制。字节阶段 `width()` 与 `height()` 均返回 0，允许使用 `bytes_len() -> i32`、`bytes_read(offset, ptr, length) -> i32`、`bytes_output_create(length) -> i32`、`bytes_output_write(ptr, length) -> i32`。输入按偏移只读，输出先声明总长，再按顺序写入。成功创建返回 0，读写返回字节数，失败返回 -1。字节输入与输出各限 128 MiB。像素阶段仅接受单帧图片，以无损 PNG 编码完整输出。两个阶段都必须返回 1 且写完输出。宿主验证实际图片格式并解码检查尺寸。字节阶段的有效编码直接保留，动画由原格式继续承载。

还原优先于气泡、裁切和可选插件。阅读、预载和封面共享当前安装与设置下的还原缓存，手动刷新重新请求描述和原响应，成功后才发布缓存。下载调用相同还原服务并保存已还原图片，离线和导出不再运行处理器。处理器仅访问当前输入和配置，输出不完整、格式无效、超时或源安装发生变化时本次加载失败。

### 可选图片插件

`source_page_image_processing_v1` 允许书源在正文图中提供 `imageProcessing`。兼容字段 `{kind:"baozi_banner",mode:"1"|"2"}` 表示两种处理强度。是否应用可选插件由用户设置决定，关闭时保留原图，不影响必需的图片还原。

图片插件由用户独立订阅，不通过 `repo.json` 自动添加。参见[图片插件订阅](subscription-image-rules.md)和[图片插件 ABI](image-processing-plugin-abi.md)。
