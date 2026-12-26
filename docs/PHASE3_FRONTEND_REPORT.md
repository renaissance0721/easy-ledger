# Easy Ledger 第三阶段前端开发与构建报告（v0.3.0）

- **交付日期**：2026-12-19
- **客户端版本**：`v0.3.0`（Build `7`，`apps/client/pubspec.yaml`：`0.3.0+7`）
- **对接 SDK 版本**：`easy_ledger 0.3.0-dev.1`（数据库 Schema `v5`，Codex 交付 38 项新增接口，57 项后端测试通过）
- **平台覆盖**：Windows（x64 桌面端）与 Android（`arm64-v8a` / `armeabi-v7a` / `x86_64`）

---

## 1. 六大功能交付清单

### 1.1 周期记账管理、日历视图、首页即将到期与漏期处理弹窗
- **模型与状态层**（`apps/client/lib/models/ledger_models.dart`、`apps/client/lib/state/ledger_controller.dart`）：
  - 完整接入 `schedules.list`、`detail`、`save`、`pause`、`resume`、`end`、`archive`、`occurrences`、`syncDue`、`execute`、`skip`、`matchTransaction`。
  - 交易模型新增 `scheduleId`、`occurrenceId`、`subscriptionId` 追踪字段，交易详情页（`apps/client/lib/widgets/transaction_detail_pane.dart`）展示“记账来源”。
  - 串行化 `runDueSync()` 机制：在 `AdaptiveShell` 启动首帧与前后台切换（`AppLifecycleState.resumed`）时触发，严格规避维护期（导入/恢复期间 `maintenanceBusy == true`），并对同一会话内已处理/已确认的 `occurrenceId@vN` 去重。
- **漏期与到期处理弹窗**（`apps/client/lib/widgets/due_sync_dialog.dart`）：
  - `DueSyncDialog`：展示所有未确认到期/漏期期次，支持逐项“确认入账”、“匹配已有交易”、“跳过”或“稍后处理”。
  - `ExecuteOccurrenceModal`：支持单期覆盖金额、日期、外币汇率与备注；日期选择器限制 `<= effectiveToday`；若后端返回 `OCCURRENCE_ALREADY_POSTED`，直接引导跳转查看已生成原交易（遵循“一期一次不重记”原则）。
  - `MatchTransactionModal`：列出同账户/相近日期手工交易并高亮原计划金额与所选交易金额差异，确认后绑定 `schedules.matchTransaction` / `subscriptions.matchTransaction`。
- **周期计划与日历页**（`apps/client/lib/pages/schedules_page.dart`）：
  - 支持“计划日历”与“周期规则”双标签切换；宽屏桌面端采用“左侧紧凑月历 + 右侧期次列表”双栏布局，移动端采用垂直堆叠布局。
  - 覆盖全部 7 种周期频率（每日/每周多选/每两周/间隔天/每月含月末及短月策略/每季/每年）、自动入账与待确认模式、修改未来生效日期（`effectiveFrom`）。
  - 严格遵守单一执行源约束：订阅托管规则标注“订阅托管”徽章并跳转至订阅页编辑，不直接调用 `schedules.pause/resume/end/archive`。
- **首页即将到期卡片**（`apps/client/lib/pages/dashboard_page.dart`）：
  - 接入真实 `dashboard.get.upcoming` 数据，展示漏期徽章与近期到期列表，支持一键打开漏期处理弹窗、跳转日历或直接执行单期入账。

### 1.2 订阅管理、订阅详情、续费提醒与成本汇总
- **订阅主页与详情页**（`apps/client/lib/pages/subscriptions_page.dart`）：
  - 完整接入 `subscriptions.list`、`detail`、`save`、`pause`、`resume`、`cancel`、`matchTransaction`、`summary`。
  - 顶部成本概览卡片直接读取 SDK `subscriptions.summary`：展示活跃订阅数、折合月度成本、折合年度成本、历史累计实扣及未折算外币提示（严禁前端自行换算汇率）。
  - 桌面端采用主从双栏布局，移动端采用标准页面栈（`Navigator.push`）进入 `SubscriptionDetailPage`。
  - 订阅详情展示试用期到期日、下次扣款日、提前提醒天数、关联计划期次（确认入账/匹配手工交易/跳过）与历史实扣明细；暂停/恢复支持顶部 Toast 撤销；取消前明确提示“仅停止本应用记账计划，不会取消商家侧扣费”。

### 1.3 CSV 与全量 ZIP 双向导入导出、列映射、预览确认与回滚
- **迁移中心页**（`apps/client/lib/pages/import_export_page.dart`）：
  - 顶部醒目明文安全提示（CSV/ZIP 均不含密码加密）。
  - **导出**：支持按账本范围及是否含回收站导出 UTF-8 BOM 明细 CSV（`export.transactionsCsv`）与 15 张业务表全量 ZIP（`export.fullZip`），导出后通过原生文件保存/导出桥接交付用户。
  - **导入**：支持 ZIP 文件导入、CSV 文件导入及直接粘贴 CSV 文本；自动解析 CSV 表头并预匹配 10 个核心字段（日期/类型/金额/币种/账户/分类/账本/备注/外部订单号/汇率），支持下拉手动调整映射及默认兜底项（默认币种/账本/账户/分类）。
  - **先预览后提交 + 回滚**：必须先调用 `import.previewCsv` / `import.previewZip` 查看拟新增/跳过条数与逐行错误清单（含 `errorPath` 导出路径），校验通过（`canCommit == true`）后才解锁“确认导入”；导入成功后提供一键“撤销本次导入”（调用 `import.rollback`）。

### 1.4 本地加密备份、恢复前对比与独立副本恢复
- **加密备份页**（`apps/client/lib/pages/backup_page.dart`）：
  - 完整接入 `backup.createLocal`、`listLocal`、`inspect`、`restoreLocal`。
  - 支持创建 AES-GCM + Argon2id 加密 `.elb` 完整快照（也可按需关闭加密）并自动列出本地备份目录快照及文件大小/SHA-256 摘要，支持从系统文件选择器挑选外部 `.elb` 文件。
  - **恢复前检查与对账对比弹窗**（`_BackupInspectRestoreModal`）：调用 `backup.inspect` 后并排展示“当前账本 vs 备份快照”的账本/账户/交易/计划/订阅数量对比与各账户余额明细差异。
  - **双模式恢复**：
    1. **恢复到独立副本（推荐）**：生成全新 `.sqlite` 副本文件，不改动当前账本。
    2. **覆盖当前账本（高危）**：要求用户勾选风险确认并手动输入“覆盖”二次确认；覆盖前由 SDK 自动生成应急备份并展示 `emergencyPath`。

### 1.5 WebDAV 配置、系统安全凭据存储与远程备份管理
- **WebDAV 标签页**（`apps/client/lib/pages/backup_page.dart`）：
  - 完整接入 `backup.webdavConfigSave`、`webdavConfigGet`、`webdavTest`、`webdavList`、`webdavUpload`、`webdavInspect`、`webdavRestore`。
  - 明确区分三类敏感口令：**WebDAV 登录密码**、**OS 安全存储生成的 `credentialKey`**、**`.elb` 备份口令**，三者互不混用且均不写入日志或普通导出。
  - 支持“连接测试（自动尝试建目录）”、“立即上传远程备份（按保留份数自动清理旧备份并展示 `cleanupFailed` 告警）”、“拉取远程列表”以及直接对远程备份执行“检查对比与恢复”。

### 1.6 Windows 与 Android 原生桥接及双端适配
- **零第三方插件符号链接方案**（`apps/client/lib/services/platform_bridge.dart`，Channel：`com.easyledger/platform`）：
  - **Windows 原生实现**（`apps/client/windows/runner/flutter_window.h` / `flutter_window.cpp` / `CMakeLists.txt` 及 `scripts/windows-portable.ps1`）：
    - 基于 Win32 DPAPI（`CryptProtectData` / `CryptUnprotectData`）将 `credentialKey` 等凭据按当前 Windows 用户加密存储于 `%LOCALAPPDATA%\com.easyledger\Easy Ledger\secure\*.dpapi`。
    - 基于 Win32 `GetOpenFileNameW` / `GetSaveFileNameW` 提供原生打开与保存文件对话框。
    - 同步为 `scripts/windows-portable.ps1` 的 LLVM-MinGW 链接器补齐 `-lcrypt32 -lcomdlg32 -luuid`。
  - **Android 原生实现**（`apps/client/android/app/src/main/kotlin/com/easyledger/easy_ledger_client/MainActivity.kt`）：
    - 基于 `AndroidKeyStore` AES-256-GCM 硬件/系统级密钥封装安全存储。
    - 基于 SAF（`ACTION_OPEN_DOCUMENT` / `ACTION_CREATE_DOCUMENT`）实现免宽泛存储权限的文件导入（自动拷入应用缓存目录供 SDK 读取）与文件导出。
- **双端导航入口**：
  - 桌面端侧边栏与平板 Rail 新增“周期计划”、“订阅管理”入口；移动端“更多”独立页面新增“周期计划”、“订阅管理”；“设置”页新增“迁移与备份”卡片直达 CSV/ZIP 导入导出与加密备份/WebDAV 页面。

---

## 2. 静态分析与自动化测试结果

| 检查项 | 命令 | 结果 |
|---|---|---|
| Flutter 静态分析 | `flutter analyze --no-pub` | **0 issues found** |
| Flutter 组件与集成测试 | `flutter test --no-pub -r expanded test/widget_test.dart` | **11 / 11 通过**（含新增 Phase 3 专项端到端测试：启动漏期弹窗、周期日历与规则页、订阅成本汇总 `¥71.20`、CSV 粘贴映射预览校验、加密备份与 WebDAV 页面，以及 360×800 窄屏移动端回归） |
| 后端 SDK 测试（Codex 交付基线） | `dart test` | **57 / 57 通过**（本轮未修改 `packages/dart_sdk/`） |

---

## 3. v0.3.0+7 双端签名安装包核验

构建产物输出至本地 `release/v0.3.0/`，临时构建目录 `D:\EasyLedger-build-*` 已全部清理。

| 文件 | 平台 / 形态 | 校验与签名状态 | SHA-256 |
|---|---|---|---|
| `EasyLedger-Setup.exe` | Windows x64 安装包 | `CN=Easy Ledger Personal` 已签名 | `c4d6f704411253cbe03952b129fdca6e030b24c6233054f9187dfc2b2d9ba207` |
| `EasyLedger-Portable.zip` | Windows x64 便携版 | 内含已签名 `EasyLedger.exe`（2,150,400 B）与 `sqlite3.dll` | `331331e04c4d5a0a17db8cff93d12854a5b2f11079b4d723391e0a157a7d8e43` |
| `EasyLedger-Windows.cer` | Windows 自签根证书 | 配套安装信任用 | `096a10e938d3d5103a0dc35f873ef845db340c349bc2d8c31f6f11f3205a986f` |
| `EasyLedger.apk` | Android 通用 APK（66.6 MB） | `versionName='0.3.0'`、`versionCode='7'`、v2+v3 签名通过、`arm64-v8a` / `armeabi-v7a` / `x86_64` | `b2ce5d2b83315ce47fead6f86ab2dbeb6bdd837d77952d8bc3afa116e6494a1b` |
| `SHA256SUMS.txt` | 校验清单 | 完整记录以上 4 个产物哈希 | — |

---

## 4. 后端接口联调反馈（给 Codex）

本轮 38 项第三阶段接口均按 `contracts/API.md`、`contracts/DATA_MODELS.md`、`contracts/ERROR_CODES.md` 与 `docs/PHASE3_BACKEND_HANDOFF.md` 顺利联调通过，**未发现阻塞性接口缺口**。记录 2 项后续小优化建议供第四阶段参考：

1. **`schedules.save` / `subscriptions.save` 参数文档一致性**：`contracts/fixtures/schedules.json` 示例使用平铺 `frequency`/`interval`，而 `contracts/API.md` 支持嵌套 `rule` 对象（SDK 实际兼容嵌套 `rule`，前端测试已验证通过）；建议在 `contracts/API.md` 中显式注明两种结构等价，便于后续 AI 工具层生成参数。
2. **本地覆盖恢复后的实例重载提示**：当用户在 `BackupPage` 执行 `overwrite: true` 覆盖当前账本后，当前由前端刷新 `refreshAll()` 重新加载视图；如未来第四阶段引入同步游标或长连接状态，建议在 `backup.restoreLocal` / `backup.webdavRestore` 回执中显式返回 `reopened: true` 或当前最新的 `schemaVersion`，方便前端重置本地缓存游标。
