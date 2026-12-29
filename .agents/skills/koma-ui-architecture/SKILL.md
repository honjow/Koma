---
name: koma-ui-architecture
description: 为 Koma 界面开发、改版和代码审查查找公共组件、标杆页与防手搓清单。Use for Koma HarmonyOS ArkUI UI architecture and code review, including list scaffolds, immersive scrolling, HDS title bars, segmented controls, search, sheets, toolbars, and drag reordering.
---

# Koma UI 架构查表

与通用 `harmony-ui-development` 配合使用。本技能维护 Koma 公共组件映射与防手搓红线。

产品既定行为与特定功能约束以 [docs/agent-guides/ui-and-navigation.md](../../../docs/agent-guides/ui-and-navigation.md) 为准，只在该处维护。

## 1. 页面壳与沉浸式滚动

| 场景 | 复用组件与标杆 | 红线 |
| --- | --- | --- |
| 普通子页、长列表页 | [`SecondaryListScaffold`](../../../entry/src/main/ets/components/SecondaryListScaffold.ets)。看 [`LibraryCategoryManagementPage.ets`](../../../entry/src/main/ets/pages/LibraryCategoryManagementPage.ets) 的本地分类 | 禁在外层 `Column` 用 `topAvoidHeight + TITLE_BAR_HEIGHT` 固定 `padding` 夹住滚动区 |
| 设置子页 | `SecondaryListScaffold`。看 [`KomgaServerPage.ets`](../../../entry/src/main/ets/pages/KomgaServerPage.ets) 的设置表单 | — |
| 沉浸列表 | 看 [`SourcePackageManagerPage.ets`](../../../entry/src/main/ets/pages/SourcePackageManagerPage.ets) 的沉浸布局，使用下一行的刷新壳 | 标题栏绑定实际列表的 `Scroller`，标题栏与底栏留白随列表内容滚动 |
| 需下拉刷新的列表页 | [`PullRefreshListScaffold`](../../../entry/src/main/ets/components/PullRefreshListScaffold.ets)。[`SourcePackageManagerPage.ets`](../../../entry/src/main/ets/pages/SourcePackageManagerPage.ets) 经 [`SourceManagerList`](../../../entry/src/main/ets/components/SourceManagerList.ets) 接入 | 禁自行叠放 `Refresh` 与独立 `Scroller`，刷新与列表共用一个 `Scroller` |
| 书架主页刷新 | [`LibraryPage.ets`](../../../entry/src/main/ets/pages/LibraryPage.ets) 直接用 [`PullRefresh`](../../../entry/src/main/ets/components/PullRefresh.ets) | 参考按当前布局绑定滚动器的用法 |
| 临时编辑、筛选、确认半模态 | [`KomaModalScaffold`](../../../entry/src/main/ets/components/KomaModalScaffold.ets) 提供布局与标题栏 | 禁手搓模态顶栏或在半模态内假跳转 |
| 半模态需要接管关闭、返回或关闭后续操作 | `KomaModalScaffold` 搭配 [`KomaManagedSheet`](../../../entry/src/main/ets/components/KomaManagedSheet.ets) | 关闭与清理由 `KomaManagedSheet` 接管 |
| 确认弹窗 | [`komaAlertOptions`](../../../entry/src/main/ets/theme/KomaPopupOptions.ets) | — |
| 输入弹窗 | [`komaCustomDialogOptions`](../../../entry/src/main/ets/theme/KomaPopupOptions.ets) + [`KomaTextInputDialog`](../../../entry/src/main/ets/components/ui/KomaTextInputDialog.ets) | — |
| 瞬时反馈 | [`komaShowToast`](../../../entry/src/main/ets/theme/KomaPopupOptions.ets) | — |

## 2. HDS 标题栏、分段控件与标题栏搜索

| 场景 | 复用组件与标杆 | 红线 |
| --- | --- | --- |
| 带分段或搜索的 `HdsNavDestination` 子页 | [`SourceCatalogPageChrome` + `SourceCatalogTabs`](../../../entry/src/main/ets/state/SourceCatalogPageChrome.ets)。看 [`SourcePackageManagerPage.ets`](../../../entry/src/main/ets/pages/SourcePackageManagerPage.ets) 和 [`SuwayomiSourceCatalog.ets`](../../../entry/src/main/ets/pages/SuwayomiSourceCatalog.ets) | 由当前路由持有标题栏和分段状态 |
| 标题栏分段内容 | [`SourceCatalogSections`](../../../entry/src/main/ets/components/SourceCatalogSections.ets)，宿主使用 `SourceCatalogSectionsBuilder` | 页面级标签接在 HDS 标题栏体系内 |
| 标题栏接入 | [`Index.ets`](../../../entry/src/main/ets/pages/Index.ets) 用 `stackBuilderComponent` 挂内容，`bottomBuilder` 管留高 | — |
| 路由离开 | 同一 `Index.ets` 路由的 `onDisAppear` | 释放标题栏的 `ComponentContent` |
| 标题栏搜索 | [`SourceCatalogSearchTitleSlot`](../../../entry/src/main/ets/components/SourceCatalogSearchTitleSlot.ets) 在同一标题栏槽位切换分段与搜索 | 禁把搜索框固定占在列表上方 |
| 页面级分段 | [`KomaSegmentedControl`](../../../entry/src/main/ets/components/ui/KomaSegmentedControl.ets) 设 `immersiveTitle: true` | 禁在正文裸放缺此选项的页面级分段，保留 `komaGlass` 光感与 `$selectedIndex` 原生滑块拖动 |
| 正文局部切换，支持滑块拖动 | `KomaSegmentedControl` 设 `nativeDragSelection: true`。看 [`ComicCoverComparison.ets`](../../../entry/src/main/ets/components/ComicCoverComparison.ets) | — |
| 正文局部切换，沿用点按 | 看 [`KomgaServerPage.ets`](../../../entry/src/main/ets/pages/KomgaServerPage.ets) 的认证方式选择 | 保留既有控件的交互 |
| 右上角 `menu` 的短操作 | 图标或四字以内的中文，保留完整无障碍名 | 有标题栏操作时禁留空右上角菜单 |
| 右上角高频操作 | 搜索、设置等高频动作放在显位 | 禁将破坏性操作与主提交操作并排 |
| 较长或破坏性操作 | 收入更多菜单，写清操作对象 | 使用原生菜单或已有菜单容器 |
| 自定义锚点菜单 | [`KomaMenuController` + `komaTitleMoreIcon()`](../../../entry/src/main/ets/components/ui/KomaMenuController.ets) | 锚点与生命周期交给控制器 |

## 3. 常用交互与列表零件

| 场景 | 复用组件与标杆 | 红线 |
| --- | --- | --- |
| 底部浮动操作条 | [`KomaSelectionToolbar` + `SELECTION_TOOLBAR_CLEARANCE`](../../../entry/src/main/ets/components/ui/KomaSelectionToolbar.ets) | 仅在有待执行操作时浮现，禁用固定底栏 `Row` 长期占视口 |
| 分组卡片 | [`GroupedListSection`](../../../entry/src/main/ets/components/ui/GroupedListSection.ets) | 禁手搓白卡片 `Column` |
| 节标题 | [`SectionHeader`](../../../entry/src/main/ets/components/ui/GroupedListSection.ets) | — |
| 章节整理概览 | `KomaDiagnosticHeroCard` | — |
| 章节整理局部变更 | `KomaChapterChangeCard` | — |
| 单章整理半模态 | `ChapterOrganizeEditSheet` | — |
| 标签与章节胶囊 | [`KomaChipSize` 与标签文字样式](../../../entry/src/main/ets/theme/KomaChipSize.ets)，[三档选用](../../../docs/agent-guides/ui-and-navigation.md#胶囊尺寸) | 单章类别选标准标签档，选项行末不加间隔 |
| 普通列表行 | [`ConciseListRow`](../../../entry/src/main/ets/components/ui/ConciseListRow.ets) | — |
| 入口列表行 | [`KomaDisclosureListRow`](../../../entry/src/main/ets/components/ui/KomaDisclosureListRow.ets) | — |
| 分割线 | [`ListDivider`](../../../entry/src/main/ets/components/ui/GroupedListSection.ets) | — |
| 空态 | [`KomaEmptyState`](../../../entry/src/main/ets/components/ui/KomaEmptyState.ets) | 禁手搓空态文本 |
| 操作按钮 | [`KomaActionButton`](../../../entry/src/main/ets/components/ui/KomaActionButton.ets)。单行或表单的主按钮用 `fullWidth: true`。独立全宽主按钮或引导按钮置于分组卡片下方的页面底色上，参考 [`KomgaServerPage.ets`](../../../entry/src/main/ets/pages/KomgaServerPage.ets)、[`OpdsServerPage.ets`](../../../entry/src/main/ets/pages/OpdsServerPage.ets)、[`WebDavServerPage.ets`](../../../entry/src/main/ets/pages/WebDavServerPage.ets) 的 `FormActions()` | 禁把独立全宽主按钮或引导按钮直接塞进默认 `4 vp` 内边距的 `GroupedListSection` 白卡贴边摆放 |
| 手动拖拽排序 | 原生 `.onMove((from, to) => ...)` + `SymbolGlyph($r('sys.symbol.line_3_horizontal'))` 手柄。看 [`PinnedSourceOrderSheet.ets`](../../../entry/src/main/ets/components/PinnedSourceOrderSheet.ets) 和 [`LibraryCategoryManagementPage.ets`](../../../entry/src/main/ets/pages/LibraryCategoryManagementPage.ets) | 禁用手搓 `↑` / `↓` 按钮替代原生拖拽 |
| 拖拽列表项身份 | 用稳定行身份作为拖拽 key | key 严禁包含 `position` 或 `sortOrder` |
| 搜索过滤后的排序 | — | 搜索过滤态禁拖 |
| 长列表指定位置 | 可保留点按行弹窗指定位次 | 原生拖拽入口保留 |
| 内容与状态切换动效 | [`controlFeedback()` 与 `KomaChangingText`](../../../entry/src/main/ets/components/ui/KomaChangingText.ets)、[`appMotion()`](../../../entry/src/main/ets/state/AppMotion.ets)、[`TextAiContentMotion`](../../../entry/src/main/ets/components/TextAiActions.ets)、[`KomaIconButton`](../../../entry/src/main/ets/components/ui/KomaIconButton.ets)（`animateLoading`）。规范见 [`continuous-motion.md`](../../../docs/plans/active/continuous-motion.md) | 禁硬编码毫秒时长、禁无事务裸切可见状态、禁同排条件显隐控件不等高导致跳动 |
| 页面光感与标题栏材质 | [`KomaMaterial.ets`](../../../entry/src/main/ets/theme/KomaMaterial.ets) 的 `komaGlass`、`komaTitleBarStyle`、`komaBlurDisabled` | 统一经材质入口，并沿用用户光感设置 |
| 弹窗、菜单与半模态材质 | [`KomaPopupOptions.ets`](../../../entry/src/main/ets/theme/KomaPopupOptions.ets) | 统一经弹层选项入口 |
| 新材质 API 兼容 | `deviceInfo.apiAvailable(...)` | 低版本能力判断必须早于新 API 枚举求值 |

## 4. 动手前选型与提交前 6 条自检

| 检查 | 实现与异模型代码审查逐条核对 |
| --- | --- |
| 1. 动手前选型 | 先声明页面归属、同类标杆页和拟复用组件。确需自建时，先说明现有组件为何不适用 |
| 2. 沉浸滚动 | 列表 100% 铺满视口，沉浸滚过半透明标题栏与悬浮底栏，无固定夹层截断 |
| 3. 页面级分段 | 位于 HDS 标题栏体系，具备光感与原生滑块拖动，离开路由释放 `ComponentContent` |
| 4. 操作入口 | 右上角菜单与底部悬浮栏各司其职，无待执行操作时无固定占位底栏 |
| 5. 状态跟随 | 重排、搜索或复用后，行号、状态、选中态实时准确 |
| 6. 动效与防跳动 | 显隐、换字、展开与加载态切换须走 `controlFeedback()`/`TransitionEffect` 并遵守 `appMotion()` 与 `layoutMotion === 'off'`；同排条件显隐控件布局等高，`ForEach`/条件替换避免 `Column` 双节点撑高与重影；真机录屏核对 4x 慢放或关键帧，确认相邻锚点无跳动、关动效不卡透明 |

维护时只记组件名、标杆页和红线。仅在沉淀新公共组件或发现新的手搓问题时补一行，禁止贴示例代码。
