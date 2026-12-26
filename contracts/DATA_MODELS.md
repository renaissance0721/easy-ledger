# 主要数据结构 · 工作区，数据库 v6

所有 ID 均为不透明字符串。所有接口收发可 JSON 序列化的 Dart 对象，时间、金额及 ID 不通过区域格式化字符串传输。

| 对象 | 字段及展示原则 |
|---|---|
| Money | `{"amount":"67.00","currency":"CNY"}`。输入最多 12 位整数、2 位小数。持久化计算按分。一般金额为正，校正可带符号 |
| Date | YYYY-MM-DD。查询范围左闭右开。交易时间带秒及偏移，如 `2026-12-19T09:00:00+08:00`。使用 `EasyLedger.timestamp()` 生成本地带偏移时间。按记录时间原本的年月日归类，不依赖查看时的时区 |
| Ledger | id、name、description（可选）、icon（可选）、color（可选）、archived、isDefault、version、transactionCount。默认账本为 `ledger_daily`（日常账本），不可归档。`transactionCount` 统计有效交易，包含主账本为该账本以及仅关联进该账本的交易，按交易 ID 去重。移除账本时若仍被任何 `transaction_ledgers` 行引用返回 `DEPENDENT_RECORDS` |
| Wallet | id 是钱包，accountId 是交易表单使用的账户。balance、opening、pendingAmount、availableBalance 为 Money。type 从 wallets.types 选，merchant 为受限预付，custom 可选性质。withdrawable 与 prepaid 相反。includeInAssets 控制普通账户是否纳入可用资金。typeConflict 提示旧数据性质不符，canReconfigure 控制期初与性质修改。回收站支持 `deleted`、`deletedAt`、`canPurge`、`linkedRecordCount` |
| OriginalMoney | originalMoney 含 currency 与 amount，精度取 currencies.list 的 digits。收支草稿的 fx 含 source、rate。报价来源为 manual 或 frankfurter，实扣反算为 actual。历史快照不会随缓存变化 |
| Pending | id、version、status、ledgerId、orderedAt、fromAccountId、categoryId、note（可选）、displayTitle、originalMoney、estimatedPaid、quote、modifiedAt、allowedActions。estimatedPaid、quote 可为空。status 为 pending、settled 或 cancelled。结算后追加交易引用、实扣和差额，详见 [样例](fixtures/pending.json) |
| Fee | `{"mode":"included","money":{"amount":"1.00","currency":"CNY"},"categoryId":"cat_fee"}`。无费用省略或传 none。内扣用 included，另收用 additional。paid 始终表示总扣款，principal 表示到账本金。两者同传必须与费用吻合 |
| Category | id、name、kind、parentId、version、archived、sortOrder、可选 icon/color。默认支出 cat_food、cat_travel、cat_service、cat_topup、cat_fee、cat_other。收入 cat_salary、cat_income |
| Preview | previewId、canCommit、draft、principal、feeAmount、linkedLedgerIds、可选 paid/received、accountChanges、reportImpact、warnings。`linkedLedgerIds` 是校验、去重、剔除主账本并排序后的非主关联列表，不写入 draft；draft 仍只含业务字段。校验失败抛出 LedgerException |
| Transaction | id、version、type、displayTitle、ledgerId、linkedLedgerIds、businessDate、modifiedAt、draft、principal、feeAmount、accountChanges、reportImpact、status、syncState、allowedActions、affectedAccountIds、affectedLedgerIds。`ledgerId` 为唯一主账本；`linkedLedgerIds` 为除主账本外的关联账本 ID，字典序，无关联为 `[]`；`affectedLedgerIds` 为主账本在前、随后 `linkedLedgerIds`。可撤销回执另有 undoOperationId。settlement 存原订单快照与差额 |
| AccountChange | accountId、带符号 Money 类型的 delta。正值流入，负值流出。变更后请重新查询余额 |
| ReportImpact | cash 和 consumption 各有 expenseDelta、incomeDelta 两个 Money。退款的支出增量为负。已删除记录可查看历史影响，不计入当前报表 |
| Summary | currency、income、expense、net、transactionCount、recordedDays。报表附 elapsedDays、dailyAvgExpense、dailyAvgIncome、unconvertedCount 等。金额为共享顶层 currency 的十进制字符串 |
| CategoryResult | categoryId、name、kind、icon、color、archived、amount、transactionCount、shareBps。图标和颜色允许为空。占比按收入与支出分开，10000 表示 100%。同类出现负值或合计为零时占比为空，请用条形图 |
| CompareReport | `current`（本期 Summary 与分类）、`previous`（上期 Summary）、`expenseDelta`、`incomeDelta`、`netDelta`、`expenseChangeBps`、`incomeChangeBps`、`categories`（`categoryId, name, kind, icon, color, archived, amount, previousAmount, deltaAmount, changeBps, transactionCount`）。上期为 0 时 `changeBps` 为 null |
| RefundSummary | 详情的 relatedRefunds 数组包含 id、businessDate、occurredAt、toAccountId、principal、refundFee 和 received。到账合计包含实际退还的手续费。原单可退额度见同一回执中的 refundContext。退款单的主账本继承原单，未显式指定时 `linkedLedgerIds` 同步继承原单当前非主关联 |
| Deleted | 已删除交易有 deletedAt（UTC）。此版本删除后只有恢复能改变状态，删除时间沿用该版本的 modifiedAt。恢复后省略，不自动过期 |
| Page | items、totalCount、nextCursor，尾页游标为 null。有效交易分页返回 summary |
| Error | code、message、details、fieldErrors、retryable。捕获 LedgerException 后可使用 toJson() |
| Schedule | id、version、name、startDate、effectiveFrom、ledgerId、mode、status、draft、rule，可选 pausedAt、subscriptionId。状态 active / paused / ended / archived |
| Rule | frequency 取 daily / weekdays / weekly / interval_days / interval_weeks / monthly / yearly。interval 为 1 至 3650，weekdays 用周一 1 到周日 7。dayOfMonth 为 1 至 31 或 last_day，month 为 1 至 12。shortMonth 为 skip 或 last_day。可选 endDate（含当天）、count。time、offset 默认 09:00、+08:00。rateStrategy 为 cached 或 fixed |
| Occurrence | occurrenceId、scheduleId、name、version、scheduledDate、time、offset、mode、draft、virtual、status、isOverdue，可选 subscriptionId、transactionId、reason。状态为 upcoming / due / pending / reminder / posted / matched / skipped。待确认不占用可用余额 |
| Subscription | id、version、scheduleId、name、price、fromAccountId、categoryId、ledgerId、startDate、trialEndDate、nextChargeDate、reminderDays、status、mode、rule，可选 merchant、note、rate、remindOn。状态 active / trial / paused / cancelled / expired。没有未处理期次时 nextChargeDate 为 null |
| SubscriptionSummary | activeCount、monthlyExpected、annualExpected、historicalPaid、unconvertedCount、monthlyUnconvertedCount、estimates。三项金额均为 CNY Money。每个估算含 subscriptionId、price、monthlyCount、annualCount、quote、unitCny。缺汇率时后两项为空 |
| ImportPreview | canCommit、added、skipped、errors，只有校验通过才返回 previewId。错误项有 code，可带 table、row、key、field、message。CSV 首条数据为第 2 行 |
| Manifest | format、version、dbVersion、exportedAt、counts、balances、sha256。v6 的 `dbVersion` 为 6，counts 按业务表计数并包含 `transaction_ledgers`，balances 按 accountId 给出 CNY 余额字符串。分表包的 sha256 按文件名索引，含 `transaction_ledgers.csv`。快照的 sha256 为 SQLite 摘要，另有 appVersion（`0.3.1-dev.1`）、encrypted。导入/检查仍接受旧版 v5（dbVersion 5、15 张业务表、counts/sha 不含 transaction_ledgers），SDK 自动回填主关联 |
| Inspection | previewId、manifest、sha256、current、backup。外层 sha256 针对整个备份文件。current 和 backup 各含 counts、balances |
| WebDavConfig | url、directory、username、retention、encrypted、version、hasPassword、persistentPassword。未配置时仅有版本 0 和两个 false 标志 |
| WalletDelta | `{accountId,walletId,walletName,delta,beforeBalance,afterBalance}`，均指 CNY 钱包；`delta`、`beforeBalance`、`afterBalance` 为 Money。用于批量预览的 `walletDeltas` 与 `batchCommit` 返回的 `walletBalances`（提交后实际余额）。仅 `change_account` 与 `delete` 会产生条目，其余动作返回 `[]` |
| SkippedItem | `{id,displayTitle,code,message}`。批量预览中逐项跳过原因；`code` 为稳定的跳过码（见错误码表），`message` 为中文说明。`totalMatched = affectedCount + skippedCount` |
| BatchPreview | action、totalMatched、affectedCount、skippedCount、affectedIds、skippedItems、walletDeltas、canCommit，仅 `canCommit` 为 true 时带 `previewId`。动作、参数与跳过条件见 [API 批量操作](API.md) |
| BatchCommitResult | batchOperationId、undoOperationId、action、affectedCount、skippedCount、affectedIds、walletBalances。前两个 ID 均等于本次提交的 operationId。`undoOperationId` 可直接传给 `operations.undo` |
| BatchUndoResult | `{undone:true,action,affectedCount,affectedIds,versions}`，`versions` 为撤销成功后各交易的 `{id:新版本号}`；任一受影响交易当前版本不等于批次写入后版本则整体报 `VERSION_CONFLICT`，不做部分恢复 |
| LinkAllResult | `{sourceLedgerId,targetLedgerId,linked,affectedCount,affectedIds,undoOperationId}`；`ledgers.setLinkAll` 的提交回执。撤销返回同名字段加 `undone:true`，不含 `undoOperationId` |

首版 `status` 取 posted 或 deleted，`syncState` 固定 local_only。allowedActions 可含 edit、delete、refund、restore。模板不保存交易时间。回执里的 ID 不等同于保存请求的操作 ID（批量提交的 `batchOperationId`/`undoOperationId` 除外，它们就是本次 operationId）。

DB v5 在交易中增加可选的 `occurrenceId`、`scheduleId` 和 `subscriptionId`。`schedules` 保存规则与草稿，`schedule_occurrences` 按计划与日期唯一，交易外键也唯一。`subscriptions.schedule_id` 为非空唯一外键。`csv_imports` 保存导入指纹与交易关联。`operations` 包含业务幂等回执与导入回滚数据，仅完整快照携带。独立的 `.device.sqlite` 存放设备配置、可选的加密凭据与维护回执，不随账本迁移。

DB v6 新增 `transaction_ledgers(tx, ledger, is_primary, PRIMARY KEY(tx,ledger))`，其中 `tx` 外键指向 `transactions(id) ON DELETE CASCADE`，`ledger` 外键指向 `ledgers(id)`，并有索引 `tx_ledgers_ledger(ledger,tx)` 与部分唯一索引 `tx_ledgers_primary(tx) WHERE is_primary=1`。不变量：每笔交易（含回收站交易）有且仅有一条 `is_primary=1` 行，其 `ledger` 等于 `transactions.ledger`；其余行为 `is_primary=0`，同一交易对同一账本只能出现一次。打开 v1–v5 文件会在同目录生成 `.before-v6-*.sqlite` 备份，v5→v6 自动建表并按 `(id, ledger, 1)` 回填所有现有交易。`transactions.ledger` 仍是唯一主账本，钱包余额与 `wallet_entries` 完全不受关联变更影响。完整 ZIP、`.elb` 快照与数据校验均包含该表。

[定时](fixtures/schedules.json) · [订阅](fixtures/subscriptions.json) · [导入预览](fixtures/import_preview.json) · [备份](fixtures/backup.json) · [跨账本关联](fixtures/links.json) · [批量操作](fixtures/batch.json)

**完整示例**　[钱包](fixtures/wallets.json) · [分类](fixtures/categories.json) · [充值](fixtures/topup.json) · [消费](fixtures/purchase.json) · [退款](fixtures/refund.json) · [资金视图](fixtures/cash.json) · [实际消费视图](fixtures/consumption.json)。
