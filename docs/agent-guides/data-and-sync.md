# 数据、同步与备份

## 存储与迁移

- 书库和阅读等增长数据以 `Koma.db` 为主。迁移成功后切换所有者，已确认的空集不能触发旧数据回灌。日常读写按作品、章节及变动字段处理，整库 JSON 留给导出。首次读取游标也可能执行 SQL，耗时查询和解析放后台。纯图片页批量写入时，只有逐项确认空值的列才可用显式 `NULL`，更新时仍需清除旧文本及关联记录。
- 新设置在[备份归类](../../scripts/backup_settings_policy.json)中明确归属。通用备份、独立字段、仅本机和凭据分开。验证非默认值往返以及旧备份缺字段时不覆盖已有选择。写入失败各字段分别回滚。[兼容规则](../DATA_MIGRATION_POLICY.md) · [数据库迁移](../../scripts/test_user_data_rdb.cjs) · [设置往返](../../scripts/check_backup_settings.cjs) · [偏好回滚](../../scripts/test_preference_rollback_failures.cjs)

## 设备同步

- 同步范围与备份范围独立。本地变更和待发送记录同事务提交。只发布已提交的数据，保留同时发生的翻页、编辑与移除。按身份刷新受影响的行，不重建整页。同步状态不进普通备份。
- 大型同步状态和提交日志在后台分块写同目录临时文件，刷盘后按实际字节数分块核对全文和文件长度，确认完整才替换。避免将所有片段拼成一个字符串或一次读回整个文件。写入、校验失败必须保留原件。[暂存回归](../../scripts/test_device_sync_journal.cjs)
- [WebDAV](../plans/active/webdav-sync-redesign-proposal.md) 同轮拉取可满足重复打开请求，真实本地编辑仍要发送。连接、同步范围或本地状态变化后重新核对。恢复中断时保留未完成操作。[同步选择](../../scripts/test_device_sync.cjs) · [待发与回执](../../scripts/test_device_sync_journal.cjs)
- [华为云](../plans/active/huawei-cloud-sync-schema.md) 以实际业务表提交为准，包括迟到回调和部分成功。超时不表示底层写入结束。指定范围验证不支持时停止，不能扩大为整表。设备、开发环境和生产环境分别核实授权。

## 备份与恢复

- [文件格式与选择范围](../backup-encryption-design.md)由创建、预览和恢复共用。创建、恢复各有草稿，只有明确确认默认范围才改偏好。选择器取消保留草稿。创建到系统文件不增加应用内记录，导出已有快照保持原内容。
- 手动口令只用于当次操作。自动口令由用户单独设置在本机 Asset Store，读取失败或发布前发现变化时停止，不能退为明文。凭据只有在显式选择的加密导出中才可包含，具体见[导出范围](../backup-encryption-design.md#sensitive-configuration-in-encrypted-exports)。
- 自动备份先保存本地，另存华为云时由系统上传。云副本失败保留本地并单独说明。会员到期不影响本地计划、已有备份的取回、校验和恢复。轮换只处理符合条件的自有自动备份。[目录与轮换](../../scripts/test_backup_local_storage.cjs)
- 恢复和 Mihon 导入等在途写入完成后独占，CBZ 转换按章让出。先写完回滚副本再发布检查点。失败回收本次新增内容，不撤销原授权。区分进程内回滚和重启恢复。[任务状态](../../scripts/test_backup_task_state.cjs)

## 诊断与隐私

遵守[隐私与权限](../PRIVACY_AND_PERMISSIONS.md)。日志脱敏后才持久化或分享。新文件使用 .log，旧 .txt 保持可读。文件成功关闭才报告导出完成，后续提示失败不改变导出结果。[日志测试](../../scripts/test_diagnostics.cjs)
