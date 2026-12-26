import 'dart:io';
import 'dart:ui' as ui;

import 'package:easy_ledger/easy_ledger.dart';
import 'package:easy_ledger_client/app.dart';
import 'package:easy_ledger_client/models/ledger_models.dart';
import 'package:easy_ledger_client/pages/adaptive_shell.dart';
import 'package:easy_ledger_client/pages/transaction_form_page.dart';
import 'package:easy_ledger_client/state/ledger_controller.dart';
import 'package:easy_ledger_client/widgets/amount_text_field.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

Future<void> _settleIsolate(WidgetTester tester) async {
  for (int i = 0; i < 20; i++) {
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
    await tester.pump(const Duration(milliseconds: 50));
    if (find.byType(CircularProgressIndicator).evaluate().isEmpty) {
      break;
    }
  }
  await tester.pumpAndSettle();
}

Future<String?> _loadRealFonts() async {
  final localAppData = Platform.environment['LOCALAPPDATA'] ?? '';
  final iconPath = p.join(
    localAppData,
    'EasyLedger',
    'toolchains',
    'flutter-3.50.3',
    'flutter',
    'bin',
    'cache',
    'artifacts',
    'material_fonts',
    'materialicons-regular.otf',
  );
  final iconFile = File(iconPath);
  if (iconFile.existsSync()) {
    final bytes = await iconFile.readAsBytes();
    final loader = FontLoader('MaterialIcons')
      ..addFont(Future.value(ByteData.sublistView(bytes)));
    await loader.load();
  }

  for (final path in [
    r'C:\Windows\Fonts\Deng.ttf',
    r'C:\Windows\Fonts\simhei.ttf',
    r'C:\Windows\Fonts\NotoSansSC-VF.ttf',
  ]) {
    final file = File(path);
    if (file.existsSync()) {
      final bytes = await file.readAsBytes();
      final loader = FontLoader('AppChinese')
        ..addFont(Future.value(ByteData.sublistView(bytes)));
      await loader.load();
      return 'AppChinese';
    }
  }
  return null;
}

Future<void> _captureBoundary(
  WidgetTester tester,
  GlobalKey key,
  String outPath,
) async {
  await _settleIsolate(tester);
  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1.0);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    final outFile = File(outPath);
    outFile.parent.createSync(recursive: true);
    await outFile.writeAsBytes(byteData!.buffer.asUint8List());
  });
}

void main() {
  testWidgets(
      'Capture Round-2 Windows & Android screenshots for all 4 major upgrades',
      (tester) async {
    final fontFamily = await tester.runAsync(_loadRealFonts);
    final outDir = p.normalize(
      p.join(Directory.current.path, '..', '..', 'docs', 'screenshots'),
    );

    // Prepare rich showcase ledger covering all 4 new capabilities + A01 dual-view data
    final ctrl = await tester.runAsync(() async {
      final c = LedgerController();
      final sdk = await EasyLedger.mock(seeded: true, today: '2026-12-19');
      await c.attachLedger(
        sdk,
        mode: StorageMode.demoSeeded,
        fixedToday: '2026-12-19',
      );
      final bankAcct = c.wallets!.items.firstWhere((w) => !w.prepaid).accountId;

      // Add sub-categories under 餐饮
      final breakfast = await c.ledger.call('categories.save', {
        'operationId': EasyLedger.operationId(),
        'name': '早餐',
        'kind': 'expense',
        'parentId': 'cat_food',
        'icon': 'coffee',
        'color': '#EA580C',
      });
      await c.ledger.call('categories.save', {
        'operationId': EasyLedger.operationId(),
        'name': '午餐',
        'kind': 'expense',
        'parentId': 'cat_food',
        'icon': 'cat_food',
        'color': '#EA580C',
      });
      await c.ledger.call('categories.save', {
        'operationId': EasyLedger.operationId(),
        'name': '咖啡饮品',
        'kind': 'expense',
        'parentId': 'cat_food',
        'icon': 'coffee',
        'color': '#D97706',
      });

      // Post ¥2 directly on 餐饮 (包子) + ¥8 on 早餐 (empty note -> displays 早餐)
      final pv1 = await c.ledger.call('transactions.preview', {
        'type': 'expense',
        'occurredAt': '2026-12-19T08:00:00+08:00',
        'fromAccountId': bankAcct,
        'categoryId': 'cat_food',
        'note': '包子',
        'paid': {'amount': '2.00', 'currency': 'CNY'},
      });
      await c.ledger.call('transactions.commit', {
        'previewId': pv1['previewId'],
        'operationId': EasyLedger.operationId(),
      });
      final pv2 = await c.ledger.call('transactions.preview', {
        'type': 'expense',
        'occurredAt': '2026-12-19T08:30:00+08:00',
        'fromAccountId': bankAcct,
        'categoryId': breakfast['id'],
        'paid': {'amount': '8.00', 'currency': 'CNY'},
      });
      await c.ledger.call('transactions.commit', {
        'previewId': pv2['previewId'],
        'operationId': EasyLedger.operationId(),
      });

      // Create pending USD 10 * 7.12 = 71.20 (open), unpriced USD 15 (open), and settled CNY 22->23.50
      await c.createPending({
        'operationId': EasyLedger.operationId(),
        'fromAccountId': bankAcct,
        'categoryId': 'cat_service',
        'orderedAt': '2026-12-19T12:00:00+08:00',
        'note': 'Steam 游戏预购',
        'originalMoney': {'currency': 'USD', 'amount': '10.00'},
        'rate': '7.12',
      });
      await c.createPending({
        'operationId': EasyLedger.operationId(),
        'fromAccountId': bankAcct,
        'categoryId': 'cat_travel',
        'orderedAt': '2026-12-19T13:00:00+08:00',
        'note': '境外酒店预授权',
        'originalMoney': {'currency': 'USD', 'amount': '15.00'},
        'unpriced': true,
      });
      final toSettle = await c.createPending({
        'operationId': EasyLedger.operationId(),
        'fromAccountId': bankAcct,
        'categoryId': 'cat_food',
        'orderedAt': '2026-12-19T11:30:00+08:00',
        'note': '外卖拼单',
        'estimatedPaid': {'currency': 'CNY', 'amount': '22.00'},
      });
      final pvSettle = await c.previewSettlement(
        id: toSettle.id,
        expectedVersion: toSettle.version,
        settledAt: '2026-12-19T12:15:00+08:00',
        paid: const MoneyValue(amount: '23.50'),
      );
      await c.settlePending(
        id: toSettle.id,
        expectedVersion: toSettle.version,
        previewId: pvSettle.preview.previewId,
        operationId: EasyLedger.operationId(),
      );
      await c.refreshAll();
      return c;
    });
    addTearDown(() async => tester.runAsync(() => ctrl!.ledger.close()));

    // === 1. WINDOWS DESKTOP (1280x800) ===
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final winKey = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: winKey,
        child: EasyLedgerApp(
          controller: ctrl!,
          onSwitchToLocalFile: () async {},
          initialRoute: AppRoute.wallets,
          fontFamily: fontFamily,
        ),
      ),
    );
    await _settleIsolate(tester);

    // R2-01: Windows Wallets (balance, pending, available + unpriced warning)
    await _captureBoundary(
      tester,
      winKey,
      p.join(outDir, 'r2_01_windows_wallets_pending.png'),
    );

    // R2-02: Windows Collapsible Categories (expand 餐饮)
    await tester.tap(find.text('分类管理').first);
    await _settleIsolate(tester);
    await tester.tap(find.text('餐饮').first);
    await _captureBoundary(
      tester,
      winKey,
      p.join(outDir, 'r2_02_windows_categories_tree.png'),
    );

    // R2-03: Windows Pending Charges page (all status / open pending)
    await tester.tap(find.text('待扣款').first);
    await _captureBoundary(
      tester,
      winKey,
      p.join(outDir, 'r2_03_windows_pending_manage.png'),
    );

    // R2-04: Windows Reports parent rollup (餐饮 rolled up)
    await tester.tap(find.text('图表统计').first);
    await _settleIsolate(tester);
    await tester.drag(find.byType(ListView).last, const Offset(0, -340));
    await _captureBoundary(
      tester,
      winKey,
      p.join(outDir, 'r2_04_windows_reports_parent_rollup.png'),
    );

    // R2-05: Windows Redesigned Quick Transaction Form (Left Details | Right Category Grid with inline 早餐)
    await tester.tap(find.text('记一笔').first);
    await _settleIsolate(tester);
    await tester.enterText(
      find.widgetWithText(AmountTextField, '实付金额'),
      '12.50',
    );
    await tester.pump();
    await tester.enterText(
      find.widgetWithText(TextField, '备注'),
      '豆浆油条',
    );
    await tester.pump();
    await _captureBoundary(
      tester,
      winKey,
      p.join(outDir, 'r2_05_windows_quick_form_split.png'),
    );

    // === 2. ANDROID MOBILE PORTRAIT (390x844) ===
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;

    final mobKey = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: mobKey,
        child: EasyLedgerApp(
          controller: ctrl,
          onSwitchToLocalFile: () async {},
          initialRoute: AppRoute.dashboard,
          fontFamily: fontFamily,
        ),
      ),
    );
    await _settleIsolate(tester);

    // R2-06: Android Dashboard with Pending Quick Bar & Available Balance
    await _captureBoundary(
      tester,
      mobKey,
      p.join(outDir, 'r2_06_android_dashboard_pending.png'),
    );

    // R2-07: Android Redesigned Quick Transaction Form (4-col Category Grid + inline 餐饮->早餐 + Bottom Keypad)
    await tester.tap(find.byKey(const Key('mobile_quick_add_btn')));
    await _settleIsolate(tester);
    await tester.tap(find.text('1').last);
    await tester.tap(find.text('2').last);
    await tester.tap(find.text('.').last);
    await tester.tap(find.text('5').last);
    await _captureBoundary(
      tester,
      mobKey,
      p.join(outDir, 'r2_07_android_quick_form_keypad.png'),
    );

    expect(
      File(p.join(outDir, 'r2_01_windows_wallets_pending.png')).existsSync(),
      isTrue,
    );
    expect(
      File(p.join(outDir, 'r2_07_android_quick_form_keypad.png')).existsSync(),
      isTrue,
    );
    expect(TransactionFormPage, isNotNull);
  });
}
