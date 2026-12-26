# Easy Ledger 第三阶段后端交接

供 Antigravity 开发 Windows 与 Android 客户端。SDK `0.3.0-dev.1`，数据库 v5。调用入口仍为 `await ledger.call(method, args)`。本轮只交付 SDK、测试、契约和样例。

## 接入顺序

1. 客户端继续使用本地 `easy_ledger` 依赖。先在客户端运行 `flutter pub get` 更新依赖锁，再运行 Flutter 分析和用例。SDK 增加 archive、csv、crypto、cryptography、xml、path。两个平台共用现有 SQLite 依赖。
2. 每个数据库只打开一个 SDK 实例。首次打开 v1 至 v4 文件自动在同目录创建 `.before-v5-*.sqlite` 后升级。备份失败就停止打开并提示检查空间。保留旧文件，禁止旧版应用写入 v5。升级快照是普通 SQLite 文件，和下文的 `.elb` 分开展示。
3. 先接入首页与周期日历，再接订阅、小批量导入、本机恢复，最后接入 WebDAV。用 `EasyLedger.mock(seeded:false, today:'2026-12-19')` 可以复现[样例](../contracts/fixtures)。需要已有钱包时先创建或使用 seeded 模拟库。
4. 表格中每行分别表示一次调用的参数和响应。响应只列页面需要的字段，公共对象完整结构见[数据模型](../contracts/DATA_MODELS.md)。短 ID、摘要、路径和尖括号为示例占位，实际使用返回值。金额和汇率均传十进制字符串，UI 禁止用 double 重算。账户选择传钱包的 `accountId`。
5. 每次新写入调用 `EasyLedger.operationId()`。超时重试复用原编号与原参数，改动输入或再次主动执行时使用新编号。业务写入可通过 `operations.status` 查回执。导出和备份回执保存在设备库，直接重试原方法。版本冲突要保留表单并重新读取对象，不能自动覆盖。

## 1　计划与日历

完整样例见 [schedules.json](../contracts/fixtures/schedules.json)。`schedules.save` 的 draft 复用现有收支、转账、商家充值、预付消费草稿，省略 occurredAt。收入传 toAccountId 与 received，支出传 fromAccountId 与 paid。外币可只传 originalMoney，手续费沿用 fee。ledgerId 放入 draft，默认 ledger_daily。

| 方法 | 请求 JSON | 响应 JSON 节选 |
|---|---|---|
| `schedules.save` | `{"operationId":"a1","name":"买菜","startDate":"2026-12-01","mode":"auto_post","rule":{"frequency":"interval_days","interval":3},"draft":{"type":"expense","fromAccountId":"acct_bank","categoryId":"cat_food","paid":{"currency":"CNY","amount":"22.00"}}}` | `{"id":"sch_a","version":1,"name":"买菜","status":"active","effectiveFrom":"2026-12-01","rule":{"frequency":"interval_days","interval":3}}` |
| `schedules.list` | `{"ledgerId":"ledger_daily","status":"active"}` | `{"items":[{"id":"sch_a","name":"买菜","version":1}],"totalCount":1}` |
| `schedules.detail` | `{"id":"sch_a"}` | `{"id":"sch_a","version":1,"startDate":"2026-12-01","mode":"auto_post","draft":{"type":"expense"},"rule":{"frequency":"interval_days","interval":3}}` |
| `schedules.save` 修改未来 | `{"operationId":"a2","id":"sch_a","expectedVersion":1,"effectiveFrom":"2026-12-22","rule":{"frequency":"weekly","interval":1,"weekdays":[2,3]}}` | `{"id":"sch_a","version":2,"effectiveFrom":"2026-12-22","rule":{"frequency":"weekly","weekdays":[2,3]}}` |
| `schedules.pause` | `{"operationId":"a3","id":"sch_a","expectedVersion":2}` | `{"id":"sch_a","status":"paused","pausedAt":"2026-12-19","version":3}` |
| `schedules.resume` | `{"operationId":"a4","id":"sch_a","expectedVersion":3}` | `{"id":"sch_a","status":"active","version":4}` |
| `schedules.end` | `{"operationId":"a5","id":"sch_a","expectedVersion":4}` | `{"id":"sch_a","status":"ended","version":5}` |
| `schedules.archive` | `{"operationId":"a6","id":"sch_a","expectedVersion":5}` | `{"id":"sch_a","status":"archived","version":6}` |
| `schedules.occurrences` | `{"scheduleId":"sch_a","startDate":"2026-12-16","endDateExclusive":"2026-12-17","asOfDate":"2026-12-19","openOnly":true,"overdueOnly":true}` | `{"items":[{"occurrenceId":"sch_a@2026-12-16","scheduledDate":"2026-12-16","version":1,"virtual":true,"status":"due","isOverdue":true}],"totalCount":1}` |
| `schedules.syncDue` | `{"operationId":"a7","asOfDate":"2026-12-19"}` | `{"postedCount":1,"posted":[{"transactionId":"tx_1","status":"posted"}],"pending":[{"occurrenceId":"sch_b@2026-12-19","version":2,"status":"pending","reason":"RATE_REQUIRED"}],"overdue":[]}` |
| `schedules.execute` | `{"operationId":"a8","occurrenceId":"sch_b@2026-12-19","expectedVersion":2,"date":"2026-12-19","paid":{"amount":"67.00","currency":"CNY"}}` | `{"occurrenceId":"sch_b@2026-12-19","version":3,"status":"posted","transactionId":"tx_2"}` |
| `schedules.skip` | `{"operationId":"a9","occurrenceId":"sch_a@2026-12-22","expectedVersion":1}` | `{"occurrenceId":"sch_a@2026-12-22","status":"skipped","version":2}` |
| `schedules.matchTransaction` | `{"operationId":"a10","occurrenceId":"sch_a@2026-12-16","expectedVersion":1,"transactionId":"tx_3","transactionVersion":1}` | `{"occurrenceId":"sch_a@2026-12-16","status":"matched","transactionId":"tx_3","version":2}` |
| `dashboard.get` 新字段 | `{"asOfDate":"2026-12-19","ledgerId":"ledger_daily"}` | `{"upcoming":[{"occurrenceId":"sch_a@2026-12-22","status":"upcoming","isOverdue":false}]}` |

### 规则编辑

- frequency 选 daily、weekdays（周一至周五）、weekly（weekdays 数组，周一为 1）、interval_days、interval_weeks、monthly、yearly。interval 默认 1，切换频率时显式重置间隔。周间隔以开始日所在的周一为锚。月末传 `{"frequency":"monthly","dayOfMonth":"last_day"}`。按 31 日计费传 `{"dayOfMonth":31,"shortMonth":"skip"}` 或改用 last_day。年度可指定 month。截止日 endDate 包含当天，count 按生成期数计算，跳过也占一期，省略两者表示无限。
- mode 默认 pending_confirmation。auto_post 自动入账，remind_only 只提醒。rateStrategy 默认 cached，按交易日及之前的最近缓存报价折算。fixed 外币计划提供明确 rate 或 CNY 实付。手填实付优先。默认 time 为 09:00，offset 为 +08:00。表单按设备所在地传偏移。调度按自然日核对，时间和固定偏移用于生成交易时间，不提供系统后台闹钟或夏令时自动换算。
- 修改未来用 save 加 effectiveFrom，最早为今天。rule 可局部更新，替换 draft 时发送完整草稿。已记交易保持原样。生效日前未处理的旧期次保留旧条件，历史漏期标记 PREVIOUS_RULE 供用户确认。暂停到恢复前的未执行日期跳过，原锚点不变。
- 仅改本次使用 execute，传 paid、received、rate、originalMoney、note、date 或完整 occurredAt，也可将局部草稿放入 overrides。不能切换交易类型或账本。提前入账要把实际日期设为今天或以前。跳过、执行和匹配使用期次 version，不要拿计划 version 代替。日历支持 status 和 ledgerId 筛选，日期区间左闭右开。只读查询可返回 virtual 期次。

### 首次启动与漏期弹窗

数据库打开后、回到前台或本地跨日时，串行调用一次 syncDue。首次全局核对不传 ledgerId。相同请求正在进行时合并触发。不要在 build、每次首页刷新或导入与恢复确认期间触发。asOfDate 默认今天，不允许传未来日。SDK 关闭期间不会自行执行。

- postedCount 用于成功提示。pending 已包含 overdue，按 occurrenceId 去重，漏期排在前面。同一前台会话只对新增或变更的待处理期次弹窗，其余保留首页入口。
- 提供补记、已有交易匹配、跳过和稍后处理。缺汇率时提示填写实付或补充报价后主动确认。提醒和待确认不产生流水、计数或预留，和银行卡 `pending.*` 分开显示。处理后刷新日历、首页、余额、报表与订阅。
- 已匹配交易不能再绑其他期次。重复执行提示打开原交易。软删除后可从交易回收站恢复，彻底删除后保留已处理期次，避免再次自动扣记。

## 2　订阅

完整样例见 [subscriptions.json](../contracts/fixtures/subscriptions.json)。每条订阅在同一事务内创建或更新唯一规则。计划列表有 subscriptionId 时，编辑和暂停等按钮跳转订阅页。禁止在前端再创建第二条定时任务。

| 方法 | 请求 JSON | 响应 JSON 节选 |
|---|---|---|
| `subscriptions.save` | `{"operationId":"b1","name":"云服务","merchant":"示例商家","note":"年内续费","price":{"amount":"10.00","currency":"USD"},"fromAccountId":"acct_bank","categoryId":"cat_service","ledgerId":"ledger_daily","startDate":"2026-12-01","trialEndDate":"2026-12-20","nextChargeDate":"2026-12-20","reminderDays":3,"mode":"auto_post","rule":{"frequency":"monthly"}}` | `{"id":"sub_a","scheduleId":"sch_c","version":1,"status":"trial","nextChargeDate":"2026-12-20","remindOn":"2026-12-17"}` |
| `subscriptions.list` | `{"status":"trial","ledgerId":"ledger_daily"}` | `{"items":[{"id":"sub_a","name":"云服务","scheduleId":"sch_c","status":"trial"}],"totalCount":1}` |
| `subscriptions.detail` | `{"id":"sub_a"}` | `{"id":"sub_a","version":1,"schedule":{"id":"sch_c","version":1},"history":[],"upcoming":[{"occurrenceId":"sch_c@2026-12-20","version":1}]}` |
| `subscriptions.matchTransaction` | `{"operationId":"b2","id":"sub_a","expectedVersion":1,"occurrenceId":"sch_c@2026-12-20","occurrenceVersion":1,"transactionId":"tx_4","transactionVersion":2}` | `{"id":"sub_a","version":1,"nextChargeDate":"2027-01-20","occurrence":{"status":"matched","transactionId":"tx_4","version":2}}` |
| `subscriptions.pause` | `{"operationId":"b3","id":"sub_a","expectedVersion":1}` | `{"id":"sub_a","version":2,"status":"paused","nextChargeDate":null}` |
| `subscriptions.resume` | `{"operationId":"b4","id":"sub_a","expectedVersion":2}` | `{"id":"sub_a","version":3,"status":"trial","nextChargeDate":"2027-01-20"}` |
| `subscriptions.cancel` | `{"operationId":"b5","id":"sub_a","expectedVersion":3}` | `{"id":"sub_a","version":4,"status":"cancelled","nextChargeDate":null}` |
| `subscriptions.summary` | `{"asOfDate":"2026-12-19","ledgerId":"ledger_daily"}` | `{"activeCount":1,"monthlyExpected":{"amount":"71.20","currency":"CNY"},"annualExpected":{"amount":"71.20","currency":"CNY"},"historicalPaid":{"amount":"0.00","currency":"CNY"},"unconvertedCount":0,"monthlyUnconvertedCount":0,"estimates":[{"subscriptionId":"sub_a","monthlyCount":1,"annualCount":1,"quote":{"source":"manual","rate":"7.12","date":"2026-12-19"},"unitCny":{"amount":"71.20","currency":"CNY"}}]}` |

- 价格字段 price 也接受 originalMoney。付款使用普通资金账户。编辑带 id、expectedVersion、变化字段与可选 effectiveFrom。初次扣款锚点依次取显式 nextChargeDate、试用结束日、开始日。返回的 nextChargeDate 是最早未处理期次，可能已经逾期。编辑时只在重设锚点时传此字段。reminderDays 默认 3，可选 0 至 365。
- detail.history 只列有效关联交易，upcoming 含漏期与未来 366 天。手工付款匹配前展示两个金额供核对，允许外币估算与实扣不同。匹配使用订阅版本，可另传期次、交易各自的版本。匹配后刷新 nextChargeDate，不能在客户端直接加一个月。
- 月、年为 asOfDate 所在自然月和自然年，按生效订阅当前单价与未跳过的期数估算，包含已完成期次。离线报价缺失时保留原币与未折算笔数，页面注明合计不完整。historicalPaid 统计截至该日已关联的有效实扣本金，含已取消订阅的历史，未扣减退款。取消仅关闭本机计划，提示用户另行向商家退订。

## 3　CSV 与 ZIP 导入导出

[导入预览样例](../contracts/fixtures/import_preview.json) 同时包含成功和错误行。表中用相对文件名简写，调用时建议使用应用可读写的绝对路径。Android 的 content URI 由客户端通过文件选择器读写或复制到应用缓存，SDK 接受文件系统路径。

| 方法 | 请求 JSON | 响应 JSON 节选 |
|---|---|---|
| `export.transactionsCsv` | `{"operationId":"c1","path":"明细.csv","ledgerId":"ledger_daily","includeDeleted":false}` | `{"path":"明细.csv","rowCount":12}` |
| `export.fullZip` | `{"operationId":"c2","path":"迁移.zip"}` | `{"path":"迁移.zip","manifest":{"format":"easy-ledger-csv","version":1,"dbVersion":5,"exportedAt":"2026-12-19T04:00:00Z","counts":{"transactions":12},"balances":{"acct_bank":"980.00"},"sha256":{"transactions.csv":"<摘要>"}}}` |
| `import.previewZip` | `{"path":"迁移.zip","errorPath":"冲突.csv"}` | `{"canCommit":true,"added":62,"skipped":0,"errors":[],"previewId":"import_a"}` |
| `import.commitZip` | `{"operationId":"c3","previewId":"import_a"}` | `{"added":62,"skipped":0,"importOperationId":"c3","balances":{"acct_bank":"980.00"}}` |
| `import.previewCsv` | `{"path":"账单.csv","mapping":{"date":"日期","type":"方向","amount":"金额","currency":"币种","accountId":"钱包","categoryId":"分类","ledgerId":"账本","note":"摘要","id":"订单号"},"defaults":{"currency":"CNY","ledgerId":"ledger_daily"},"offset":"+08:00","errorPath":"错误行.csv"}` | `{"canCommit":true,"added":2,"skipped":1,"errors":[],"previewId":"import_b"}` |
| `import.previewCsv` 错误行示例 | `{"csv":"date,type,amount,accountId,categoryId\n2026-12-18,expense,abc,acct_bank,cat_food"}` | `{"canCommit":false,"added":0,"skipped":0,"errors":[{"row":2,"code":"INVALID_ARGUMENT","field":"amount"}]}` |
| `import.commitCsv` | `{"operationId":"c4","previewId":"import_b"}` | `{"added":2,"skipped":1,"importOperationId":"c4","balances":{"acct_bank":"905.00"}}` |
| `import.rollback` | `{"operationId":"c5","importOperationId":"c4"}` | `{"rolledBack":true}` |

### 页面流程

1. 用户先选用途。日常查阅用 UTF-8 BOM 明细 CSV，含退款关系、原币、手续费、分类路径、两种视图影响和计划关联。默认包含回收站，按 status 区分。完整迁移用 ZIP，包含 manifest.json 与 currencies、rates、ledgers、wallets、accounts、categories、templates、transactions、wallet_entries、report_items、pending、schedules、subscriptions、schedule_occurrences、csv_imports 各自的 CSV。每个单元格按 JSON 编码以保留空值与整数类型。不要用 Excel 重存 ZIP 内分表。明细与 ZIP 均为明文，导出时提示妥善保管。
2. 通用 CSV 以标准字段名映射原表头，支持支出、收入或 expense、income。金额是正数字符串。date 可用 YYYY-MM-DD，缺时间默认当地 12 点并拼接 offset，也可映射完整 occurredAt。账户、分类、账本可用 ID 或唯一名称。外币可映射 rate。缺省列由 defaults 补全。同一外部 ID 和规范化草稿生成去重指纹，无 ID 的完全相同记录会被视作重复，确有多笔请映射唯一订单号。多账户交易、退款、计划关联通过 ZIP 迁移。
3. 每次变更文件或映射都需重新 preview。展示拟新增、跳过、冲突和错误。ZIP 以各表记录数计数，CSV 以交易笔数计数。errorPath 必须是新文件名，有错误才输出。行号从表头第 1 行起计。校验失败时保留用户映射并禁用确认。
4. 仅当 canCommit 为 true 且用户确认后才提交对应 previewId。预览保存在当前 SDK 实例，最多保留最近 4 份，10 分钟失效。提交使用已校验的数据，文件修改后主动重新选取。业务库变动会触发 PREVIEW_EXPIRED。提交在同一事务完成，失败不保留部分写入。
5. 空库接收整包，非空库按主键合并。数据一致时跳过，同键不同值报冲突。成功后刷新首页、报表、钱包、规则和待扣款。保存 importOperationId 用于回滚。回滚只允许导入后业务数据未变时执行，在用户确认结果前暂缓自动补记。已有后续变更时提示版本冲突，不自动覆盖。

## 4　本地备份与安全恢复

[本地备份样例](../contracts/fixtures/backup.json) 展示完整清单与两侧余额。示例口令仅为运行时输入位置。口令不写日志、不进入持久化表单或分析事件。

| 方法 | 请求 JSON | 响应 JSON 节选 |
|---|---|---|
| `backup.createLocal` | `{"operationId":"d1","path":"本机.elb","encrypted":true,"passphrase":"<用户输入>"}` | `{"path":"本机.elb","sha256":"<文件摘要>","manifest":{"format":"easy-ledger-snapshot","version":1,"dbVersion":5,"appVersion":"0.3.0-dev.1","encrypted":true,"counts":{"transactions":12},"balances":{"acct_bank":"980.00"},"sha256":"<快照摘要>"}}` |
| `backup.listLocal` | `{"directory":"备份"}` | `{"items":[{"path":"备份/本机.elb","size":10240,"modifiedAt":"2026-12-19T04:00:00Z"}]}` |
| `backup.inspect` | `{"path":"本机.elb","passphrase":"<用户输入>"}` | `{"previewId":"inspect_a","sha256":"<文件摘要>","manifest":{"dbVersion":5,"encrypted":true},"current":{"counts":{"transactions":15},"balances":{"acct_bank":"930.00"}},"backup":{"counts":{"transactions":12},"balances":{"acct_bank":"980.00"}}}` |
| `backup.restoreLocal` 独立副本 | `{"operationId":"d2","path":"本机.elb","previewId":"inspect_a","passphrase":"<用户输入>","copyPath":"副本.sqlite"}` | `{"restored":true,"copyPath":"副本.sqlite","counts":{"transactions":12},"balances":{"acct_bank":"980.00"}}` |
| `backup.restoreLocal` 覆盖 | `{"operationId":"d3","path":"本机.elb","previewId":"inspect_a","passphrase":"<用户输入>","overwrite":true,"directory":"应急备份"}` | `{"restored":true,"emergencyPath":"应急备份/emergency-示例.elb","counts":{"transactions":12},"balances":{"acct_bank":"980.00"}}` |

- 本机创建可改传 directory 让 SDK 自动命名。文件库默认路径为库旁的 EasyLedgerBackups，内存模拟库须指定目录或目标文件。列表只列 .elb 文件。已有文件不会被覆盖。文件和 ZIP 解压总量各限 128 MiB，移动端处理大包需预留临时空间和内存。
- SDK 用 SQLite VACUUM INTO 创建一致性快照，连同清单封装到 ELB1。提供 passphrase 即加密，显式 encrypted 为 true 时口令必填。使用 PBKDF2-HMAC-SHA256（600000 次、随机 16 字节盐）和 AES-256-GCM。请提示用户保管口令，无法代找回。无口令的本机备份默认未加密。加解密可能耗时，显示进度并禁用重复点击。临时目录在正常结束或异常退出处理时清理，强制杀进程可能留下临时文件。
- 恢复先 inspect，按账户比较余额，显示当前和备份两组记录数、时间与版本。SDK 检查摘要、解密，在临时只读库检查完整性、表结构、业务关联、账务分录和余额。目前接收 DB v5 的 ELB1 包。检查通过只产生 10 分钟有效的 previewId，不替换当前库。
- 默认建议恢复为副本。副本是未加密的 SQLite 文件，应保存在应用私有目录，用户决定打开时另建 SDK 实例。覆盖须二次确认，暂停后台写入和同步，重传相同文件与口令。SDK 再校验文件与当前业务基线，先生成应急包，成功后才在事务内替换。提供口令时应急包也用该口令加密。失败保留原库。完成后展示 emergencyPath，清空页面缓存和旧预览，重新读取全部数据。以后接入跨设备同步时需重建同步基线。

## 5　WebDAV

| 方法 | 请求 JSON | 响应 JSON 节选 |
|---|---|---|
| `backup.webdavConfigGet` | `{}` | `{"version":0,"hasPassword":false,"persistentPassword":false}` |
| `backup.webdavConfigSave` | `{"operationId":"e1","expectedVersion":0,"url":"https://dav.example.org/files/user/","directory":"EasyLedger","username":"user","password":"<应用密码>","credentialKey":"<设备密钥>","retention":5,"encrypted":true}` | `{"version":1,"url":"https://dav.example.org/files/user/","directory":"EasyLedger","username":"user","retention":5,"encrypted":true,"hasPassword":true,"persistentPassword":true}` |
| `backup.webdavTest` | `{"credentialKey":"<设备密钥>"}` | `{"ok":true,"items":[]}` |
| `backup.webdavUpload` | `{"operationId":"e2","passphrase":"<备份口令>"}` | `{"name":"<远程文件名>","manifest":{"dbVersion":5,"encrypted":true},"deleted":[],"cleanupFailed":[]}` |
| `backup.webdavList` | `{}` | `{"ok":true,"items":[{"name":"<远程文件名>","owned":true}]}` |
| `backup.webdavInspect` | `{"name":"<远程文件名>","passphrase":"<备份口令>"}` | `{"previewId":"inspect_b","manifest":{"dbVersion":5},"sha256":"<文件摘要>","current":{"counts":{},"balances":{}},"backup":{"counts":{},"balances":{}}}` |
| `backup.webdavRestore` | `{"operationId":"e3","name":"<远程文件名>","passphrase":"<备份口令>","previewId":"inspect_b","copyPath":"远程副本.sqlite"}` | `{"restored":true,"copyPath":"远程副本.sqlite","counts":{"transactions":12},"balances":{"acct_bank":"980.00"}}` |

1. 配置输入服务器根地址和相对目录，使用 HTTPS 与 Basic 认证，禁止 URL 内嵌凭据、查询参数、片段或依赖重定向。HTTP 仅允许 127.0.0.1 和 IPv6 回环测试。测试会尝试创建缺失目录，需在按钮旁说明。首次版本为 0，后续保存传最新版本。
2. password 为 WebDAV 登录密码。默认仅本次运行有效。留空不改时省略字段，明确清除时传空字符串。换 URL 或用户名需要重填。勾选记住密码后，客户端应生成独立随机 credentialKey，存入系统安全存储，保存配置时传入，重启后第一次网络请求也要传。未接好安全存储时禁用记住密码。SDK 只在独立设备库保存加密后的密码。hasPassword 用于占位提示，禁止用圆点占位文字提交。passphrase 专用于备份加解密，三个值不得复用。严禁将请求整体写入日志或普通偏好设置。
3. 远程默认加密，retention 默认 5，可选 1 至 365。上传后下载比对摘要，再按本机前缀清理旧文件。cleanupFailed 非空时提示上传成功但清理未完成。列表只展示 SDK 格式的名称，owned 表示属于本机。使用原样返回的 name，不拼装 URL。
4. 远程检查、恢复分别下载并核对，沿用本地双栏对比和二次确认。覆盖时以 `"overwrite":true` 和本地应急目录 directory 替换 copyPath。设备配置不会随业务库导入、导出或恢复。网络和备份任务会串行占用 SDK 工作队列，期间显示忙碌状态并避免并发调度。

## 6　异常与联调验收

捕获 LedgerException，调用 toJson()。示例为 `{"code":"OCCURRENCE_ALREADY_POSTED","message":"本期已经入账","details":{"transactionId":"tx_1"},"fieldErrors":{},"retryable":false}`。预览错误在 errors 数组内，自动执行失败看期次 reason。完整处理见[错误码表](../contracts/ERROR_CODES.md)。

| 场景 | 处理 |
|---|---|
| OCCURRENCE_ALREADY_POSTED、TRANSACTION_MISMATCH、SUBSCRIPTION_MANAGED | 跳到原交易、重新选匹配对象或跳转订阅管理 |
| RATE_REQUIRED、INSUFFICIENT_PREPAID、ACCOUNT_ARCHIVED、CATEGORY_ARCHIVED | 保留待处理期，提示补实付、核实余额或改选账户与分类 |
| VERSION_CONFLICT、PREVIEW_EXPIRED、IDEMPOTENCY_CONFLICT | 重载版本、重新预览或核对原回执。禁止换编号自动重记 |
| IMPORT_FORMAT、IMPORT_CHECKSUM、IMPORT_DEPENDENCY、IMPORT_BALANCE、IMPORT_CONFLICT | 禁用提交，按表、行号、字段提示原因，支持导出错误清单 |
| FILE_EXISTS、FILE_TOO_LARGE、STORAGE_ERROR | 换用新路径，核对大小、权限、空间，不能先删除原文件 |
| WRONG_PASSPHRASE、BACKUP_CORRUPTED | 核对口令或设备密钥，损坏或格式不兼容时换一份备份 |
| WEBDAV_CONFIG、WEBDAV_ERROR | 引导完成配置，检查 HTTP 状态和目录权限，避免在错误页回显认证信息 |

SDK 验收见 [phase3_test.dart](../packages/dart_sdk/test/phase3_test.dart)。在 Windows PowerShell 5.1 下进入 `packages/dart_sdk` 执行以下命令。

```powershell
dart analyze
dart test -r expanded
dart run tool/export_fixtures.dart
dart run tool/export_fixtures.dart --check
```

客户端联调还需核验 Windows 与 Android 的文件选择、系统安全存储、断网与前后台切换、加密等待界面、强杀重启后不重复入账，以及目标 WebDAV 服务的目录权限和保留行为。SDK 自动化使用本机 HttpServer，没有访问个人 WebDAV 服务器。
