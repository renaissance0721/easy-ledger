# Easy Ledger v0.3.1 后端增量交接（跨账本关联与批量操作）

SDK `0.3.1-dev.1`，数据库 **v6**。本增量只改后端：`packages/dart_sdk/`、`contracts/` 与本文件；未修改 `apps/client/`、`scripts/` 或任何本地真实账本库。调用入口、事务/幂等/预览机制沿用既有 `await ledger.call(method, args)`；全部接口仍为本地离线 SQLite。

完整契约见 [API](../contracts/API.md)、[数据模型](../contracts/DATA_MODELS.md)、[错误码](../contracts/ERROR_CODES.md)。本增量样例：

- 跨账本关联：[contracts/fixtures/links.json](../contracts/fixtures/links.json)
- 批量操作：[contracts/fixtures/batch.json](../contracts/fixtures/batch.json)

## 1. 数据库 v5 → v6 变更

- `packages/dart_sdk/pubspec.yaml` 版本改为 `0.3.1-dev.1`。
- 新增表与索引：

```sql
CREATE TABLE IF NOT EXISTS transaction_ledgers(
 tx TEXT NOT NULL REFERENCES transactions(id) ON DELETE CASCADE,
 ledger TEXT NOT NULL REFERENCES ledgers(id),
 is_primary INTEGER NOT NULL DEFAULT 0,
 PRIMARY KEY(tx, ledger)
);
CREATE INDEX IF NOT EXISTS tx_ledgers_ledger ON transaction_ledgers(ledger, tx);
CREATE UNIQUE INDEX IF NOT EXISTS tx_ledgers_primary ON transaction_ledgers(tx) WHERE is_primary=1;
```

- 不变量：每笔交易（含回收站中的交易）在 `transaction_ledgers` 中有且仅有一条 `is_primary=1` 行，其 `ledger` 等于 `transactions.ledger`；其余 `is_primary=0` 行是额外关联；`(tx, ledger)` 唯一。`transactions.ledger` 仍是唯一主账本。
- 打开 `user_version` 为 1–5 的**文件**数据库时，先用 `VACUUM INTO` 在同目录生成升级前备份 `<库路径>.before-v6-*.sqlite`（v1–v3 文件名还包含旧前缀 `before-v2/3/4-`），然后在 `BEGIN IMMEDIATE` 事务内升级至 `PRAGMA user_version=6`。备份失败则不升级、不覆盖原文件；已是 v6 或高于 v6 的处理不变（高于 v6 仍拒绝打开并报 `UPGRADE_REQUIRED`）。
- v1–v4 按原逻辑逐级建表/补列，升到 v5 后由 v6 步骤建 `transaction_ledgers` 并执行 `INSERT OR IGNORE INTO transaction_ledgers(tx,ledger,is_primary) SELECT id,ledger,1 FROM transactions;`，**所有已有交易都回填主关联**。重复打开幂等，不会重复备份。
- 物理清除交易（`transactions.purge`、`trash.empty`）同时清理其 `transaction_ledgers` 行。`ledgers.remove` 被任何交易关联引用（含仅作为非主关联）时返回 `DEPENDENT_RECORDS`，需先解除关联。

## 2. 账务口径与退款/查询规则

- **钱包只扣一次**：新增、替换、增删、整本加入/移出关联都不读写 `wallet_entries`，不改 `transactions.principal/fee/draft`，不改变任何钱包余额；只改变 `transaction_ledgers`，并按接口约定递增相关交易 `version` 与 `modified_at`。
- 具体 `ledgerId` 的查询用 `EXISTS (SELECT 1 FROM transaction_ledgers tl WHERE tl.tx=t.id AND tl.ledger=?)` 命中：交易的主账本是该账本，或该交易被关联进该账本。省略 `ledgerId` 或传 `'all'` 时按 `transactions.id` 每笔只出现一次。关联粒度是**整笔交易**，不按比例拆分金额。
- 适用查询：`transactions.search`、`trash.list`、`reports.summary`、`reports.trend`、`reports.categories`、`reports.compare`、`reports.breakdown`、`dashboard.get`（含其周期报表、`allTime`、`recent` 和 `reports.compare` 的本期/上期）。`ledgers.list[].transactionCount` 也按关系统计有效交易（主+关联，交易去重）。
- 必过样例（见 `links.json`）：旅行账本两笔支出 ¥3,500 与 ¥1,800，只把 ¥3,500 那笔关联日常账本。旅行支出 ¥5,300；日常支出 ¥3,500；`all` 支出 ¥5,300；银行卡只扣 ¥5,300。日常账本中该交易整笔 ¥3,500 计入一次，`all` 中不重复。
- **退款**：退款单主账本始终继承原交易 `ledgerId`（忽略草稿里不同的 `ledgerId`）；创建时默认继承原交易当前全部非主 `linkedLedgerIds`，使日常账本等关联账本同步冲减。`refunds.preview` 也可显式传 `linkedLedgerIds` 覆盖继承（按普通规则校验），正常无需传。例：上例机票退 ¥500 后，旅行 ¥4,800、日常 ¥3,000、`all` ¥4,800。
- `schedules.*`、`subscriptions.*`、`pending.summary` 等仍按各自定义的主 `ledgerId` 字段，不读取交易关联表；`dashboard.pending` 亦然。`pending.settle` 生成的交易仅写入主关联。

## 3. 交易对象与预览/提交增量

所有返回交易对象的接口（`transactions.detail`、`transactions.search`、`trash.list` 列表项、`transactions.commit`/`refunds.commit` 回执、`transactions.delete`/`trash.restore` 回执、`accounts.adjust` 回执、关联/批量相关回执、`operations.status` 存下的新回执等）新增：

```json
{
  "ledgerId": "ledger_link_trip",
  "linkedLedgerIds": ["ledger_daily"],
  "affectedLedgerIds": ["ledger_link_trip", "ledger_daily"]
}
```

- `linkedLedgerIds` 是 `is_primary=0` 的关联账本 ID，**去重、剔除主账本、按字符串字典序**排序；无关联为 `[]`。回收站交易仍返回其关联。
- `affectedLedgerIds` 是主账本在前，随后为 `linkedLedgerIds`。

### `transactions.preview` / `transactions.commit`

- `transactions.preview` 草稿新增可选 `linkedLedgerIds: List<String>`。服务端去重、剔除与主账本相同的 ID、校验每个目标存在且未归档（否则 `INVALID_ARGUMENT` / `NOT_EDITABLE`），结果按上述稳定顺序返回。关联不写入 `draft` JSON，草稿仍只含原业务字段；预览结果顶层新增 `linkedLedgerIds`。
- 新增交易省略表示 `[]`。编辑交易省略表示保留当前非主关联（若主账本改到某个已关联账本，该 ID 自动从非主列表移除）；显式传 `[]` 清空所有非主关联。`linkedLedgerIds` 不改变任何金额校验（手续费、外币、预付等规则不变）。
- `transactions.commit` 仍只需 `previewId, operationId`（编辑另带 `expectedVersion`）。为兼容调用方也接受可选 `linkedLedgerIds`，但必须与预览规范化结果一致，否则 `INVALID_ARGUMENT`；正常只在预览阶段传。
- `transactions.preview` 结果新增 `linkedLedgerIds` 后，客户端比对新旧预览或保存草稿时应把它视作顶层字段，不要求 `draft` 内包含它。

## 4. 跨账本关联接口

### `transactions.setLinkedLedgers`（单笔）

请求（均为写操作，需 `operationId`）：

```json
{
  "operationId": "op_link_set_flight",
  "id": "tx_link_flight",
  "expectedVersion": 1,
  "linkedLedgerIds": ["ledger_daily"]
}
```

- 全量替换：`linkedLedgerIds`（可为 `[]`）。
- 增量：`addLedgerIds` / `removeLedgerIds`（数组）；不能与 `linkedLedgerIds` 同时使用；`addLedgerIds` 与 `removeLedgerIds` 同时出现时同一 ID 不能既加又删（`INVALID_ARGUMENT`）；至少要提供三者之一。
- 目标校验：新增/全量中的目标必须存在且未归档（不存在 `INVALID_ARGUMENT`，已归档 `NOT_EDITABLE`）；移除目标必须存在（否则 `INVALID_ARGUMENT`），但允许已归档。`removeLedgerIds` 中的主账本 ID 被忽略；新增/全量中的主账本 ID 自动过滤；移除不存在的关联忽略。已删除交易报 `NOT_EDITABLE`。
- 效果：仅更新非主关联、交易 `version+1`、`modified_at`；返回最新交易对象加 `undoOperationId`（等于本次 `operationId`）。无任何钱包或报表变化。即使规范化后列表与原来相同，也会递增一次版本（语义为一次已确认的写操作）。

响应形状（节选）：

```json
{
  "id": "tx_link_flight",
  "version": 2,
  "ledgerId": "ledger_link_trip",
  "linkedLedgerIds": ["ledger_daily"],
  "affectedLedgerIds": ["ledger_link_trip", "ledger_daily"],
  "undoOperationId": "op_link_set_flight"
}
```

撤销：用新 `operationId` 调 `operations.undo {operationId, undoOperationId}`。校验交易当前版本等于该次写入后的版本，恢复写入前的完整关联行（含主关联标记）并再 `version+1`；成功返回最新交易详情（不再带 `undoOperationId`）。失败 `VERSION_CONFLICT`，关联不变。

### `ledgers.setLinkAll`（整本）

请求：

```json
{
  "operationId": "op_link_extra",
  "sourceLedgerId": "ledger_link_trip",
  "targetLedgerId": "ledger_link_extra",
  "linked": true
}
```

- 仅处理 `transactions.deleted=0 AND transactions.ledger=sourceLedgerId` 的交易（主账本为 source 的有效交易，含主账本继承原单的退款）；不含回收站、待扣款、计划或订阅。
- `linked:true`：对尚未关联 target 的交易插入 `(tx,target,0)`；`linked:false`：只删除 `is_primary=0 AND ledger=target` 的关联行（source≠target，因此目标不可能是这些交易的主账本）。绝不删除交易、不改主关联、`wallet_entries`、`draft` 或报表。
- `sourceLedgerId` 必须存在且未归档；`linked:true` 时 target 必须存在且未归档，`linked:false` 时 target 必须存在但允许已归档；两者相同报 `INVALID_ARGUMENT`。
- 仅实际发生关联变化的交易 `version+1` 且列入 `affectedIds`；已关联/未关联的不计、不改版本。`operationId` 幂等：相同编号相同请求重试返回原回执，不重复改版本。

响应：

```json
{
  "sourceLedgerId": "ledger_link_trip",
  "targetLedgerId": "ledger_link_extra",
  "linked": true,
  "affectedCount": 3,
  "affectedIds": ["tx_link_flight", "tx_link_hotel", "tx_link_refund"],
  "undoOperationId": "op_link_extra"
}
```

撤销：`operations.undo {operationId: 新编号, undoOperationId: "op_link_extra"}`。先校验所有受影响交易当前版本仍等于写入后版本（任一变化 `VERSION_CONFLICT`，不部分恢复），通过后单事务恢复每笔写入前关联行并各自 `version+1`，返回：

```json
{
  "undone": true,
  "sourceLedgerId": "ledger_link_trip",
  "targetLedgerId": "ledger_link_extra",
  "linked": true,
  "affectedCount": 3,
  "affectedIds": ["tx_link_flight", "tx_link_hotel", "tx_link_refund"]
}
```

## 5. 批量操作

### `transactions.batchPreview`（只读，不写库、不需 operationId）

请求公共字段：

```json
{
  "action": "change_account",
  "transactionIds": ["tx_batch_expense_a", "tx_batch_expense_b"],
  "skipInapplicable": true,
  "accountId": "acct_batch_bank2"
}
```

- 目标集合二选一：`transactionIds`（非空字符串数组，服务端去重）或 `filter`（对象，支持与 `transactions.search` 相同的 `query,type,walletId,accountId,categoryId,ledgerId,view,startDate,endDateExclusive,minAmount,maxAmount,currency,hasRefund,sort` 等筛选；服务端一次性查全部匹配的有效交易，不受 `limit/cursor` 分页影响）。两者同时提供或都不提供报 `INVALID_ARGUMENT`。
- `filter` 的 `ledgerId` 遵循跨账本关联口径；`type` 等筛选与搜索一致。显式 `transactionIds` 中不存在或已删除的 ID 计入 `totalMatched` 并放进 `skippedItems`（`NOT_FOUND` / `NOT_EDITABLE`）。
- `skipInapplicable` 默认 `true`。`canCommit = affectedCount > 0 && (skipInapplicable || skippedCount == 0)`；只有 `canCommit == true` 才返回 `previewId` 并存入内存预览表。

响应：

```json
{
  "action": "change_account",
  "totalMatched": 3,
  "affectedCount": 3,
  "skippedCount": 0,
  "affectedIds": ["tx_batch_expense_a", "tx_batch_expense_b", "tx_batch_income"],
  "skippedItems": [
    {"id": "tx_batch_income", "displayTitle": "兼职收入", "code": "CATEGORY_KIND_MISMATCH", "message": "收入交易只能选择收入分类"}
  ],
  "walletDeltas": [
    {
      "accountId": "acct_batch_bank",
      "walletId": "w_batch_bank",
      "walletName": "示例银行卡",
      "delta": {"currency": "CNY", "amount": "-190.00"},
      "beforeBalance": {"currency": "CNY", "amount": "9910.00"},
      "afterBalance": {"currency": "CNY", "amount": "9720.00"}
    }
  ],
  "canCommit": true,
  "previewId": "pv_batch_account"
}
```

- `skippedItems` 固定含 `id, displayTitle, code, message`；`message` 为中文原因。`affectedIds` 顺序：显式 ID 按输入去重后的顺序；`filter` 按搜索结果的默认顺序（匹配顺序稳定）。`totalMatched = affectedCount + skippedCount`。
- `walletDeltas` 只列被动作触及的钱包账户，按 `accountId` 字典序；`delta/beforeBalance/afterBalance` 都是 CNY Money。`change_category`、`change_ledger`、`link_ledgers`、`unlink_ledgers` 恒为 `[]`；`change_account` 列原账户与目标账户；`delete` 列被删交易原流水涉及的账户。净变化为 0 时也保留条目（`delta:"0.00"`）。
- 预览仅在 SQLite `SAVEPOINT` 中模拟，不持久化任何改动；返回的 `walletDeltas` 是预计结果。

五种动作（`link_ledgers`/`unlink_ledgers` 为同一关联动作的加入与移除）：

| action | 专有参数 | 适用与效果 | 跳过 code（含复用） |
|---|---|---|---|
| `change_category` | `categoryId`（存在且未归档） | 有效 `expense`/`income`（不含存在生效退款的原单）；分类方向匹配；更新 `draft.categoryId` 与所有 `report_items.category`，双视图立即生效；`version+1`；不改钱包 | 已归档目标抛 `CATEGORY_ARCHIVED`；`CATEGORY_KIND_MISMATCH`；`DEPENDENT_RECORDS`（存在生效退款）；`NOT_APPLICABLE`（transfer/merchant_topup/prepaid_purchase/adjustment/refund）；`NO_CHANGE` |
| `change_account` | `accountId`（存在且钱包未归档、未删除） | 仅普通单账户有效 `expense`/`income`（不含存在生效退款的原单）。更新 `draft.fromAccountId`（支出）或 `toAccountId`（收入）；删除该交易旧 `wallet_entries` 行并写入目标账户一条同额同符号流水；`version+1`；`report_items` 与金额不变；预览/提交给 `walletDeltas`/`walletBalances` | 目标归档/在回收站抛 `ACCOUNT_ARCHIVED`；`PREPAID_ACCOUNT`（原账户或目标账户为预付性质）；`DEPENDENT_RECORDS`（存在生效退款）；`NOT_APPLICABLE`（转账/充值/预付消费/校正/退款）；`NOT_EDITABLE`（已确认待扣款转入的交易）；`INVALID_ARGUMENT`（记账日早于目标账户期初日）；`NO_CHANGE` |
| `change_ledger` | `ledgerId`（存在且未归档） | 有效非退款交易（不含存在生效退款的原单）；更新 `transactions.ledger`、`draft.ledgerId`、`transaction_ledgers`：原主关联行删除，目标成为唯一主行；若目标原本是非主关联直接提升，不重复；其他非主关联保留；`version+1`；不改钱包/报表 | 不存在抛 `INVALID_ARGUMENT`，已归档抛 `NOT_EDITABLE`；`NOT_APPLICABLE`（退款主账本随原单决定）；`DEPENDENT_RECORDS`（存在生效退款）；`NO_CHANGE`（主账本已是目标） |
| `link_ledgers` | `ledgerIds`（非空，均存在且未归档） | 对所有有效交易把非主账本的 `ledgerIds` 加入关联并 `version+1`；等于主账本的 ID 自动忽略；不改钱包 | 不存在/空抛 `INVALID_ARGUMENT`，已归档抛 `NOT_EDITABLE`；`PRIMARY_LEDGER_LOCKED`（全部目标都等于主账本）；`NO_CHANGE`（全部已关联） |
| `unlink_ledgers` | `ledgerIds`（非空，均存在，可为已归档） | 对所有有效交易移除对应非主关联并 `version+1`；**若 `ledgerIds` 含该交易主账本，该交易整项跳过**并说明主账本不能解除关联（即使同时给了其他可移除 ID）；移除只删 `is_primary=0` 行；不改钱包 | 不存在/空抛 `INVALID_ARGUMENT`；`PRIMARY_LEDGER_LOCKED`（含主账本）；`NO_CHANGE`（其余目标均未关联） |
| `delete` | 无 | 有效交易软删除：`deleted=1, version+1, modified_at` 更新；报表/钱包按有效交易过滤与单笔删除一致；预览 `walletDeltas` 反向列账户余额变化；不改关联行；不级联退款 | `DEPENDENT_RECORDS`（请求时存在未删除的关联退款，即使退款也同时被选中删除原单仍跳过）；`INSUFFICIENT_PREPAID`（删除会使预付账户历史余额为负，逐项保存点回滚后跳过）；已删除交易 `NOT_EDITABLE` |

`skipInapplicable:false` 且存在任何跳过项时返回 `canCommit:false`、不含 `previewId`，即使 `affectedCount>0` 也不能提交；若要允许部分执行，重新以默认/`true` 预览并向用户逐项说明跳过原因。

### `transactions.batchCommit`（写操作，单事务原子）

请求：`{"operationId":"op_batch_account","previewId":"pv_batch_account"}`。

响应：

```json
{
  "batchOperationId": "op_batch_account",
  "undoOperationId": "op_batch_account",
  "action": "change_account",
  "affectedCount": 3,
  "skippedCount": 0,
  "affectedIds": ["tx_batch_expense_a", "tx_batch_expense_b", "tx_batch_income"],
  "walletBalances": [
    {
      "accountId": "acct_batch_bank",
      "walletId": "w_batch_bank",
      "walletName": "示例银行卡",
      "delta": {"currency": "CNY", "amount": "-190.00"},
      "beforeBalance": {"currency": "CNY", "amount": "9910.00"},
      "afterBalance": {"currency": "CNY", "amount": "9720.00"}
    }
  ]
}
```

- `batchOperationId`、`undoOperationId` 均等于本次提交 `operationId`。`walletBalances` 与预览 `walletDeltas` 同结构，为提交后的实际余额/净变动（其余动作为空数组）。写入 `operations` 的 `previous` 保存完整批次快照（每笔原交易行、关联行、`wallet_entries` 行、`report_items` 行、写入后版本），供整批撤销。
- 相同 `operationId` + 相同请求重试命中幂等回执直接返回原结果，不重复改版本；不同请求复用同 `operationId` 报 `IDEMPOTENCY_CONFLICT`。
- 使用预览提交后令牌被消费；再用同一 `previewId` 配新 `operationId` 报 `PREVIEW_EXPIRED`。无需重新预览即可用原 `operationId` 重试取回执。

### 整批撤销（`operations.undo`）

请求：`{"operationId":"op_batch_account_undo","undoOperationId":"op_batch_account"}`。

- 先校验批次中**所有受影响交易**当前版本仍等于批次写入后的版本；任一被后续操作修改、软删除或消失则 `VERSION_CONFLICT`（`details.id/expectedVersion/version`），整批不产生部分回滚。
- 校验通过后在单事务恢复每笔交易写入前的完整内容：`transactions` 行（`deleted/kind/business_day/utc_us/parent/draft/principal/fee/ledger` 等）、`wallet_entries`、`report_items`、`transaction_ledgers`，然后每笔 `version = 写入后版本 + 1`、`modified_at = 当前时间`，并校验预付余额。
- 成功返回 `{undone:true, action, affectedCount, affectedIds, versions}`，`versions` 为 `{交易ID:撤销后新版本}`；不带 `undoOperationId`（与新增的关联撤销一样为终态回执，不提供再次撤销）。普通交易新增/编辑/删除/恢复的既有撤销回执形状不变。

## 6. 导入、导出、备份兼容

- 全量 ZIP：`export.fullZip` 输出 **16 张业务表**（原 v5 的 15 张 + `transaction_ledgers.csv`），`manifest.dbVersion=6`，`counts`/`sha256` 包含 `transaction_ledgers.csv`。CSV 仍逐格 JSON 编码。`import.previewZip`/`import.commitZip` 接受 v6 包并校验关联不变量：每笔交易有且仅有一条主行且 `ledger=transactions.ledger`、每交易至少一行且主行行号唯一、`is_primary` 只能 0/1、无孤儿引用。
- 旧版 DB v5 的 15 表 ZIP（`manifest.dbVersion=5`，无 `transaction_ledgers.csv`，counts/sha 无该键）可直接预览/提交：SDK 按 `transactions.ledger` 生成每条 `(id, ledger, 1)` 主关联后再走相同校验/导入；不报错，交易 `linkedLedgerIds` 为 `[]`。v5 包若夹带 `transaction_ledgers.csv` 或 v6 包缺该文件，按 `IMPORT_FORMAT` 拒绝。
- `export.transactionsCsv`：`ledgerId` 过滤包含主账本及关联进该账本的交易；在 `ledgerId,ledger` 后新增 `linkedLedgerIds,linkedLedgers` 两列，非主关联 ID/名称各用 `|` 连接，不含主账本，无关联为空串。既有列顺序其余不变（列数增加 2，前端按表头解析更稳妥）。
- 本机 `.elb` / WebDAV 备份：新快照为 DB v6，`manifest.dbVersion=6`、`appVersion:"0.3.1-dev.1"`，摘要 `counts` 含 `transaction_ledgers`。`backup.inspect`、`backup.restoreLocal`、`backup.webdavInspect`、`backup.webdavRestore` 同样兼容 DB v5 旧快照：外层格式仍 `ELB1`/`version:1`，SDK 在临时副本内校验 SQLite `user_version:5`、完整性与应用标识后执行 v6 建表/回填并校验旧格式清单（旧 `counts` 不含 `transaction_ledgers`），恢复出的副本/覆盖后的账本为 DB v6 且主关联已回填；返回的 `backup.counts` 与恢复结果统计为规范化后的新统计（含 `transaction_ledgers` 计数）。
- 校验失败/篡改仍按 `BACKUP_CORRUPTED` 拒绝且不改当前账本。维护方法幂等仍由设备库回执保证。

## 7. 前端接入注意事项

1. **预览失效条件（批量）**：预览保存在当前 SDK 实例内存中，10 分钟过期，与普通交易预览共用最多 128 份的淘汰池（更早的预览可能被挤出 → `PREVIEW_EXPIRED`）。`batchCommit` 先校验锁定目标版本：任一目标交易在预览后被修改、删除、恢复等导致版本变化 → `VERSION_CONFLICT`；所有目标版本未变但业务库修订号变化（任何其他写入：记账、编辑、删除、关联、分类/账本/钱包改动、导入、撤销、恢复等）→ `PREVIEW_EXPIRED`；目标自身变化也伴随修订号变化，以 `VERSION_CONFLICT` 优先返回。提交成功后预览被消费。SDK 实例重开/重启后所有内存预览失效。切回页面、网络/时间变化不影响本地预览，但任何本地写操作后必须丢弃旧预览重新 `batchPreview`。
2. **批量上限**：SDK 不设固定条数硬上限；`affectedIds`/`skippedItems`/`walletDeltas` 一次返回全部计数。受内存预览表（128 份）和单事务耗时影响，建议前端“选中筛选全部 N 笔”时每批最多约 500 条（或按用户确认的分片大小循环预览+提交），展示 `totalMatched/affectedCount/skippedCount`，不要在前端自行推算统计。`filter` 模式必须由服务端返回的 `affectedIds/skippedItems` 驱动结果页。
3. **错误处理**：
   - `VERSION_CONFLICT`：保留用户选择，重新读取受影响交易详情/版本，重新 `batchPreview`；不要自动重试旧 `previewId`。
   - `PREVIEW_EXPIRED`：重新预览并重新让用户确认；若不确定上次 `batchCommit` 是否成功，先用原 `operationId` 原参数重试或 `operations.status` 取回执，禁止换 `operationId` 盲目重提。
   - `IDEMPOTENCY_CONFLICT`：同一 operationId 被用于不同请求；核对原回执，不自动重复写入。
   - `INVALID_ARGUMENT`：按 `details.field` 标出参数错误（目标缺失、两选择器同传、空 ledgerIds 等）；批量逐项错误在 `skippedItems`，整次异常才是 `LedgerException`。
   - `NOT_EDITABLE` / `CATEGORY_ARCHIVED` / `ACCOUNT_ARCHIVED`：目标已归档/交易在回收站/待扣款锁定；保留选择并提示修改目标。
   - `DEPENDENT_RECORDS` / `INSUFFICIENT_PREPAID`：单笔 `transactions.setLinkedLedgers`/`ledgers.remove`/`ledgers.setLinkAll` 或批量目标级异常；批量删除的逐项发生现在 `skippedItems`，若为 `false` 模式会阻止提交。
   - `skippedItems[].code`：`NOT_APPLICABLE`、`CATEGORY_KIND_MISMATCH`、`PREPAID_ACCOUNT`、`PRIMARY_LEDGER_LOCKED`、`NO_CHANGE`、`NOT_FOUND`、`NOT_EDITABLE`、`INVALID_ARGUMENT`、`DEPENDENT_RECORDS`、`INSUFFICIENT_PREPAID`。展示 `displayTitle + message`；`skipInapplicable:false` 且有跳过时 `canCommit=false` 且没有 `previewId`，确认按钮必须禁用，直到用户取消勾选不适用项或允许跳过重新预览。
4. **撤销入口**：
   - `transactions.setLinkedLedgers` 响应直接带 `undoOperationId`（等于其 `operationId`）。
   - `ledgers.setLinkAll` 响应带 `undoOperationId`。
   - `transactions.batchCommit` 的 `undoOperationId` 即本次 `operationId`。
   - 都通过写操作 `operations.undo {"operationId": EasyLedger.operationId(), "undoOperationId": ...}` 调用。撤销成功后刷新交易详情/列表、钱包、报表、账本计数与筛选结果；若 `VERSION_CONFLICT`，提示“部分交易已被修改，无法整批撤销”，重新加载受影响对象，不做部分补偿。撤销回执不带 `undoOperationId`，不要把它再次送入撤销按钮逻辑；普通单笔收据的旧撤销流程不变。
   - 界面可在创建交易回执、关联弹窗成功、批量结果 Toast 使用返回的 `undoOperationId`；撤销按钮应仅在回执有效期内（前端可自定短时）显示，失败后提示冲突并清除按钮。
5. **刷新范围**：*仅关联类动作*（`setLinkedLedgers`、`setLinkAll`、`link_ledgers`、`unlink_ledgers`）不改钱包余额/流水，只需刷新交易详情/列表、报表、账本计数；`change_account` 要刷新 `walletDeltas/walletBalances` 对应钱包及交易详情；`delete` 刷新钱包、报表、回收站与计数；`change_category` 刷新交易与分类报表；`change_ledger` 刷新交易所属账本、报表、账本计数。所有写操作都会使旧批量预览失效。
6. **展示口径**：查询具体账本时命中主账本或关联进该账本的交易整笔计入；`all`/省略只算一次。前端不要对 `linkedLedgerIds` 再叠加一次金额，也不要自行按比例拆分。退款默认继承原单账本与关联；新增退款预览返回的 `draft.ledgerId` 会等于原单主账本。交易对象中的 `linkedLedgerIds` 字典序是规范顺序，做相等比较前可直接比较。
7. **导入/恢复**：导入旧 v5 ZIP 或恢复旧 v5 `.elb` 后，前端重新读取账本、交易与报表即可；旧包只回填主关联，不会有额外 `linkedLedgerIds`。恢复/导入成功后内存预览由 SDK 清空/基线失效，旧 `previewId` 需丢弃。明细 CSV 新增两列，按表头读取，不要依赖固定列下标。
8. **计划/订阅**：本增量未改变周期、订阅和待扣款建模；它们仍以自身 `ledgerId` 字段管理，不因交易关联额外出现在其他账本的待扣/计划列表中。`pending.settle` 生成的交易无额外关联。

## 8. 验证结果

在 `packages/dart_sdk/` 下使用 Dart 3.14.4 执行（全部 0 错误、0 告警）：

```powershell
dart analyze
dart test
dart run tool/export_fixtures.dart --check
dart run example/main.dart
```

| 命令 | 结果 |
|---|---|
| `dart analyze` | `No issues found!` |
| `dart test` | **73/73 全部通过**：原有 57 项全部通过（其中 3 项迁移用例的最小断言更新为 DB v6 / `before-v6` 备份名）+ 新增 `test/phase31_test.dart` 16 项 |
| `dart run tool/export_fixtures.dart --check` | 通过，已重新生成既有样例并新增 `links.json`、`batch.json` |
| `dart run example/main.dart` | 通过，无异常 |

`test/phase31_test.dart` 覆盖：

- DB v5 文件升级：`before-v6` 备份为 v5、升级后 `user_version=6`、所有现有交易回填唯一主关联、重复打开幂等。
- A05 跨账本：¥5,300 支出拆成 ¥3,500 关联 + ¥1,800 不关联时旅行/日常/`all` 汇总、各报表接口、交易搜索、账本计数、钱包只扣一次；退款继承主账本（忽略草稿不同 ledgerId）与关联。
- `transactions.setLinkedLedgers` 全量/增量/去重/过滤主账本/归档与不存在校验/撤销/版本冲突/回收站查询；`ledgers.setLinkAll` 整本加入、移出、已归档目标移除、幂等重试、零变更、撤销；`ledgers.remove` 对仅非主关联引用的拒绝与解除后移除。
- 批量 6 个 action 全链路（`change_category`、`change_account`、`change_ledger`、`link_ledgers`、`unlink_ledgers`、`delete`）：预览不落库、跳过原因、`skipInapplicable:false` 拦截、`walletDeltas`/`walletBalances` 精确余额、按 `filter` 锁定匹配集、`previewId` 消费、幂等重试、整批撤销还原 `wallet_entries/report_items/transaction_ledgers/draft/version`；目标版本漂移 `VERSION_CONFLICT`、无关写操作后 `PREVIEW_EXPIRED`、批次后任一交易被改导致整批撤销 `VERSION_CONFLICT` 不部分回滚；预付删除导致历史透支 `INSUFFICIENT_PREPAID` 跳过。
- `transactions.commit` 可选 `linkedLedgerIds` 与预览不一致拒绝、匹配时生效。
- v6 全量 ZIP 往返保留关联；旧 v5 15 表 ZIP 导入兼容并回填主关联；v6 `.elb` 检查/恢复副本/覆盖恢复保留关联；旧 v5 15 表 `.elb` 检查、恢复副本、覆盖恢复兼容，回填唯一主关联并升至 v6。

## 9. 改动文件清单

- SDK 源码：`packages/dart_sdk/lib/easy_ledger.dart`、`lib/src/database.dart`、`accounting.dart`、`history.dart`、`reports.dart`、`catalog.dart`、`migration.dart`、`backup.dart`、新增 `links.dart`、`batch.dart`；`packages/dart_sdk/pubspec.yaml` 版本。
- SDK 测试与工具：新增 `test/phase31_test.dart`；`test/phase3_test.dart` 仅更新迁移目标版本/备份文件名断言；`tool/export_fixtures.dart` 增加 `phase31` 样例生成。
- 契约与样例：`contracts/API.md`、`contracts/DATA_MODELS.md`、`contracts/ERROR_CODES.md`；`contracts/fixtures/` 既有样例按新字段重新生成并新增 `links.json`、`batch.json`。
- 本交接文档：`docs/PHASE3_1_BACKEND_HANDOFF.md`。
