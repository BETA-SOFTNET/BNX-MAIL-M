import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Full-featured Scientific Calculator keypad matching the Bit Tool SCI mode UI.
class ScientificCalculatorPad extends StatefulWidget {
  final ValueChanged<String> onDisplayChanged;
  final ValueChanged<double> onResultCommitted;

  const ScientificCalculatorPad({
    super.key,
    required this.onDisplayChanged,
    required this.onResultCommitted,
  });

  @override
  State<ScientificCalculatorPad> createState() =>
      _ScientificCalculatorPadState();
}

class _ScientificCalculatorPadState extends State<ScientificCalculatorPad> {
  String _expr = '0';
  bool _isDeg = true;
  bool _isFE = false;
  bool _isSecond = false;
  double _memory = 0.0;
  bool _hasMemory = false;
  bool _justEvaluated = false;

  void _updateDisplay(String next) {
    setState(() => _expr = next);
    widget.onDisplayChanged(next);
  }

  void _appendDigit(String d) {
    if (_expr == 'Error' || _justEvaluated) {
      _justEvaluated = false;
      _updateDisplay(d == '.' ? '0.' : d);
      return;
    }
    if (d == '.') {
      final lastSep = _expr.lastIndexOf(RegExp(r'[+\-*/×÷^(,]'));
      final seg = lastSep >= 0 ? _expr.substring(lastSep + 1) : _expr;
      if (seg.contains('.')) return;
      if (_expr == '0') {
        _updateDisplay('0.');
      } else if (lastSep == _expr.length - 1) {
        _updateDisplay('${_expr}0.');
      } else {
        _updateDisplay('$_expr.');
      }
      return;
    }
    if (_expr == '0') {
      _updateDisplay(d);
    } else {
      _updateDisplay('$_expr$d');
    }
  }

  void _appendToken(String token) {
    if (_expr == 'Error') {
      _expr = '0';
    }
    _justEvaluated = false;
    if (_expr == '0' && token != ')') {
      _updateDisplay(token);
    } else {
      _updateDisplay('$_expr$token');
    }
  }

  void _appendOp(String op) {
    if (_expr == 'Error') {
      _expr = '0';
    }
    _justEvaluated = false;
    if (_expr.isEmpty) {
      _updateDisplay('0$op');
      return;
    }
    final last = _expr[_expr.length - 1];
    if ('+-×÷^%'.contains(last) && op != '-') {
      _updateDisplay('${_expr.substring(0, _expr.length - 1)}$op');
    } else {
      _updateDisplay('$_expr$op');
    }
  }

  void _clear() {
    _justEvaluated = false;
    _updateDisplay('0');
  }

  void _backspace() {
    if (_expr == 'Error' || _expr.length <= 1) {
      _justEvaluated = false;
      _updateDisplay('0');
      return;
    }
    const funcTokens = [
      'asin(',
      'acos(',
      'atan(',
      'sin(',
      'cos(',
      'tan(',
      'sqrt(',
      'cbrt(',
      'abs(',
      'floor(',
      'ceil(',
      'log(',
      'ln(',
      'exp(',
    ];
    for (final t in funcTokens) {
      if (_expr.endsWith(t)) {
        final next = _expr.substring(0, _expr.length - t.length);
        _updateDisplay(next.isEmpty ? '0' : next);
        return;
      }
    }
    final next = _expr.substring(0, _expr.length - 1);
    _updateDisplay(next.isEmpty ? '0' : next);
  }

  void _toggleSign() {
    if (_expr == '0' || _expr == 'Error') return;
    final val = _tryEval(_expr);
    if (val != null) {
      _updateDisplay(_format(-val));
      _justEvaluated = true;
    } else if (_expr.startsWith('-')) {
      _updateDisplay(_expr.substring(1));
    } else {
      _updateDisplay('-$_expr');
    }
  }

  void _applyUnary(double Function(double x) fn) {
    final val = _tryEval(_expr);
    if (val == null) {
      _updateDisplay('Error');
      return;
    }
    try {
      final res = fn(val);
      if (res.isNaN || res.isInfinite) {
        _updateDisplay('Error');
        return;
      }
      _justEvaluated = true;
      _updateDisplay(_format(res));
      widget.onResultCommitted(res);
    } catch (_) {
      _updateDisplay('Error');
    }
  }

  void _evaluate() {
    final val = _tryEval(_expr);
    if (val == null || val.isNaN || val.isInfinite) {
      _updateDisplay('Error');
      return;
    }
    _justEvaluated = true;
    _updateDisplay(_format(val));
    widget.onResultCommitted(val);
  }

  double? _tryEval(String raw) {
    try {
      final normalized = raw
          .replaceAll('×', '*')
          .replaceAll('÷', '/')
          .replaceAll('mod', '%')
          .replaceAll(' ', '');
      return _SciExpressionParser(normalized, isDeg: _isDeg).parse();
    } catch (_) {
      return null;
    }
  }

  String _format(double v) {
    final n = v.abs() < 1e-12 ? 0.0 : v;
    if (_isFE) {
      return n.toStringAsExponential(4);
    }
    if ((n - n.roundToDouble()).abs() < 1e-9 && n.abs() < 1e15) {
      return n.round().toString();
    }
    return n.toStringAsFixed(8).replaceFirst(RegExp(r'\.?0+$'), '');
  }

  double _factorial(double x) {
    if (x < 0 || x > 170 || (x - x.roundToDouble()).abs() > 1e-9) {
      throw const FormatException('Invalid factorial');
    }
    final n = x.round();
    double res = 1;
    for (int i = 2; i <= n; i++) {
      res *= i;
    }
    return res;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const purple = Color(0xFF7C3AED);
    const greenOp = Color(0xFF16A34A);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Top Utility Row: DEG | F-E | MC MR M+ M- MS
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              _topTextBtn(
                _isDeg ? 'DEG' : 'RAD',
                isDark,
                active: true,
                onTap: () => setState(() => _isDeg = !_isDeg),
              ),
              const SizedBox(width: 6),
              _topTextBtn(
                'F-E',
                isDark,
                active: _isFE,
                onTap: () {
                  setState(() => _isFE = !_isFE);
                  final v = _tryEval(_expr);
                  if (v != null) _updateDisplay(_format(v));
                },
              ),
              const SizedBox(width: 14),
              _topTextBtn(
                'MC',
                isDark,
                enabled: _hasMemory,
                onTap: () => setState(() {
                  _memory = 0;
                  _hasMemory = false;
                }),
              ),
              _topTextBtn(
                'MR',
                isDark,
                enabled: _hasMemory,
                onTap: () {
                  _justEvaluated = true;
                  _updateDisplay(_format(_memory));
                },
              ),
              _topTextBtn(
                'M+',
                isDark,
                onTap: () {
                  final v = _tryEval(_expr);
                  if (v != null) {
                    setState(() {
                      _memory += v;
                      _hasMemory = true;
                    });
                  }
                },
              ),
              _topTextBtn(
                'M-',
                isDark,
                onTap: () {
                  final v = _tryEval(_expr);
                  if (v != null) {
                    setState(() {
                      _memory -= v;
                      _hasMemory = true;
                    });
                  }
                },
              ),
              _topTextBtn(
                'MS',
                isDark,
                onTap: () {
                  final v = _tryEval(_expr);
                  if (v != null) {
                    setState(() {
                      _memory = v;
                      _hasMemory = true;
                    });
                  }
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),

        // Trigonometry & Function Dropdown Pills
        Row(
          children: [
            _buildDropdownChip(
              isDark: isDark,
              icon: Icons.change_history_rounded,
              label: 'Trigonometry',
              items: const ['sin', 'cos', 'tan', 'asin', 'acos', 'atan'],
              onSelected: (fn) => _appendToken('$fn('),
            ),
            const SizedBox(width: 8),
            _buildDropdownChip(
              isDark: isDark,
              icon: Icons.functions_rounded,
              label: 'Function',
              items: const ['|x|', '⌊x⌋', '⌈x⌉', 'rand', '10^x', '2^x'],
              onSelected: (fn) {
                switch (fn) {
                  case '|x|':
                    _applyUnary((x) => x.abs());
                    break;
                  case '⌊x⌋':
                    _applyUnary((x) => x.floorToDouble());
                    break;
                  case '⌈x⌉':
                    _applyUnary((x) => x.ceilToDouble());
                    break;
                  case 'rand':
                    _justEvaluated = true;
                    _updateDisplay(_format(math.Random().nextDouble()));
                    break;
                  case '10^x':
                    _applyUnary((x) => math.pow(10, x).toDouble());
                    break;
                  case '2^x':
                    _applyUnary((x) => math.pow(2, x).toDouble());
                    break;
                }
              },
            ),
          ],
        ),
        const SizedBox(height: 10),

        // 5x7 Scientific Keypad
        _row([
          _key(
            '2ⁿᵈ',
            isDark,
            textColor: _isSecond ? purple : null,
            bgColor: _isSecond
                ? purple.withValues(alpha: 0.12)
                : null,
            onTap: () => setState(() => _isSecond = !_isSecond),
          ),
          _key('π', isDark, onTap: () => _appendToken('π')),
          _key('e', isDark, onTap: () => _appendToken('e')),
          _key(
            'C',
            isDark,
            textColor: const Color(0xFFEF4444),
            onTap: _clear,
          ),
          _iconKey(
            Icons.backspace_outlined,
            isDark,
            onTap: _backspace,
          ),
        ]),
        const SizedBox(height: 6),
        _row([
          _key(
            _isSecond ? 'x³' : 'x²',
            isDark,
            onTap: () => _applyUnary(
              (x) => _isSecond ? x * x * x : x * x,
            ),
          ),
          _key(
            '1/x',
            isDark,
            onTap: () => _applyUnary((x) {
              if (x == 0) throw const FormatException('Div0');
              return 1.0 / x;
            }),
          ),
          _key('|x|', isDark, onTap: () => _applyUnary((x) => x.abs())),
          _key('exp', isDark, onTap: () => _appendToken('exp(')),
          _key('mod', isDark, onTap: () => _appendOp('mod')),
        ]),
        const SizedBox(height: 6),
        _row([
          _key(
            _isSecond ? '³√x' : '²√x',
            isDark,
            onTap: () => _applyUnary((x) {
              if (!_isSecond && x < 0) throw const FormatException('Sqrt');
              return _isSecond
                  ? (x < 0
                        ? -math.pow(-x, 1 / 3).toDouble()
                        : math.pow(x, 1 / 3).toDouble())
                  : math.sqrt(x);
            }),
          ),
          _key('(', isDark, onTap: () => _appendToken('(')),
          _key(')', isDark, onTap: () => _appendToken(')')),
          _key('n!', isDark, onTap: () => _applyUnary(_factorial)),
          _key(
            '÷',
            isDark,
            textColor: greenOp,
            bgColor: isDark
                ? greenOp.withValues(alpha: 0.16)
                : const Color(0xFFECFDF5),
            onTap: () => _appendOp('÷'),
          ),
        ]),
        const SizedBox(height: 6),
        _row([
          _key(
            _isSecond ? 'ʸ√x' : 'xʸ',
            isDark,
            onTap: () => _appendOp(_isSecond ? '^(1/' : '^'),
          ),
          _key('7', isDark, bold: true, onTap: () => _appendDigit('7')),
          _key('8', isDark, bold: true, onTap: () => _appendDigit('8')),
          _key('9', isDark, bold: true, onTap: () => _appendDigit('9')),
          _key(
            '×',
            isDark,
            textColor: greenOp,
            bgColor: isDark
                ? greenOp.withValues(alpha: 0.16)
                : const Color(0xFFECFDF5),
            onTap: () => _appendOp('×'),
          ),
        ]),
        const SizedBox(height: 6),
        _row([
          _key(
            _isSecond ? '2ˣ' : '10ˣ',
            isDark,
            onTap: () => _applyUnary(
              (x) => math.pow(_isSecond ? 2 : 10, x).toDouble(),
            ),
          ),
          _key('4', isDark, bold: true, onTap: () => _appendDigit('4')),
          _key('5', isDark, bold: true, onTap: () => _appendDigit('5')),
          _key('6', isDark, bold: true, onTap: () => _appendDigit('6')),
          _key(
            '-',
            isDark,
            textColor: greenOp,
            bgColor: isDark
                ? greenOp.withValues(alpha: 0.16)
                : const Color(0xFFECFDF5),
            onTap: () => _appendOp('-'),
          ),
        ]),
        const SizedBox(height: 6),
        _row([
          _key('log', isDark, onTap: () => _appendToken('log(')),
          _key('1', isDark, bold: true, onTap: () => _appendDigit('1')),
          _key('2', isDark, bold: true, onTap: () => _appendDigit('2')),
          _key('3', isDark, bold: true, onTap: () => _appendDigit('3')),
          _key(
            '+',
            isDark,
            textColor: greenOp,
            bgColor: isDark
                ? greenOp.withValues(alpha: 0.16)
                : const Color(0xFFECFDF5),
            onTap: () => _appendOp('+'),
          ),
        ]),
        const SizedBox(height: 6),
        _row([
          _key('ln', isDark, onTap: () => _appendToken('ln(')),
          _key('+/-', isDark, onTap: _toggleSign),
          _key('0', isDark, bold: true, onTap: () => _appendDigit('0')),
          _key('.', isDark, bold: true, onTap: () => _appendDigit('.')),
          _key(
            '=',
            isDark,
            textColor: Colors.white,
            bgColor: purple,
            bold: true,
            onTap: _evaluate,
          ),
        ]),
      ],
    );
  }

  Widget _topTextBtn(
    String label,
    bool isDark, {
    bool active = false,
    bool enabled = true,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: enabled ? onTap : null,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: active ? FontWeight.w800 : FontWeight.w600,
            color: !enabled
                ? (isDark ? const Color(0xFF475569) : const Color(0xFFCBD5E1))
                : (isDark ? const Color(0xFFE2E8F0) : const Color(0xFF0F172A)),
          ),
        ),
      ),
    );
  }

  Widget _buildDropdownChip({
    required bool isDark,
    required IconData icon,
    required String label,
    required List<String> items,
    required ValueChanged<String> onSelected,
  }) {
    return PopupMenuButton<String>(
      onSelected: onSelected,
      itemBuilder: (context) => items
          .map((item) => PopupMenuItem<String>(value: item, child: Text(item)))
          .toList(),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF0F172A) : Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 14,
              color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569),
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white : const Color(0xFF0F172A),
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 16,
              color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(List<Widget> children) {
    return Row(
      children: [
        for (int i = 0; i < children.length; i++) ...[
          if (i > 0) const SizedBox(width: 6),
          Expanded(child: children[i]),
        ],
      ],
    );
  }

  Widget _key(
    String label,
    bool isDark, {
    Color? textColor,
    Color? bgColor,
    bool bold = false,
    required VoidCallback onTap,
  }) {
    final isMobile = MediaQuery.of(context).size.width < 880;
    final bg = bgColor ?? (isDark ? const Color(0xFF0F172A) : Colors.white);
    return Material(
      color: bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(isMobile ? 8 : 10),
        side: bgColor == null
            ? BorderSide(
                color: isDark
                    ? const Color(0xFF334155)
                    : const Color(0xFFE2E8F0),
              )
            : BorderSide.none,
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          height: isMobile ? 35 : 44,
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              fontSize: isMobile ? (bold ? 14 : 11.5) : (bold ? 16 : 13),
              fontWeight: bold ? FontWeight.w700 : FontWeight.w600,
              color:
                  textColor ??
                  (isDark ? Colors.white : const Color(0xFF0F172A)),
            ),
          ),
        ),
      ),
    );
  }

  Widget _iconKey(
    IconData icon,
    bool isDark, {
    required VoidCallback onTap,
  }) {
    final isMobile = MediaQuery.of(context).size.width < 880;
    return Material(
      color: isDark ? const Color(0xFF0F172A) : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(isMobile ? 8 : 10),
        side: BorderSide(
          color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          height: isMobile ? 35 : 44,
          alignment: Alignment.center,
          child: Icon(
            icon,
            size: isMobile ? 16 : 18,
            color: isDark ? Colors.white : const Color(0xFF0F172A),
          ),
        ),
      ),
    );
  }
}

class _SciExpressionParser {
  final String _input;
  final bool isDeg;
  int _pos = 0;

  _SciExpressionParser(this._input, {required this.isDeg});

  double parse() {
    if (_input.isEmpty) throw const FormatException('Empty');
    final v = _parseExpr();
    if (_pos < _input.length) throw const FormatException('Trailing');
    return v;
  }

  double _parseExpr() {
    var left = _parseTerm();
    while (_pos < _input.length) {
      final ch = _input[_pos];
      if (ch == '+') {
        _pos++;
        left += _parseTerm();
      } else if (ch == '-') {
        _pos++;
        left -= _parseTerm();
      } else {
        break;
      }
    }
    return left;
  }

  double _parseTerm() {
    var left = _parseFactor();
    while (_pos < _input.length) {
      final ch = _input[_pos];
      if (ch == '*') {
        _pos++;
        left *= _parseFactor();
      } else if (ch == '/') {
        _pos++;
        final r = _parseFactor();
        if (r == 0) throw const FormatException('Div0');
        left /= r;
      } else if (ch == '%') {
        _pos++;
        final r = _parseFactor();
        if (r == 0) throw const FormatException('Mod0');
        left %= r;
      } else if (ch == '(' || ch == 'π' || RegExp(r'[a-zA-Z]').hasMatch(ch)) {
        left *= _parseFactor();
      } else {
        break;
      }
    }
    return left;
  }

  double _parseFactor() {
    if (_pos < _input.length) {
      if (_input[_pos] == '+') {
        _pos++;
        return _parseFactor();
      }
      if (_input[_pos] == '-') {
        _pos++;
        return -_parseFactor();
      }
    }
    return _parsePower();
  }

  double _parsePower() {
    final base = _parsePrimary();
    if (_pos < _input.length && _input[_pos] == '^') {
      _pos++;
      return math.pow(base, _parseFactor()).toDouble();
    }
    return base;
  }

  double _parsePrimary() {
    if (_pos >= _input.length) throw const FormatException('End');
    if (_input[_pos] == '(') {
      _pos++;
      final val = _parseExpr();
      if (_pos < _input.length && _input[_pos] == ')') _pos++;
      return val;
    }
    if (_input[_pos] == 'π') {
      _pos++;
      return math.pi;
    }
    if (RegExp(r'[a-zA-Z]').hasMatch(_input[_pos])) {
      final start = _pos;
      while (_pos < _input.length &&
          RegExp(r'[a-zA-Z]').hasMatch(_input[_pos])) {
        _pos++;
      }
      final name = _input.substring(start, _pos);
      if (name == 'e') return math.e;
      if (_pos < _input.length && _input[_pos] == '(') {
        _pos++;
        final arg = _parseExpr();
        if (_pos < _input.length && _input[_pos] == ')') _pos++;
        final rad = isDeg ? arg * math.pi / 180.0 : arg;
        switch (name) {
          case 'sin':
            return math.sin(rad);
          case 'cos':
            return math.cos(rad);
          case 'tan':
            return math.tan(rad);
          case 'asin':
            final r1 = math.asin(arg);
            return isDeg ? r1 * 180.0 / math.pi : r1;
          case 'acos':
            final r2 = math.acos(arg);
            return isDeg ? r2 * 180.0 / math.pi : r2;
          case 'atan':
            final r3 = math.atan(arg);
            return isDeg ? r3 * 180.0 / math.pi : r3;
          case 'log':
            if (arg <= 0) throw const FormatException('log');
            return math.log(arg) / math.ln10;
          case 'ln':
            if (arg <= 0) throw const FormatException('ln');
            return math.log(arg);
          case 'exp':
            return math.exp(arg);
          case 'sqrt':
            if (arg < 0) throw const FormatException('sqrt');
            return math.sqrt(arg);
          case 'cbrt':
            return arg < 0
                ? -math.pow(-arg, 1 / 3).toDouble()
                : math.pow(arg, 1 / 3).toDouble();
          case 'abs':
            return arg.abs();
          case 'floor':
            return arg.floorToDouble();
          case 'ceil':
            return arg.ceilToDouble();
          default:
            throw FormatException('Unknown $name');
        }
      }
      throw FormatException('Expected ( after $name');
    }

    final start = _pos;
    bool hasDot = false;
    while (_pos < _input.length) {
      final ch = _input[_pos];
      if (ch.codeUnitAt(0) >= 48 && ch.codeUnitAt(0) <= 57) {
        _pos++;
      } else if (ch == '.' && !hasDot) {
        hasDot = true;
        _pos++;
      } else if ((ch == 'e' || ch == 'E') && _pos > start) {
        _pos++;
        if (_pos < _input.length &&
            (_input[_pos] == '+' || _input[_pos] == '-')) {
          _pos++;
        }
      } else {
        break;
      }
    }
    if (_pos == start) throw const FormatException('Num');
    return double.parse(_input.substring(start, _pos));
  }
}
