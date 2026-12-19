# 主要数据结构 · v0.1.0

所有 ID 均为不透明字符串。所有接口收发可 JSON 序列化的 Dart 对象，时间、金额及 ID 不通过区域格式化字符串传输。

| 对象 | 字段及展示原则 |
|---|---|
| Money | `{"amount":"67.00","currency":"CNY"}`。输入最多 12 位整数、2 位小数。持久化计算按分。一般金额为正，校正可带符号 |
| Date | YYYY-MM-DD。查询范围左闭右开。交易时间带秒及偏移，如 `2026-12-19T09:00:00+08:00`。使用 `EasyLedger.timestamp()` 生成本地带偏移时间。按记录时间原本的年月日归类，不依赖查看时的时区 |
| Wallet | id 是钱包，accountId 是交易表单使用的账户。balance 和 opening 为 Money。type 可自定义，merchant 默认 prepaid 为 true。withdrawable 与 prepaid 相反。includeInAssets 控制普通账户是否计入可用资金 |
| Fee | `{"mode":"included","money":{"amount":"1.00","currency":"CNY"},"categoryId":"cat_fee"}`。无费用省略或传 none。内扣用 included，另收用 additional。paid 始终表示总扣款，principal 表示到账本金。两者同传必须与费用吻合 |
| Category | id、name、kind、parentId、version、archived、可选 icon/color。默认支出 cat_food、cat_travel、cat_service、cat_topup、cat_fee、cat_other。收入 cat_salary、cat_income |
| Preview | previewId、canCommit、draft、principal、feeAmount、可选 paid/received、accountChanges、reportImpact、warnings。校验失败抛出 LedgerException |
| Transaction | id、version、type、businessDate、modifiedAt、draft、principal、feeAmount、accountChanges、reportImpact、status、syncState、allowedActions、affectedAccountIds、affectedLedgerIds。写入回执另有 undoOperationId |
| AccountChange | accountId、带符号 Money 类型的 delta。正值流入，负值流出。变更后请重新查询余额 |
| ReportImpact | cash 和 consumption 各有 expenseDelta、incomeDelta 两个 Money。退款的支出增量为负。已删除记录可查看历史影响，不计入当前报表 |
| Summary | currency、income、expense、net、transactionCount、recordedDays。报表附 elapsedDays、dailyAvgExpense、dailyAvgIncome、unconvertedCount 等。金额为共享顶层 currency 的十进制字符串 |
| CategoryResult | categoryId、name、kind、icon、color、archived、amount、transactionCount、shareBps。图标和颜色允许为空。占比按收入与支出分开，10000 表示 100%。同类出现负值或合计为零时占比为空，请用条形图 |
| RefundSummary | 详情的 relatedRefunds 数组包含 id、businessDate、occurredAt、toAccountId、principal、refundFee 和 received。到账合计包含实际退还的手续费。原单可退额度见同一回执中的 refundContext |
| Deleted | 已删除交易有 deletedAt（UTC）。此版本删除后只有恢复能改变状态，删除时间沿用该版本的 modifiedAt。恢复后省略，不自动过期 |
| Page | items、totalCount、nextCursor，尾页游标为 null。有效交易分页返回 summary |
| Error | code、message、details、fieldErrors、retryable。捕获 LedgerException 后可使用 toJson() |

首版 `status` 取 posted 或 deleted，`syncState` 固定 local_only。allowedActions 可含 edit、delete、refund、restore。模板不保存交易时间。回执里的 ID 不等同于保存请求的操作 ID。

**完整示例**　[钱包](fixtures/wallets.json) · [分类](fixtures/categories.json) · [充值](fixtures/topup.json) · [消费](fixtures/purchase.json) · [退款](fixtures/refund.json) · [资金视图](fixtures/cash.json) · [实际消费视图](fixtures/consumption.json)。
