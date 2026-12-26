import 'dart:convert';
import 'dart:io';

import 'package:easy_ledger/easy_ledger.dart';
import 'package:easy_ledger_client/app.dart';
import 'package:easy_ledger_client/state/ledger_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _waitFor(
  WidgetTester tester,
  bool Function() condition, {
  int attempts = 120,
}) async {
  for (var i = 0; i < attempts; i++) {
    if (condition()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  fail('Condition was not met in time');
}

void main() {
  testWidgets(
    'cloudSchedulerEnabled skips local schedules.syncDue on startup and foreground resume',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final previousHttpOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousHttpOverrides);

      var pullCount = 0;
      var pushCount = 0;
      late HttpServer fake;
      late LedgerController ctrl;

      await tester.runAsync(() async {
        fake = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        fake.listen((req) async {
          try {
            if (req.method == 'POST') {
              await req.drain<void>();
            }
            req.response.headers.contentType = ContentType.json;
            if (req.uri.path == '/api/v1/devices/bind') {
              req.response.write(
                jsonEncode({
                  'deviceId': 'dev_cloud_test',
                  'deviceToken': 'tok_cloud_test',
                  'baselineEpoch': 'ep_cloud_test',
                  'latestSeq': 0,
                  'cloudSchedulerEnabled': true,
                  'cloudTakeoverDate': '2026-12-19',
                  'serverSummary': {'transactionCount': 0},
                }),
              );
            } else if (req.uri.path == '/api/v1/sync/bootstrap') {
              req.response.write(
                jsonEncode({
                  'mode': 'upload_local',
                  'baselineEpoch': 'ep_cloud_test',
                  'latestSeq': 0,
                  'cloudSchedulerEnabled': true,
                  'cloudTakeoverDate': '2026-12-19',
                  'serverSummary': {'transactionCount': 0},
                }),
              );
            } else if (req.uri.path == '/api/v1/sync/pull') {
              pullCount++;
              req.response.write(
                jsonEncode({
                  'rebuildRequired': false,
                  'baselineEpoch': 'ep_cloud_test',
                  'latestSeq': 0,
                  'cloudSchedulerEnabled': true,
                  'changes': [],
                }),
              );
            } else if (req.uri.path == '/api/v1/sync/push') {
              pushCount++;
              req.response.write(
                jsonEncode({
                  'baselineEpoch': 'ep_cloud_test',
                  'latestSeq': 0,
                  'accepted': [],
                  'conflicts': [],
                }),
              );
            } else {
              req.response.statusCode = 404;
              req.response.write(jsonEncode({'code': 'NOT_FOUND'}));
            }
          } catch (e) {
            req.response.statusCode = 500;
            req.response.write(jsonEncode({'code': 'ERROR', 'message': '$e'}));
          } finally {
            await req.response.close();
          }
        });

        final sdk = await EasyLedger.mock(seeded: false, today: '2026-12-19');
        final bank = await sdk.call('wallets.save', {
          'operationId': EasyLedger.operationId(),
          'name': '托管测试卡',
          'type': 'bank',
          'opening': {'currency': 'CNY', 'amount': '1000.00'},
          'openingDate': '2026-12-01',
        });
        await sdk.call('schedules.save', {
          'operationId': EasyLedger.operationId(),
          'name': '云端托管计划',
          'startDate': '2026-12-19',
          'mode': 'auto_post',
          'rule': {'frequency': 'monthly', 'interval': 1, 'dayOfMonth': 19},
          'draft': {
            'type': 'expense',
            'fromAccountId': bank['accountId'],
            'categoryId': 'cat_service',
            'paid': {'currency': 'CNY', 'amount': '10.00'},
            'ledgerId': 'ledger_daily',
          },
        });
        final baseUrl = 'http://127.0.0.1:${fake.port}';
        final preview = await sdk.call('sync.bindPreview', {
          'serverUrl': baseUrl,
          'secret': 'secret1234',
          'deviceName': 'Cloud Test Device',
          'platform': 'windows',
        });
        await sdk.call('sync.bindConfirm', {
          'serverUrl': baseUrl,
          'deviceId': preview['deviceId'],
          'deviceName': 'Cloud Test Device',
          'deviceToken': preview['deviceToken'],
          'mode': 'upload_local',
          'credentialKey': 'cloud-test-key',
          'cloudSchedulerEnabled': true,
          'cloudTakeoverDate': '2026-12-19',
        });
        final status = await sdk.call('sync.status');
        expect(status['enabled'], true);
        expect(status['cloudSchedulerEnabled'], true);

        ctrl = LedgerController();
        await ctrl.attachLedger(
          sdk,
          mode: StorageMode.demoEmpty,
          fixedToday: '2026-12-19',
        );
      });

      addTearDown(() async {
        await tester.runAsync(() async {
          ctrl.setAppForeground(false);
          await fake.close(force: true);
          await ctrl.ledger.close();
        });
      });

      // attachLedger kicks off an initial background sync; wait for it to settle.
      await tester.runAsync(() async {
        for (var i = 0; i < 120; i++) {
          if (pullCount >= 1 && !ctrl.syncingNow) break;
          await Future<void>.delayed(const Duration(milliseconds: 30));
        }
      });
      expect(pullCount, greaterThanOrEqualTo(1));
      final pullsBeforeStartup = pullCount;

      await tester.pumpWidget(
        EasyLedgerApp(controller: ctrl, onSwitchToLocalFile: () async {}),
      );
      await _waitFor(tester, () => pullCount > pullsBeforeStartup);
      await _waitFor(tester, () => !ctrl.syncingNow);
      await tester.pump();

      // Startup pulled cloud state and NEVER posted the due occurrence locally.
      final startupTx = await tester.runAsync(
        () => ctrl.ledger.call('transactions.search'),
      );
      expect(startupTx!['totalCount'], 0);
      final startupOcc = await tester.runAsync(
        () => ctrl.ledger.call('schedules.occurrences', {
          'startDate': '2026-12-19',
          'endDateExclusive': '2026-12-20',
        }),
      );
      expect(
        ((startupOcc!['items'] as List).single as Map)['status'],
        isNot('posted'),
      );
      expect(pushCount, 0);

      // Foreground resume also only pulls, never calling local schedules.syncDue.
      expect(ctrl.syncingNow, isFalse);
      final pullsBeforeResume = pullCount;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await _waitFor(tester, () => pullCount > pullsBeforeResume);
      await _waitFor(tester, () => !ctrl.syncingNow);
      await tester.pump();

      final resumedTx = await tester.runAsync(
        () => ctrl.ledger.call('transactions.search'),
      );
      expect(resumedTx!['totalCount'], 0);
      expect(pushCount, 0);
      expect(tester.takeException(), isNull);
    },
  );
}
