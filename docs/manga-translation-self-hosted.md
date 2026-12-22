# 漫画翻译自部署

Koma 的「制图方式 → 自部署」连接独立运行的 [Manga Translator UI](https://github.com/hgmzhn/manga-translator-ui)。Koma 使用基于 v1.9.9（提交 `696dc63bd0b4803f96cc3d4f844322cef4910f8e`）并安装本仓兼容补丁的服务。上游原版即使能打开网页，也缺少 Koma 所需的文字回填接口。

服务负责检测、识别、擦字和排版。文字由 Koma 中选择的模型来源翻译，模型密钥不会交给制图服务。选择自部署后，漫画图片会发送到填写的服务地址。请仅连接自己信任的服务。

Koharu 使用独立的整页服务。选择这条路线时，请查看 [Koharu 部署指南](manga-translation-koharu.md)。

## 部署

需要 Git、Docker 和能下载上游依赖及模型的网络。在 Koma 源码根目录运行：

```bash
bash scripts/build_manga_translator_ui_sidecar.sh
docker volume create koma-manga-translator-models
docker volume create koma-manga-translator-data
docker run -d --name koma-manga-translator \
  --restart unless-stopped \
  -p 8000:8000 \
  -v koma-manga-translator-models:/app/models \
  -v koma-manga-translator-data:/app/manga_translator/server/data \
  koma/manga-translator-ui:v1.9.9-koma1
bash scripts/prepare_manga_translator_ui_sidecar.sh koma-manga-translator
```

构建脚本检出固定上游提交并应用兼容补丁。准备脚本下载并检查所需模型，首次运行可能较慢。两个数据卷分别保留模型和账号数据，重建容器时应继续挂载。上游项目及补丁遵循 GPL-3.0，模型另有各自的许可。

打开 `http://服务器地址:8000/static/login.html`，按网页提示完成首次账号设置。局域网内可使用 HTTP。通过互联网访问时请在服务前配置 HTTPS 和访问控制，避免直接暴露未保护的服务。

## 在 Koma 中连接

1. 打开漫画翻译设置，在「制图方式」中选择「自部署」。
2. 服务地址填写手机可访问的服务根地址，例如 `http://192.168.1.100:8000`。手机上的 `localhost` 指手机自身。
3. 填写服务端账号的用户名和密码，选择检测灵敏度与修复方式。
4. 点击「检查连接」，确认导出、回填接口和登录可用。检查过程不上传漫画图片。
5. 选择可用的翻译模型来源和模型，保存设置后在阅读器使用漫画翻译。

连接失败时，先检查手机到服务器的网络、端口、账号和模型准备情况。若服务能打开网页但缺少回填能力，请确认使用本仓构建的兼容镜像。检查连接通过只说明接口和登录可用，实际翻译仍取决于模型来源及服务运行情况。

## English

Koma connects to a separate [Manga Translator UI](https://github.com/hgmzhn/manga-translator-ui) server based on v1.9.9 with the compatibility patch in this repository. The upstream release alone lacks the text import route Koma requires.

Run the commands above from the Koma repository root with Git and Docker installed. The build and preparation scripts apply the patch and download the required models. Keep both volumes when recreating the container. Open `http://server:8000/static/login.html` to set up the server account.

In Koma, select Manga translation, then the self-hosted processing route. Enter a server URL reachable from the phone, such as `http://192.168.1.100:8000`, and the server username and password. Use HTTPS for internet access. Check the connection, select a translation model source, and save.

The server receives the manga image for detection, OCR, inpainting and rendering. Koma sends recognized text to the selected translation provider and returns translated text for rendering. The model provider credentials stay in Koma.

The compatibility patch and deployment scripts are adapted from the NextE sidecar integration. The upstream project and patch use GPL-3.0. Model weights have their own licenses.
