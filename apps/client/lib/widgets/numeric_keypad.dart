import 'package:material_ui/material_ui.dart';
import '../theme/app_theme.dart';

/// Exact minor-unit integer calculator engine for the bottom Android keypad.
/// Supports decimal digits (0..8), backspace, +, -, = without floating-point errors.
class KeypadCalculator {
  final int digits;
  String _expression = '';
  bool _replaceOnNextDigit = false;

  KeypadCalculator({
    this.digits = 2,
    String initial = '',
    bool replaceOnNextDigit = false,
  }) {
    _expression = initial;
    _replaceOnNextDigit = replaceOnNextDigit && initial.trim().isNotEmpty;
  }

  String get expression => _expression;
  bool get hasOperator =>
      _expression.contains('+') ||
      (_expression.length > 1 && _expression.substring(1).contains('-'));

  void setAmount(String val, {bool replaceOnNextDigit = false}) {
    _expression = val.trim();
    _replaceOnNextDigit = replaceOnNextDigit && _expression.isNotEmpty;
  }

  void inputDigit(String d) {
    if (_replaceOnNextDigit) {
      _expression = '';
      _replaceOnNextDigit = false;
    }
    final seg = _currentSegment();
    if (seg.contains('.')) {
      final decLen = seg.split('.').last.length;
      if (decLen >= digits) return;
    } else if (seg.length >= 12) {
      return;
    }
    if (seg == '0') {
      _expression = _expression.substring(0, _expression.length - 1) + d;
    } else {
      _expression += d;
    }
  }

  void inputDot() {
    if (digits == 0) return;
    if (_replaceOnNextDigit) {
      _expression = '0.';
      _replaceOnNextDigit = false;
      return;
    }
    final seg = _currentSegment();
    if (seg.contains('.')) return;
    if (seg.isEmpty) {
      _expression += '0.';
    } else {
      _expression += '.';
    }
  }

  void inputOperator(String op) {
    _replaceOnNextDigit = false;
    if (_expression.isEmpty) return;
    final last = _expression[_expression.length - 1];
    if (last == '+' || last == '-') {
      _expression = _expression.substring(0, _expression.length - 1) + op;
      return;
    }
    if (last == '.') {
      _expression = _expression.substring(0, _expression.length - 1);
    }
    if (hasOperator) {
      evaluate();
    }
    if (_expression.isNotEmpty) {
      _expression += op;
    }
  }

  void backspace() {
    _replaceOnNextDigit = false;
    if (_expression.isEmpty) return;
    _expression = _expression.substring(0, _expression.length - 1);
  }

  void clear() {
    _replaceOnNextDigit = false;
    _expression = '';
  }

  /// Evaluates `a + b` or `a - b` in exact BigInt minor units and writes back the result.
  String evaluate() {
    if (_expression.isEmpty) return '';
    final cleaned = _expression.endsWith('+') ||
            _expression.endsWith('-') ||
            _expression.endsWith('.')
        ? _expression.substring(0, _expression.length - 1)
        : _expression;
    if (cleaned.isEmpty) {
      _expression = '';
      return '';
    }
    final tokens = <String>[];
    final buf = StringBuffer();
    for (int i = 0; i < cleaned.length; i++) {
      final ch = cleaned[i];
      if ((ch == '+' || ch == '-') && i > 0) {
        tokens.add(buf.toString());
        tokens.add(ch);
        buf.clear();
      } else {
        buf.write(ch);
      }
    }
    if (buf.isNotEmpty) tokens.add(buf.toString());

    BigInt total = _toMinor(tokens.first);
    for (int i = 1; i + 1 < tokens.length; i += 2) {
      final op = tokens[i];
      final rhs = _toMinor(tokens[i + 1]);
      total = op == '+' ? total + rhs : total - rhs;
    }
    if (total < BigInt.zero) total = BigInt.zero;
    _expression = _fromMinor(total);
    return _expression;
  }

  String _currentSegment() {
    if (_expression.isEmpty) return '';
    int idx = -1;
    for (int i = _expression.length - 1; i >= 1; i--) {
      if (_expression[i] == '+' || _expression[i] == '-') {
        idx = i;
        break;
      }
    }
    return idx == -1 ? _expression : _expression.substring(idx + 1);
  }

  BigInt _toMinor(String raw) {
    final s = raw.trim();
    if (s.isEmpty) return BigInt.zero;
    final neg = s.startsWith('-');
    final u = neg ? s.substring(1) : s;
    final parts = u.split('.');
    final intVal = BigInt.tryParse(parts[0].isEmpty ? '0' : parts[0]) ?? BigInt.zero;
    final factor = BigInt.from(10).pow(digits);
    BigInt decVal = BigInt.zero;
    if (digits > 0 && parts.length > 1) {
      final padded = parts[1].length >= digits
          ? parts[1].substring(0, digits)
          : parts[1].padRight(digits, '0');
      decVal = BigInt.tryParse(padded) ?? BigInt.zero;
    }
    final res = intVal * factor + decVal;
    return neg ? -res : res;
  }

  String _fromMinor(BigInt minor) {
    if (digits == 0) return minor.toString();
    final factor = BigInt.from(10).pow(digits);
    final whole = minor ~/ factor;
    final frac = (minor % factor).toString().padLeft(digits, '0');
    final trimmedFrac = frac.replaceFirst(RegExp(r'0+$'), '');
    return trimmedFrac.isEmpty ? whole.toString() : '$whole.$trimmedFrac';
  }
}

/// Custom bottom numeric keypad for Android / narrow screens.
class BottomNumericKeypad extends StatelessWidget {
  final KeypadCalculator calculator;
  final String submitLabel;
  final bool busy;
  final VoidCallback onChanged;
  final VoidCallback onSubmit;

  const BottomNumericKeypad({
    super.key,
    required this.calculator,
    required this.submitLabel,
    required this.busy,
    required this.onChanged,
    required this.onSubmit,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lc = context.ledgerColors;
    final cardBg = Theme.of(context).cardTheme.color ?? cs.surface;

    return Container(
      color: cardBg,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _row([
                _key('7', () {
                  calculator.inputDigit('7');
                  onChanged();
                }),
                _key('8', () {
                  calculator.inputDigit('8');
                  onChanged();
                }),
                _key('9', () {
                  calculator.inputDigit('9');
                  onChanged();
                }),
                _iconKey(
                  Icons.backspace_outlined,
                  () {
                    calculator.backspace();
                    onChanged();
                  },
                  onLongPress: () {
                    calculator.clear();
                    onChanged();
                  },
                ),
              ]),
              const SizedBox(height: 6),
              _row([
                _key('4', () {
                  calculator.inputDigit('4');
                  onChanged();
                }),
                _key('5', () {
                  calculator.inputDigit('5');
                  onChanged();
                }),
                _key('6', () {
                  calculator.inputDigit('6');
                  onChanged();
                }),
                _opKey('+', lc, () {
                  calculator.inputOperator('+');
                  onChanged();
                }),
              ]),
              const SizedBox(height: 6),
              _row([
                _key('1', () {
                  calculator.inputDigit('1');
                  onChanged();
                }),
                _key('2', () {
                  calculator.inputDigit('2');
                  onChanged();
                }),
                _key('3', () {
                  calculator.inputDigit('3');
                  onChanged();
                }),
                _opKey('-', lc, () {
                  calculator.inputOperator('-');
                  onChanged();
                }),
              ]),
              const SizedBox(height: 6),
              _row([
                _key(
                  '.',
                  calculator.digits > 0
                      ? () {
                          calculator.inputDot();
                          onChanged();
                        }
                      : null,
                ),
                _key('0', () {
                  calculator.inputDigit('0');
                  onChanged();
                }),
                _opKey('=', lc, () {
                  calculator.evaluate();
                  onChanged();
                }),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: SizedBox(
                      height: 46,
                      child: FilledButton(
                        onPressed: busy
                            ? null
                            : () {
                                if (calculator.hasOperator) {
                                  calculator.evaluate();
                                  onChanged();
                                } else {
                                  onSubmit();
                                }
                              },
                        style: FilledButton.styleFrom(
                          padding: EdgeInsets.zero,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(11),
                          ),
                        ),
                        child: busy
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : Text(
                                calculator.hasOperator ? '=' : submitLabel,
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                      ),
                    ),
                  ),
                ),
              ]),
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(List<Widget> children) => Row(children: children);

  Widget _key(String text, VoidCallback? onTap) {
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: Builder(
          builder: (context) {
            final lc = context.ledgerColors;
            return Material(
              color: lc.surfaceSubtle,
              borderRadius: BorderRadius.circular(11),
              child: InkWell(
                onTap: onTap,
                borderRadius: BorderRadius.circular(11),
                child: SizedBox(
                  height: 46,
                  child: Center(
                    child: Text(
                      text,
                      style: TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w700,
                        color: onTap == null
                            ? lc.textSecondary.withValues(alpha: 0.35)
                            : null,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _opKey(String text, LedgerColors lc, VoidCallback onTap) {
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: Material(
          color: lc.borderSubtle.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(11),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(11),
            child: SizedBox(
              height: 46,
              child: Center(
                child: Text(
                  text,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _iconKey(
    IconData icon,
    VoidCallback onTap, {
    VoidCallback? onLongPress,
  }) {
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: Builder(
          builder: (context) {
            final lc = context.ledgerColors;
            return Material(
              color: lc.borderSubtle.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(11),
              child: InkWell(
                onTap: onTap,
                onLongPress: onLongPress,
                borderRadius: BorderRadius.circular(11),
                child: SizedBox(
                  height: 46,
                  child: Center(child: Icon(icon, size: 20)),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
