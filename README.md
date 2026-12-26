# Easy Ledger · 个人记账 v0.4.0

> 已完成第一至第四阶段（DB v7）：本地 SDK、可选自建 VPS 同步服务（`server/` + `deploy/`）与 Windows / Android 双端 Flutter 客户端现已完整支持**可选自建 VPS 多端同步（离线队列、幂等增量推拉、并发修改与跨端超退冲突检测与双栏裁决、VPS 云端周期任务托管防重记、多设备管理与令牌吊销、恢复备份后自动暂停保护）**、**全操作顶部撤销（覆盖清空回收站、彻底删除交易/钱包、待扣实扣、周期与订阅执行/跳过/匹配、余额校正）**、**分类管理拖拽调序与直接删除、桌面端全局鼠标拖拽与滚轮横向滑动**，以及前序全部核心能力（多账本与跨账本关联去重、批量预览/提交/整批撤销、138+ 图标库、多币种与自动汇率、预付待扣款、周期日历与漏期补记、订阅管理、CSV/ZIP 双向迁移、本地 `.elb` 加密备份与 WebDAV 远程备份）。打开旧版 v1–v6 数据库时自动备份并原地平滑迁移至 v7。详见 [第四阶段开发与发布报告](docs/PHASE4_RELEASE_REPORT.md) 与 [VPS 部署说明](server/README.md)。

Windows 与 Android 共用 Flutter 客户端，账本通过本机 SQLite 保存。支持独立多账本、收支、转账、商家充值、余额消费、预付待扣款、周期计划、订阅管理、外币标价、手续费、部分退款、多类型模板、钱包/交易回收站、CSV/ZIP 迁移、本地/WebDAV 加密备份及日周月年环比统计。无需启动服务器、配置模型或开通同步。

本地自用构建产物输出在 `release/v<版本号>/` 目录（由 `scripts/release.ps1` 生成，包含已签名的 Windows 安装包 `EasyLedger-Setup.exe`、Windows 便携版 `EasyLedger-Portable.zip` 与 Android 通用安装包 `EasyLedger.apk`）。账本位于用户的应用数据目录，存储为本机 SQLite，无需对外发布。

![交易详情与退款记录](docs/screenshots/03_windows_detail_refund_quota.png)

## 两种统计口径

向商家充值 20 元、内扣手续费 1 元，用余额购买 8 元服务，再退款 3 元到商家余额。资金支出为 20 元，实际消费为 6 元（含手续费），商家还剩 14 元。两种口径独立展示，避免重复计入。

| 要找的内容 | 文件 |
|---|---|
| 客户端与构建 | [Flutter 工程](apps/client/README.md) · [第四阶段发布报告](docs/PHASE4_RELEASE_REPORT.md) · [第三阶段前端报告](docs/PHASE3_FRONTEND_REPORT.md) · [第二阶段报告](docs/PHASE2_RELEASE_REPORT.md) |
| 可选自建 VPS 同步服务 | [VPS 同步服务说明](server/README.md) · [Docker Compose](deploy/docker-compose.yml) · [Dockerfile](deploy/Dockerfile) |
| 已实现操作、请求与回执 | [API](contracts/API.md) · [字段](contracts/DATA_MODELS.md) · [错误码](contracts/ERROR_CODES.md) |
| 记账规则和验收金额 | [业务规则](docs/ACCOUNTING_RULES.md) |
| Flutter 本地依赖 | [包入口](packages/dart_sdk/lib/easy_ledger.dart) · [运行示例](packages/dart_sdk/example/main.dart) |
| 模拟界面数据 | [首页](contracts/fixtures/dashboard.json) · [周期](contracts/fixtures/schedules.json) · [订阅](contracts/fixtures/subscriptions.json) · [导入](contracts/fixtures/import_preview.json) · [备份](contracts/fixtures/backup.json) · [错误](contracts/fixtures/errors.json) |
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

## 在另一台 Windows 电脑打包 APK 和 EXE

请按[迁移 Android 和 Windows 发布签名](docs/SIGNING.md)导入原签名。已有 Android 签名时可单独恢复 Windows 签名。请勿重新生成密钥或将签名备份提交到 Git。

## 版本范围

v0.4.0（第四阶段 + 体验修复）已完成：本地离线 SQLite v7（离线优先、单机纯离线零感知）、可选自建 VPS 多端同步服务（直接复用 SDK 记账核心保证规则零漂移，支持 Docker 一键部署）、首次绑定三策略基线预览、并发修改与跨端超退冲突隔离与双栏裁决中心、VPS 云端周期与订阅调度托管（按 `occurrenceId` 严格去重）、设备列表与吊销、备份覆写恢复后自动暂停同步保护、全写操作统一撤销（含清空回收站、彻底删除、实扣与周期/订阅）、分类拖拽排序与删除、以及 Windows 全局鼠标拖拽与滚轮横向滑动。内置 AI 助手与 MCP 计划在第五阶段实施。

接口变化时同步维护文档、样例和测试。更新样例请在 SDK 目录执行 `dart run tool/export_fixtures.dart`。
