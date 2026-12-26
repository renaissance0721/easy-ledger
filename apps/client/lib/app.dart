import 'dart:ui' show PointerDeviceKind;
import 'package:material_ui/material_ui.dart';
import 'pages/adaptive_shell.dart';
import 'state/ledger_controller.dart';
import 'theme/app_theme.dart';

/// Enables mouse-drag scrolling on Windows desktop (in addition to touch/trackpad/stylus)
/// so horizontal chip bars, filter strips, and action bars drag smoothly everywhere.
class AppScrollBehavior extends MaterialScrollBehavior {
  const AppScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const {
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        PointerDeviceKind.stylus,
        PointerDeviceKind.invertedStylus,
        PointerDeviceKind.trackpad,
      };
}

class EasyLedgerApp extends StatelessWidget {
  final LedgerController controller;
  final Future<void> Function() onSwitchToLocalFile;
  final AppRoute initialRoute;
  final String? fontFamily;

  const EasyLedgerApp({
    super.key,
    required this.controller,
    required this.onSwitchToLocalFile,
    this.initialRoute = AppRoute.dashboard,
    this.fontFamily,
  });

  @override
  Widget build(BuildContext context) {
    return LedgerScope(
      controller: controller,
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          return MaterialApp(
            title: 'Easy Ledger',
            debugShowCheckedModeBanner: false,
            scrollBehavior: const AppScrollBehavior(),
            theme: AppTheme.light(fontFamily: fontFamily),
            darkTheme: AppTheme.dark(fontFamily: fontFamily),
            themeMode: controller.themeMode,
            locale: const Locale('zh', 'CN'),
            supportedLocales: const [
              Locale('zh', 'CN'),
              Locale('en', 'US'),
            ],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: AdaptiveShell(
              onSwitchToLocalFile: onSwitchToLocalFile,
              initialRoute: initialRoute,
            ),
          );
        },
      ),
    );
  }
}
