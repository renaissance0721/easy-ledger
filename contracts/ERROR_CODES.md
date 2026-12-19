# SDK 错误处理

| code | 交互建议 |
|---|---|
| INVALID_ARGUMENT | 保留草稿，按 details.field 或 fieldErrors 标记字段 |
| UNSUPPORTED_CURRENCY | 首版使用 CNY，不能把外币直接当人民币保存 |
| NOT_FOUND | 刷新对象，确认 ID 来源。查询操作状态时表示没有找到已提交的回执 |
| ACCOUNT_ARCHIVED、CATEGORY_ARCHIVED | 保留已输入内容，提示重新选择 |
| INSUFFICIENT_PREPAID | 商家余额不足，含历史修改导致的后续透支。显示 details.shortfall |
| REFUND_LIMIT_EXCEEDED | 展示 details.remainingPrincipal 与 remainingFee |
| NOT_REFUNDABLE、NOT_EDITABLE | 刷新详情和 allowedActions |
| DEPENDENT_RECORDS | 提示相关记录需要处理，关联退款 ID 可从 details.ids 读取 |
| VERSION_CONFLICT | 保留草稿并重读当前版本，用户核对后再提交 |
| CURSOR_STALE | 列表有变化，清空分页游标再读第一页 |
| PREVIEW_EXPIRED | 预览已使用、超时、被替换或实例已重开。先查询原请求状态，再决定是否重新预览 |
| IDEMPOTENCY_CONFLICT | 同一个操作 ID 被用于不同请求。先核实原回执，不自动重复写入 |
| BUSY | 允许短暂等待后带原参数重试 |
| STORAGE_ERROR | 检查本机文件路径、空间与权限，保留原数据 |
| INCOMPATIBLE_DATABASE、UPGRADE_REQUIRED | 文件属于其他应用或版本过高。不要清空、降级或覆盖原文件 |
| ENGINE_STOPPED | 当前实例已关闭，重新打开目标数据库 |
| UNKNOWN_METHOD、INTERNAL | 核对版本和接口名，向后端提供已脱敏的复现参数 |

[可直接使用的错误示例](fixtures/errors.json)。
