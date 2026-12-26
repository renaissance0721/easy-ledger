# SDK 错误处理 · DB v7

| code | 交互建议 |
|---|---|
| INVALID_ARGUMENT | 保留草稿，按 details.field 或 fieldErrors 标记字段 |
| UNSUPPORTED_CURRENCY | 账户结算金额使用 CNY。外币标价放 originalMoney，先检查 currencies.list |
| WALLET_TYPE_CONFLICT | 类型与显式资金性质矛盾，固定类型移除 prepaid 和 withdrawable 后重新确认 |
| RATE_REQUIRED | 暂无可用汇率。输入实付或汇率，也可以只填原币保存待扣款 |
| RATE_UNAVAILABLE | 在线报价不可用。提示缓存日期，提供手动汇率和暂不折算选项 |
| PENDING_CLOSED | 待扣记录已处理，刷新详情，不再确认扣款 |
| NOT_FOUND | 刷新对象，确认 ID 来源。查询操作状态时表示没有找到已提交的回执 |
| ACCOUNT_ARCHIVED、CATEGORY_ARCHIVED | 保留已输入内容，提示重新选择 |
| INSUFFICIENT_PREPAID | 商家余额不足，含历史修改导致的后续透支。显示 details.shortfall |
| REFUND_LIMIT_EXCEEDED | 展示 details.remainingPrincipal 与 remainingFee |
| NOT_REFUNDABLE、NOT_EDITABLE | 刷新详情和 allowedActions。归档目标账本、已删除交易改关联、目标账本不存在时的关联校验也可能返回 INVALID_ARGUMENT/NOT_EDITABLE |
| DEPENDENT_RECORDS | 提示相关记录需要处理，关联退款 ID 可从 details.ids 读取 |
| VERSION_CONFLICT | 保留草稿并重读当前版本，用户核对后再提交。批量提交时任一锁定目标交易版本漂移（或被删除）即返回，`details` 带 `id`、`expectedVersion`、`version`；整批撤销、撤销单笔关联/整本关联时任一相关交易已被后续操作修改也返回该码，且不会部分提交或部分回滚 |
| CURSOR_STALE | 列表有变化，清空分页游标再读第一页 |
| PREVIEW_EXPIRED | 预览已使用、超时、被替换、实例已重开或数据已变化。批量预览在以下情况失效：超过 10 分钟、被后续预览挤出内存池、提交成功后被消费、预览后发生任何其他业务写入（修订号变化）或提交时重新计算结果与预览不一致；若同时目标交易版本已漂移则优先报 VERSION_CONFLICT。先查询原请求状态，再决定是否重新预览；批量重新预览前需重新读取版本 |
| IDEMPOTENCY_CONFLICT | 同一个操作 ID 被用于不同请求。先核实原回执，不自动重复写入 |
| BUSY | 允许短暂等待后带原参数重试 |
| STORAGE_ERROR | 检查本机文件路径、空间与权限，保留原数据 |
| INCOMPATIBLE_DATABASE、UPGRADE_REQUIRED | 文件属于其他应用或版本过高。不要清空、降级或覆盖原文件 |
| ENGINE_STOPPED | 当前实例已关闭，重新打开目标数据库 |
| UNKNOWN_METHOD、INTERNAL | 核对版本和接口名，向后端提供已脱敏的复现参数 |
| OCCURRENCE_ALREADY_POSTED | 本期已执行或匹配，读取 details.transactionId 打开原交易，禁止再补一笔 |
| SUBSCRIPTION_MANAGED | 从订阅入口维护关联规则 |
| TRANSACTION_MISMATCH | 核对手工交易的状态、类型、账本、收付账户与已有绑定 |
| IMPORT_FORMAT、IMPORT_CHECKSUM | 核对格式、DB 版本、文件名和校验和，重新导出完整包。完整 ZIP 与 `.elb` 同时接受 DB v6 与旧版 DB v5（15 张业务表，无 transaction_ledgers）；v5 包会自动回填主账本关联 |
| IMPORT_DEPENDENCY、IMPORT_BALANCE | 引用、余额、流水或报表不一致，停止提交，定位 table、row 或 id |
| IMPORT_CONFLICT | 同一主键的数据内容不同，展示冲突行，不自动覆盖 |
| FILE_EXISTS、FILE_TOO_LARGE | 改用新文件名或检查 128 MiB 上限，ZIP 解压后的合计大小也受限 |
| WRONG_PASSPHRASE | 要求重新输入备份口令，或核对设备密钥。禁止记录输入内容 |
| BACKUP_CORRUPTED | 文件损坏、格式不兼容或试恢复核对失败，保留当前库并重新获取文件 |
| WEBDAV_CONFIG、WEBDAV_ERROR | 检查配置、目录权限、网络和 TLS。HTTP 错误可含 details.status 与 details.method。仅 retryable 为 true 时提示重试 |
| SYNC_NOT_CONFIGURED | 当前为纯离线模式，尚未绑定自建 VPS 同步服务器 |
| SYNC_OFFLINE | 无法连接 VPS 同步服务器，本地变更已暂存待发队列，联网后自动重试 |
| SYNC_UNAUTHORIZED | 配对密钥错误或当前设备令牌已被吊销，请重新绑定或检查设备管理 |
| SYNC_PROTOCOL_MISMATCH | 客户端与 VPS 服务端同步协议不兼容，请升级到匹配版本 |
| SYNC_BASELINE_CONFLICT | 云端账本基线已切换（如其他设备重置或覆写恢复），请在同步页核对并重新建立基线 |
| SYNC_PAUSED_AFTER_RESTORE | 本地刚执行过加密备份覆写恢复，同步已自动暂停以防覆盖云端，确认后手动恢复 |
| SYNC_CONFLICT_EXISTS | 存在未处理的同步冲突，请前往冲突中心选择保留本机、采用云端或保留双方 |
| SYNC_SERVER_ERROR | VPS 服务端返回异常，请检查服务端日志后重试 |

导入预览会在 `errors` 中逐项返回错误，任一错误都会禁止提交。自动补记失败会将业务错误码放入待确认期次的 `reason`。`PREVIOUS_RULE` 表示保留旧计划，`PAUSED` 表示暂停期间跳过。这两个标记无需弹出系统错误。

## 批量预览逐项跳过码

批量接口不会因个别交易不适用而中断整个预览；这些码出现在 `skippedItems[].code`，前端按项展示 `message`。当 `skipInapplicable` 为默认 `true` 时只跳过该项并允许提交其余有效项；为 `false` 且存在任何跳过项时 `canCommit=false` 且不返回 `previewId`。`affectedCount==0` 同样不可提交。

| skippedItems.code | 含义与建议 |
|---|---|
| NOT_APPLICABLE | 交易类型不适用该批量动作（如转账/充值/余额校正/退款不能批量改分类或改账户，预付消费不能批量改普通账户）。向用户说明该笔不会变化 |
| CATEGORY_KIND_MISMATCH | 支出交易选了收入分类，或收入交易选了支出分类。更换目标分类或取消勾选 |
| PREPAID_ACCOUNT | 批量改账户涉及商家预付账户：原账户或目标账户为预付性质，或目标为预付消费。普通资金账户与预付账户不能混改，需逐笔走预付流程 |
| PRIMARY_LEDGER_LOCKED | `link_ledgers` 的目标只有交易自己的主账本（无需重复关联），或 `unlink_ledgers` 的 `ledgerIds` 包含交易主账本。主账本不能通过关联接口解除，改用 `change_ledger` |
| NO_CHANGE | 目标分类/账户/账本与现状相同，或目标关联已存在/未关联，不产生版本变化 |
| NOT_FOUND | `transactionIds` 中的交易 ID 不存在，或目标账本/分类/账户不存在（目标参数错误通常直接抛 INVALID_ARGUMENT，逐项只用于显式交易 ID 缺失） |
| NOT_EDITABLE | 交易已在回收站；或已确认的待扣款转入交易不能批量改账户 |
| INVALID_ARGUMENT | 逐项校验失败，如记账日早于目标账户期初日（目标参数缺失/类型错误会直接抛异常而不是逐项跳过） |
| DEPENDENT_RECORDS | 批量删除时该交易仍存在未删除的关联退款，需先处理退款；同批选中退款与原单也不会级联删除原单 |
| INSUFFICIENT_PREPAID | 批量删除该交易会导致商家预付余额在某个历史时刻为负，预览阶段即跳过且不产生部分修改 |

目标级错误（如目标分类已归档 `CATEGORY_ARCHIVED`、目标账户已归档/在回收站 `ACCOUNT_ARCHIVED`、目标账本已归档 `NOT_EDITABLE`、`ledgerIds` 空或不存在 `INVALID_ARGUMENT`、目标交易版本变化 `VERSION_CONFLICT`）会作为整次调用或提交的 `LedgerException` 抛出。预览阶段没有提交任何数据；提交失败整事务回滚。

[可直接使用的错误示例](fixtures/errors.json)。
