# Easy Ledger × Antigravity 前端对接说明

**设计稿 v2.1　｜　Windows 和 Android　｜　接收方 Antigravity（反重力）　｜　后端负责人 Codex**

[完整架构与规则](./Easy-Ledger-Architecture-v2.md) · 本文保留各阶段的目标设计。第一阶段已可调用本地 Dart SDK。请先读 [第一阶段交接单](docs/FRONTEND_HANDOFF.md) 和 [实际操作契约](contracts/API.md)。本稿中涉及联网、同步、AI、订阅和多币种的内容均为后续规划。

## 1. 给 Antigravity 的任务简报

请主导 Easy Ledger 的 Windows 和 Android 客户端，使用一套 Flutter 代码实现记账、图表、AI 助手及所有设置。产品只交付这两个客户端。Windows 可使用侧栏和并排详情，Android 可使用底部导航和全屏详情。最终视觉、组件和布局由你决定。

Codex 负责本地离线引擎、数据库、业务计算、云端同步、定时调度、模型连接、凭据保管、MCP、Skills、Dart SDK 和模拟实现。页面通过同一套 Dart 业务接口工作。模型连接、VPS 绑定、设备管理、备份和权限全部在 APP 设置内完成。

**首轮请优先设计四组页面**　钱包与期初余额、充值及消费表单、交易详情与退款、双视图统计。用第 4 节的同一组样例贯穿四组页面。首页与明细列表需要能返回这组交易。

**第一阶段 V0.1.0**　先完成离线钱包、收支、转账、预付充值、分类、退款、撤销、回收站、基础搜索、模板、首页和日周月年统计。设计时为 AI 助手、快捷输入和页面提问保留位置。第一阶段可用模拟卡片验证布局，未接通的入口在测试包中隐藏。第五阶段再联调模型与真实工具。

### 谁来决定什么

| 前端决定 | 后端决定 | 需要一起确认 |
|---|---|---|
| 布局、控件、交互、导航、图表样式、动效 | 金额、精度、手续费、汇率、统计、余额、退款上限、可执行动作 | 页面必需的字段、筛选维度、错误提示和批量操作预览 |
| 表单草稿、输入格式检查、加载和空状态 | 字段业务校验、保存、版本、历史、撤销、恢复 | 用户修改输入后如何提示预览过期 |
| 列表展示、筛选面板、图表点击和详情跳转 | 完整结果汇总、稳定分页、统计下钻、去重 | 模拟样例、联调顺序与验收结果 |
| APP 内对话、模型设置、工具卡片、权限与历史界面 | 模型协议、上下文选择、工具授权、流式事件、业务执行与审计 | 事件字段、敏感数据展示范围、中断与重试行为 |

## 2. 数据接口约定

- Flutter 页面只调用 Codex 提供的 Dart SDK。Windows、Android 都先写本地，启用云端后再后台同步。配置外部模型和启用账本同步相互独立。
- Codex 交付 `contracts/` 下的操作清单、数据结构、AI 事件、错误表和样例，以及 `packages/dart_sdk/` 的模拟与真实实现。VPS 的 HTTP 接口由 SDK 封装，页面无需拼接请求、处理模型密钥或连接数据库。
- 客户端界面展示后端返回的金额和状态。可以本地检查非空、输入格式和小数位。保存前以业务预览为准。界面不要自行计算统计金额、可退额度、手续费归属或跨账本去重。

| 字段或约定 | 含义 |
|---|---|
| `id`、`…Id`、`…Ids` | 不透明字符串或字符串数组。展示名可修改，关联始终用 ID |
| `Money` | `{"amount":"67.00","currency":"CNY"}`。金额和汇率均用十进制字符串，展示精度取币种配置。正负号由返回字段定义 |
| `null` 与 `"0.00"` | 空值表示尚未输入或暂缺。明确的零金额有业务含义，不能通过默认值把两者互换 |
| `occurredAt`、`timeZone` | 带时区偏移的时间和记账时区。按后端返回的 `businessDate` 分组，避免设备旅行时区改变历史日期 |
| `startDate`、`endDateExclusive` | 起始日包含，结束日不包含。UI 选择 12 月 1 日至 31 日时，传 12 月 1 日至次年 1 月 1 日 |
| `view` | `cash` 为默认资金收支，`consumption` 为实际消费。图表、排行和明细沿用同一视图 |
| `version`、`expectedVersion` | 编辑、删除、恢复时带上打开详情时读取的版本。冲突时展示双方差异 |
| `operationId` | 每次用户确认写入时生成的唯一操作 ID。超时重试沿用同一 ID，用户修订后重新确认使用新 ID |
| `allowedActions` | 当前对象允许的动作，例如 `edit`、`refund`、`delete`、`restore`。前端据此启用按钮，提交时后端再次校验 |
| `status` 与 `syncState` | 业务状态和同步状态分开。例如交易已入账、正在等待上传，这时余额已改变 |
| `items`、`nextCursor`、`totalCount`、`summary` | 分页结果、下一页标识、完整匹配笔数和完整匹配汇总。末页游标为空，切换筛选后清空旧游标 |

## 3. 页面与操作对照

| 页面 | 拟调用的业务操作 | 前端应展示或传入 |
|---|---|---|
| 首页 | `dashboard.get` | 今日、本周、本月收支、日均、可用资产、预付余额、累计天数及笔数、近期交易、近期计划 |
| 钱包与账户 | `wallets.list / save / detail`、`accounts.open / adjust` | 机构、别名、尾号、图标、颜色、币种子账户、期初日及金额、余额、提现属性、充值规则、是否计入可用资产 |
| 新建与修改交易 | `transactions.preview / commit / detail` | 交易类型、账本、账户、分类、时间、商家、标签、金额、备注。预览返回汇率、扣款、到账、费用、统计影响 |
| 退款 | `refunds.context / preview / commit` | 原交易、可退本金、可退手续费、实际到账、退款账户、退款日期。显示退款后余额及报表影响 |
| 明细与高级筛选 | `transactions.search` | 时间、关键词、金额及币种、账本、分类、钱包、商家、标签、状态、来源、订阅、排序、分页 |
| 撤销与回收站 | `operations.undo`、`transactions.delete`、`trash.list / restore` | 可撤销对象、批次影响、关联依赖、删除时间、剩余保留期、恢复预览 |
| 独立账本 | `ledgers.list / save / archive / previewLinks / applyLinks` | 原始账本、日常关联、选中条目或全部匹配项、受影响笔数及金额。明确区分取消关联和删除交易 |
| 分类与标签 | `categories.tree / save / merge / archive`、`tags.list / save` | 收入及支出分树展示、子分类、图标、颜色、排序和合并预览 |
| 币种与汇率 | `currencies.list / save`、`rates.quote / refresh` | 原币、实付币、基准币种、汇率方向、来源、时间、估算标识。手填实付优先 |
| 统计 | `reports.summary / trend / categories / breakdown` | 日周月年、双折线、日均、结余、分类金额和占比、账本范围、缺失汇率提示、下钻条件 |
| 常用模板 | `templates.list / save / instantiate` | 从交易保存、常用排序、套用后编辑。实例化只生成草稿，汇率与时间重新获取 |
| 定时记账 | `schedules.save / nextDates / pause / resume / skip` | 任意星期组合、每 N 天、每月、每年、开始与结束、时区、下几次执行日期、确认模式 |
| 订阅 | `subscriptions.list / save / detail / match / cancel` | 下次续费、试用结束、预计和实扣分列、关联任务、本期匹配、历史。取消只停止应用内记录和提醒 |
| 同步与设备 | `devices.bind`、`sync.status / run / conflicts / resolve`、`devices.list / revoke` | VPS 地址与绑定、本机状态、最后同步时间、待上传数量、差异、重试、撤销设备授权 |
| CSV 与备份 | `imports.preview / commit`、`exports.create`、`webdav.save / test`、`backups.list / create / previewRestore / restore` | 字段映射、影响条数、失败行、WebDAV 连接与定时备份设置、恢复范围、进度和校验结果 |
| AI 助手与历史 | `ai.sessions / messages / chat / cancel` | 新建、切换和删除本机对话，增量文本、工具状态、交易卡片、图表、停止生成 |
| 快捷记账与页面提问 | `ai.chat`、`tools.preview / execute / status` | 入口来源、当前对象和筛选、待补字段、分笔预览、勾选确认、执行结果和撤销 |
| 模型连接 | `ai.profiles / saveProfile / testConnection` | 启用开关、连接方式、服务商、API 地址、模型、凭据更新、默认模型、能力与测试结果 |
| 工具权限与审计 | `grants.list / save / revoke`、`audit.list`、`operations.undo` | 按助手或外部 Agent 分配只读、记账、完整或自定义权限。展示来源、时间、影响对象、结果和可用撤销动作 |

## 4. 第一轮联调样例

### 4.1 同一个用户动作从填写到落账

示例数据均为虚构。日常账本 `ledger_daily`，银行卡账户 `acct_bank` 初始 CNY 1,000，商家账户 `acct_shop` 初始 CNY 0，不可提现，充值时确认支出。默认基准 CNY。

**填写表单**　用户选择商家充值，填写银行卡扣款 ¥20，内扣手续费 ¥1。到账金额由预览给出。调用 `transactions.preview` 的输入样例如下。

~~~json
{
  "type": "merchant_topup",
  "occurredAt": "2026-12-19T09:00:00+08:00",
  "timeZone": "Asia/Shanghai",
  "ledgerId": "ledger_daily",
  "fromAccountId": "acct_bank",
  "toAccountId": "acct_shop",
  "categoryId": "cat_topup",
  "paid": {"amount": "20.00", "currency": "CNY"},
  "fee": {
    "mode": "included",
    "money": {"amount": "1.00", "currency": "CNY"},
    "categoryId": "cat_fee"
  }
}
~~~

**预览返回**　钱包变化使用带符号的金额。支出增量为正表示增加支出，负数表示冲减。界面显示“银行卡扣 ¥20，商家到账 ¥19，含手续费 ¥1”。

~~~json
{
  "previewId": "pv_01",
  "canCommit": true,
  "received": {"amount": "19.00", "currency": "CNY"},
  "accountChanges": [
    {"accountId": "acct_bank", "delta": {"amount": "-20.00", "currency": "CNY"}},
    {"accountId": "acct_shop", "delta": {"amount": "19.00", "currency": "CNY"}}
  ],
  "reportImpact": {
    "cash": {"expenseDelta": {"amount": "20.00", "currency": "CNY"}},
    "consumption": {"expenseDelta": {"amount": "1.00", "currency": "CNY"}}
  },
  "warnings": []
}
~~~

**确认与返回**　调用 `transactions.commit`，传入 `previewId` 和 `operationId`。预览由本机业务引擎生成并保存，确认时在同一设备提交。用户重新输入金额、切换钱包、变更时间或改动汇率时，丢弃旧预览。编辑还需带 `expectedVersion`。

~~~json
{
  "id": "tx_01",
  "version": 1,
  "businessDate": "2026-12-19",
  "status": "posted",
  "syncState": "local_only",
  "allowedActions": ["edit", "refund", "delete"],
  "affectedAccountIds": ["acct_bank", "acct_shop"],
  "affectedLedgerIds": ["ledger_daily"],
  "undoOperationId": "op_01"
}
~~~

本地已成功保存即可关闭表单。刷新受影响的钱包、首页、明细和统计。第一阶段显示“已保存到本机”。未来开启同步后才显示“已保存，等待同步”，重试同步不再创建交易。

### 4.2 接着购买和退款

| 交易 | 银行卡余额 | 商家余额 | 资金支出累计 | 实际消费累计 | 总笔数 |
|---|---:|---:|---:|---:|---:|
| 初始状态 | 1,000 | 0 | 0 | 0 | 0 |
| 银行卡扣 20，内扣费用 1 | 980 | 19 | 20 | 1 | 1 |
| 用商家余额购买 8 元服务 | 980 | 11 | 20 | 9 | 2 |
| 服务退款 3 元到商家余额 | 980 | 14 | 20 | 6 | 3 |

同一自然日完成以上三笔时，记账天数为 1。资金视图分类显示充值本金 19、手续费 1。实际消费视图显示服务净消费 5、手续费 1。服务交易的可退余额为 5。点击退款优先显示退回商家余额，不能将退回的 3 元记成收入。

## 5. 交互中的关键约束

### 5.1 表单

- 普通收支分别显示标价和实付或实收。标价 USD 10、手填实际扣款 CNY 67 时，显示实扣 67。若实付留空、示例汇率为 7.12，则显示估算 71.20。重新拉取报价不能覆盖用户手填实付。
- `paid` 始终指钱包实际扣款总额。充值费用 `included` 表示内扣，`additional` 表示额外收取，`none` 表示无费用。用户填写“充值本金 20，另收 1”时，可传 `principal` 和费用并留空 `paid`，由后端返回实扣 21、到账 20。
- 业务类型建议为 `expense`、`income`、`transfer`、`merchant_topup`、`prepaid_purchase`、`refund`、`adjustment`。付款账户若使用已计支出的商家余额，预览应明确“本次仅记录服务消费”，用户不需要手工勾选去重。
- 编辑已有交易与创建新交易分别管理草稿。预览请求返回顺序可能变化，只展示与最新输入匹配的结果。提交中禁用重复点击，失败保留草稿。
- “退款”用于现实中收到退回的钱，“撤销”用于误操作，“从日常移出”只改变账本关联。三个动作的说明和入口应可区分。

### 5.2 图表和筛选

统计首页的范围、日期、视图、筛选条件贯穿摘要、趋势、分类和下钻。示例为月度资金视图的摘要与趋势节选，示例统计时点为 12 月 19 日。

~~~json
{
  "view": "cash",
  "startDate": "2026-12-01",
  "endDateExclusive": "2027-01-01",
  "asOfDate": "2026-12-19",
  "elapsedDays": 19,
  "currency": "CNY",
  "expense": "3800.00",
  "dailyAvgExpense": "200.00",
  "unconvertedCount": 0,
  "granularity": "day",
  "points": [
    {"date": "2026-12-17", "income": "0.00", "expense": "0.00"},
    {"date": "2026-12-18", "income": "0.00", "expense": "88.00"},
    {"date": "2026-12-19", "income": "1200.00", "expense": "150.00"}
  ]
}
~~~

此处为独立图表示例，金额共用顶层 `currency`。`points` 仅节选 3 天，正式趋势返回全部已过日期。过去无交易为零，未来日期留空。周、月按天绘制收入与支出双折线，可叠加日均线。年按月绘制，日均在卡片显示，避免日均和月总额混在同一刻度。

统计必须支持负净支出、无匹配、待折算和加载失败。存在待折算交易时，显示“已汇总可折算部分，还有 N 笔待补汇率”。点击分类或图表点时，以后端给出的下钻条件打开明细。各分类金额来自匹配的统计明细，整笔充值金额不能同时算进本金和手续费分类。

### 5.3 需覆盖的状态与错误

每个页面至少覆盖加载、空数据、有数据、失败重试和无权限。离线时继续展示本机数据。同步冲突或报价不可用时保留用户已经填写的内容。

| 状态或拟议错误码 | 页面行为 |
|---|---|
| `posted` + `local_only` 或 `pending_upload` | 已计入本地余额，说明保存位置。不要再次提交 |
| `pending_confirmation` | 显示待确认清单，正式余额和支出暂不增加 |
| `RATE_UNAVAILABLE` | 提供手动输入和重试。扣款已知、仅缺基准折算时，可保存并标记待折算 |
| `PREVIEW_EXPIRED` | 保留草稿重新预览。金额变化时说明差额，请用户再次确认 |
| `REFUND_LIMIT_EXCEEDED` | 在金额字段旁显示剩余可退额和币种 |
| `ACCOUNT_ARCHIVED` | 保留其他输入，提示选择有效钱包或账户 |
| `DEPENDENT_RECORDS` | 展示受影响的退款或其他关联项，提供后端允许的处理方式 |
| `VERSION_CONFLICT` | 显示本地与最新版本的金额、钱包、时间及备注差异，允许保留草稿后重新选择 |
| `OCCURRENCE_ALREADY_POSTED` | 展示本期已关联交易并提供跳转，阻止重复扣款 |
| `PERMISSION_DENIED` | 说明受限操作和所需权限。AI 工具失败时不得显示已完成 |

错误返回需提供稳定 `code`、可读 `message`、可选 `fieldErrors`、`details` 和 `retryable`。前端用代码决定交互，用文案解释原因。

## 6. 应用内 AI 助手对接

### 6.1 入口和双端交互

| 入口 | Windows | Android | 必须保留的行为 |
|---|---|---|---|
| 独立 AI 助手 | 侧栏入口，会话列表和对话可并排 | 独立对话页，可进入历史会话 | 使用 Flutter 组件显示文字、收支图表、预览和交易卡片。卡片可跳转本机详情 |
| 快捷 AI 记账 | 记账页可展开自然语言输入 | 记账面板可切换自然语言输入 | 多笔交易逐条检查、补充、编辑和选择。保留返回普通表单的入口 |
| 当前页面提问 | 详情旁打开对话面板 | 从当前页面打开对话，返回后保留滚动位置 | 显示所选账本、对象、日期和统计口径，允许移除范围。默认沿用进入时的筛选 |
| 设置 → AI 助手 | 在设置区分组展示 | 分为连接、历史和权限子页 | 支持关闭助手、切换配置、测试连接、查看用量、管理上下文范围和删除会话 |

**连接配置**　`direct` 由设备直连外部 API，`local` 连接本机或局域网内可达的模型服务，`proxy` 使用自有 VPS 转发模型请求。选择前两种时不要求绑定 VPS。选择代理时显示服务器连接状态，无需启用账本同步。Android 访问电脑模型时提示填写手机可达的地址。

密钥输入后交给 SDK 保存，页面只读回是否已配置。代理的上游凭据保存在 VPS。会话历史默认保存在当前设备。若提供方不支持工具调用，仍可对话，并说明当前模型无法直接操作账本。关闭 AI 或模型故障时，手工记账及查询仍可用。

### 6.2 对话与工具事件

同一个 `ai.chat` 接口支持 `assistant`、`quick_entry`、`page_context` 三种来源。下例从旅行账本的月统计页提问，范围由 APP 交给本机 SDK。SDK 按授权取数，页面无需上传交易列表。

~~~json
{
  "requestId": "req_01",
  "sessionId": "session_01",
  "source": "page_context",
  "text": "这月旅行餐饮一共花了多少？",
  "context": {
    "page": "reports",
    "ledgerIds": ["ledger_trip"],
    "startDate": "2026-12-01",
    "endDateExclusive": "2027-01-01",
    "view": "consumption"
  }
}
~~~

SDK 事件以 `requestId` 关联请求，以 `eventId` 去重。每次写入工具调用带独立的 `toolCallId`。金额和执行结果以业务引擎回执为准。

| 事件 | 页面处理 |
|---|---|
| `text_delta` | 追加文字。模型文字不能作为保存成功的依据 |
| `report_ready` | 用业务查询结果渲染图表和下钻按钮，复用统计页的币种、日期与范围 |
| `input_required` | 展示缺失字段和可选值。补全后重新请求预览 |
| `preview_ready` | 显示操作影响、分笔金额、手续费、余额及两种统计变化。按权限策略显示确认或取消 |
| `operation_succeeded` | 使用返回的交易 ID、状态及撤销 ID 展示结果，并刷新钱包、首页、统计和明细 |
| `operation_failed` | 保留草稿，逐条指出失败原因。批量操作只重试失败项 |
| `completed` | 结束输出。独立检查每个工具的执行状态，纯查询无需显示入账成功 |

### 6.3 从一句话到交易卡片

用户在记账页输入“微信午饭 35 元，打车 18 元”。将午饭和打车展示为两张候选卡片。第二笔缺少钱包，允许用户补选或只提交第一笔。未确认的草稿不计入收支。

1. 用户编辑或补齐后调用 `tools.preview`。预览卡片沿用第 4 节的金额和统计结构，重新预览使旧结果失效。
2. 确认时由 SDK 对每个选中项调用 `tools.execute`，携带 `toolCallId`、`previewId` 和独立的 `operationId`。工具内部复用本地记账操作，页面不能再调用一次 `transactions.commit`。
3. 两笔都成功时显示“已记 2 笔，共 ¥53”，分别可打开详情。若只确认第一笔，则仅显示 ¥35 已保存，另 ¥18 保留为草稿。
4. 停止生成只中止未完成的推理。已提交操作若回执丢失，先按原 `operationId` 调用 `tools.status`，查明结果后再决定是否重试。已入账交易按 `allowedActions` 提供撤销或查看详情。

| 异常 | 页面行为 |
|---|---|
| `MODEL_UNAVAILABLE` | 保留输入，允许重试、用户主动切换模型或转为手工填写 |
| `TOOLS_UNSUPPORTED` | 提示当前连接仅支持对话，保留模型设置和手工操作入口 |
| `PERMISSION_DENIED` | 说明受限能力和授权入口，不自动提高权限 |
| `PREVIEW_EXPIRED` | 重新计算并标出变化，禁止沿用过期预览提交 |
| `RESULT_UNKNOWN` | 显示“正在核对保存结果”，按操作 ID 查询，暂时禁用重复提交 |

## 7. 双方对接清单

**Antigravity 在第一轮设计后交回**

1. Windows 与 Android 的页面和路由清单，标出两端布局差异，以及三个 AI 入口的预留位置。
2. 四组优先页面的正常状态、空状态、失败状态和第 4 节金额样例。
3. 当前数据结构无法表达的交互，注明页面、操作、缺失字段和期望显示结果。
4. 前端模拟数据的接入位置，便于 Codex 替换为真实数据接口。

**Codex 在实施阶段交付**

1. 确认版字段、枚举、稳定错误码、分页和版本策略，以及每项操作的输入和输出。
2. 双端共用的 Dart SDK 和模拟数据，覆盖正常、无数据、冲突、离线、超额退款、汇率缺失和重复提交。AI 联调时补齐流式事件、缺字段卡片、权限拒绝与回执丢失等样例。
3. 本地引擎、后端服务、同步和可复用的测试账本。公开变更记录，标记新增项、兼容性和迁移步骤。
4. 按架构稿 A01 至 A20 分阶段联调。首轮核对第 4 节金额和断网重启。AI 阶段覆盖 A14、A16 至 A20，分别验证无 VPS 直连、页面提问、本地模型、代理和远程 MCP。

**双方约定**　当页面需要新字段时，先补样例和业务定义，再改契约与实现。前端可先使用静态样例推进视觉设计，遇到金额或统计规则缺项，由 Codex 补充业务结果，避免两端各自推算。
