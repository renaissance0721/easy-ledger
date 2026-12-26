import 'package:easy_ledger/easy_ledger.dart';

/// Optional live connectivity check, always isolated from the user's ledger.
Future<void> main() async {
  final db = await EasyLedger.mock(seeded: false);
  try {
    final quote = await db.call('rates.refresh', {'code': 'USD'});
    final cached = await db.call('rates.get', {'code': 'USD'});
    if (cached['quote']?['rate'] != quote['rate']) {
      throw StateError('Rate cache mismatch');
    }
    print('USD/CNY ${quote['date']} ${quote['source']} cached');
  } finally {
    await db.close();
  }
}
