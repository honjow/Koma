# Koma 品牌图形

当前采用三层翻页式 K：水平收口、中央细连接，应用图标沿用已选 B 比例。

- `app-icon-1024.png`：用于 AGC 等渠道上传的完整图标。1024 × 1024 正方形 PNG，已合成当前 emerald 背景与白色 K 前景，无透明区域，不预裁圆角。
- `app-icon-foreground.svg`：1024 × 1024 透明白色图标前景，对应 `entry/src/main/resources/base/media/app_icon_emerald_solid_foreground.png`。背景继续使用原 emerald PNG。
- `startup-foreground-light.svg` / `startup-foreground-dark.svg`：1024 × 1024 透明启动资源，对应 `base/media/startup_foreground.png` 与 `dark/media/startup_foreground.png`；浅色 `#37A48B`，深色 `#5CC8A8`。
- `logo-light.svg` / `logo-dark.svg`：同字形的紧边透明 Logo，供独立使用。
- `alternate-icons/`：湖蓝、暮紫、朱砂、米纸和夜读的双层 SVG。前景沿用当前桌面 K 的字形及比例，背景使用对应配色。每套以 1024 × 1024 导出前景透明 PNG 和背景 PNG，按同名分层 JSON 在 `AppScope/app.json5` 注册。圆角裁切由显示端负责。
- 「奶蛙」（`naiwa`）和「奶蛙 · 翠绿」（`naiwa_emerald`）共用 `entry/src/main/resources/base/media/app_icon_naiwa_foreground.png` 中已确认的 K 形奶蛙。「奶蛙」使用独立的暖白底 `#F5EFE3`，「奶蛙 · 翠绿」复用默认翠绿底。两项以各自的分层 JSON 注册，保持系统名称稳定，以保留用户的桌面选择。

三层翻页式 K 的可编辑母版是 SVG。对应的前景与启动 PNG 以 SVG 的原始尺寸导出，保留透明度；市场图标 PNG 由默认前景、背景按原尺寸合成。不额外裁切、缩放或添加效果。启动图与默认图标共用字形；首轮实机反馈首屏过小后，启动资源内的字形改为原始路径尺寸（高度524px），比首轮0.60缩放放大约1.67倍。
