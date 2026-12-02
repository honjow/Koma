# Koma 非系统漫画超分的速度与画质

2026-12-02 在 197（ALN-AL80）和 237（VDE-AL00，展开）实测。**漫画阅读优先使用 waifu2x Art + NNRT。ESPCN x2 + NNRT 继续作为内部速度参照。** 两机上 ESPCN 处理约 100 万输入像素的原生推理为 0.29–0.34 秒，Art 为 0.82–1.14 秒。截图同名的三款 Real-CUGAN 在目前的 Vulkan 路径上明显较慢。

## 普通阅读时要等多久

在正式签名的 release 宿主中，从书架进入现有作品，开启作品级 Art 超分。通过宿主日志核对模型、后端、同一页的身份、生成文件的尺寸及读图组件完成显示的事件。表内“整页”从服务开始处理到文件就绪，未计入下载和 UI 绘制。

| 真机与入口 | 原图 | 输入比例 | 增强图 | 原生推理 | 整页 |
| --- | --- | ---: | --- | ---: | ---: |
| 197，书架直接继续 | 970×758 | 100% | 1940×1516 | 584 ms | 885 ms |
| 197，同页在阅读设置改比例 | 970×758 | 80% | 1552×1212 | 466 ms | 994 ms |
| 197，同页选择自动 | 970×758 | 按 1260 像素宽 | 1260×984 | 310 ms | 804 ms |
| 237，作品详情继续 | 850×1200 | 100% | 1700×2400 | 939 ms | 1258 ms |
| 237，同页在阅读设置改比例 | 850×1200 | 80% | 1360×1920 | 685 ms | 1256 ms |
| 237，同页选择自动 | 850×1200 | 按 1320 像素宽 | 1320×1864 | 705 ms | 1283 ms |

197 直进时模型预热花了 175 ms，237 在详情页预热花了 240 ms，两台首张正文记录的模型加载时间均为 0。两机在同页用 100% 结果缓存打开，随后用设置菜单选择 80%，都显示了新尺寸。80% 所需推理时间下降，首次完整处理的收益被额外缩放等开销抵消。自动档分别向模型输入 630×492 和 660×932。237 首次尝试时书源取页失败，换一次请求成功后才纳入读数。表中每种设置、每台设备的首张各一次，无法据此推算长时间翻页的分位数。

## 截图中的五款模型

截图选中 Real-CUGAN SE、2×、原图。界面本身无法确认竞品的具体权重、硬件后端、预取策略或实际耗时。Android 开源阅读器 StarFlow 给出了非常接近的模型菜单和权重映射。用它来确定可重复运行的参照，分别测试 SE、Pro、Nose 的 2× no-denoise，以及 waifu2x CUNet noise2 和 Fast 的 upconv7 anime art noise2，再与 Koma 当前可用的加速权重比较。[StarFlow 模型清单](https://github.com/xujunjiex/StarFlow/blob/master/app/src/main/assets/models/downloadinfo.json) · [CUGAN 上游权重](https://github.com/nihui/realcugan-ncnn-vulkan/tree/395302c5c70f1bff604c974e92e0a87e45c9f9ee/models) · [waifu2x 上游权重](https://github.com/nihui/waifu2x-ncnn-vulkan/tree/64914665c45893135c9e50c1c296170a121b9f77/models)

下表单位为秒。两台手机处理同一张 800×1229 彩页，保持原图输入、2× 输出、JPEG 质量 98。使用签名测试模块调用 Koma 同一原生实现。首次是新测试进程的第一遍，热页是模型驻留后再解码、推理和编码两遍的实测范围，逐遍生成文件。Vulkan 使用 128 分块。两台设备的模型顺序相反。表内包含异步回调调度时间，热页总耗时偶尔高于首次，阅读体验应结合上面的真实入口数据判断。[逐次耗时、原生推理、输出尺寸依据与 RGBA 指纹](reader-super-resolution-timings.csv)

| 模型与权重 | 后端 | 197 首次 | 197 热页 | 237 首次 | 237 热页 |
| --- | --- | ---: | ---: | ---: | ---: |
| waifu2x Art upconv7 noise0 | NNRT | 2.05 | 3.07–4.46 | 2.07 | 3.00–4.61 |
| 同一 Art upconv7 noise0 | VULKAN | 9.77 | 5.88–5.90 | 5.13 | 4.63–5.91 |
| waifu2x Fast / upconv7 noise2 | VULKAN | 5.17 | 4.52–5.94 | 5.11 | 4.58–5.95 |
| waifu2x CUNet noise2 | VULKAN | 12.74 | 8.88–11.92 | 9.82 | 8.90–8.93 |
| Real-CUGAN SE no-denoise | VULKAN | 9.76 | 8.95–11.89 | 9.81 | 8.91–8.93 |
| Real-CUGAN Pro no-denoise | VULKAN | 9.79 | 11.89–11.90 | 9.82 | 8.90–8.97 |
| Real-CUGAN Nose no-denoise | VULKAN | 9.78 | 8.91–8.92 | 9.83 | 8.88–8.93 |
| Real-CUGAN SE conservative | NNRT | 2.67 | 2.43–4.51 | 2.76 | 2.31–4.61 |
| waifu2x CUNet noise0 | NNRT | 自检拒绝 | 自检拒绝 | 2.76 | 2.33–4.58 |
| ESPCN x2 | NNRT | 0.92 | 0.56–1.11 | 0.97 | 0.64–1.06 |
| W2xEX Universal-Fast | VULKAN | 9.81 | 8.88–8.89 | 9.78 | 8.88–9.00 |

另测 Real-ESRGAN x2plus 的 NNRT 权重，每机各一次冷、一次热。197 为 9.58 / 5.88 秒，237 为 9.62 / 8.95 秒，单次冷模型加载分别为 1.84 / 1.55 秒。197 的 CUNet noise0 被原生 NNRT 自检拒绝；同机 Vulkan CUNet noise2 可以出图。模型、权重版本、后端和设备均会影响选型，模型名称中的 Fast 无法跨后端比较。现行 .ms 权重由项目独立分发。[NextE-Models](https://github.com/erosTeam/NextE-Models)

## 哪些改动获得了实测收益

- **权重校验。** 旧代码对已安装 x2plus 的 ncnn 权重对最多完整读取两次，再读 NNRT 权重一次，按文件大小合计约 160.16 MiB。现在 NNRT 成功时只需首次完整校验其 32.17 MiB 权重。两台测试机上完整校验分别用时 36–55 ms、25–28 ms，同一私有文件身份再次核验为 0–1 ms。缓存以锁定的摘要、文件大小、inode 和纳秒级修改时间、状态变更时间为条件。安装、迁移、文件替换或变化后仍完整校验。
- **模型热身与回退。** 按作品实际参数预热，详情转场结束和直接进入阅读器两个入口均已验证。NNRT 失败才读取备用 ncnn 文件。保留已有滚动让出、当前页优先和原图显示规则。
- **去掉 NNRT 每块额外复制。** 在原仓的两个版本间只替换原生内核，对同一设备上的 Art、ESPCN、CUGAN SE 做 A/B，六组输出的原始 RGBA 均逐字节同指纹。耗时波动大于这一个改动的差异，本轮没有量到可归因于它的加速。[原生实现 f12fdac](https://github.com/erosTeam/reader-enhancement/commit/f12fdaccc853b178ae68df03fc350ce707956327)
- **Vulkan 分块。** 在 Fast 与 Nose 上把分块从 128 提至 256，Fast 热推理均值在 197 / 237 分别从 3.89 / 3.49 秒降至 3.53 / 3.03 秒，Nose 从 8.29 / 6.13 秒降至 7.11 / 5.13 秒。两种模型的输出指纹都发生变化；大分块尚缺接缝质量、显存和翻页取消延迟验证，候选包沿用 128。

## 输入比例与画质

阅读设置提供自动（按屏幕）、100%、90%、80%、70%，适用于非系统正文超分。自动按当前阅读区域的物理像素反推 2× 模型所需输入，低分辨率图最多使用原图。分页按可显示区域计，双页结合实际分栏或拼接比例，竖向条漫按显示宽度计。窗口尺寸或分栏改变后重新选择输出。默认 100% 沿用已有缓存和处理效果。80% 和 70% 经过高质量抗锯齿缩放后再放大 2×，相对原图每条边约为 1.6×、1.4×；处理的输入像素分别约为原来的 64%、49%。作品继承或覆盖全局设置，原图尺寸限制继续在缩小之前判断。保存、分享及封面仍使用各自原有路径。

以彩页原图 1200×1844、黑白细线页原图 1024×1536 为参照，先分别缩成 800×1229、800×1200，再将模型输出用 Lanczos 对齐到参照尺寸，计算 RGB PSNR。原图比测试输入更清楚，但小于完整 2× 输出，数值用于两张图内部比较。黑白页包含文字、轮廓和雨线。彩页上 Art 与 ESPCN 分别约 34.79 / 33.94 dB；黑白页分别 33.81 / 33.70 dB。SE conservative 在黑白页为 30.00 dB，局部细雨线被抹平。2026-07-19 的模型目录提交已将 ESPCN 标为内部模型。它对亮度通道做轻量增强，细节提升有限，彩色纹理主要依赖常规缩放。本轮复测使用既有权重。[当时的模型目录和画质说明](https://github.com/erosTeam/NextE/commit/7033c0d717acf5cdf4f7ec212a4869b725568582)

12 月 3 日补算常规插值基线。用同一份 800 像素宽输入在主机上放大 2×，沿用 237 模型输出 JPEG 的量化表和色度采样，再按上述方法对齐参照图。彩页的双三次 / Lanczos / ESPCN / Art 分别为 31.95 / 32.68 / 33.94 / 34.79 dB，黑白页分别为 28.76 / 29.66 / 33.70 / 33.81 dB。两张样本上 ESPCN 都比常规插值更接近参照图；这些整图数值不能衡量读者能否看出小字、网点或彩色纹理的改善。

| Art NNRT，237 | 原图输入 | 80% 高质量 | 70% 高质量 | 70% 直接按目标尺寸解码 |
| --- | ---: | ---: | ---: | ---: |
| 彩页 PSNR，dB | 34.79 | 30.52 | 28.50 | 25.42 |
| 黑白页 PSNR，dB | 33.81 | 未测 | 27.67 | 23.17 |
| 彩页热推理，秒 | 1.08–1.14 | 0.69–0.73 | 0.53–0.55 | 0.50–0.55 |

## 可借鉴的开源实现

| 项目 | 已核对的实现与适用位置 |
| --- | --- |
| 鸿蒙 Kazumi，feat-ohos 分支 | 仓库带有 Anime4K 等着色器及预设加载逻辑，适合参考显示阶段的低延迟增强。它面向视频，移入静态漫画页还需验证图像渲染接口、中文字和网点质量。在 Koma 上的速度未测。[着色器](https://github.com/ErBWs/Kazumi/tree/feat-ohos/assets/shaders) · [加载服务](https://github.com/ErBWs/Kazumi/blob/feat-ohos/lib/services/shaders/shader_asset_service.dart) · [Anime4K 上游](https://github.com/bloc97/Anime4K) |
| 鸿蒙 Ehviewer_OHOS、轻页 | Ehviewer 公开了 Core Vision 系统超分的调用路径，轻页说明其漫画超分使用系统端侧能力，AI 引擎子模块私有。这两款可参考阅读器处理时机和系统能力接入。[Ehviewer 超分服务](https://github.com/suibianqwe/Ehviewer_OHOS/blob/main/entry/src/main/ets/services/ReaderSuperResolutionService.ets) · [轻页说明](https://github.com/wip3l/qingye-reader#readme) |
| OpenHarmony-AI-Components / esrgan | 组织页列出 MindSpore Lite 的 ESRGAN、Real-ESRGAN、ESPCN 和 CPU/NPU 后端。本次仓库直读返回 403，尚未核验单页实现、可构建性或两机速度。[组织项目目录](https://gitcode.com/OpenHarmony-AI-Components) |
| Android StarFlow | 和截图最接近的公开阅读器样本，能追到五组权重及 C++ 推理引擎。这里复测的是对应公开权重在 Koma 后端上的成绩。未识别闭源应用，也没有在鸿蒙上测量 StarFlow 本身。[源码](https://github.com/xujunjiex/StarFlow/tree/master/sr/src/main/cpp/engines) |
| Android Mihon 图像增强分支 | 提供 Vulkan 和高通 NPU 路线，可参考队列与后端组织。高通 QNN 路线需要相应硬件和运行时。[项目](https://github.com/mhourousha/mihon_img_upscale) |

本轮维持现有公开模型目录。ESPCN 的测速用于估算低计算量模型在这两台设备上的耗时。继续压低首屏等待时，值得单独测“解码到图像首次显示”的延迟，并在一批含小字、斜线、网点的页面上评估着色器方案。公开资料中仍缺少一个在同一台鸿蒙手机上、用同一张原图测得更快的第三方漫画实现。
