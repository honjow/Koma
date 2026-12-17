# 离线书源示例 · 灯塔来信

一部作品、两章短篇。作品名可搜索，章节没有数字标题，目录按阅读顺序返回，宿主声明 `chapter_reading_order_v1` 时另附 `readingOrder`。正文由宿主渲染成文字页，整个示例不依赖任何站点或第三方书源仓库。

按[开发指南](../../docs/source-package-sdk.md#从示例开始)准备 Rust、Python 和 Node.js 后，在本目录执行：

```sh
python3 build.py
node verify.mjs
```

- [清单](manifest.json)定义书源身份。示例图标是专为本例绘制的灯塔。
- [实现](src/lib.rs)中的 `run` 处理各项请求，`reply` 与 `export!` 负责 [WASM 调用约定](../../docs/source-runtime-abi.md#wasm-调用约定)。
- [构建脚本](build.py)生成 `target/offline-example.koma`。本地导入只需要这个文件。自建示例订阅时，将它与生成的 `target/index.json`、`target/icon.png` 放在同一 HTTPS 目录。
- [验证脚本](verify.mjs)调用编译后的模块，在前一个响应中取出下一次调用所需的 ID，检查有无章序能力时的目录、两章标题和非空正文，以及宿主缺少文字页能力时的错误。实际安装和阅读需另在 Koma 中验证。

将本例改为自己的项目时，请替换标识、元数据、图标和示例数据，同时更新能力声明与验证用例。切勿沿用示例 ID 发行不同的书源。
