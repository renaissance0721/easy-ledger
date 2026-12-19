import 'package:material_ui/material_ui.dart';

/// Semantic colors extending Material 3 ColorScheme for financial clarity.
@immutable
class LedgerColors extends ThemeExtension<LedgerColors> {
  final Color income;
  final Color incomeContainer;
  final Color expense;
  final Color expenseContainer;
  final Color prepaid;
  final Color prepaidContainer;
  final Color refund;
  final Color refundContainer;
  final Color warning;
  final Color warningContainer;
  final Color surfaceSubtle;
  final Color borderSubtle;
  final Color textSecondary;

  const LedgerColors({
    required this.income,
    required this.incomeContainer,
    required this.expense,
    required this.expenseContainer,
    required this.prepaid,
    required this.prepaidContainer,
    required this.refund,
    required this.refundContainer,
    required this.warning,
    required this.warningContainer,
    required this.surfaceSubtle,
    required this.borderSubtle,
    required this.textSecondary,
  });

  static const light = LedgerColors(
    income: Color(0xFF059669),
    incomeContainer: Color(0xFFECFDF5),
    expense: Color(0xFFDC2626),
    expenseContainer: Color(0xFFFEF2F2),
    prepaid: Color(0xFF4F46E5),
    prepaidContainer: Color(0xFFEEF2FF),
    refund: Color(0xFF0284C7),
    refundContainer: Color(0xFFF0F9FF),
    warning: Color(0xFFD97706),
    warningContainer: Color(0xFFFFFBEB),
    surfaceSubtle: Color(0xFFF8FAFC),
    borderSubtle: Color(0xFFE2E8F0),
    textSecondary: Color(0xFF64748B),
  );

  static const dark = LedgerColors(
    income: Color(0xFF34D399),
    incomeContainer: Color(0xFF064E3B),
    expense: Color(0xFFF87171),
    expenseContainer: Color(0xFF450A0A),
    prepaid: Color(0xFF818CF8),
    prepaidContainer: Color(0xFF1E1B4B),
    refund: Color(0xFF38BDF8),
    refundContainer: Color(0xFF0C4A6E),
    warning: Color(0xFFFBBF24),
    warningContainer: Color(0xFF451A03),
    surfaceSubtle: Color(0xFF161B22),
    borderSubtle: Color(0xFF28303D),
    textSecondary: Color(0xFF94A3B8),
  );

  @override
  LedgerColors copyWith({
    Color? income,
    Color? incomeContainer,
    Color? expense,
    Color? expenseContainer,
    Color? prepaid,
    Color? prepaidContainer,
    Color? refund,
    Color? refundContainer,
    Color? warning,
    Color? warningContainer,
    Color? surfaceSubtle,
    Color? borderSubtle,
    Color? textSecondary,
  }) {
    return LedgerColors(
      income: income ?? this.income,
      incomeContainer: incomeContainer ?? this.incomeContainer,
      expense: expense ?? this.expense,
      expenseContainer: expenseContainer ?? this.expenseContainer,
      prepaid: prepaid ?? this.prepaid,
      prepaidContainer: prepaidContainer ?? this.prepaidContainer,
      refund: refund ?? this.refund,
      refundContainer: refundContainer ?? this.refundContainer,
      warning: warning ?? this.warning,
      warningContainer: warningContainer ?? this.warningContainer,
      surfaceSubtle: surfaceSubtle ?? this.surfaceSubtle,
      borderSubtle: borderSubtle ?? this.borderSubtle,
      textSecondary: textSecondary ?? this.textSecondary,
    );
  }

  @override
  LedgerColors lerp(ThemeExtension<LedgerColors>? other, double t) {
    if (other is! LedgerColors) return this;
    return LedgerColors(
      income: Color.lerp(income, other.income, t)!,
      incomeContainer: Color.lerp(incomeContainer, other.incomeContainer, t)!,
      expense: Color.lerp(expense, other.expense, t)!,
      expenseContainer: Color.lerp(expenseContainer, other.expenseContainer, t)!,
      prepaid: Color.lerp(prepaid, other.prepaid, t)!,
      prepaidContainer: Color.lerp(prepaidContainer, other.prepaidContainer, t)!,
      refund: Color.lerp(refund, other.refund, t)!,
      refundContainer: Color.lerp(refundContainer, other.refundContainer, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      warningContainer: Color.lerp(warningContainer, other.warningContainer, t)!,
      surfaceSubtle: Color.lerp(surfaceSubtle, other.surfaceSubtle, t)!,
      borderSubtle: Color.lerp(borderSubtle, other.borderSubtle, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
    );
  }
}

extension LedgerThemeX on BuildContext {
  LedgerColors get ledgerColors =>
      Theme.of(this).extension<LedgerColors>() ?? LedgerColors.light;
}

class AppTheme {
  static const _brandLight = Color(0xFF0F766E);
  static const _brandDark = Color(0xFF2DD4BF);

  static ThemeData light({String? fontFamily}) {
    final scheme = ColorScheme.fromSeed(
      seedColor: _brandLight,
      brightness: Brightness.light,
      primary: _brandLight,
      surface: Colors.white,
    );
    return _buildTheme(
      scheme: scheme,
      scaffoldBg: const Color(0xFFF4F6F8),
      cardBg: Colors.white,
      ext: LedgerColors.light,
      fontFamily: fontFamily,
    );
  }

  static ThemeData dark({String? fontFamily}) {
    final scheme = ColorScheme.fromSeed(
      seedColor: _brandDark,
      brightness: Brightness.dark,
      primary: _brandDark,
      surface: const Color(0xFF131820),
    );
    return _buildTheme(
      scheme: scheme,
      scaffoldBg: const Color(0xFF0B0F14),
      cardBg: const Color(0xFF131820),
      ext: LedgerColors.dark,
      fontFamily: fontFamily,
    );
  }

  static ThemeData _buildTheme({
    required ColorScheme scheme,
    required Color scaffoldBg,
    required Color cardBg,
    required LedgerColors ext,
    String? fontFamily,
  }) {
    final isDark = scheme.brightness == Brightness.dark;
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      fontFamily: fontFamily,
      scaffoldBackgroundColor: scaffoldBg,
      extensions: [ext],
      appBarTheme: AppBarTheme(
        backgroundColor: scaffoldBg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0.5,
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontFamily: fontFamily,
          fontSize: 19,
          fontWeight: FontWeight.w700,
          color: scheme.onSurface,
          letterSpacing: -0.2,
        ),
      ),
      cardTheme: CardThemeData(
        color: cardBg,
        elevation: 0,
        margin: EdgeInsets.zero,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: ext.borderSubtle, width: 1),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: ext.borderSubtle,
        thickness: 1,
        space: 1,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: isDark ? const Color(0xFF1A222D) : const Color(0xFFF8FAFC),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: ext.borderSubtle),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: ext.borderSubtle),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: scheme.primary, width: 1.6),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: ext.expense),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          textStyle: TextStyle(
            fontFamily: fontFamily,
            fontWeight: FontWeight.w600,
            fontSize: 14,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          side: BorderSide(color: ext.borderSubtle),
          textStyle: TextStyle(
            fontFamily: fontFamily,
            fontWeight: FontWeight.w600,
            fontSize: 13.5,
          ),
        ),
      ),
      chipTheme: ChipThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        side: BorderSide(color: ext.borderSubtle),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: cardBg,
        surfaceTintColor: Colors.transparent,
        indicatorColor: scheme.primary.withValues(alpha: isDark ? 0.22 : 0.13),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontFamily: fontFamily,
            fontSize: 11.5,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? scheme.primary : ext.textSecondary,
          );
        }),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: cardBg,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }
}
