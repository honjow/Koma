# 阅读器接入

## 共享仓库与依赖同步

- 共享实现只在独立原仓 `/Users/honjow/git/reader-kit` 的 `main` 维护。写入前核对仓库根目录、分支和 `git remote get-url --push origin`。既有推送地址为 `git@github-3003h:erosTeam/reader-kit.git`。地址不符或 403 时停下核对，不换远端或身份重试。
- 提交涉及共享实现的联动改动时，按既有约定先推送所需的原仓提交，读回远端，确认公共依赖地址可检出，再更新 Koma 的本地 gitlink。Koma 的推送按当次授权执行。
- `third_party/reader-kit` 只检出依赖供 OHPM、构建和验收使用。CI 初始检出必须成功，后续还会同步共享 main，核对实际构建记录的 `readerKitCommit`。职责见 [Reader Kit consumer contract](../../third_party/reader-kit/README.md#consumer-contract)，进度回已指定的跨宿主工作单。

## 接入边界

宿主管作品、目录、页面来源、偏好、导航、鉴权和持久化。共享 Kit 管阅读布局、当前输入和显示。先验证普通阅读入口，独立实验页不能替代。迁移 NextE 能力时核对实际版本的 ReaderPage、ReaderSettingsPage 及对应模型和翻译页面，保留 Koma 的原生导航与设置。不要恢复已否决的浮层卡片、替代分段或拦手势的透明层。

## 布局与设置

- 右下角电量开启时立即取值，随后按系统事件更新。首次使用才建立一份进程内共享订阅，组件隐藏或退出时移除自身回调，避免迟到的订阅在主线程退订时等锁。没有可见监听者时不读取电量。[组件生命周期](../../scripts/test_ui_lifecycle.cjs)
- 阅读器只写当前作品编辑过的字段，其余继承全局。全局和作品入口共用选项与顺序。半模态基础分段为「布局」「常规」「滤镜」，作品设置可用时追加「快捷」。快捷项仍编辑原选项，「跟随全局设置」清除作品覆盖。保留分段和位置，重开滤镜恢复预览。[设置持久化](../../scripts/test_reader_preference_mutation_owner.cjs)
- [方向菜单](../../entry/src/main/ets/components/ReaderDirectionMenu.ets)与单双页选择分开。分页、条漫与左右横向连续共用[方向判断](../../entry/src/main/ets/model/ReaderControlChoices.ets)。纵向保留上次水平顺序。条漫宽度和翻页距离只作用于纵向连续。自动分页按实际区域、原图尺寸和源页顺序配对，不额外取图。[方向往返](../../scripts/test_reader_mode_transitions.cjs) · [显示策略](../../scripts/test_reader_display.cjs)
- 工具栏收起后不留不可见的操作区。翻页辅助服从实际设备能力、当前前台会话和权益。智控键上下滑对应前后页，失去使用条件释放订阅。眼动翻页默认关闭。[眼动输入](../../scripts/test_reader_gaze.cjs)
- 「翻页辅助」在纵向连续阅读可启动、暂停自动滚动与选择速度。共享列表按帧移动原生滚动区域，当前章最后一行完整进入视口后停止。手动移动、缩放、切章和离开前台停止滚动，菜单打开期间暂停。滚动速度只用于本次阅读，定时翻页仍按图停留。

## 章节、进度与接续

- [章序与分组](../source-runtime-abi.md#章节顺序与分组)供选章、跨章和预载共用。点已读章从首页进，继续阅读回有效原页。目录尚未就绪时优先准备已知目标章。预览、预载与进场动画不算实际阅读。进度跟随已显示的原图，按作品与章归并，已读和书签编辑不改续读章。
- 阅读器「更多」的「跳过已读章节」默认关，仅在当前阅读会话修改相邻章节和预载候选。先走已验证的版别及组序，再判断已读。切换时重算相邻窗口，保留当前章已显示的源页与位移。普通选章、历史回跳和末页换书沿用各自规则。[跳章与选章](../../scripts/test_shared_reader_chapter_picker.cjs)
- 全书末页主动前翻才提示下一本，提示有效期内再次前翻才打开。优先处理书内跨章。从分类进入的作品沿用入口分类，智能分类取进入时的成员，连续换书不丢范围。多分类作品不能从归属反推入口。无分类入口沿用全部可见作品。按同一权限和无痕范围内的标题自然升序，不循环。换页、目标改变或退后台后重新提示。换书分别结算进度和统计，保留返回层级及最初的屏幕常亮状态。[跨章与换书](../../scripts/test_shared_reader_chapter_picker.cjs)
- 跨端接续以实际作品、章节和原页为准。接收端复核身份、书源、权益和本机隐私授权。发送端不能在关闭时写回旧进度。[接续](../../scripts/test_reader_continuation.cjs)

## 图片与处理

- 先核实原图是否可读，再区分准备、处理、解码和显示。完整离线章节不依赖网络。预载与前台共用相同配置和缓存身份。区分可选处理失败与书源必需还原失败，后者不能直接显示未还原的图。[必需还原](../../scripts/test_source_required_offline.cjs) · [重试](../../scripts/test_reader_explicit_retry.cjs)
- 普通倍率按显示像素解码，放大保留原分辨率。解码尺寸不反推布局。纸纹只覆盖正文，跟随[旋转与缩放](ui-and-navigation.md#连续调整尺寸与旋转)。切换增强保留倍率和位置。裁边只在显式单页编辑，按原页保存，单页覆盖章节模板，草稿翻页不改进度。
- HD 长按只切本次阅读的超分，切章延续。商业版基础模型为 QuickSRNet Medium 2× 和 waifu2x Photo 2×。权益变化不覆盖模型选择。模型安装完整校验，图片处理按原图与实际配置隔离，原文件替换后重新判断。[处理测试](../../scripts/test_reader_processing.cjs) · [同页对照](../research/reader-super-resolution-performance.md)
- 复制图片与设为封面使用和保存图片相同的已显示页，双页由读者选左页或右页。页位或显示资源改变后丢弃旧选择。封面只写当前可访问的书架作品，无痕阅读不写封面。成功后通过作品详情恢复原封面。
- 只有主动翻译当前页或本次开启自动翻译才发送请求。退出关闭自动翻译。Koma 的凭据独立保存，旧结果不得覆盖已换页、换配置的内容。[翻译设置](../../scripts/test_reader_translation_settings.cjs)
- [图片插件](../image-processing-plugin-abi.md)只消费已安装算法。修改[订阅](../subscription-image-rules.md)不卸载或自动升级算法。书源文字图层属于正文，独立于可选处理。[文字图层](../../scripts/test_source_text_overlay.cjs)
