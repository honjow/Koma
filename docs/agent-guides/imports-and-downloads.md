# 本地导入、迁移与下载

## 归档与页序

- 系统选择文件后整批确认，默认保存副本。取消不入库、不留授权。逐本提交，失败继续下一本，按实际入库数反馈。
- 副本只读应用留存文件。读取原文件只持有所选文件的读权。重新关联先确认同一原件、页序和进度，成功落库后才释放旧权限。详情导出或分享唯一原件，章节操作只导出该章的 CBZ。
- ZIP、CBZ 对包内完整图片路径自然排序。旧页表仅在完整且能唯一对应时更正，续读跟着原图走，保留章节和页身份。EPUB 用书内阅读顺序。PDF 按页渲染。不要用书架排序代替页序验证。[多目录和归档](../../scripts/test_local_import_multichapter.cjs) · [旧 ZIP 续读](../../scripts/test_source_manga_migration.cjs) · [旧 EPUB](../../scripts/test_legacy_epub_order.cjs)
- 保留用户修改的资料、分类、笔记、封面和未变章节的进度。作者优先用元数据，缺失时识别文件名中的 `[社团(作者)]` 或 `[作者]`，识别不了显示「作者未知」。

## 文件夹与移出

只扫描已授权的根目录，按相对路径核对身份。完整扫描确认文件缺失后，仅本机隐藏，放回重扫后恢复原归属和进度。授权失效、扫描失败不能当作删除。

普通重扫尊重手动移出。用户重新选择同一文件夹才提供逐本加回。移出不删外部原件。应用副本只在提交后确认无其他引用、在用会话或迁移占用时回收。文件夹归档按需读页，临时会话不入库。[目录边界](../../scripts/test_local_library_paths.cjs) · [旧文件迁移](../../scripts/test_background_archive_migration.cjs)

## 迁移作品

Mihon 按完整分类名区分，重导入复用原关联。占位作品成功关联后才改用在线作品身份。跨源迁移按实际目标和目录核对，手动搜索回到原匹配位置，失败保留原作品。[匹配](../../scripts/test_manga_migration_matching.cjs) · [迁移与进度](../../scripts/test_source_manga_migration.cjs)

## 下载与恢复

- 下载使用[系统下载目录](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/save-user-file)。按根目录隔离索引，重建以实际文件和章节清单为准。完成页须成功写入并关闭，短读继续读。部分完成不能当作可离线阅读。
- 详情、批量和自动下载共用持久队列。新请求按网络与暂停状态执行。状态查询不触发下载或改写任务。继续全队列仍尊重单独暂停。取消只停相关请求，等正在写入的文件结束再清未完成内容。删除完整下载另行确认。整组删除按实际剩余项动画补位，部分失败也一样。
- 默认每章一个 CBZ。手动转换和旧下载迁移按章去重，核对空间和成品，清单提交前保留原件。备份恢复按本机实际文件合并队列，保留暂停和断点，旧扫描不回写。[下载阻塞](../../scripts/test_offline_download_blocked_preservation.cjs) · [CBZ 转换](../../scripts/test_download_cbz_conversion_queue.cjs) · [文件释放](../../scripts/test_file_cleanup_failures.cjs)

调试包的 `komaDeviceVerificationIsolation` 仅隔离后台任务。获准使用隔离服验证手机下载时，`komaDownloadVerificationWork` 只放行完整本机键匹配的已入队作品在前台执行，不接管全队列，也不能代验正常后台恢复。
