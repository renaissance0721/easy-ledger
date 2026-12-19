# 本地 SDK 操作契约 · v0.1.0

入口为 `EasyLedger.call(String method, [Json args])`，结果类型为 `Future<Json>`。全部操作在本机执行。每次写入必须带 `operationId`。预览、查询和套用模板无需此字段。编辑与归档带目标 `id` 和读取到的 `expectedVersion`。具体数据参考 [字段说明](DATA_MODELS.md) 与 [错误码](ERROR_CODES.md)。

## 钱包、账户和分类

| 方法 | 输入 | 结果和限制 |
|---|---|---|
| `wallets.list` | 可选 `includeArchived` | `items`、`available`、`prepaid`。默认列表隐藏归档，汇总保留归档账户余额 |
| `wallets.detail` | 钱包 `id` | 钱包、账户和当前余额 |
| `wallets.save` | 新增必填 `name`。可选 `type, prepaid, withdrawable, opening, openingDate, includeInAssets, institution, alias, last4, icon, color, note, url` | 自动新建 CNY 账户。默认期初 0，日期为今天。补记前设置足够早的期初日期。编辑传版本和需要修改的字段，期初与预付规则固定 |
| `wallets.archive` | `id, expectedVersion` | 软归档。恢复用 save 传 `archived: false` |
| `accounts.open` | 同新增钱包 | 第一阶段与新建钱包等价，每钱包一个账户 |
| `accounts.adjust` | `accountId, delta, occurredAt`，可附备注 | 直接按有符号差额校正并返回交易。需要预览时走 adjustment 的标准预览流程 |
| `categories.tree` | 可选 `kind, includeArchived` | 平铺 `items` 和含 children 的 `tree` |
| `categories.save` | 新增必填 `name, kind`，可选 `icon, color, parentId`。修改带版本 | kind 为 income 或 expense，禁止跨类型和循环引用 |
| `categories.archive` | `id, expectedVersion` | 先移动或归档子分类。历史报表仍能显示归档分类 |
| `ledgers.list`、`currencies.list` | 无 | 分别返回日常账本及 CNY 单项列表 |

## 交易与退款

`transactions.preview` 接受完整草稿。公共字段为 `type, occurredAt`，可附 `title, note, merchant, tags, timeZone, ledgerId, templateId`。编辑时使用详情里的完整 `draft` 合并修改，再补顶层 `id, expectedVersion`。交易类型变化时去除旧类型专属字段。首版只接受 `ledger_daily`。

| type | 表单字段 | 预期效果 |
|---|---|---|
| `expense` | `fromAccountId, paid, categoryId` | 普通支出。预付账户自动识别为 prepaid_purchase |
| `income` | `toAccountId, received, categoryId` | 实际到账计收入 |
| `transfer` | `fromAccountId, toAccountId, paid`，可附 fee | 两个不同普通账户，手续费单独计支出 |
| `merchant_topup` | 同转账，目标为预付账户。可传 `principal` 代替 `paid`。分类默认 cat_topup | 预览给出实扣、到账和两种统计影响 |
| `prepaid_purchase` | 同 expense，限定预付账户 | 资金视图不重复计算 |
| `adjustment` | `accountId, delta` | 校正增减量，排除在收支和记账计数之外 |
| `refund` | 通过 refunds.preview 单独处理 | 见下表 |

| 方法 | 请求 | 返回 |
|---|---|---|
| `transactions.preview` | 上述草稿 | 预览，有效 10 分钟，当前实例最多保留 128 份。编辑预览显示替换后的整笔交易 |
| `transactions.commit` | `previewId, operationId`，编辑另传 `expectedVersion` | 交易回执。已保存的同一请求可重试，预览不可复用于新操作 |
| `transactions.detail` | `id` | 完整详情，含状态、动作、可退额度 refundContext 和生效退款列表 relatedRefunds。最新退款在前 |
| `refunds.context` | `originalId` | defaultAccountId、已退和剩余可退本金与手续费 |
| `refunds.preview` | `originalId, occurredAt`，可选 `principal, refundFee, toAccountId, title, note` | 本金和费用至少一项大于零。默认退原支付账户。返回预览 |
| `refunds.commit` | `previewId, operationId` | 新建独立退款交易。关联原单的分类和冲减口径由引擎决定 |
| `transactions.delete`、`trash.restore` | `id, expectedVersion, operationId` | 同 ID 的新版本。存在生效退款先处理退款 |
| `operations.undo` | 新 `operationId` 和原回执的 `undoOperationId` | 撤销上次针对该交易的变更，成功时版本递增。只支持交易类操作 |
| `operations.status` | 原 `operationId` | 查询已提交的原始回执。无记录返回 NOT_FOUND。获取最新状态请重新读详情 |

## 明细、报表和首页

| 方法 | 结果 |
|---|---|
| `transactions.search` | 有效交易分页。传 originalId 仅查询该单的有效退款。summary 统计全部匹配项 |
| `trash.list` | 含 UTC 删除时间 deletedAt，可用 originalId 查询已删除退款。回收站金额不加入有效统计 |
| `reports.summary` | 收入、净支出、结余、记账天数和笔数、日均 |
| `reports.trend` | 摘要加 `granularity, points`，日按小时，周月按天，年按月 |
| `reports.categories` | 摘要加 `items`，按实际记账分类列出金额、笔数及占比 |
| `reports.breakdown` | 采用报表日期口径的明细分页，支持点击分类下钻 |
| `dashboard.get` | `day, week, month, year, allTime, wallets, recent, upcoming`。收支按 view 汇总，余额为当前余额，近期交易最多 5 条，计划列表本版为空 |

**搜索参数**　`query` 匹配标题、商家、备注和标签。可按 `type, walletId, accountId, categoryId, ledgerId, view, startDate, endDateExclusive` 筛选。分类包含下级，按给定视图中命中的统计明细汇总。交易同时返回 `matchedExpense, matchedIncome`。未指定日期时普通搜索查全部。分页传 `limit` 1 至 100，默认 30，下一页传 `cursor`，值取上次 `nextCursor`。筛选或数据修改后重新查第一页。

**报表参数**　沿用搜索筛选。周期 `period` 取 day、week、month、year、custom。默认本月，传 `anchorDate` 选择周期。custom 传 `startDate, endDateExclusive`。默认周一开始，`weekStartsOn` 取 1 至 7。截止日 `asOfDate` 默认为设备今天。首页支持 `asOfDate, view, weekStartsOn`。报表查询不受翻页限制。

## 模板

| 方法 | 输入和效果 |
|---|---|
| `templates.list` | 有效模板列表 |
| `templates.save` | 传 name、operationId 及 transactionId 或 draft，更新时带 id 和 expectedVersion。支持收支、转账、充值和预付消费 |
| `templates.instantiate` | 传 id 和可选 occurredAt，返回 draft 与 needsInput。检查归档引用，补齐新时间与必填项后走交易预览 |
| `templates.archive` | 传 id、expectedVersion、operationId，归档模板不影响历史交易 |
