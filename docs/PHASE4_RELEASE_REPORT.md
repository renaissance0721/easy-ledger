# Easy Ledger v0.4.0（第四阶段 + 体验与撤销完善）开发与发布报告

- **客户端版本**：`v0.4.0+9`（Windows & Android 双端）
- **SDK 版本**：`0.4.0-dev.1`（SQLite **DB v7**，自动创建 `before-v7` 应急备份原地平滑升级）
- **VPS 同步服务**：`server/` + `deploy/Dockerfile` + `deploy/docker-compose.yml`（可选自托管，纯离线单机零依赖）

---

## 一、用户体验修复与全量撤销补齐

1. **桌面端全局鼠标拖拽与滚轮横向滑动**
   - 在 `apps/client/lib/app.dart` 注册 `AppScrollBehavior`，全局启用 `PointerDeviceKind.mouse` 拖拽滚动。
   - 在 `apps/client/lib/widgets/category_editor_modal.dart` 保持单行图标分组条（不折行），同时支持鼠标左键拖拽与鼠标滚轮横向滚动切换分组。
2. **分类管理拖拽调序与删除分类**
   - 在 `apps/client/lib/pages/categories_page.dart` 移除上下箭头按钮，改为 `ReorderableListView` + `ReorderableDragStartListener`（`Icons.drag_handle_rounded`）支持一级父分类与已展开子分类的真实拖拽调序，并保留撤销提示。
   - 新增「删除分类」按钮（调用 `categories.remove`，删除前二次确认，删除后支持顶部 Toast 一键撤销重建）。
3. **全写操作顶部撤销补齐**
   - SDK 后端（`history.dart` / `catalog.dart` / `pending.dart` / `schedules.dart` / `subscriptions.dart`）新增完整快照与 `operations.undo` 原子回滚，覆盖：`trash.empty`、`transactions.purge`、`wallets.purge`、`pending.settle`、`schedules.execute`、`schedules.skip`、`schedules.matchTransaction`、`subscriptions.matchTransaction`。
   - 客户端在回收站（清空/彻底删除交易与钱包）、待扣款（确认实扣）、周期计划与漏期弹窗（执行/跳过/匹配/编辑）、订阅管理（新建/编辑/匹配）、首页即将到期卡片及钱包余额校正均统一接入 `AppToast.showUndoable`。

---

## 二、第四阶段：可选自建 VPS 多端同步与云端协作

1. **自建 VPS 同步服务（`server/` + `deploy/`）**
   - 直接引入 `packages/dart_sdk` 作为唯一记账核心引擎，云端校验（余额、预付、退款限额、版本锁、跨账本去重、周期 `occurrenceId` 唯一防重记）与客户端 100% 一致，零逻辑分叉。
   - 提供 `/health`、`/v1/devices/bind`、`/v1/sync/baseline`、`/v1/sync/push`、`/v1/sync/pull`、`/v1/devices`、`/v1/devices/:id/revoke`、`/v1/scheduler/config`、`/v1/scheduler/run`、`/v1/scheduler/runs` 接口及 `deploy/Dockerfile`、`deploy/docker-compose.yml` 一键容器部署。
2. **本地 SDK DB v7 同步与冲突引擎（`packages/dart_sdk/lib/src/sync.dart`）**
   - 新增本地专属三张表：`sync_state`、`sync_outbox`、`sync_conflicts`；本地 `.elb` 加密备份与 CSV/ZIP 导出自动剔除上述三张表并 `VACUUM`，保证零设备令牌泄露。
   - 设备令牌由 OS 安全存储派生密钥（Win32 DPAPI / Android Keystore）经 AES-256-GCM 加密落盘。
   - 离线记账优先落盘并入队 `sync_outbox`，联网后按 `opId` 幂等推送、按 `lastSeq` 拉取远端变更。
   - 并发编辑（`VERSION_CONFLICT`）与跨端超退（`REFUND_LIMIT_EXCEEDED`）等业务冲突自动隔离进 `sync_conflicts`，支持 `keep_local`、`keep_remote`、`keep_both` 三种人工裁决。
   - 执行 `.elb` 覆盖恢复时自动置 `pausedAfterRestore=true` 暂停同步，防止意外覆写云端账本。
3. **双端 Flutter 同步界面（`apps/client/lib/pages/sync_page.dart`）**
   - **纯离线零打扰**：未绑定 VPS 时首页不显示任何同步异常或红点；进入「设置 → 多端同步与云端协作」即可按需绑定。
   - **三栏管理页**：
     - **同步状态与绑定**：状态总览、配对绑定表单、首次绑定两端数据对比预览弹窗（支持合并两端 / 本机覆盖云端 / 采用云端）、备份恢复后重新对齐入口、安全断开同步切回单机。
     - **冲突处理**：本机与云端快照并排对比卡片，一键裁决。
     - **云端调度与设备**：VPS 云端周期托管开关、立即执行并同步、近期云端运行日志、已绑定设备列表与一键吊销。
   - 开启 VPS 云端调度后，周期计划页与订阅管理页顶部自动展示「VPS 云端托管中」标识。

---

## 三、自动化验证结果

| 验证项 | 命令 | 结果 |
|---|---|---|
| SDK 静态分析 | `dart analyze` (`packages/dart_sdk`) | **0 issues** |
| SDK 全量单元测试（含 DB v7 迁移与全量撤销） | `dart test` (`packages/dart_sdk`) | **77/77 通过** |
| 契约样例一致性校验 & 示例运行 | `export_fixtures.dart --check` & `example/main.dart` | **全部通过** |
| VPS 同步服务端分析与双端 HTTP E2E | `dart analyze` & `dart test` (`server`) | **0 issues，多设备 E2E 全部通过**（含绑定、离线双向同步、版本冲突裁决、跨端超退拦截、云端调度零重复、设备吊销 `SYNC_UNAUTHORIZED`） |
| Flutter 静态分析 | `flutter analyze --no-pub` (`apps/client`) | **0 issues** |
| Flutter 双端组件与端到端测试 | `flutter test --no-pub test/widget_test.dart` | **13/13 通过** |

---

## 四、发布产物（`release/v0.4.0/`）

- `EasyLedger-Setup.exe`（Windows 已签名安装包）
- `EasyLedger-Portable.zip`（Windows 已签名便携版）
- `EasyLedger-Windows.cer`（Windows 自签代码签名证书）
- `EasyLedger.apk`（Android 已签名通用安装包，`versionName=0.4.0`，`versionCode=9`）
- `SHA256SUMS.txt`（全量安装包 SHA-256 校验清单）
