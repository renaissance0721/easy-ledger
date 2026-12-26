# Easy Ledger 第二阶段开发与发布报告（v0.2.0）

> 本次版本由 Antigravity 在 Codex 额度限流期间临时接管后端引擎、SQLite 迁移、契约文档与双端 Flutter 前端一并完成，所有接口与数据结构均已同步至 `contracts/API.md`、`contracts/DATA_MODELS.md`、`README.md` 与 `Easy-Ledger-Architecture-v2.md`，供 Codex 恢复额度后无缝衔接第三阶段工作。

## 1. 数据库与后端 SDK 变更（DB v4 · `packages/dart_sdk`）

### 1.1 自动迁移（v1/v2/v3 → v4）
- 在 `packages/dart_sdk/lib/src/database.dart` 实现幂等升级逻辑：
  - 检测到 `user_version < 4` 时，针对文件数据库先自动备份（`before-v2-` / `before-v3-` / `before-v4-`），再逐项校验列/表是否存在后安全升级。
  - 新增 `ledgers` 表（预置默认账本 `ledger_daily` / 日常账本），支持 `description`、`icon`、`color`、`archived`、`version` 字段。
  - `categories` 表新增 `sort_order INTEGER NOT NULL DEFAULT 0` 列。
  - `transactions` 与 `pending` 表新增 `ledger TEXT NOT NULL DEFAULT 'ledger_daily'` 列及 `tx_ledger` 索引。
  - 延续 v3 钱包回收站机制（`wallets.deleted`、`deleted_at`），采用**方案 A** 物理清理规则：仅当回收站内钱包无任何关联交易/待扣款时允许 `wallets.purge`。

### 1.2 新增及扩展接口
| 模块 | 接口 | 说明 |
|---|---|---|
| 独立多账本 | `ledgers.list` / `ledgers.save` / `ledgers.archive` | 支持创建、编辑、归档/恢复独立账本（默认 `ledger_daily` 不可归档），返回 `transactionCount` |
| 分类排序 | `categories.reorder` | 持久化同级分类（根分类或某父分类下子分类）的 `sort_order`，`categories.tree` 按 `sort_order ASC, rowid ASC` 返回 |
| 账本作用域 | `transactions.*` / `pending.*` / `dashboard.get` / `reports.*` | 写入支持 `ledgerId`（校验有效且未归档账本）；查询传 `ledgerId` 按账本过滤，缺省或 `all` 时跨账本去重汇总，钱包余额始终为全局真实余额 |
| 高级组合筛选 | `transactions.search` | 新增 `ledgerId`、`minAmount`、`maxAmount`（基准币种 CNY）、`currency`（`CNY` / `FOREIGN` / 具体币种码）、`hasRefund`、`sort`（`time_desc` / `time_asc` / `amount_desc` / `amount_asc`），且 `query` 支持匹配分类名称 |
| 周期环比报表 | `reports.compare` | 返回 `current`、`previous`、`expenseDelta`、`incomeDelta`、`netDelta`、`expenseChangeBps`、`incomeChangeBps` 及各分类 `amount`/`previousAmount`/`deltaAmount`/`changeBps` |

## 2. 前端修复与交互升级（`apps/client` · v0.2.0+5）

### 2.1 修复与体验打磨（含 v0.1.4 积压项）
1. **外币与汇率弹窗重构**（`currency_rate_dialog.dart` + `currency_catalog.dart`）：移除常驻的「今日手动汇率 + 保存手动汇率」表单；内置 55 种常用 ISO-4217 货币库（中英文/国家/代码检索、一键添加并自动联网刷新参考汇率），仅在离线无报价时提供内联参考价兜底，自定义非标币种折叠收起。
2. **分类自定义排序**（`categories_page.dart`）：新增「调整排序」模式，支持一级分类及展开后子分类的上下移动并实时持久化至 SQLite，同步反映在记账页分类图标网格。
3. **多类型记账模板**（`templates_page.dart`）：顶部 `SegmentedButton` 支持 `支出` / `商家充值` / `收入` / `转账`，按类型自动过滤普通钱包与不可提现商家预付账户、支持手续费配置与完整分类路径。
4. **顶部 Toast 撤销按钮与倒计时布局**（`app_toast.dart` + `adaptive_shell.dart` + `wallets_page.dart` + `transaction_detail_pane.dart`）：将「撤销」按钮移至 3 秒倒计时圆环右侧，补齐模板入账、余额校正、编辑交易的「撤销」回调。
5. **设置页展开边框修复**（`settings_page.dart`）：为「关于」卡片启用 `Clip.antiAlias` 并去除 `ExpansionTile` 默认上下边框，消除展开「更多选项」时底角残留短横线。
6. **统计视图开关统一收口至设置页**：移除侧栏左下角及首页/明细/图表统计 AppBar 的重复 `资金收支 / 实际消费` 切换器，仅在「设置 → 默认统计视图」保留唯一入口；同步精简首页周期卡底部的冗余口径说明。

### 2.2 第二阶段核心界面
1. **独立多账本管理与切换**（`ledger_manager_modal.dart`、`adaptive_shell.dart`、`dashboard_page.dart`、`transaction_form_page.dart`、`settings_page.dart`）：
   - 桌面侧栏与移动端首页/更多菜单内置「全部账本 / 独立账本」快速切换器及「多账本管理」弹窗（图标、色标、简介、归档/恢复）。
   - 多账本环境下，记账页桌面端与移动端均自动出现「所属账本」选择器；交易详情页动态展示所属账本名称。
2. **明细高级组合筛选面板**（`transactions_page.dart`）：
   - 新增「账本筛选」与可折叠「高级筛选」面板（CNY 最小/最大金额区间、币种筛选、排序方式、`仅看退款相关` 开关、生效数量角标及一键重置）。
3. **图表统计周期环比与账本维度**（`reports_page.dart`）：
   - 新增「按账本筛选」下拉框（同步联动分类下钻）；KPI 卡片展示 `较上期` 差额与变化百分比，底部新增「支出/收入环比上期」分类对比卡片。

## 3. 自动化验证结果
- **Dart SDK**：`dart analyze` 0 问题；`dart test` 39/39 通过（含 `phase2_test.dart` 多账本去重、分类排序、高级组合筛选与周期环比断言）；`export_fixtures.dart --check` 校验通过。
- **Flutter 客户端**：`flutter analyze --no-pub` 0 问题；`flutter test --no-pub` 全部通过（涵盖 Windows 1280×800 与 Android 360×800 / 390×844 布局）。

## 4. v0.2.1 增量修复记录（+6）
- **后端修复与撤销能力补齐**（DB 保持 v4）：修复 `ledgers.archive(archived: false)` 无法恢复已归档账本的问题；扩展 `templates.archive(archived: false)`，并补充 `pending.reopen`、`currencies.remove`、`rates.deleteManual`、`categories.remove`、`ledgers.remove`、`templates.remove` 支持全站可逆操作即时撤销（SDK 单测增至 40/40）。
- **全站弹窗「撤销」统一同步与样式修复**：`AppToast.showUndoable` 统一接管钱包、分类（含排序）、模板、账本、待扣款、回收站恢复、外币/参考价与交易操作；修复 Windows 中文字体在「撤销」底色块内轻微上下凸出的渲染问题。
- **手机端导航与返回栈重构**：采用方案 B 固定底栏 `首页 | 明细 | [ + ] | 统计 | 更多`（移除悬浮 FAB，解决与 AI 发送键等按钮重叠问题）；「更多」由半屏弹窗改为完整独立页面（首位放「钱包」），所有下级页面走 `Navigator.push` 自带返回箭头与系统返回；根层增加 `PopScope`（非首页按返回先回首页），`LedgerManagerModal` 编辑态支持返回账本列表。
- **手机端窄屏与键盘体验**：修复统计页「分类构成」卡片右侧溢出与首页开启 AI 时标题被截断成 `首页...`；关闭 4 处弹窗输入框的 `autofocus`，改为点击输入框再弹出系统软键盘（保留记账页底部内置数字键盘）。

## 5. 下一步交接建议（供 Codex 第三阶段参考）
- 第三阶段规划：**订阅管理与周期定时任务**（`subscriptions.*`、`schedules.*`）、**CSV 双向导入导出**（明细 CSV + 全量实体 ZIP）、**本地/WebDAV 加密备份与恢复**。
- 数据库后续升级请从 `user_version = 4` 起递增至 `5`，复用 `database.dart` 的列检测与升级前自动备份机制。
