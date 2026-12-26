# 本地 SDK 操作契约 · 工作区，数据库 v6

入口为 `EasyLedger.call(String method, [Json args])`，结果类型为 `Future<Json>`。账务在本机执行，主动刷新报价和 WebDAV 操作需要网络。每次写入带 `operationId`。预览、查询和套用模板无需此字段。编辑与归档带目标 `id` 和读取到的 `expectedVersion`。具体数据参考 [字段说明](DATA_MODELS.md) 与 [错误码](ERROR_CODES.md)。

SDK `0.3.1-dev.1`，DB v6 的增量为跨账本关联与批量操作；DB v5 的周期、订阅、导入导出、备份和 WebDAV 接口保持兼容，说明见 [v0.3 交接](../docs/PHASE3_BACKEND_HANDOFF.md)，本次增量见 [v0.3.1 交接](../docs/PHASE3_1_BACKEND_HANDOFF.md)。打开 v1 至 v5 文件时先生成同目录的 `<库路径>.before-v6-*.sqlite`（v1 至 v3 还保留 `before-v2/3/4-` 旧前缀），再在事务内升级至 `user_version=6`。旧快照是未加密的 SQLite 文件，请保存在应用私有目录。

## 钱包、账户、账本和分类

| 方法 | 输入 | 结果和限制 |
|---|---|---|
| `wallets.types` | 无 | items 含 type、name、prepaid。仅 custom 的 prepaid 为 null，需要选择资金性质 |
| `wallets.list` | 可选 `includeArchived` | `items`、`balance`、扣除已估待扣后的 `available`、`prepaid`、pendingAmount、pendingCount、unpricedPendingCount、availableComplete。默认列表隐藏归档与回收站钱包，汇总保留已归档未删除钱包余额 |
| `wallets.detail` | 钱包 `id` | 钱包、账户、当前余额与可彻底删除状态（`canPurge`, `linkedRecordCount`） |
| `wallets.save` | 新增必填 `name`。可选 `type, prepaid, withdrawable, opening, openingDate, includeInAssets, institution, alias, last4, icon, color, note, url` | 自动新建 CNY 账户。默认期初 0，日期为今天。固定类型省略 prepaid 和 withdrawable。仅 canReconfigure 为真时可传 reconfigure:true 显式变更性质或期初。编辑传版本与变化的字段 |
| `wallets.archive` | `id, expectedVersion` | 软归档。恢复用 save 传 `archived: false` |
| `wallets.delete` | `id, expectedVersion, operationId` | 软删除并移入回收站（`deleted: true`），从有效列表与余额汇总中隐藏 |
| `wallets.trash` | 无 | 返回回收站中的钱包列表 `items`，附 `deletedAt`、`canPurge`、`linkedRecordCount` |
| `wallets.restore` | `id, expectedVersion, operationId` | 将回收站中的钱包恢复到有效列表 |
| `wallets.purge` | `id, expectedVersion, operationId` | 方案 A 彻底物理删除：仅当该钱包在回收站且关联交易与待扣款数为 0（`canPurge: true`）时允许删除，否则返回 `CONFLICT` |
| `accounts.open` | 同新增钱包 | 每钱包一个账户 |
| `accounts.adjust` | `accountId, delta, occurredAt`，可附备注 | 直接按有符号差额校正并返回交易。需要预览时走 adjustment 的标准预览流程 |
| `categories.tree` | 可选 `kind, includeArchived` | 按 `sortOrder ASC` 返回平铺 `items` 和含 children 的 `tree` |
| `categories.save` | 新增必填 `name, kind`，可选 `icon, color, parentId`。修改带版本 | kind 为 income 或 expense，禁止跨类型和循环引用 |
| `categories.reorder` | `kind, orderedIds, operationId`，可选 `parentId` | 持久化同级分类（根分类或指定父分类下子类）的自定义排序顺序 `sortOrder`，同步反映于分类管理与记账图标网格 |
| `categories.archive` | `id, expectedVersion` | 先移动或归档子分类。历史报表仍能显示归档分类 |
| `categories.remove` | `id, expectedVersion, operationId` | 仅当无子分类、无关联交易与待扣款时移除未使用的分类（用于新建分类即时撤销） |
| `ledgers.list` | 可选 `includeArchived` | 返回独立多账本列表 `items`（含默认 `ledger_daily` 及用户新建账本，附 `transactionCount`、`isDefault`、`archived`、`icon`、`color`）。`transactionCount` 统计有效交易，既包含主账本为该账本的交易，也包含仅关联进该账本的交易，按交易 ID 去重 |
| `ledgers.save` | 新增必填 `name`，可选 `description, icon, color`。更新带 `id, expectedVersion` | 创建或编辑独立账本（如旅行账本、装修账本），返回账本对象 |
| `ledgers.archive` | `id, expectedVersion, operationId`，可选 `archived`（默认 true） | 归档或恢复自定义账本（传 `archived: false` 恢复）；默认日常账本 `ledger_daily` 禁止归档 |
| `ledgers.remove` | `id, expectedVersion, operationId` | 仅当非默认账本且无任何 `transactions.ledger` 或 `transaction_ledgers` 引用、无待扣款/计划引用时移除（用于新建账本即时撤销）。账本仅作为非主关联被引用时同样返回 `DEPENDENT_RECORDS`，需先用 `transactions.setLinkedLedgers`、`ledgers.setLinkAll` 或批量 `unlink_ledgers` 解除全部关联，再移除 |
| `ledgers.setLinkAll` | `operationId, sourceLedgerId, targetLedgerId, linked`（`linked` 为布尔值） | 将主账本为 `sourceLedgerId` 的全部有效交易一键关联到 `targetLedgerId`（`linked:true`）或从目标移出（`linked:false`）。关联时为每笔尚无目标关联的交易插入 `is_primary=0` 行并递增其 `version`；移出只删除 `is_primary=0` 的关联行，绝不删除交易、主账本关联或 `wallet_entries`。两账本必须不同且存在；`sourceLedgerId` 必须未归档，`linked:true` 时目标必须未归档，`linked:false` 允许目标已归档。返回 `{sourceLedgerId,targetLedgerId,linked,affectedCount,affectedIds,undoOperationId}`；`affectedCount` 仅计实际发生关联变化的有效交易，已关联/未关联项跳过且不递增版本。支持 `operations.undo` |
| `currencies.list` | 无 | 返回可用标价币种列表。base 固定 CNY |

## 原币标价和汇率

普通支出、预付余额消费和收入可附 `originalMoney`，如 `{"currency":"USD","amount":"10.00"}`。实扣 `paid` 或到账 `received` 仍为 CNY，优先级最高。省略实扣时采用单笔 `rate`，否则用不晚于业务日的最近缓存，同日手动优先。汇率方向为 1 原币对应多少 CNY，十进制正数字符串，最多 12 位小数。折算到分时四舍五入。预览和入账都不主动联网。需要联网时先调用 rates.refresh，再发起预览。直接入账缺少报价会返回 RATE_REQUIRED。

| 方法 | 参数与结果 |
|---|---|
| `currencies.add` | 写入唯一 code、name，可选 symbol、digits。代码为 3–10 位大写字母或数字，以字母开头。精度 0–8 位，默认 2。返回新增币种 |
| `currencies.remove` | `code, operationId`。仅当非 CNY 且未被交易/待扣款使用时移除该币种及其缓存汇率（用于新增外币即时撤销） |
| `rates.refresh` | code、可选 date，缺省设备今天。请求 [Frankfurter v2](https://frankfurter.dev/) 的参考汇率并缓存，返回 code、date、rate、source、fetchedAt。只发送币种对与日期。这是查询，无需 operationId。失败保留旧缓存 |
| `rates.save` | 写入 code、rate、可选 date。相同币种同日替换手动报价，返回报价 |
| `rates.deleteManual` | `code, operationId`，可选 `date`。删除当日手动参考价并返回生效的兜底报价 `{quote}` |
| `rates.get` | code、可选 date，返回 {quote}。没有匹配时 quote 为 null |

## 预付（待扣款）

只支持普通账户的支出。写入沿用 operationId 规则，更新、取消、重估及结算用待扣记录的 id、expectedVersion。时间和交易相同，带偏移。完整调用见 [预付样例](fixtures/pending.json)。

| 方法 | 参数与结果 |
|---|---|
| `pending.create` | fromAccountId、categoryId、orderedAt、可选 note、可选 `ledgerId`（默认 `ledger_daily`）。至少传 estimatedPaid（CNY）或 originalMoney。两者同传用预计数。仅原币时支持 rate，或 unpriced:true 暂不估算。缺报价可直接存为未估价。返回待扣记录 |
| `pending.update` | 传变化的字段（含可选 `ledgerId`）。仅改备注等保留原估算。更新原币或显式清空 estimatedPaid 触发重估。切换账户后重载两个钱包 |
| `pending.refreshRate` | 用今日可用缓存或传入 rate 重新估算该笔外币待扣。需最新网络报价时先调 rates.refresh。无可用汇率则保留原值并报错 |
| `pending.cancel` | 释放已预留金额，返回 cancelled，无实际交易 |
| `pending.reopen` | `id, expectedVersion, operationId`。将已取消（cancelled）的待扣款恢复为 pending（用于取消待扣款即时撤销） |
| `pending.detail` | id，返回当前待扣记录。已扣附 transactionId、transactionStatus、settledAt、paid、difference |
| `pending.list` | 可选 status（pending 默认、settled、cancelled、all）、fromAccountId、ledgerId。按下单时间倒序返回 items、totalCount |
| `pending.summary` | 可选 fromAccountId、ledgerId。返回 pendingCount、pendingAmount、unpricedPendingCount、availableComplete、unpriced，包含未计入资产的普通账户 |
| `pending.previewSettlement` | id、expectedVersion、settledAt、可选 paid。省略 paid 采用已有预计金额，未估价必须传实扣。返回标准预览和 pendingId、estimatedPaid、difference |
| `pending.settle` | id、expectedVersion、previewId、operationId。返回同 ID 已入账交易及 pending 终态。无 undoOperationId。重复请求复用同一 operationId。后续退款、删除、恢复使用正式交易接口和交易版本 |

## 交易与退款

`transactions.preview` 接受完整草稿。公共字段为 `type, occurredAt`，可附 `note, timeZone, ledgerId, templateId, linkedLedgerIds`。title、merchant、tags 兼容旧数据，新表单省略。编辑使用详情里的完整 `draft` 合并修改，再补顶层 `id, expectedVersion`。交易类型变化时去除旧类型专属字段。`ledgerId` 支持任意已创建且未归档的独立账本（缺省为 `ledger_daily`）。待扣转入的交易只编辑备注和分类。

`linkedLedgerIds` 为可选字符串数组，仅写入 `transaction_ledgers`，不会持久化进 `draft`，也不会改变钱包流水。SDK 会去重并自动剔除与主账本相同的 ID；每个目标账本必须存在且未归档，结果按账本 ID 稳定字典序排序。新增时省略表示无关联；编辑时省略表示保留该交易当前的非主关联（若主账本改到某个已关联账本，该 ID 自动从非主列表移除）；传 `[]` 表示清空全部非主关联。外币、手续费、转账、预付消费、校正等既有校验不变。预览结果顶层包含规范化后的 `linkedLedgerIds`。

**退款继承**　退款单的主账本始终继承原交易的 `ledgerId`（忽略退款草稿里传入的不同 `ledgerId`）。创建退款时若未显式传入 `linkedLedgerIds`，默认同步继承原交易当前全部非主关联；显式传入时按普通规则去重并校验目标未归档。这样原交易在某账本中冲减多少，退款也会在同一账本中按同一口径冲减。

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
| `transactions.preview` | 上述草稿 | 预览，有效 10 分钟，当前实例最多保留 128 份。结果含规范化后的 `linkedLedgerIds`；编辑预览显示替换后的整笔交易 |
| `transactions.commit` | `previewId, operationId`，编辑另传 `expectedVersion`；可选 `linkedLedgerIds` | 交易回执。可选的 `linkedLedgerIds` 必须与预览规范化结果一致，否则报 `INVALID_ARGUMENT`（正常只需在预览阶段传入）。已保存的同一请求可重试，预览不可复用于新操作 |
| `transactions.detail` | `id` | 完整详情，含状态、动作、可退额度 refundContext 和生效退款列表 relatedRefunds。最新退款在前。交易对象均含 `linkedLedgerIds` 与 `affectedLedgerIds` |
| `refunds.context` | `originalId` | defaultAccountId、已退和剩余可退本金与手续费 |
| `refunds.preview` | `originalId, occurredAt`，可选 `principal, refundFee, toAccountId, title, note` | 本金和费用至少一项大于零。默认退原支付账户。返回预览 |
| `refunds.commit` | `previewId, operationId` | 新建独立退款交易。关联原单的分类和冲减口径由引擎决定 |
| `transactions.delete`、`trash.restore` | `id, expectedVersion, operationId` | 同 ID 的新版本。存在生效退款先处理退款 |
| `transactions.purge` | `id, expectedVersion, operationId` | 彻底物理删除回收站内的已删除交易（若存在关联退款需先彻底删除退款） |
| `trash.empty` | `operationId` | 一键清空回收站：物理删除全部回收站交易及无关联记录的回收站钱包，返回 `{purgedTransactions, purgedWallets, skippedWallets}` |
| `operations.undo` | 新 `operationId` 和原回执的 `undoOperationId` | 撤销上次变更，成功时版本递增。除既有交易/退款/删除/恢复外，还支持 `transactions.setLinkedLedgers`、`ledgers.setLinkAll` 与 `transactions.batchCommit`；撤销前校验相关交易的当前版本，冲突时返回 `VERSION_CONFLICT` 且不产生部分回滚 |
| `operations.status` | 原 `operationId` | 查询已提交的原始回执。无记录返回 NOT_FOUND。获取最新状态请重新读详情 |

所有返回交易对象的接口（详情、搜索/回收站列表、提交回执、删除/恢复回执、`accounts.adjust` 回执、撤销后的交易详情等）在原有字段外新增：

- `linkedLedgerIds`：除主账本外，当前在 `transaction_ledgers` 中 `is_primary=0` 的关联账本 ID，按字典序排列；没有时为 `[]`。已删除交易仍保留并可返回其关联。
- `affectedLedgerIds`：主账本在前，随后是 `linkedLedgerIds`。

### 跨账本关联接口

| 方法 | 请求 | 结果与规则 |
|---|---|---|
| `transactions.setLinkedLedgers` | `operationId, id, expectedVersion`，并提供以下之一：`linkedLedgerIds`（全量替换非主关联）或 `addLedgerIds` / `removeLedgerIds`（增量） | 成功时交易 `version+1`、`modified_at` 更新，返回最新交易对象（含 `linkedLedgerIds`、`version`、`undoOperationId`）。全量替换与增量参数不能同时出现；`addLedgerIds` 与 `removeLedgerIds` 可同时提供但同一 ID 不得既加又删。新增目标必须存在且未归档；移除目标必须存在但允许其已归档，移除不存在的关联忽略。主账本不能通过该接口移除：`removeLedgerIds` 中的主账本 ID 被忽略；新增/全量中的主账本 ID 自动过滤。空数组全量替换清空全部非主关联。已删除交易报 `NOT_EDITABLE`。此接口绝不读写 `wallet_entries` 或改变钱包余额，只改关联表与交易版本/修改时间。 |
| `operations.undo`（撤销上面的结果） | 新 `operationId, undoOperationId`（取 `setLinkedLedgers` 返回的 `undoOperationId`） | 仅当交易当前版本仍等于该次关联写入后的版本时成功；恢复写入前的完整关联行（含主关联标记）并再次 `version+1`，返回最新交易详情（不含新的 `undoOperationId`）。若交易后续被修改报 `VERSION_CONFLICT`，关联不变。 |
| `ledgers.setLinkAll` | 见上表账本部分 | 支持 `operations.undo`。撤销时校验每个受影响交易当前版本等于写入后版本；任一变化返回 `VERSION_CONFLICT`，不部分恢复。成功返回 `{undone:true,sourceLedgerId,targetLedgerId,linked,affectedCount,affectedIds}`，被撤销的每笔交易 `version+1` 并恢复写入前关联。 |

### 批量操作

批量操作以“先预览锁定、后原子提交、可整批撤销”的方式执行。`batchPreview` 是只读查询，不写入数据库；`batchCommit` 是写操作，必须带新的 `operationId`。

| 方法 | 请求 | 结果 |
|---|---|---|
| `transactions.batchPreview` | `action`；目标集合二选一：`transactionIds`（非空字符串数组，去重）或 `filter`（与 `transactions.search` 相同筛选参数的对象，取全部匹配的有效交易，不受分页限制）；可选 `skipInapplicable`（布尔，默认 `true`）；动作参数见下表 | `{action,totalMatched,affectedCount,skippedCount,affectedIds,skippedItems,walletDeltas,canCommit}`；仅 `canCommit==true` 时额外返回 `previewId`。`skippedItems` 为 `[{id,displayTitle,code,message}]`。`walletDeltas` 为 `[{accountId,walletId,walletName,delta,beforeBalance,afterBalance}]`，余额与 `delta` 均为 Money 对象，仅 `change_account` / `delete` 涉及钱包时非空。`canCommit = affectedCount > 0 && (skipInapplicable || skippedCount == 0)` |
| `transactions.batchCommit` | `operationId, previewId` | 单事务原子执行并消费预览令牌。返回 `{batchOperationId,undoOperationId,action,affectedCount,skippedCount,affectedIds,walletBalances}`；`batchOperationId` 与 `undoOperationId` 均等于本次 `operationId`；`walletBalances` 结构与预览的 `walletDeltas` 一致（提交后的实际结果）。相同 `operationId` + 相同参数重试返回原回执，不重复执行 |

| `action` | 动作参数 | 适用条件、跳过与效果 |
|---|---|---|
| `change_category` | `categoryId`（必须存在且未归档） | 仅有效（未删除）`expense` 与 `income`：支出须选 `expense` 类分类，收入须选 `income` 类分类，方向不符跳过 `CATEGORY_KIND_MISMATCH`；已是目标分类跳过 `NO_CHANGE`。`transfer`、`merchant_topup`、`prepaid_purchase`、`adjustment`、`refund` 跳过 `NOT_APPLICABLE`。效果：更新 `draft.categoryId` 与 `report_items.category`（双视图立即生效），交易 `version+1`，不改钱包 |
| `change_account` | `accountId`（必须存在且对应钱包未归档、未删除） | 仅有效普通单账户 `expense` / `income`；目标或原账户为预付性质、或交易为预付消费等非普通收支时跳过 `PREPAID_ACCOUNT` / `NOT_APPLICABLE`，不混改资金性质。已确认待扣款转入的交易跳过 `NOT_EDITABLE`。已是目标账户跳过 `NO_CHANGE`；交易记账日早于目标账户期初日跳过 `INVALID_ARGUMENT`。效果：重写 `draft.fromAccountId`（支出）或 `toAccountId`（收入），该交易 `wallet_entries` 变为目标账户一条对应符号流水，`version+1`；`report_items` 金额与分类口径不变。预览与提交返回受影响账户的净 `delta`、`beforeBalance`、`afterBalance` |
| `change_ledger` | `ledgerId`（必须存在且未归档） | 所有有效交易均可；主账本已是目标跳过 `NO_CHANGE`。效果：更新 `transactions.ledger` 与 `draft.ledgerId`，重写 `transaction_ledgers`：原主关联行移除，目标成为唯一 `is_primary=1`；若目标原本是非主关联则直接提升为主关联，不保留重复行；其他非主关联保留。`version+1`，不改钱包与报表 |
| `link_ledgers` | `ledgerIds`（非空、已存在且均未归档） | 对所有有效交易把 `ledgerIds` 中加入非主关联；目标等于该交易主账本时自动忽略，全部被忽略则跳过 `PRIMARY_LEDGER_LOCKED`；全部已关联则跳过 `NO_CHANGE`。有新增时写入 `is_primary=0` 行并 `version+1`，不改钱包 |
| `unlink_ledgers` | `ledgerIds`（非空、已存在，可为已归档账本） | 对所有有效交易移除对应非主关联；若 `ledgerIds` 包含该交易主账本，该交易整项跳过 `PRIMARY_LEDGER_LOCKED`（消息说明主账本不能解除关联）；其余目标均未关联则跳过 `NO_CHANGE`。移除只删 `is_primary=0` 行，`version+1`，绝不改钱包 |
| `delete` | 无 | 软删除有效交易（与单笔 `transactions.delete` 一致：`deleted=1`、`version+1`、`modified_at` 更新，报表/钱包统计按有效交易过滤）。若请求时存在未删除的关联退款，跳过 `DEPENDENT_RECORDS` 并提示先处理退款；若删除会使预付账户在任意历史时刻为负，跳过 `INSUFFICIENT_PREPAID`。不级联删除退款；同一批选中退款与原单时原单仍跳过 |

批量目标集合锁定与失效：`batchPreview` 把命中的有效交易 ID 及各自当时的 `version`、操作数修订号、规范化动作参数与预览结果存入当前 SDK 实例的内存预览表（与普通交易预览共用 10 分钟有效期和最多 128 份的容量）。`filter` 与 `transactionIds` 不能同时传入或都缺失；显式 ID 不存在或已删除会进入 `skippedItems`（`NOT_FOUND` / `NOT_EDITABLE`）计入 `totalMatched`/`skippedCount`。`batchCommit` 先逐项校验所有锁定交易的当前版本：任一漂移、消失或已删除即报 `VERSION_CONFLICT`（`details.id/expectedVersion/version`）；随后若业务数据修订号变化（含任何其他写入、归档、退款、导入、恢复等）报 `PREVIEW_EXPIRED`。校验通过后重新执行同一批计划并与预览结果逐字段比对；一致才写入并消费 `previewId`。`skipInapplicable:false` 且存在跳过项或 `affectedCount==0` 时不返回 `previewId`、不能提交。批量不设固定条数硬上限；单批在单个事务内执行，建议前端每次控制数百条以内。

整数 `version` 以当前值为准；SDK 内部按交易逐项递增。批量操作的幂等回执记录 `previous` 批次快照（全部受影响交易的原行、原关联行、原 `wallet_entries`、原 `report_items`、写入后版本）。整批撤销要求每个受影响交易**当前版本仍等于写入后的版本**；全部满足才在单事务中恢复原内容并各自 `version+1`，返回 `{undone:true,action,affectedCount,affectedIds,versions}`，其中 `versions` 为 `{交易ID:撤销后新版本}`；任一交易已被后续操作修改则整批拒绝 `VERSION_CONFLICT`，不产生部分回滚。撤销回执不再带 `undoOperationId`。

## 明细、报表和首页

| 方法 | 结果 |
|---|---|
| `transactions.search` | 有效交易分页。传 originalId 仅查询该单的有效退款。summary 统计全部匹配项。具体 `ledgerId` 命中主账本为该账本或 `transaction_ledgers` 关联进该账本的交易；省略/`all` 每笔交易只出现一次 |
| `trash.list` | 含 UTC 删除时间 deletedAt，可用 originalId 查询已删除退款。回收站金额不加入有效统计。`ledgerId` 口径同 `transactions.search`，已删除但关联仍存在的交易可被关联账本查到 |
| `reports.summary` | 收入、净支出、结余、记账天数和笔数、日均。支持 `ledgerId`，具体账本包含主账本与关联进该账本的交易，省略/`all` 按交易 ID 去重汇总 |
| `reports.trend` | 摘要加 `granularity, points`，日按小时，周月按天，年按月。`ledgerId` 规则同上 |
| `reports.categories` | 摘要加 `items`，默认按实际记账分类。可选 groupBy:parent 将每条明细归入最高层父类，指定 categoryId 时汇总到该节点。`ledgerId` 规则同上，整笔交易的统计明细在关联账本中全额计入一次 |
| `reports.compare` | 周期环比报表：返回 `current`（本期摘要与分类）、`previous`（紧邻上期同长度区间摘要）、`expenseDelta`、`incomeDelta`、`netDelta`、`expenseChangeBps`、`incomeChangeBps` 及 `categories`（各分类 `amount`/`previousAmount`/`deltaAmount`/`changeBps`）。本期与上期均沿用 `ledgerId` 关联口径 |
| `reports.breakdown` | 采用报表日期口径的明细分页，支持点击分类下钻。`ledgerId` 规则同上 |
| `dashboard.get` | `day, week, month, year, allTime, wallets, recent, upcoming, pending`。支持可选 `ledgerId`（缺省或 `all` 时跨账本去重汇总；具体账本含主账本与关联进该账本的交易）；钱包余额始终反映全局真实账户余额。`pending` 仍按待扣款自己的主 `ledgerId` 过滤，不含跨账本关联 |

**搜索参数**　`query` 匹配分类名称、标题、商家、备注和标签。可按 `type, walletId, accountId, categoryId, ledgerId, view, startDate, endDateExclusive, minAmount, maxAmount, currency, hasRefund, sort` 组合筛选：`ledgerId` 省略或传 `all` 时跨账本去重；`minAmount` / `maxAmount` 按基准币种 CNY 实付/本金闭区间过滤；`currency` 支持 `CNY`、`FOREIGN`（全部外币）或具体 ISO 代码；`hasRefund: true` 筛选退款单及含关联退款的原单；`sort` 支持 `time_desc`（默认）、`time_asc`、`amount_desc`、`amount_asc`。分类包含下级，按给定视图中命中的统计明细汇总。交易同时返回 `matchedExpense, matchedIncome`。未指定日期时普通搜索查全部。分页传 `limit` 1 至 100，默认 30，下一页传 `cursor`，值取上次 `nextCursor`。筛选或数据修改后重新查第一页。

**报表参数**　沿用搜索筛选（含 `ledgerId`、`walletId`）。周期 `period` 取 day、week、month、year、custom。默认本月，传 `anchorDate` 选择周期。custom 传 `startDate, endDateExclusive`。默认周一开始，`weekStartsOn` 取 1 至 7。截止日 `asOfDate` 默认为设备今天。首页支持 `asOfDate, view, weekStartsOn, ledgerId`。报表查询不受翻页限制。

**跨账本口径**　一条关联的统计范围是整个交易，不按比例拆分金额：例如旅行账本两笔支出 ¥3,500 与 ¥1,800，只把 ¥3,500 那笔关联进日常，则旅行支出 ¥5,300、日常新增 ¥3,500、`all` 仍为 ¥5,300，付款钱包只扣 ¥5,300。同一交易在主账本和每个关联账本中各计一次，但同一查询内每笔交易最多计一次；省略 `ledgerId` 或传 `all` 时始终未过滤且每笔交易只出现一次。`schedules.*`、`subscriptions.*` 的 `ledgerId` 筛选仍按计划/订阅自身的主账本字段，不读取交易关联表。

## 模板

| 方法 | 输入和效果 |
|---|---|
| `templates.list` | 有效模板列表 |
| `templates.save` | 传 name、operationId 及 transactionId 或 draft，更新时带 id 和 expectedVersion。支持收支、转账、充值和预付消费 |
| `templates.instantiate` | 传 id 和可选 occurredAt，返回 draft 与 needsInput。检查归档引用，补齐新时间与必填项后走交易预览 |
| `templates.archive` | 传 id、expectedVersion、operationId，可选 `archived`（默认 true，传 false 恢复），归档模板不影响历史交易 |
| `templates.remove` | 传 id、expectedVersion、operationId，移除模板（用于新建模板即时撤销） |

## 周期与订阅

下表省略写请求的 `operationId`。对象编辑和状态变更需要 `id, expectedVersion`。期次操作使用 `occurrenceId` 与该期的 `version`。交易返回可选的 `scheduleId, occurrenceId, subscriptionId`。`dashboard.get.upcoming` 含未完成漏期、当天与未来 30 天的生效计划，查询不会触发入账。

| 方法 | 请求和结果 |
|---|---|
| `schedules.list`、`schedules.detail` | 列表按 ledgerId、status 过滤，返回 items、totalCount。详情传 id 返回 Schedule |
| `schedules.save` | name、startDate、draft，可选 rule、mode。编辑可指定 effectiveFrom，返回 Schedule |
| `schedules.pause`、`schedules.resume`、`schedules.end`、`schedules.archive` | 返回状态与版本更新后的 Schedule。订阅规则统一从订阅页管理 |
| `schedules.occurrences` | 按 scheduleId、ledgerId、asOfDate、startDate、endDateExclusive、status、overdueOnly、openOnly 过滤，返回 items、totalCount |
| `schedules.syncDue` | 可选 asOfDate、scheduleId、ledgerId。返回 posted、postedCount、pending 和其中的 overdue。可重试，不重复记账 |
| `schedules.execute`、`schedules.skip`、`schedules.matchTransaction` | 期次操作返回 Occurrence。执行可传 overrides 或 date、occurredAt、paid、received、rate、originalMoney、note。匹配传 transactionId 和可选 transactionVersion |
| `subscriptions.list`、`subscriptions.detail` | 列表使用 ledgerId、status。详情传 id，返回 Subscription 和 schedule、history、upcoming |
| `subscriptions.save` | name、price 或 originalMoney、startDate、fromAccountId、categoryId，加可选 ledgerId、merchant、note、trialEndDate、nextChargeDate、reminderDays、rate、status 及计划参数。返回 Subscription |
| `subscriptions.pause`、`subscriptions.resume`、`subscriptions.cancel` | 同步修改唯一执行源，返回 Subscription。取消只停止本应用计划 |
| `subscriptions.matchTransaction` | 订阅 id、expectedVersion，加 occurrenceId、transactionId，可带 occurrenceVersion、transactionVersion。返回 Subscription 加 occurrence |
| `subscriptions.summary` | 可选 asOfDate、ledgerId、status，返回 SubscriptionSummary。仅使用本地报价或指定汇率 |

## 导入、导出与恢复

文件参数为本机路径。导出可带 `operationId` 以便重试，已有目标文件不会被覆盖。维护操作的回执存放在设备库，重试请携带原参数调用原方法。预览令牌只适用于当前 SDK 实例，10 分钟有效。业务数据改变后必须重新预览。

| 方法 | 请求和结果 |
|---|---|
| `export.transactionsCsv` | path，可选 ledgerId、includeDeleted（默认 true），返回 path、rowCount。`ledgerId` 包含主账本为该账本或关联进该账本的交易；明细 CSV 在 `ledgerId,ledger` 后新增 `linkedLedgerIds,linkedLedgers` 两列，非主关联账本 ID 与名称分别用 `|` 连接，主关联不计入，无关联为空串 |
| `export.fullZip` | path，返回 path、manifest。ZIP 包含十六张业务表（DB v5 的十五张加 `transaction_ledgers`），保留回收站标记；`manifest.dbVersion` 为 6，`counts` 与 `sha256` 含 `transaction_ledgers.csv` |
| `import.previewZip`、`import.previewCsv` | path，可选 errorPath。CSV 还可用 csv 文本替代 path，支持 mapping、defaults、offset。返回 ImportPreview。ZIP 同时接受 DB v6（16 表，含 `transaction_ledgers.csv`）与旧版 DB v5（15 表，无该文件）：旧包自动按 `transactions.ledger` 回填每笔交易唯一的主账本关联，不报错；v5 包中的交易原本没有非主关联，导入后 `linkedLedgerIds` 为 `[]` |
| `import.commitZip`、`import.commitCsv` | previewId、operationId，返回 added、skipped、balances、importOperationId |
| `import.rollback` | importOperationId、operationId，导入后业务数据未变化时返回 rolledBack |
| `backup.createLocal`、`backup.listLocal` | 创建传 operationId、path 或 directory，可选 passphrase、encrypted。返回 path、manifest、sha256。新备份为 DB v7、`appVersion:"0.4.0-dev.1"`，自动剥离 `sync_state`/`sync_outbox`/`sync_conflicts` 表（零令牌泄露），清单 `counts` 含 `transaction_ledgers`。列表传 directory，返回 items |
| `backup.inspect`、`backup.restoreLocal` | path、可选 passphrase。检查返回 Inspection。恢复另传 operationId、previewId，选择 copyPath 或 overwrite 为 true，可设应急目录 directory。兼容 DB v7/v6/v5 的 `.elb`；覆写恢复完成后若已启用多端同步，自动置 `pausedAfterRestore=true` 暂停同步并等待人工确认 |
| `backup.webdavConfigSave`、`backup.webdavConfigGet` | 保存传 operationId、url、directory、username、password、retention、encrypted，可选 credentialKey。更新带 expectedVersion。查询无需参数。结果均为脱敏配置 |
| `backup.webdavTest`、`backup.webdavList` | 返回 ok、items。测试时自动尝试创建缺失的远程目录 |
| `backup.webdavUpload` | operationId，可选 passphrase、encrypted，返回 name、manifest、deleted、cleanupFailed |
| `backup.webdavInspect`、`backup.webdavRestore` | 用远程 name 代替本机 path。检查和恢复的其余参数及回执与本地一致。远程访问可传 credentialKey 解锁设备凭据 |

## 全量操作撤销补充（v0.4.0）

除已有常规写入外，以下操作现均返回 `undoOperationId` 并可通过 `operations.undo` 原子还原：`trash.empty`、`transactions.purge`、`wallets.purge`（还原回收站快照及关联流水/报表/跨账本映射）、`pending.settle`（回滚实扣交易并恢复原待扣单状态）、`schedules.execute`、`schedules.skip`、`schedules.matchTransaction`、`subscriptions.matchTransaction`。

## 多端同步与云端协作（可选 VPS · DB v7）

单机离线场景下完全静默，无需配置服务器。本地 DB v7 新增 `sync_state`、`sync_outbox`、`sync_conflicts` 三张仅限本机的同步状态表（所有 CSV/ZIP 与 `.elb` 备份自动排除）。设备令牌通过系统安全存储（Windows DPAPI / Android Keystore）派生密钥 AES-256-GCM 加密。

| 方法 | 请求和结果 |
|---|---|
| `sync.status` | 无需参数。返回 `enabled, state, serverUrl, deviceId, deviceName, baselineEpoch, lastSeq, pendingCount, conflictCount, lastSyncedAt, pausedAfterRestore, cloudSchedulerEnabled, cloudTakeoverDate, hasPersistentToken, hasSessionToken, lastError` |
| `sync.bindPreview` | `serverUrl, bootstrapSecret, deviceName, platform`。校验 VPS 健康并拉取两端统计预览，返回 `deviceId, deviceToken, baselineEpoch, latestSeq, cloudSchedulerEnabled, localSummary, serverSummary` |
| `sync.bindConfirm` | `serverUrl, deviceId, deviceName, deviceToken, mode`（`upload_local` / `use_remote` / `merge`），可选 `cloudSchedulerEnabled, credentialKey`。建立同步基线并加密保存设备令牌 |
| `sync.run` | 可选 `credentialKey, resumeAfterRestore`。先幂等推送 `sync_outbox`（按 `opId` 去重，版本/业务冲突隔离入 `sync_conflicts`），再按 `lastSeq` 拉取并回放远端增量变更；返回 `pushed, pulled, conflicts, latestSeq` |
| `sync.conflicts.list` | 可选 `status`（默认 `open`）。返回待处理或已解决冲突列表（含本机与云端快照对比） |
| `sync.conflicts.resolve` | `id, resolution`（`keep_local` / `keep_remote` / `keep_both`），可选 `credentialKey`。执行冲突决议、标记已解决并同步两端最终状态 |
| `sync.devices.list` | 可选 `credentialKey`。列出已绑定设备（含名称、平台、最近活跃与撤销状态） |
| `sync.devices.revoke` | `deviceId`，可选 `credentialKey`。立即吊销目标设备令牌，被吊销设备后续请求返回 `SYNC_UNAUTHORIZED` |
| `sync.scheduler.configure` | `enabled`，可选 `takeoverDate, credentialKey`。开启/关闭 VPS 云端周期与订阅自动调度（与客户端共用 `occurrenceId` 唯一键防重记） |
| `sync.scheduler.runs` | 可选 `limit, credentialKey`。查询 VPS 云端调度执行日志（时间、基准日、自动入账与待确认笔数） |
| `sync.disconnect` | 可选 `clearConflicts`。退出多端同步、清空本机令牌与队列，保留全部本地账本数据切回纯离线模式 |
