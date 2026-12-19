# 给 Antigravity 的第一阶段交接单

**版本 v0.1.0　｜　Windows + Android　｜　本地 Flutter 应用**

请在 `apps/client/` 建立 Flutter 工程。你负责界面、交互、页面状态、跨平台适配和客户端构建。Codex 已提供可直接导入的 Dart 包、SQLite 记账逻辑和测试样例。首轮先打通钱包、充值、消费、退款和两张报表。

## 1. 从这里开始

在 `apps/client/pubspec.yaml` 现有 dependencies 中加入本地包。建议选内含 Dart 3.13 或更新版本的 Flutter 工具链。

~~~yaml
dependencies:
  easy_ledger:
    path: ../../packages/dart_sdk
~~~

启动时创建一个共享实例，通过现有状态管理传给各页面。不要在页面 build 或路由切换时反复创建。先用以下代码跑通首页。

~~~dart
import 'package:easy_ledger/easy_ledger.dart';

final ledger = await EasyLedger.mock();
final home = await ledger.call('dashboard.get');
final cash = await ledger.call('reports.trend', {'view': 'cash'});
final usage = await ledger.call('reports.categories', {'view': 'consumption'});
~~~

- `mock()` 每次创建独立内存库，自动填入当天三笔交易。钱包和账户 ID 由本次实例生成，调用时从 `wallets.list` 读取。
- `mock(seeded: false)` 获取空账本。固定截图日期可传 `today: '2026-12-19'`。静态 JSON 中的 ID 只用于样例展示。
- 真机使用 `await EasyLedger.open(path: absoluteFilePath)`。由前端用平台私有应用目录生成绝对路径，例如文件名 `ledger.sqlite`。首次打开只创建分类，不写入示例交易。释放实例时 `await ledger.close()`。
- SDK 返回 `Future<Json>`。统一捕获 `LedgerException`，按 `code` 决定处理方式。数据已在本机落盘时显示“已保存到本机”。不要等待云端回执。

## 2. 交易表单如何提交

~~~dart
Future<Json> previewLunch(EasyLedger ledger, String accountId) {
  return ledger.call('transactions.preview', {
    'type': 'expense',
    'title': '午餐',
    'fromAccountId': accountId,
    'categoryId': 'cat_food',
    'paid': {'amount': '35.00', 'currency': 'CNY'},
    'occurredAt': EasyLedger.timestamp(),
  });
}
~~~

在用户确认前展示 `accountChanges` 和 `reportImpact`。编辑输入后废弃旧预览。确认一次生成一次 `operationId`，将本次提交参数保留到拿到结果。相同提交的超时重试应沿用原请求。

~~~dart
final request = <String, dynamic>{
  'previewId': preview['previewId'],
  'operationId': EasyLedger.operationId(),
};
final saved = await ledger.call('transactions.commit', request);
~~~

保存成功按 `affectedAccountIds` 刷新余额，并刷新首页、明细和报表。用 `saved['undoOperationId']` 提供撤销。交易卡片上的可用动作读 `allowedActions`，提交时仍需处理版本变化和余额不足。退款使用 `refunds.context → refunds.preview → refunds.commit`。

## 3. 首轮 UI 验收

用 [空账本](../contracts/fixtures/empty.json) 设计新用户状态。再创建期初 ¥1,000 的银行卡和期初为零的不可提现商家，或直接查看 `mock()` 的完成状态。

| 点击流程 | 银行卡 | 商家 | 资金支出 | 实际消费 | 数据样例 |
|---|---:|---:|---:|---:|---|
| 商家充值，实扣 20，内扣 1 | 980 | 19 | 20 | 1 | [预览和保存](../contracts/fixtures/topup.json) |
| 余额支付服务费 8 | 980 | 11 | 20 | 9 | [服务消费](../contracts/fixtures/purchase.json) |
| 退回商家余额 3 | 980 | 14 | 20 | 6 | [退款](../contracts/fixtures/refund.json) |

首页显示 1 天、3 笔。资金分类显示充值 19、手续费 1。实际消费显示服务 5、手续费 1。查看服务详情还能退 5。演示超额退款、输入错误、余额不足和恢复删除记录。

## 4. 接下来完成的页面

| 页面 | 要点 |
|---|---|
| 首页、钱包与期初 | 钱包 ID 和账户 ID 分开使用。可用资金与预付余额分栏 |
| 收支、转账和校正 | 表单支持选择账户、分类、时间和备注。金额传十进制字符串 |
| 交易明细与回收站 | 支持搜索、分页、编辑、删除、恢复和撤销。提交后刷新游标 |
| 分类和模板 | 收支分类分树。模板生成草稿后重新填写当前时间，处理失效钱包和分类 |
| 日周月年统计 | 双折线、摘要、日均、分类排行、下钻。日均线只配日粒度。负数使用条形图 |
| AI 入口 | 在设计里预留位置。首版隐藏未接通入口，不调用模型、同步或周期任务接口 |

[实际操作列表](../contracts/API.md) 和 [错误处理](../contracts/ERROR_CODES.md) 优先于 [长期交互设计](../Easy-Ledger-Antigravity-v2.md) 中的拟议字段。金额和报表直接展示 SDK 结果。遇到缺项请带页面、输入、返回结果及期望行为交给 Codex。

**交回内容**　请提供 Windows 与 Android 的运行结果、核心操作截图、断网重启后的余额、安装包构建状态和待解决的字段差异。重点确认 Android 上 SQLite 原生库加载、应用目录可写和进程重启后数据保留。
