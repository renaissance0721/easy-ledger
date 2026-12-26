# 给反重力的前端对接清单

请在当前工作区的 `apps/client` 完成以下四项前端修改。目标为 Flutter Windows 和 Android，沿用现有青绿色主题。后端已在本地 Dart SDK 实现，沿用 `LedgerController` 与 `EasyLedger.call`。本清单优先于旧版页面说明。

**联调前先用演示账本。** 新 SDK 会备份并升级打开的 v1 文件，旧 EXE 无法打开升级后的账本。使用 `EasyLedger.mock(seeded: false, today: '2026-12-19')` 可复现下面的固定日期。已发布包没有这些接口。

[完整 SDK 契约](../contracts/API.md) · [错误提示](../contracts/ERROR_CODES.md) · [钱包类型](../contracts/fixtures/wallet_types.json) · [待扣交互样例](../contracts/fixtures/pending.json) · [金额验收表](BACKEND_CHANGE_PLAN.md)

## 先接模型和控制器

1. 在 `lib/models/ledger_models.dart` 补齐 Wallet 的 typeConflict、canReconfigure、availableBalance、pendingAmount、pendingCount、unpricedPendingCount、availableComplete。Wallet 汇总对象读 balance、available、prepaid 及待扣字段。交易模型增加顶层 displayTitle 和可选 settlement。新增待扣模型，estimatedPaid 和 quote 允许为空。
2. 在 `lib/state/ledger_controller.dart` 复用现有 ledger 实例。补钱包类型、待扣列表与详情、预览和确认、币种及汇率方法。用 dashboard.pending 做全局徽标，用 wallets.available 做资产卡。不要从当前页面的记录自行计算总额。
3. 普通交易依旧 preview → commit。待扣创建直接写 pending.create。确认扣款只走 pending.previewSettlement → pending.settle。写入生成 operationId，相同请求重试沿用原值，修改请求重新生成。未确定结果时先用 operations.status 查询。预览过期须重新预览。
4. 金额和汇率全程用十进制字符串。CNY 显示两位小数，原币按 currencies.list 的 digits 显示。时间用 EasyLedger.timestamp()，保留偏移。区分钱包 id 和付款 accountId。页面隐藏内部 ID、版本号、操作 ID 和技术状态码，模型和请求保留。
5. 写入后重新查询相关数据。修改待扣时刷新新旧钱包、首页和待扣列表，确认后额外刷新交易与统计。遇到 VERSION_CONFLICT 保留草稿并拉取新版本，PENDING_CLOSED 刷新终态。普通编辑基于原 draft 合并变更。

## 1 · 钱包类型与可用余额

修改 `pages/wallets_page.dart`。从 wallets.types 生成下拉选项，去掉固定类型的独立「不可提现预付账户」开关。

| 类型 | 显示与提交 |
|---|---|
| bank、bank_account、wechat、alipay、cash、wise、paypal、merchant_withdrawable | 显示「普通资金」，允许选择是否计入资产。提交 type，省略 prepaid、withdrawable |
| merchant | 只读说明「充值计支出，余额消费不重复计支出」。隐藏计入资产，提交 type。返回普通类型时恢复切换前的资产偏好 |
| custom | 提供「普通资金 / 不可提现预付」单选。提交 type 和 prepaid |
| 历史冲突 | typeConflict 为真时提示核对，以返回的 prepaid 显示当前规则。优先修正为同性质的类型，禁止静默改写 |

编辑时依据 canReconfigure 控制期初和资金性质。允许变更且用户确认时才传 reconfigure:true。否则只选同性质类型，余额变化走余额校正。WALLET_TYPE_CONFLICT 就地提示。钱包卡片区分账户余额、待扣金额、可用余额。未折算时同时显示「另有 N 笔未折算」，不要把可用余额标成精确值。商家预付余额单独展示。

## 2 · 分类管理

修改 `pages/categories_page.dart`。现有 CategoryTreeData.tree 与 CategoryNode.children 已保留层级。用 tree 递归渲染，items 仅用于按 ID 查找。

- 有子类的行显示折叠箭头和直接子类数量。初始收起，可同时展开多组，支持全部展开、全部收起。无子类行不留假箭头。收入、支出各自记住展开状态。
- 名称或箭头切换展开，新增、编辑、归档按钮各自响应。新建子类后展开祖先路径并定位到新节点。搜索时临时展示命中的路径，清空后恢复。
- 隐藏 cat_xxx、v1 等内部字段，保留分类图标、名称、数量和归档状态。其他页面同样清理技术字段，银行卡尾号和 APP 版本可保留。
- 统计总览用 reports.categories 传 groupBy 为 parent。点击父类后用 categoryId 查询 reports.breakdown 或默认分组的 reports.categories。父级合计已含子级，不能再次相加。

## 3 · 待扣款与外币

### 入口与状态

普通账户支出提供「已扣款 / 预付（待扣款）」单选，默认已扣款。待扣款文案使用「预计扣款」「下单时间」。不可提现商家账户继续使用原有充值、余额消费流程。收入、转账、充值和校正不显示待扣选项。

Windows 侧栏增加待扣款入口与总数，Android 在首页或钱包放入口。支持待扣、已扣、已取消、全部筛选。待扣行显示备注、原币、估算金额、付款账户和下单日期，按 allowedActions 提供编辑、刷新估价、取消和确认已扣。普通明细只查正式交易。若在同一页面展示待扣，独立分区，避免已扣历史与普通明细重复。

### 从下单到扣款

以下示例在已有普通账户且期初不晚于下单时间时使用，accountId 是付款账户。每一步分别由对应的用户操作触发。

```dart
final hold = await ledger.call('pending.create', {
  'operationId': EasyLedger.operationId(),
  'fromAccountId': accountId,
  'categoryId': 'cat_service',
  'orderedAt': '2026-12-19T09:00:00+08:00',
  'note': 'Steam 游戏',
  'originalMoney': {'currency': 'USD', 'amount': '10.00'},
  'rate': '7.12', // 演示手动报价，正式界面不写死汇率
});
final target = {'id': hold['id'], 'expectedVersion': hold['version']};
final preview = await ledger.call('pending.previewSettlement', {
  ...target,
  'paid': {'currency': 'CNY', 'amount': '67.00'},
  'settledAt': '2026-12-19T14:00:00+08:00',
});
// 展示预计、实扣、差额和日期。等用户点击确认后才提交。
final request = {
  ...target,
  'previewId': preview['previewId'],
  'operationId': EasyLedger.operationId(),
};
final receipt = await ledger.call('pending.settle', request);
```

- 仅预计 22 元时，把示例的 originalMoney 和 rate 换成 `'estimatedPaid': {'currency':'CNY','amount':'22.00'}`。只知外币可传 originalMoney，缺报价时 estimatedPaid 为 null。用户选择暂不折算时加 unpriced:true。
- 选外币或手动刷新可先调用 rates.refresh，传 code，可选 date。失败时 rates.get 查缓存并显示来源和日期，也可手动输入。rates.save 保存用户手动汇率。已有待扣要再调 pending.refreshRate 才改变预留，不自动刷新历史金额。新增自定义币种用 currencies.add。
- 普通已扣收支可传 originalMoney，实付用 paid，收入用 received。未填实付让后端按 rate 或缓存折算。预览展示换算结果，用户确认后再提交。RATE_REQUIRED 时提供填实际金额、补汇率或支出转待扣选项。
- 待扣编辑用 pending.update，仅传变化的字段。取消用 pending.cancel。确认弹窗默认带出预计金额，允许修改，未估价必须输入实际金额。修改金额或日期必须重取预览。禁止双击。差额只供核对，不写收入或手续费。
- 结算返回同 ID 正式交易。外层 version 用于正式交易，pending.version 属于订单。确认回执无 undoOperationId，隐藏撤销入口。已扣交易仅改分类和备注，保留原 draft 的金额、时间、账户及原币。退款沿用退款接口。已扣订单若 transactionStatus 为 deleted，指向回收站。

## 4 · 重做记账页与明细

修改 `pages/transaction_form_page.dart`、`widgets/transaction_tile.dart`、`widgets/transaction_detail_pane.dart` 以及首页、模板、回收站共用展示。普通记账以分类和备注为核心，移除独立标题、商家和标签输入框。保留模板名称、商家充值目标钱包、转账双方、手续费等业务必需字段。

| Windows 宽窗口 | Android 与窄窗口 |
|---|---|
| 顶部交易类型切换及套用模板，左侧约 40% 显示金额、币种、扣款状态、账户、时间、分类路径、备注和保存。右侧约 60% 为独立滚动的分类图标区 | 顶部支出、收入、更多。中间四列图标网格，窄屏或大字号自适应。下方金额、备注、账户、日期、状态。底部数字键盘支持小数、退格、加减、等号和完成 |
| Enter 提交已确认的有效表单，Esc 取消。编辑备注时避免误提交。缩窄时保留草稿 | 数字键盘与系统备注键盘切换时保留草稿，保存按钮避开安全区。计算使用最小货币单位 |

分类区只渲染当前收支类型的根节点。点父类直接选中，在其所在图标行的正下方插入横跨整行的子类区。点其他父类收起旧区。再次点同一父类可收起。子分类支持继续展开，选中后显示完整路径。允许直接记入父类。新增子分类用 categories.save 传 parentId 和 kind，刷新后选中新节点，保留金额、备注、账户及时间。编辑旧交易时自动展开原路径。

明细主标题统一读 displayTitle，空备注后端自动回退到最具体分类。副行显示分类路径、账户、时间，避免重复标题。禁止沿用旧版 tx.title 优先逻辑。编辑旧数据保留隐藏字段。

## 交付验收

- [ ] 普通类型与不可提现类型无法出现矛盾组合。切换不丢用户偏好，有历史流水不能改资金性质。
- [ ] 建立「餐饮 → 早餐」及大量同级子类，管理页默认折叠，记账页早餐紧跟餐饮所在行。收入、支出互不串选。分类直接记 2 元，早餐记 8 元，餐饮合计 10 元、2 笔。
- [ ] 备注填「包子」时首页、明细、详情、回收站标题一致。清空备注显示「早餐」。界面无技术 ID。
- [ ] 空白演示库设置普通账户 1000 元。预计 22 元后余额 1000、可用 978，取消回到 1000。重新下单并实扣 23.50 后两者 976.50，记 1 笔。重复点击和重试不重复扣款。
- [ ] 另用 1000 元场景验证 USD 10 × 7.12，预计 71.20、可用 928.80。实扣 67 后可用 933，差额 −4.20，无额外收入。断网且无报价时可保存原币，显示未折算提示。
- [ ] 保留充值 20、手续费 1、商家到账 19、消费 8、退款 3 的原有双视图结果。支持预览失效、归档拦截和重启恢复。
- [ ] 提交 Flutter 静态分析、组件测试结果、宽窗口与手机布局截图。标明 Android 真机是否已验证，以及剩余接口缺口。
