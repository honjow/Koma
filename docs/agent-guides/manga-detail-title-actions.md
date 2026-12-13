# 作品详情标题栏动作

所有来源、所有作品共用同一套标题栏动作，由宿主渲染，不由源或页面各自实现。

## 固定顺序

最多三个可见位，从左到右：

1. WebView（地球图标）：在应用内网页打开当前作品页。
2. 分享（系统分享图标）：分享当前作品页链接。
3. 更多（四点）：章节、作品信息和打开方式等分组菜单。

## 显示条件

- 只有 `webActionsAvailable` 为 true（作品有合法的 HTTP(S) `webUrl`）时，WebView 和分享成对出现；不允许只显示其中一个。
- 没有合法作品页地址时，两个都不显示；宿主不得根据作品 ID 猜地址，也不得用源主页代替作品页。
- 更多始终按现有条件显示。在线作品的链接分享不在更多菜单重复。「在浏览器中打开」只放在更多菜单。
- 本地作品有唯一归档时，更多菜单提供「导出原文件」「分享原文件」。选择「读取原文件」导入的作品还提供「重新关联原文件」。标题栏的链接分享条件保持不变。章节和原件的内容范围见[本地导入与导出规则](koma-rules.md)及工作单 #484。
- 更多菜单打开时读取实际按钮的位置，随后由同一路由的稳定节点承载。打开作品后的后台回填可以更新标题栏按钮和正文，已打开的菜单继续留在原位。离开作品路由时关闭本次菜单。依据见 CURRENT_STATUS #428。
- 标题栏不再有独立的刷新按钮；刷新走下拉刷新和更多菜单。第二个系统图标是 `sys.symbol.share`，不是刷新。
- 书架上的在线作品在更多菜单的作品分组提供「更新策略」。它设置该作品是否参与批量检查，并在有可用预测时显示预计检查日期。详情刷新可以直接检查「仅手动检查」的作品。批量规则以[书架更新规则](koma-rules.md)为准。
- 「封面图像增强」在商业版未开通会员时于选项旁显示金色 VIP。标识与点选后的权限判断共用当前权益。

## 源的责任

- `get_manga` 返回 `links: [{kind: "source", url: "公开作品页"}]`，或返回 `url`；宿主据此决定两个按钮是否出现。
- 源只提供公开作品页地址，不新增自己的 WebView/分享按钮，也不要求宿主按源 ID 写特例。
- `websitePolicy.publicWorkUrlDomains` 只限定允许公开的作品域，不生成 URL。
- 缺少作品页链接是源数据缺陷：补一次 `links`，所有宿主入口统一生效。

## 实现依据

- `entry/src/main/ets/pages/Index.ets` 的 `mangaDetailTitleBarOpts`：`webActionsAvailable` 为 true 时先 push WebView，再 push 分享，最后 push 更多，`maxCount: 3`。
- `MangaDetailPage.mangaWebUrl()` 优先读 `manga.webUrl`，否则读 `manga.url`；`shareMangaLink()` 使用同一 URL。
- `model/MangaWebLink.ets` 的 `sourceMangaWebUrl()` 优先取 `links` 中 `kind=source` 的地址。
