# Easy Ledger · 个人记账 v0.1.0

Windows 与 Android 共用 Flutter 客户端，账本通过本机 SQLite 保存。支持收支、转账、商家充值、余额消费、手续费、部分退款、模板、回收站及日周月年统计。无需启动服务器、配置模型或开通同步。

**[下载 Windows x64 预览版](https://git.lvrin.com/refrain/easy-ledger/releases/tag/v0.1.0)**　解压整个 ZIP 后运行 `EasyLedger.exe`，保留同目录的 DLL 和 data 文件夹。此版本未进行代码签名。账本位于用户的应用数据目录，存储为未加密 SQLite。建议先用演示数据验证。Android 本次仅提供源码。

![交易详情与退款记录](docs/screenshots/03_windows_detail_refund_quota.png)

## 两种统计口径

向商家充值 20 元、内扣手续费 1 元，用余额购买 8 元服务，再退款 3 元到商家余额。资金支出为 20 元，实际消费为 6 元（含手续费），商家还剩 14 元。两种口径独立展示，避免重复计入。

| 要找的内容 | 文件 |
|---|---|
| 客户端与构建 | [Flutter 工程](apps/client/README.md) · [版本说明](docs/RELEASE-v0.1.0.md) |
| 已实现操作、请求与回执 | [API](contracts/API.md) · [字段](contracts/DATA_MODELS.md) · [错误码](contracts/ERROR_CODES.md) |
| 记账规则和验收金额 | [业务规则](docs/ACCOUNTING_RULES.md) |
| Flutter 本地依赖 | [包入口](packages/dart_sdk/lib/easy_ledger.dart) · [运行示例](packages/dart_sdk/example/main.dart) |
| 模拟界面数据 | [首页](contracts/fixtures/dashboard.json) · [充值](contracts/fixtures/topup.json) · [退款](contracts/fixtures/refund.json) · [错误](contracts/fixtures/errors.json) |
| 后续产品设计 | [架构 v2.1](Easy-Ledger-Architecture-v2.md) · [双端交互设计](Easy-Ledger-Antigravity-v2.md) |

## 开发检查

以下命令在项目根目录的 PowerShell 执行。首次获取依赖和 SQLite 原生库需要联网。建议使用 Dart 3.14.4 或兼容的 Flutter 工具链，当前锁文件需要 Dart 3.13 及以上。也可通过 `./scripts/verify.ps1` 一次运行检查。

~~~powershell
Set-Location packages/dart_sdk
dart pub get
dart analyze
dart test
dart run tool/export_fixtures.dart --check
dart run example/main.dart
~~~

示例使用内存数据库。文件账本请放在 APP 私有数据目录，关闭前等待 `close()` 完成。当前数据库为本地明文 SQLite，测试时请用虚构数据。不要提交数据库、密钥或真实账单。

## 版本范围

本版提供 CNY、单日常账本、每钱包一个账户。回收站保留记录，不自动清理。多币种、跨账本、高级筛选、订阅及调度、导入导出、WebDAV、VPS、AI 和 MCP 在后续阶段实施。当前没有对外 HTTP 服务。

接口变化时同步维护文档、样例和测试。更新样例请在 SDK 目录执行 `dart run tool/export_fixtures.dart`。
