import 'dart:convert';
import 'package:easy_ledger/easy_ledger.dart';

Future<void> main() async {
  final ledger = await EasyLedger.mock(today: '2026-12-19');
  try {
    final dashboard = await ledger.call('dashboard.get');
    final usage = await ledger.call('reports.summary', {'view': 'consumption'});
    print(
      const JsonEncoder.withIndent('  ').convert({
        'wallets': dashboard['wallets'],
        'cash': dashboard['allTime'],
        'consumption': usage,
      }),
    );
  } finally {
    await ledger.close();
  }
}
