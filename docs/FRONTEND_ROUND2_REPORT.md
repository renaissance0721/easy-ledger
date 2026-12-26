# Easy Ledger 第二轮前端改版开发报告

**交付方：Antigravity（前端）　｜　对接方：Codex（后端 / 本地引擎）　｜　目标端：Windows & Android（Flutter）**

本次改版严格依据 [ANTIGRAVITY_CHANGE_PLAN.md](ANTIGRAVITY_CHANGE_PLAN.md)、[BACKEND_CHANGE_PLAN.md](BACKEND_CHANGE_PLAN.md) 与更新后的 `contracts/` 契约完成四项核心升级，沿用青绿色视觉风格与唯一 `LedgerController` 架构，所有余额、汇率、待扣汇总与报表计算均直接调用本地 Dart SDK。

---

## 1. 四项核心任务完成情况

### 1.1 钱包管理优化（`lib/pages/wallets_page.dart`）
- **消除类型与不可提现开关冲突**：
  - 钱包类型下拉列表完全由后端 `wallets.types` 动态驱动（10 种定义）。
  - 固定普通类型（`bank / bank_account / wechat / alipay / cash / wise / paypal / merchant_withdrawable`）显示只读「普通资金」说明并允许切换“计入可用资金总览”，提交时省略 `prepaid` 和 `withdrawable`。
  - `merchant` 显示只读「不可提现预付账户：充值计支出，余额消费不重复计支出」，自动隐藏“计入资产”开关并在切回普通类型时恢复用户原资产偏好。
  - `custom` 提供「普通资金 / 不可提现预付」单选并提交 `type + prepaid`。
  - 历史冲突钱包（`typeConflict == true`）高亮提示按存储的 `prepaid` 规则展示，引导修正为同性质类型，禁止静默改写。
  - 编辑时严格依据 `canReconfigure` 控制期初与资金性质：仅在 `canReconfigure == true` 且用户二次确认后传 `reconfigure: true`；有流水或待扣历史时限制选择同性质类型并引导使用余额校正。
- **三栏金额与未折算提示**：
  - 顶部资产总览卡、钱包卡片与右侧详情区均分栏展示 **账户余额 (`balance`)**、**待扣金额 (`pendingAmount`)** 与 **可用余额 (`availableBalance`)**。
  - 存在未折算外币待扣（`!availableComplete`）时，以「约 ¥...」并醒目提示「另有 N 笔待扣款未折算」，避免误标为精确可用余额；商家预付余额独立分区展示。

### 1.2 分类管理优化、统计父级汇总与全局去技术字段
- **可折叠分类树**（`lib/pages/categories_page.dart`）：
  - 严格使用 `CategoryTreeData.tree` 与 `CategoryNode.children` 递归渲染（`items` 仅用于按 ID 查找）。
  - 初始默认折叠，带子分类的行显示折叠箭头与直接子类数徽标（如 `3 个子类`），无子类的叶节点不留假箭头；支持多组同时展开、「全部展开 / 全部收起」按钮，以及收入/支出独立记忆展开状态。
  - 新增子分类后自动展开其祖先路径并高亮定位；搜索分类时临时展开匹配路径，清空搜索即恢复原折叠状态。
- **报表父级汇总**（`lib/pages/reports_page.dart` & `lib/widgets/charts/category_chart.dart`）：
  - 统计总览调用 `reports.categories(groupBy: 'parent')`，直接采用后端含子级的父级合计（绝不二次相加），并优先读取接口返回的 `icon / color / archived`。
  - 点击父类下钻页面同时展示细分项分布（`reports.categories(categoryId: ...)`）与精准命中明细（`reports.breakdown`）。
- **全局清理内部技术信息**：
  - 已在分类管理、钱包详情、交易明细、交易详情与回收站全面移除 `cat_xxx`、`acct_xxx`、`tx_xxx`、`v1`、`ledger_daily` 等内部技术字段；仅保留用户可读信息（如银行卡尾号、期初日期、删除时间、APP 版本号）。

### 1.3 预付（待扣款）、外币标价与汇率管理
- **待扣款管理页**（`lib/pages/pending_page.dart`）：
  - 接入 `pending.summary / list / create / update / cancel / refreshRate / previewSettlement / settle`。
  - Windows 侧栏新增「待扣款」导航项及实时徽标（来自 `dashboard.pending.pendingCount`），Android 在首页资产卡、钱包页及“更多”菜单提供直达入口。
  - 支持「待扣 / 已扣 / 已取消 / 全部」状态筛选及按普通付款账户筛选；普通明细只查正式交易，与待扣订单分区展示避免重复。
  - 按 `allowedActions` 动态开放「确认已扣」「编辑」「刷新估价」「取消预留」：
    - **确认已扣**：弹窗默认带入预计金额（未估价时必填实扣 CNY），修改金额或时间自动废弃旧预览，先走 `pending.previewSettlement` 核对预计/实扣/差额（并注明差额不记收入或手续费），再带稳定 `operationId` 提交 `pending.settle`（禁双击，无撤销按钮）。
    - **编辑待扣**：仅向 `pending.update` 发送发生变化的字段。
    - **刷新估价**：显式先试 `rates.refresh`，离线则回退本地缓存或手动输入后调用 `pending.refreshRate`。
    - **已扣订单回溯**：可跳转对应正式交易详情；若 `transactionStatus == 'deleted'` 则清晰引导前往回收站。
- **币种与汇率管理弹窗**（`lib/widgets/currency_rate_dialog.dart`）：
  - 接入 `currencies.list / currencies.add`（支持自定义代码与 0–8 位精度）与 `rates.refresh / rates.get / rates.save`（在线 Frankfurter 刷新、本地缓存来源/日期查看、手动汇率保存）。

### 1.4 全面重构记账页与统一 `displayTitle`
- **双端重构布局**（`lib/pages/transaction_form_page.dart`、`lib/widgets/category_icon_grid.dart`、`lib/widgets/numeric_keypad.dart`）：
  - **Windows 宽屏（`>= 820px`）**：顶部交易类型切换与套用模板；左侧约 42% 展示已扣款/预付(待扣款)切换、金额与币种、外币汇率区、付款账户、已选分类路径、时间、备注、实时预览卡与保存按钮；右侧约 58% 为独立滚动的分类图标网格；支持 `Esc` 取消与 `Enter` 快捷预览/提交（编辑备注时自动防误触发）。
  - **Android 竖屏（`< 820px`）**：顶部「支出 / 收入 / 更多」；中间四列分类图标网格（超窄屏或大字号自动降为三列）；底部整合已选路径/账户/日期/币种/扣款状态胶囊、备注栏与自定义四行四列金融数字键盘（支持小数、退格、长按清空、`+ / - / =` 精确最小货币单位整数计算、`完成`），切换备注系统键盘时保留草稿并自动避开底部安全区。
  - **同行下方内联展开子分类**：点击含子类的父分类立即选中并在其所在图标行正下方插入横跨整行的子分类托盘，支持多级子分类继续展开、直接记入父类以及就地「+ 子分类」（创建后自动选中并保留已填金额与备注）。编辑旧交易时自动展开原路径。
  - **精简记账与统一 `displayTitle`**：移除独立标题、商家与标签输入框，以「分类 + 备注」为核心（编辑旧交易保留原隐藏字段，待扣已入账交易锁定金额/账户/时间仅改分类与备注）。首页、交易明细、交易详情与回收站全部统一读取后端 `displayTitle`，并自动避免副行重复主标题；详情页同时展示 `settlement` 原待扣快照、`originalMoney + fx` 与可点击跳转的 `relatedRefunds`。

---

## 2. 静态分析、组件测试与验收核对结果

| 检查项 | 命令 | 结果 |
|---|---|---|
| Flutter 静态分析 | `flutter analyze --no-pub` | **通过（0 errors, 0 warnings, 0 infos）** |
| Flutter 组件与联调测试 | `flutter test --no-pub -r expanded` | **7/7 全部通过** |
| Codex SDK 回归检查 | `./scripts/verify.ps1` | **34/34 全部通过** |

**组件测试覆盖清单（`apps/client/test/widget_test.dart`）**：
1. `KeypadCalculator` 最小货币单位整数加减与 0 位小数币种（如 JPY）单元测试 — **通过**
2. 空账本新用户引导状态 — **通过**
3. 任务 1 & 3 完整验收：¥1,000 普通账户预计 ¥22（余额 1000 / 可用 978）→ 取消回到 1000 → 重下并实扣 ¥23.50（两者 976.50，1 笔）；另 ¥1,000 账户 `USD 10 × 7.12`（预计 71.20 / 可用 928.80）→ 实扣 ¥67（可用 933，差额 -4.20，无撤销 ID）；未折算 `USD 10` 显示「另有 1 笔待扣款未折算」且界面无 `acct_` — **通过**
4. 任务 2 & 4 完整验收：建立 `餐饮 → 早餐/晚餐`，管理页默认折叠且无 `cat_`；点击展开可见子类；直记餐饮 ¥2（备注「包子」）+ 早餐 ¥8（空备注显示「早餐」），明细标题一致且无 `tx_`，统计按父级汇总餐饮 ¥10.00（2 笔）；记账页点餐饮就地展开早餐 — **通过**
5. A01 双视图回归（充值 20、手续费 1、商家到账 19、消费 8、退款 3 → 资金 ¥20 / 消费 ¥6 / 可退 ¥5 / 超退 `REFUND_LIMIT_EXCEEDED`）— **通过**
6. 本地 SQLite 文件关闭重启持久化验证 + Android 竖屏底部数字键盘交互 — **通过**
7. 双端 7 张高清截图渲染验证 — **通过**

---

## 3. 本轮双端布局截图（`docs/screenshots/`）

1. [r2_01_windows_wallets_pending.png](screenshots/r2_01_windows_wallets_pending.png) — Windows 钱包页（账户余额 / 待扣金额 / 可用余额估算 + 未折算提示 + 无技术 ID 详情流水）
2. [r2_02_windows_categories_tree.png](screenshots/r2_02_windows_categories_tree.png) — Windows 分类管理（可折叠树、全部展开/收起、搜索栏、隐藏 ID 与版本）
3. [r2_03_windows_pending_manage.png](screenshots/r2_03_windows_pending_manage.png) — Windows 预付/待扣款管理（外币估价、未折算标识、操作按钮与币种汇率入口）
4. [r2_04_windows_reports_parent_rollup.png](screenshots/r2_04_windows_reports_parent_rollup.png) — Windows 双视图统计（按父级汇总环形图与排行）
5. [r2_05_windows_quick_form_split.png](screenshots/r2_05_windows_quick_form_split.png) — Windows 重构记账页（左详情/右分类图标网格 + 行下方内联展开 `餐饮 → 早餐`）
6. [r2_06_android_dashboard_pending.png](screenshots/r2_06_android_dashboard_pending.png) — Android 首页概览（可用资金估算 + 待扣款快捷入口条）
7. [r2_07_android_quick_form_keypad.png](screenshots/r2_07_android_quick_form_keypad.png) — Android 重构记账页（四列分类网格 + 内联 `餐饮 → 早餐` + 底部数字键盘）

---

## 4. 真机状态与仍需 Codex 补充/协调的事项

### 4.1 平台真机构建状态
- **Windows / Android 真机**：当前开发机仍未安装 Visual Studio Desktop C++ 工具链（及 Windows 开发者模式）与 Android SDK，因此**尚未在 Android 真机完成 APK 安装实测**；本地 Flutter 组件测试与 SQLite 真实文件读写重启测试已全部通过，待具备构建环境的机器执行 `flutter build windows --release` / `flutter build apk --release` 后进行真机核验。

### 4.2 仍需 Codex 评估补充的后端接口或细节
1. **`packages/dart_sdk/lib/src/catalog.dart:109` 轻微小提示**：`./scripts/verify.ps1` 中 `dart analyze` 报了 1 条 info（`curly_braces_in_flow_control_structures`），建议 Codex 顺手补上花括号保持 SDK 0 info。
2. **`transactions.detail` 关联原待扣订单 ID 跳转**：已扣交易虽然返回了 `settlement` 快照，但若用户希望从正式交易详情直接跳回待扣历史记录详情，当前可通过同 ID 跳转，建议契约中明示 `settlement.pendingId`（即使与 `tx.id` 相同）便于前端零假设对接。
3. **`pending.list` 分页与关键词搜索**：当前 `pending.list` 一次性返回全部记录且无 `query` 搜索参数；当长期使用后「已扣 / 已取消」历史订单增多时，建议补充 `limit / cursor` 分页或关键词筛选。
4. **`rates.list` 汇率历史列表**：目前前端通过 `rates.get(code)` 逐个币种查看最新报价；若未来设置页需要一屏总览所有外币的缓存汇率与上次刷新时间，建议增加 `rates.list` 批量查询接口。
5. **后续阶段既有待办**：`transactions.search` 的排序/金额范围/多选筛选、`categories.merge`、模板常用排序及多设备同步与 AI 助手联调（按原路线图在后续阶段实施）。
