# 版本日志

每版一份 `v版本号.md`，预发布和正式版共用。按「新增」「修复」「优化」「已知问题」列出相对上一版的用户可见变化，省略空分类、提交号、验收步骤和未完成承诺。只有验证过的修复才列在「修复」下。

## 发布流程

1. 用户明确允许才改版本。以 `AppScope/app.json5` 为准，新版本递增 `versionCode` 并同步根目录和 entry 包版本。同版重发沿用原字段。
2. 运行 `python3 scripts/check_release_notes.py`，核对[共享阅读器依赖](../docs/agent-guides/reader-rewrite-standards.md#共享仓库与依赖同步)及构建清单中的 `readerKitCommit`。
3. 提交并通过构建后，按用户明确的发布授权创建并推送新标签。正式版如 `v0.1.2`，预发布如 `v0.1.2-pre`。应用版本也可带 `-pre`。预发布不占用 latest。
4. 由对应标签的 CI 构建、校验并发布 Release，正文直接使用版本日志。主分支产物不能替代。CI 等待或失败时先查原因，不擅自取消或手动发布。

手动发布、修改或删除已有 Release、移动或删除已发布标签都须用户明确允许。改正文、附件、发布状态、latest 指向和会改变已有 Release 的重跑也在此范围。

## AGC 邀请测试

上传前用 `python3 scripts/check_release_source_fixtures.py <签名APP路径>` 检查实际签名包，确认包内不含仅用于调试的书源测试资源。

创建邀请测试版本时关闭「上架自检」。命令行使用 `test version-create --onshelf-self-detect 0`，控制台选「否」。仍按邀请测试流程提交审核。

## AGC 符号表上传

`connect-api-cli` 只上传 `.app`，不会像 DevEco Studio 向导那样自动上传符号表。每次上传正式版或邀请测试的 `.app` 后，都要补传**同次构建**的 `build/outputs/release/symbol/release/app-symbol.zip`。

仅在本机项目根目录、已由 Git 忽略的 `.env` 中配置 `AGC_APMS_CLIENT_ID`、`AGC_APMS_CLIENT_SECRET`、`AGC_APP_ID` 和 `AGC_PROJECT_ID`，切勿入库。前两项使用 Connect API 的 API 客户端凭据，不兼容 Service Account。

在项目根目录运行，需安装 Node.js 18+、`zip` 和 `unzip`。脚本默认读取上述 ZIP，无法验证它和 `.app` 是否来自同次构建。上传前请核对构建来源、包名和版本，使用 `--file` 指定其他路径时也要核对。

- **本地预检**用 `node scripts/upload_agc_symbols.mjs --dry-run`。脚本从 `AppScope/app.json5` 读取包名和版本，拍平 ZIP，并联网校验 OAuth2 token，不调用 APMS。勿与 `--replay-notify` 混用，否则仍会发出通知。
- **OpenAPI 上传**用 `node scripts/upload_agc_symbols.mjs`，依次执行 `upload-url`、OBS PUT 和 `upload-notify`。第 3 步在线首通待下次发版实测。若该步失败，用 `node scripts/upload_agc_symbols.mjs --replay-notify <状态JSON>` 读取脚本保存的脱敏状态文件，仅补发通知，避免再次消耗 `upload-url` 日额度。
- **控制台兜底**用 `node scripts/upload_agc_symbols.mjs --export-flat <输出路径>/app-symbol.zip` 导出所有文件都在根目录的 ZIP。输出路径须与原包分开。在 AGC「APMS → 配置管理 → 符号表」选择对应的 `versionName / versionCode`，手动上传导出包。

状态文件使用固定临时文件名。一次只处理一个版本，重放前核对文件来自本次上传。预检输出、错误日志和状态文件仅在本机查看，不要直接分享。

## GitHub 构建镜像

在 [harmonyos-oci-images](https://github.com/honjow/harmonyos-oci-images) 发布预装系统工具的 API 26 镜像后，手动运行主分支的 Build OHOS，填写 `native_image_digest`（含 `sha256:` 前缀），让这次普通构建使用候选镜像。核对 HAP 和实际 Reader Kit 提交后，再将 Koma 仓库变量 `KOMA_OHOS_BUILD_IMAGE` 设为完整镜像引用 `ghcr.io/honjow/harmonyos-build-env@sha256:…`。使用预装镜像时，构建只检查工具是否齐全，不再运行 APT；如需回退，清空该变量即可恢复原镜像和安装步骤。
