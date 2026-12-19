import 'dart:io';
import 'dart:ui' as ui;

import 'package:easy_ledger/easy_ledger.dart';
import 'package:easy_ledger_client/app.dart';
import 'package:easy_ledger_client/pages/adaptive_shell.dart';
import 'package:easy_ledger_client/pages/transaction_form_page.dart';
import 'package:easy_ledger_client/state/ledger_controller.dart';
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
  testWidgets('Capture Windows & Android screenshots for frontend handoff',
      (tester) async {
    final fontFamily = await tester.runAsync(_loadRealFonts);
    final outDir = p.normalize(
      p.join(Directory.current.path, '..', '..', 'docs', 'screenshots'),
    );

    // --- 1. Windows Desktop (1280x800) seeded flow ---
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final ctrl = await tester.runAsync(() async {
      final c = LedgerController();
      final sdk = await EasyLedger.mock(seeded: true, today: '2026-12-19');
      await c.attachLedger(
        sdk,
        mode: StorageMode.demoSeeded,
        fixedToday: '2026-12-19',
      );
      return c;
    });
    addTearDown(() async => tester.runAsync(() => ctrl!.ledger.close()));

    final boundaryKey = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: boundaryKey,
        child: EasyLedgerApp(
          controller: ctrl!,
          onSwitchToLocalFile: () async {},
          fontFamily: fontFamily,
        ),
      ),
    );
    await _settleIsolate(tester);

    // 01: Windows Dashboard (Cash view)
    await _captureBoundary(
      tester,
      boundaryKey,
      p.join(outDir, '01_windows_dashboard_cash.png'),
    );

    // 02: Windows Wallets & Opening Balance
    await tester.tap(find.text('钱包账户').first);
    await _captureBoundary(
      tester,
      boundaryKey,
      p.join(outDir, '02_windows_wallets.png'),
    );

    // 03: Windows Transactions Master-Detail (select 数字服务 showing refund quota)
    await tester.tap(find.text('交易明细').first);
    await _settleIsolate(tester);
    await tester.tap(find.text('数字服务').first);
    await _captureBoundary(
      tester,
      boundaryKey,
      p.join(outDir, '03_windows_detail_refund_quota.png'),
    );

    // 04: Windows Dual-View Reports (Cash view)
    await tester.tap(find.text('双视图统计').first);
    await _captureBoundary(
      tester,
      boundaryKey,
      p.join(outDir, '04_windows_reports_cash.png'),
    );

    // 05: Windows Dual-View Reports (Consumption view)
    await tester.tap(find.text('实际消费').first);
    await _captureBoundary(
      tester,
      boundaryKey,
      p.join(outDir, '05_windows_reports_consumption.png'),
    );

    // 05b: Scroll down to capture Category Donut + Ranked Breakdown
    await tester.drag(find.byType(ListView).last, const Offset(0, -340));
    await _captureBoundary(
      tester,
      boundaryKey,
      p.join(outDir, '05b_windows_reports_categories.png'),
    );

    // 06: Windows Top-up Form with Live Engine Preview
    await tester.tap(find.text('记一笔').first);
    await _settleIsolate(tester);
    await tester.tap(find.text('商家充值').first);
    await _settleIsolate(tester);
    await tester.enterText(
      find.widgetWithText(TextField, '钱包实扣总额（CNY）'),
      '20.00',
    );
    await tester.tap(find.text('内扣手续费 (included)'));
    await _settleIsolate(tester);
    await tester.enterText(
      find.widgetWithText(TextField, '手续费金额（CNY）'),
      '1.00',
    );
    final formList = find.descendant(
      of: find.byType(TransactionFormPage),
      matching: find.byType(ListView),
    );
    await tester.drag(formList, const Offset(0, -450));
    await tester.pumpAndSettle();
    await tester.tap(find.text('预览入账影响'));
    await _settleIsolate(tester);
    await tester.drag(formList, const Offset(0, -350));
    await tester.pumpAndSettle();
    await _captureBoundary(
      tester,
      boundaryKey,
      p.join(outDir, '06_windows_topup_preview.png'),
    );

    // 07: Windows Empty Ledger Onboarding State
    final emptyCtrl = await tester.runAsync(() async {
      final c = LedgerController();
      final sdk = await EasyLedger.mock(seeded: false, today: '2026-12-19');
      await c.attachLedger(
        sdk,
        mode: StorageMode.demoEmpty,
        fixedToday: '2026-12-19',
      );
      return c;
    });
    addTearDown(() async => tester.runAsync(() => emptyCtrl!.ledger.close()));
    final emptyKey = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: emptyKey,
        child: EasyLedgerApp(
          controller: emptyCtrl!,
          onSwitchToLocalFile: () async {},
          fontFamily: fontFamily,
        ),
      ),
    );
    await _captureBoundary(
      tester,
      emptyKey,
      p.join(outDir, '07_windows_empty_onboarding.png'),
    );

    // --- 2. Android Mobile Portrait (390x844) ---
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;

    await tester.runAsync(() => ctrl.setView('cash'));
    final mobileKey = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: mobileKey,
        child: EasyLedgerApp(
          controller: ctrl,
          onSwitchToLocalFile: () async {},
          initialRoute: AppRoute.dashboard,
          fontFamily: fontFamily,
        ),
      ),
    );

    // 08: Android Mobile Dashboard
    await _captureBoundary(
      tester,
      mobileKey,
      p.join(outDir, '08_android_dashboard.png'),
    );

    // 09: Android Mobile Reports (Consumption View, Dark Theme)
    ctrl.setThemeMode(ThemeMode.dark);
    await tester.runAsync(() => ctrl.setView('consumption'));
    await tester.tap(find.text('统计'));
    await _captureBoundary(
      tester,
      mobileKey,
      p.join(outDir, '09_android_reports_dark.png'),
    );

    expect(
      File(p.join(outDir, '01_windows_dashboard_cash.png')).existsSync(),
      isTrue,
    );
    expect(
      File(p.join(outDir, '09_android_reports_dark.png')).existsSync(),
      isTrue,
    );
    expect(TransactionFormPage, isNotNull);
  });
}
