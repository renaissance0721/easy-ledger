import 'package:material_ui/material_ui.dart';
import '../utils/formatters.dart';

/// Displays formatted decimal string money using tabular figures for crisp column alignment.
class MoneyText extends StatelessWidget {
  final String amount;
  final String currency;
  final int? digits;
  final String? customSymbol;
  final TextStyle? style;
  final bool showPlus;
  final bool showSymbol;
  final Color? color;
  final TextAlign? textAlign;
  final bool shrinkDecimals;

  const MoneyText(
    this.amount, {
    super.key,
    this.currency = 'CNY',
    this.digits,
    this.customSymbol,
    this.style,
    this.showPlus = false,
    this.showSymbol = true,
    this.color,
    this.textAlign,
    this.shrinkDecimals = false,
  });

  @override
  Widget build(BuildContext context) {
    final formatted = LedgerFormat.money(
      amount,
      currency: currency,
      digits: digits ?? LedgerFormat.defaultDigits(currency),
      customSymbol: customSymbol,
      showPlus: showPlus,
      showSymbol: showSymbol,
    );
    final baseStyle = (style ?? Theme.of(context).textTheme.bodyMedium ?? const TextStyle())
        .copyWith(
      color: color,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    if (!shrinkDecimals || !formatted.contains('.')) {
      return Text(
        formatted,
        style: baseStyle,
        textAlign: textAlign,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );
    }

    final idx = formatted.lastIndexOf('.');
    final mainPart = formatted.substring(0, idx);
    final decPart = formatted.substring(idx);
    final decSize = (baseStyle.fontSize ?? 16) * 0.72;

    return Text.rich(
      TextSpan(
        text: mainPart,
        style: baseStyle,
        children: [
          TextSpan(
            text: decPart,
            style: baseStyle.copyWith(
              fontSize: decSize,
              color: (baseStyle.color ?? Theme.of(context).colorScheme.onSurface)
                  .withValues(alpha: 0.72),
            ),
          ),
        ],
      ),
      textAlign: textAlign,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }
}
