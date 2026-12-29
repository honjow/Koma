# Koma

用中文思考和交流。以用户最新明确要求为准，已确认的行为和禁止项持续有效。逐项回答中途提问，再继续已授权的工作。要求先解释、只调查、保留现场或暂停时，按原话执行。

- **改动前**核对用户原话、已有差异、原实现和调用方。授权范围内自主选择做法，复用已有能力，移植保留完整行为。未经明确允许不改样式，修 bug 也一样。额外的功能、交互或数据变化先说明影响，由用户决定。
- **故障排查**包括修复和验证。按用户原路径检查受影响的行为，能复现就做前后对照。遇阻先完成其余授权工作。如实说明结果和未验范围，追问原因时讲清依据、后果和遗漏。
- **[共享工作区](docs/agent-guides/koma-rules.md#按事项处理共享工作区)** 按事项核对，不能因修改来自其他对话而跳过。已结束任务的遗留按已有授权收尾，保护用户和进行中的改动。提交、推送、发布分别核实授权和结果。默认原仓主分支，未经明确要求不建分支。

按需查[开发索引](docs/agent-guides/koma-rules.md)和[工作单](docs/CURRENT_STATUS.md)相关项。规则只维护一处，可执行的行为放进测试。

## 专项操作

- 涉及界面先读 [`koma-ui-architecture`](.agents/skills/koma-ui-architecture/SKILL.md) 和[界面与导航正文](docs/agent-guides/ui-and-navigation.md)，对照现有同类入口。选项使用原生菜单或已有菜单容器，锚点和生命周期归 KomaMenuController。独立功能和设置子页走路由栈，保留父页草稿与滚动位置。禁止自制菜单、半模态内假跳转和手写返回模拟层级。临时编辑和确认复用已有弹层。
- 按用户动作分别核对入口、落点、返回与状态保留。检查依据须独立于本次实现。原动作或范围改变时先对照用户决定核实旧检查仍适用，保留旧反例。

- HarmonyOS 源码、构建、调试和验机先读 `harmony-mandatory-preflight`；设备、截图、日志和 UI 操作另读 `harmony-run-device-diagnostics` 与 [`koma-device-validation`](.agents/skills/koma-device-validation/SKILL.md)。操作前说明所用技能和原因。
- 单任务默认在主仓增量单次构建（复用 `.hvigor`/daemon/既有 profile），禁无故 `clean`、`--no-daemon`、重编未改基线或套娃工作树；小改免重型审计归档。验机遵守[设备授权与操作](docs/agent-guides/koma-rules.md#设备授权与操作)，一条路径走单份 `run_device_protocol` 清单或连续语义会话，禁单步手搓 HDC/UiTest；本地验证前按[产物保留](docs/CONTROLLER_ARTIFACTS.md#验证产物保留)清理过期产物。
- 共享阅读器按[原仓与依赖](docs/agent-guides/reader-rewrite-standards.md#共享仓库与依赖同步)操作。禁止在 Koma 子模块提交、移动分支或推送。
