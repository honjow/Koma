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

## GitHub 构建镜像

在 [harmonyos-oci-images](https://github.com/honjow/harmonyos-oci-images) 发布预装系统工具的 API 26 镜像后，手动运行主分支的 Build OHOS，填写 `native_image_digest`（含 `sha256:` 前缀），让这次普通构建使用候选镜像。核对 HAP 和实际 Reader Kit 提交后，再将 Koma 仓库变量 `KOMA_OHOS_BUILD_IMAGE` 设为完整镜像引用 `ghcr.io/honjow/harmonyos-build-env@sha256:…`。使用预装镜像时，构建只检查工具是否齐全，不再运行 APT；如需回退，清空该变量即可恢复原镜像和安装步骤。
