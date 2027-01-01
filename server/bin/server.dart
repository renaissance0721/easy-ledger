import 'dart:io';

import 'package:easy_ledger_server/sync_server.dart';

Future<void> main() async {
  final host = Platform.environment['EASY_LEDGER_HOST'] ?? '0.0.0.0';
  final port = int.tryParse(Platform.environment['EASY_LEDGER_PORT'] ?? '') ?? 8787;
  final dataDir = Platform.environment['EASY_LEDGER_DATA_DIR'] ?? './data';
  final secret = Platform.environment['EASY_LEDGER_SYNC_SECRET'] ?? '';
  final intervalMin = int.tryParse(
        Platform.environment['EASY_LEDGER_SCHEDULER_MINUTES'] ?? '15',
      ) ??
      15;

  if (secret.trim().length < 8) {
    stderr.writeln(
      'ERROR: Please set EASY_LEDGER_SYNC_SECRET (at least 8 characters).',
    );
    exit(2);
  }

  final stripSubsRaw =
      (Platform.environment['EASY_LEDGER_STRIP_SUBSCRIPTIONS'] ?? '')
          .trim()
          .toLowerCase();
  final stripSubscriptions = stripSubsRaw == 'true' || stripSubsRaw == '1';

  final server = EasyLedgerSyncServer(
    dataDir: dataDir,
    masterSecret: secret.trim(),
    stripSubscriptionsOnMerge: stripSubscriptions,
  );
  await server.start(
    host: host,
    port: port,
    cloudSchedulerInterval:
        intervalMin > 0 ? Duration(minutes: intervalMin) : null,
  );
  stdout.writeln(
    'Easy Ledger Sync Server v0.4.17 listening on http://$host:${server.port} (data: $dataDir, stripSubscriptions: $stripSubscriptions)',
  );

  ProcessSignal.sigint.watch().listen((_) async {
    stdout.writeln('Shutting down Easy Ledger Sync Server...');
    await server.close();
    exit(0);
  });
}
