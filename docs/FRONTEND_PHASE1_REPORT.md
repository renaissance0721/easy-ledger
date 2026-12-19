# Easy Ledger 第一阶段（V0.1.0）前端开发总结与联调交接报告

> 后续集成结果见 [v0.1.0 发布说明](RELEASE-v0.1.0.md)。交接时的接口、测试数量与本机环境记录保留在下文。退款链、分类样式和删除时间已经补齐，Windows 便携版已构建。

**交付方：Antigravity（前端）　｜　对接方：Codex（后端 / 本地引擎）　｜　版本：v0.1.0**

---

## 1. 工程概览与技术选型

- **工程路径**：`apps/client/`（仅包含 **Windows** 与 **Android** 双端平台配置，不含 Web）
- **工具链**：Flutter `3.50.3` / Dart `3.14.3`（兼容 `packages/dart_sdk` 的 `sdk: '>=3.10.0 <4.0.0'` 与 `material_ui`）
- **数据接入**：直接依赖本地包 `easy_ledger: { path: ../../packages/dart_sdk }`，由应用根部唯一的 `LedgerController` 持有单个 `EasyLedger` 实例，通过 `LedgerScope`（`InheritedNotifier`）共享给所有页面；退出时经 `AppLifecycleListener.onExitRequested` 等待 `ledger.close()`。
- **核心原则遵守**：
  - 前端不直接访问 SQLite，不自行计算金额精度、汇率、手续费拆解、余额、可退上限或统计汇总。
  - 所有金额均按十进制字符串传输，界面展示统一采用等宽数字（`FontFeature.tabularFigures()`）。
  - 所有入账与退款严格遵循 `preview → 核对 accountChanges & reportImpact → commit` 流程；输入变更即废弃旧预览，提交携带稳定 `operationId`（编辑带 `expectedVersion`），保存成功提示“已保存到本机”并提供撤销入口。
- **主题与图表**：
  - 内置浅色（Light）与深色（Dark）双主题及金融语义色板（`LedgerColors` ThemeExtension）。
  - 自研高性能 `CustomPainter` 双折线趋势图（`TrendLineChart`）与智能分类图表（`CategoryDistributionSection`）：
    - 周/月按天绘制并叠加水平虚线日均支出参考线；年按月绘制不叠加日均线；过去零交易日补零，未来日期灰显留空。
    - 分类统计在全部非负且 `shareBps != null` 时渲染环形占比图 + 排行进度条；一旦存在退款导致的负数分类或 `shareBps == null`，自动切换为正负双向条形图。

---

## 2. Windows 与 Android 页面、路由及 AI 预留清单

| 路由 (`AppRoute`) | 页面文件 | Windows 宽屏布局 (`>= 900px`) | Android 手机布局 (`< 680px`) | 覆盖状态 |
|---|---|---|---|---|
| `dashboard` | `lib/pages/dashboard_page.dart` | 左侧固定侧栏 + 两栏卡片（资产总览 / 周期收支 + 近期交易 / 快捷入口） | 底部 5 格导航 + 右下角快捷记账 FAB + 单栏滚动卡片 | 正常 / 空账本引导 / 加载 / 失败重试 |
| `wallets` | `lib/pages/wallets_page.dart` | 左右分栏：左列可用资金与预付账户卡片，右列账户详情与专属真实流水 | 列表卡片，点击进入全屏钱包详情与流水页 | 正常 / 空态 / 含归档切换 / 编辑 / 校正 |
| `transactions` | `lib/pages/transactions_page.dart` | 左右分栏（Master-Detail）：左列搜索筛选 + `businessDate` 分组明细，右列实时详情与退款面板 | 全屏搜索明细，点击进入全屏 `TransactionDetailPage` | 正常 / 无匹配 / 分页加载 / `CURSOR_STALE` 自动刷新 |
| `reports` | `lib/pages/reports_page.dart` | 顶部周期与钱包筛选条 + 4 列 KPI + 双折线趋势 + 环形/条形图与排行并排 | 2×2 KPI 网格 + 趋势图 + 上下排列分类图与排行，点击下钻明细页 | 正常 / 负净支出条形图 / 未来留空 / 下钻 |
| `categories` | `lib/pages/categories_page.dart` | 居中宽容器，支出/收入分树展示与层级缩进 | 全屏分树列表，弹窗新建/编辑/选图标与色标 | 正常 / 空态 / 归档与 `DEPENDENT_RECORDS` 提示 |
| `templates` | `lib/pages/templates_page.dart` | 卡片列表，一键“套用记账”进入表单 | 同上（单手友好卡片） | 正常 / 空态 / 归档引用 `needsInput` 警告 |
| `trash` | `lib/pages/trash_page.dart` | 已删除交易列表 + 一键恢复与详情查看 | 同上 | 正常 / 空态 / 恢复校验错误反馈 |
| `settings` | `lib/pages/settings_page.dart` | 主题、默认口径、周起始日、本地文件/演示库切换、AI 与同步预留设置区 | 同上 | 正常 |
| (Modal/Push) | `lib/pages/transaction_form_page.dart` | 居中表单页（支持支出/商家充值/收入/转账/余额校正） | 全屏表单页 | 新建 / 编辑 / 模板实例化 / 预览过期 / 校验报错 |
| (Dialog/Push) | `lib/widgets/refund_dialog.dart` | 居中弹窗（`refunds.context → preview → commit`） | 全屏对话框 | 正常部分退款 / 退手续费 / `REFUND_LIMIT_EXCEEDED` |
| `aiAssistant` *(预留)* | `lib/widgets/ai_placeholder_widgets.dart` | 侧栏入口 + 会话列表与对话并排 | “更多”菜单入口 + 独立对话页 | **V0.1.0 默认隐藏**；可在「设置 → 显示预留 AI 入口布局预览」中开关验证 3 处预留位（独立助手 / 记账页快捷自然语言 / 页面右上角“问 AI”） |

---

## 3. 本地 SDK 接口联调结果

### 3.1 测试与静态检查结果
- `flutter analyze`：**0 errors, 0 warnings, 0 infos**（`No issues found!`）
- `flutter test -r expanded`（`apps/client/test/`）：**5/5 全部通过**
  1. 空账本新用户引导状态（`EasyLedger.mock(seeded: false)`）— **通过**
  2. A01 三步验收全链路 UI 联调（首页可用 ¥980 / 预付 ¥14 / 1 天 3 笔 → 双视图报表资金 ¥20 [充值 ¥19 + 手续费 ¥1] vs 消费 ¥6 [服务 ¥5 + 手续费 ¥1] → 钱包列表 → 交易详情可退 ¥5 → 输入 ¥6 触发 `REFUND_LIMIT_EXCEEDED` 并在字段旁显示剩余 ¥5）— **通过**
  3. 真实本地 SQLite 文件断网持久化与进程重启验证（`EasyLedger.open(path)` 写入三步流水 + 删除进回收站 + 恢复 → `close()` → 重新打开同一文件渲染 Android 端钱包页核对余额 ¥980 / ¥14）— **通过**
  4. AI 预留入口默认隐藏与设置开关验证 — **通过**
  5. Windows（1280×800）与 Android（390×844）全套 UI 渲染截图验证 — **通过**
- `scripts/verify.ps1`（Codex 原有 `packages/dart_sdk` 回归）：**22/22 全部通过**（未改动核心 SDK 代码）

### 3.2 已接入 SDK 方法清单（24/24）
`dashboard.get`, `wallets.list`, `wallets.detail`, `wallets.save`, `wallets.archive`, `categories.tree`, `categories.save`, `categories.archive`, `transactions.preview`, `transactions.commit`, `transactions.detail`, `transactions.search`, `transactions.delete`, `refunds.context`, `refunds.preview`, `refunds.commit`, `trash.list`, `trash.restore`, `operations.undo`, `reports.trend`, `reports.categories`, `reports.breakdown`, `templates.list`, `templates.save`, `templates.instantiate`, `templates.archive`。

### 3.3 数据源与模拟数据接入位置
- **生产持久化入口**：`apps/client/lib/main.dart`（调用 `getApplicationSupportDirectory()` 拼接 `ledger.sqlite` 后执行 `controller.switchToLocalFile(dbPath)` → `EasyLedger.open(path: dbPath)`）。
- **状态协调与模拟切换点**：`apps/client/lib/state/ledger_controller.dart`（`attachLedger`、`switchToLocalFile`、`switchToDemo(seeded: true/false, today: ...)`）。
- **运行时切换演示数据**：`apps/client/lib/pages/settings_page.dart` 提供一键切换“本机持久化文件 / 官方三步验收样例 / 空账本状态”，便于双端开发联调。

---

## 4. 双端页面截图（均由真实 Flutter + 本地 SQLite 引擎渲染）

截图位于 `docs/screenshots/`：
1. `docs/screenshots/01_windows_dashboard_cash.png` — Windows 首页概览（资金视图：可用 ¥980 / 预付 ¥14 / 支出 ¥20 / 1 天 3 笔）
2. `docs/screenshots/02_windows_wallets.png` — Windows 钱包与期初余额（左右分栏详情与流水）
3. `docs/screenshots/03_windows_detail_refund_quota.png` — Windows 交易明细与详情面板（展示关联退款锁定提示、剩余可退本金 ¥5.00、双视图报表影响）
4. `docs/screenshots/04_windows_reports_cash.png` — Windows 双视图统计（资金收支视图：¥20.00、日均 ¥1.05、按天折线 + 日均参考线）
5. `docs/screenshots/05_windows_reports_consumption.png` — Windows 双视图统计（实际消费视图：¥6.00、日均 ¥0.32）
6. `docs/screenshots/05b_windows_reports_categories.png` — Windows 分类环形图与排行（数字服务 ¥5.00 / 83.3%、手续费 ¥1.00 / 16.7%）
7. `docs/screenshots/06_windows_topup_preview.png` — Windows 商家充值表单与本地引擎实时预览（实扣 ¥20、到账 ¥19、手续费 ¥1 及双视图影响）
8. `docs/screenshots/07_windows_empty_onboarding.png` — Windows 空账本新用户引导状态
9. `docs/screenshots/08_android_dashboard.png` — Android 竖屏首页（底部导航 + 快捷记账 FAB）
10. `docs/screenshots/09_android_reports_dark.png` — Android 竖屏深色主题双视图统计

---

## 5. 给 Codex 的后端接口缺口与待补充事项

以下均为前端联调过程中发现的数据或接口缺口，前端未自行绕过或篡改规则，请 Codex 在后续迭代中评估补充：

| 序号 | 涉及页面 | 涉及操作 | 当前情况 / 缺失字段 | 期望行为与补充建议 |
|---|---|---|---|---|
| 1 | 交易详情页 | `transactions.detail` / `transactions.search` | 详情未直接返回该原交易关联的**子退款记录列表**（仅在 `refunds.context` 返回已退总额，或删除失败时由 `DEPENDENT_RECORDS.details.ids` 返回 ID） | 建议在 `transactions.detail` 增加 `refundIds` 或 `relatedRefunds` 摘要数组（或允许 `transactions.search` 按 `originalId` 筛选），方便详情页直接展示“历史退款记录”并点击跳转 |
| 2 | 报表分类排行 | `reports.categories` | 返回项含 `categoryId / name / kind / amount / shareBps / transactionCount`，不含分类 `icon`、`color`、`archived` 标记 | 前端目前额外合并 `categories.tree(includeArchived: true)` 补齐图标颜色；若 `reports.categories` 直接附带 `icon / color / archived` 可减少耦合 |
| 3 | 交易明细与筛选 | `transactions.search` | 仅支持按发生时间倒序，暂不支持按金额排序（`sortBy`）、金额范围筛选（`minAmount / maxAmount`）、多选分类或钱包、以及按 `tags` 精确筛选 | 建议第二阶段在 `transactions.search` 补充上述组合筛选与排序参数 |
| 4 | 回收站 | `trash.list` | 返回项仅提供 `modifiedAt`，无独立 `deletedAt` 与保留期截止信息 | 建议补充 `deletedAt`（及未来可配的 `expiresAt`），便于回收站准确展示删除时间与剩余保留天数 |
| 5 | 分类管理 | `categories.merge` | 架构稿中规划了分类合并及预览，v0.1.0 SDK 暂未开放 | 建议第二阶段补充 `categories.merge`（含影响笔数预览） |
| 6 | 记账模板 | `templates.list` | 暂不支持 `includeArchived` 查看已归档模板，也无使用频次/排序字段 | 建议补充常用排序或使用计数，方便首页“常用快捷模板”按高频展示 |
| 7 | 钱包期初编辑 | `wallets.save` | 新建后 `opening` 和 `openingDate` 一律禁止修改（即便该账户尚无任何流水） | 合理地保护了有流水账本；若账户尚无有效流水时允许修正误填期初，体验会更友好（可作为可选增强） |

---

## 6. 双端安装包构建与真机待验证事项

当前开发机环境核查结果（如实汇报）：
- **已就绪并验证**：Flutter `3.50.3` / Dart `3.14.3` 已安装在 `%LOCALAPPDATA%\EasyLedger\toolchains\flutter-3.50.3`，`flutter analyze` 与 `flutter test`（含本地 SQLite 真实文件读写重启测试）均 100% 通过。
- **本机未安装原生编译链**：
  - 未检测到 Visual Studio Desktop C++ 工具链（`vswhere.exe` 不存在），且 Windows 未开启开发者模式（`path_provider` 插件符号链接需要开启 Windows 开发者模式），因此本机暂未执行 `flutter build windows`。
  - 未检测到 Android SDK / JDK，因此本机暂未执行 `flutter build apk`。
- **交付构建机器 / 真机验收清单**：
  1. **Windows EXE 构建**：安装 Visual Studio C++ 桌面开发负载并开启 Windows 开发者模式后，在 `apps/client/` 执行 `flutter pub get && flutter build windows --release`。
  2. **Android APK 构建与真机核验**：配置 Android SDK 与签名后执行 `flutter build apk --release`，重点在真机核验：
     - `sqlite3` 原生动态库在 arm64-v8a / armeabi-v7a 正常加载；
     - `path_provider` 应用私有目录可写且 `ledger.sqlite` 创建成功；
     - 断网记完 A01 三笔流水后强杀进程重启，余额仍保持银行卡 ¥980 / 商家 ¥14。
