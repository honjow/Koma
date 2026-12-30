# 数据迁移与兼容

书库和阅读等业务数据由 `Koma.db` 分批接管。每类数据只迁移一次，已迁移的空表也以数据库为准。先校验再替换，失败保留原状态，只清理应用自有目录内的迁移文件。见[本地存储](plans/active/local-data-governance.md)。

## 旧数据怎么读

| 数据 | 兼容边界 |
| --- | --- |
| 书架与本地作品 | `library-store.v1.json`、本地文件夹与重扫协议均为 v1。损坏的书架不能清空现有作品和分类。 |
| 阅读进度 | `reader-sessions.v1.json` 的 v1、v2 从页位生成章节状态，v3 起保留独立已读状态。v4 可存 OPDS 搜索条件，不存带签名的订阅地址。 |
| 页书签 | v25 从 v24 在建库事务中幂等新增独立表和索引，不回填章节书签或阅读进度。旧包没有 `pageBookmarks` 时保留本机记录，明确的空数组才清空所选范围。[备份和隐私边界](agent-guides/data-and-sync.md#备份与恢复) |
| 阅读设置 | 旧组 `koma_reader_preferences_v1` 中的 `reader.seriesOverrides.v1` 保留作品覆盖。数据库 v13 增加超分输入比例。旧库缺值时作品继承全局，全局默认自动，明确保存的 100% 仍是固定值。 |
| 书源 | `source-runtime/` 下的 `source-settings.json`、`source-filter-preferences.json` 和 `source-runtime-registry.json` 均兼容 v1。普通设置排除凭据，筛选按书源现有选项校验。 |
| 下载 | v1 的 `queue.v1.json` 和章节 `manifest.json` 要与本机实际文件核对。备份里有记录不代表可以离线阅读。 |
| 追踪与外观 | 保留旧组 `koma_tracker_preferences_v1`、`koma_tracker_pending_sync_v1`、`koma_appearance_preferences_v1`。追踪令牌放 Asset Store。入场性能记录 `koma_detail_entry_performance` 只留本机。 |

新装或更新的正式书源包在根目录放一个[受支持的图标](../entry/src/main/ets/sourceRuntime/SourcePackageMetadata.ets)。旧包缺图标仍可用，按需补齐。路径必须指向同一包，内部旧布局不接收图标。旧 PNG 字段和新版 `iconResource` 二选一，拒绝未知版本、路径越界和格式不符。

## 新增字段或升级版本

- 沿用偏好键，给新字段定义校验、默认值和[备份范围](../scripts/backup_settings_policy.json)。恢复时缺字段保留本机值。结构不兼容时升级版本，明确旧格式的读取或拒绝方式。停止支持已有版本须先确认。
- [分区容器 v2](backup-encryption-design.md#indexed-container-v2)和内容分开计版本。普通完整快照 v3，加密完整快照 v4，选择性快照 v5。保留明文 v1、v2 和[旧加密封装 v1](backup-encryption-design.md#legacy-encrypted-envelope)的读取能力。[凭据范围](backup-encryption-design.md#sensitive-configuration-in-encrypted-exports)由加密导出的选择决定。

从仓库根目录执行 `node scripts/test_data_migration_policy.mjs`，集中运行各模块已有的[兼容测试](../scripts/test_data_migration_policy.mjs)。单项改动可直接运行对应脚本。SQLite 用例需要完整读取含空字符的文本，已用 Node 26 验证。Node 22.22.3 会截断这类文本，导致同步冲突用例误判。
