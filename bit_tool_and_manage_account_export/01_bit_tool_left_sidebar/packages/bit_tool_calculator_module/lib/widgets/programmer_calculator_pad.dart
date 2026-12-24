import 'package:flutter/material.dart';

enum ProgBase { hex, dec, oct, bin }

enum ProgWordSize { qword, dword, word, byte }

/// Full-featured Programmer Calculator pad matching the Bit Tool PROG mode UI.
class ProgrammerCalculatorPad extends StatefulWidget {
  final ValueChanged<String> onDisplayChanged;
  final ValueChanged<double> onResultCommitted;

  const ProgrammerCalculatorPad({
    super.key,
    required this.onDisplayChanged,
    required this.onResultCommitted,
  });

  @override
  State<ProgrammerCalculatorPad> createState() =>
      _ProgrammerCalculatorPadState();
}

class _ProgrammerCalculatorPadState extends State<ProgrammerCalculatorPad> {
  ProgBase _base = ProgBase.dec;
  ProgWordSize _wordSize = ProgWordSize.qword;
  int _currentVal = 0;
  int? _storedVal;
  String? _pendingOp;
  bool _freshEntry = true;

  int get _bitMask {
    switch (_wordSize) {
      case ProgWordSize.byte:
        return 0xFF;
      case ProgWordSize.word:
        return 0xFFFF;
      case ProgWordSize.dword:
        return 0xFFFFFFFF;
      case ProgWordSize.qword:
        return -1; // all 64 bits on Dart VM / Web
    }
  }

  int _applyMask(int v) {
    if (_wordSize == ProgWordSize.qword) return v;
    return v & _bitMask;
  }

  String get _wordLabel {
    switch (_wordSize) {
      case ProgWordSize.qword:
        return 'QWORD';
      case ProgWordSize.dword:
        return 'DWORD';
      case ProgWordSize.word:
        return 'WORD';
      case ProgWordSize.byte:
        return 'BYTE';
    }
  }

  int get _radix {
    switch (_base) {
      case ProgBase.hex:
        return 16;
      case ProgBase.dec:
        return 10;
      case ProgBase.oct:
        return 8;
      case ProgBase.bin:
        return 2;
    }
  }

  bool _isDigitEnabled(String ch) {
    final upper = ch.toUpperCase();
    final val = int.tryParse(upper, radix: 16);
    if (val == null) return false;
    return val < _radix;
  }

  String _formatInBase(int v, ProgBase base) {
    final masked = _applyMask(v);
    switch (base) {
      case ProgBase.hex:
        return masked.toRadixString(16).toUpperCase();
      case ProgBase.dec:
        return masked.toString();
      case ProgBase.oct:
        return masked.toRadixString(8);
      case ProgBase.bin:
        final raw = masked.toRadixString(2);
        final padLen = ((raw.length + 7) ~/ 8) * 8;
        final padded = raw.padLeft(padLen < 8 ? 8 : padLen, '0');
        final chunks = <String>[];
        for (int i = 0; i < padded.length; i += 4) {
          chunks.add(padded.substring(i, i + 4));
        }
        return chunks.join(' ');
    }
  }

  void _syncDisplay() {
    widget.onDisplayChanged(_formatInBase(_currentVal, _base));
  }

  void _onDigitTap(String digit) {
    if (!_isDigitEnabled(digit)) return;
    final d = int.parse(digit, radix: _radix);
    setState(() {
      if (_freshEntry) {
        _currentVal = _applyMask(d);
        _freshEntry = false;
      } else {
        _currentVal = _applyMask((_currentVal * _radix) + d);
      }
    });
    _syncDisplay();
  }

  void _onBackspace() {
    setState(() {
      if (_freshEntry) {
        _currentVal = 0;
      } else {
        _currentVal = _applyMask(_currentVal ~/ _radix);
      }
    });
    _syncDisplay();
  }

  void _onClear() {
    setState(() {
      _currentVal = 0;
      _storedVal = null;
      _pendingOp = null;
      _freshEntry = true;
    });
    _syncDisplay();
  }

  void _onOperator(String op) {
    setState(() {
      if (_storedVal != null && _pendingOp != null && !_freshEntry) {
        _currentVal = _compute(_storedVal!, _currentVal, _pendingOp!);
      }
      _storedVal = _currentVal;
      _pendingOp = op;
      _freshEntry = true;
    });
    _syncDisplay();
  }

  void _onNot() {
    setState(() {
      _currentVal = _applyMask(~_currentVal);
      _freshEntry = true;
    });
    _syncDisplay();
    widget.onResultCommitted(_currentVal.toDouble());
  }

  void _onEquals() {
    if (_storedVal != null && _pendingOp != null) {
      setState(() {
        _currentVal = _compute(_storedVal!, _currentVal, _pendingOp!);
        _storedVal = null;
        _pendingOp = null;
        _freshEntry = true;
      });
      _syncDisplay();
    }
    widget.onResultCommitted(_currentVal.toDouble());
  }

  int _compute(int a, int b, String op) {
    switch (op) {
      case '+':
        return _applyMask(a + b);
      case '-':
        return _applyMask(a - b);
      case '×':
        return _applyMask(a * b);
      case '÷':
        return b == 0 ? 0 : _applyMask(a ~/ b);
      case 'MOD':
        return b == 0 ? 0 : _applyMask(a % b);
      case 'AND':
        return _applyMask(a & b);
      case 'OR':
        return _applyMask(a | b);
      case 'XOR':
        return _applyMask(a ^ b);
      case 'Lsh':
        return _applyMask(a << (b & 0x3F));
      case 'Rsh':
        return _applyMask(a >> (b & 0x3F));
      default:
        return _applyMask(b);
    }
  }

  void _cycleWordSize() {
    setState(() {
      switch (_wordSize) {
        case ProgWordSize.qword:
          _wordSize = ProgWordSize.dword;
          break;
        case ProgWordSize.dword:
          _wordSize = ProgWordSize.word;
          break;
        case ProgWordSize.word:
          _wordSize = ProgWordSize.byte;
          break;
        case ProgWordSize.byte:
          _wordSize = ProgWordSize.qword;
          break;
      }
      _currentVal = _applyMask(_currentVal);
    });
    _syncDisplay();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const purple = Color(0xFF7C3AED);
    const green = Color(0xFF10B981);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Base Readout Panel (HEX / DEC / OCT / BIN)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF0F172A) : Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
            ),
          ),
          child: Column(
            children: [
              _baseRow('HEX', ProgBase.hex, _formatInBase(_currentVal, ProgBase.hex), isDark, purple),
              const SizedBox(height: 2),
              _baseRow('DEC', ProgBase.dec, _formatInBase(_currentVal, ProgBase.dec), isDark, purple),
              const SizedBox(height: 2),
              _baseRow('OCT', ProgBase.oct, _formatInBase(_currentVal, ProgBase.oct), isDark, purple),
              const SizedBox(height: 2),
              _baseRow('BIN', ProgBase.bin, _formatInBase(_currentVal, ProgBase.bin), isDark, purple),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // Bitwise Operators Row
        Row(
          children: [
            _bitOpBtn('AND', isDark, purple, () => _onOperator('AND')),
            const SizedBox(width: 5),
            _bitOpBtn('OR', isDark, purple, () => _onOperator('OR')),
            const SizedBox(width: 5),
            _bitOpBtn('XOR', isDark, purple, () => _onOperator('XOR')),
            const SizedBox(width: 5),
            _bitOpBtn('NOT', isDark, purple, _onNot),
            const SizedBox(width: 5),
            _bitOpBtn('Lsh', isDark, purple, () => _onOperator('Lsh')),
            const SizedBox(width: 5),
            _bitOpBtn('Rsh', isDark, purple, () => _onOperator('Rsh')),
          ],
        ),
        const SizedBox(height: 6),

        // Hex A-F Row
        Row(
          children: ['A', 'B', 'C', 'D', 'E', 'F'].map((h) {
            final enabled = _isDigitEnabled(h);
            return Expanded(
              child: Padding(
                padding: EdgeInsets.only(right: h == 'F' ? 0 : 5),
                child: Material(
                  color: isDark
                      ? const Color(0xFF1E293B)
                      : const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(8),
                  child: InkWell(
                    onTap: enabled ? () => _onDigitTap(h) : null,
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      height: 36,
                      alignment: Alignment.center,
                      child: Text(
                        h,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: enabled
                              ? (isDark ? Colors.white : const Color(0xFF0F172A))
                              : (isDark
                                    ? const Color(0xFF475569)
                                    : const Color(0xFF94A3B8)),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: 8),

        // Main Programmer Keypad
        _row([
          _key(
            '↺',
            isDark,
            textColor: const Color(0xFFEF4444),
            bgColor: isDark
                ? const Color(0xFFEF4444).withValues(alpha: 0.16)
                : const Color(0xFFFEF2F2),
            onTap: _onClear,
          ),
          _iconKey(Icons.arrow_back_rounded, isDark, onTap: _onBackspace),
          _key('MOD', isDark, textColor: purple, onTap: () => _onOperator('MOD')),
          _key(
            '/',
            isDark,
            textColor: green,
            bgColor: isDark
                ? green.withValues(alpha: 0.16)
                : const Color(0xFFECFDF5),
            onTap: () => _onOperator('÷'),
          ),
        ]),
        const SizedBox(height: 6),
        _row([
          _digitKey('7', isDark),
          _digitKey('8', isDark),
          _digitKey('9', isDark),
          _key(
            'x',
            isDark,
            textColor: green,
            bgColor: isDark
                ? green.withValues(alpha: 0.16)
                : const Color(0xFFECFDF5),
            onTap: () => _onOperator('×'),
          ),
        ]),
        const SizedBox(height: 6),
        _row([
          _digitKey('4', isDark),
          _digitKey('5', isDark),
          _digitKey('6', isDark),
          _key(
            '-',
            isDark,
            textColor: green,
            bgColor: isDark
                ? green.withValues(alpha: 0.16)
                : const Color(0xFFECFDF5),
            onTap: () => _onOperator('-'),
          ),
        ]),
        const SizedBox(height: 6),
        _row([
          _digitKey('1', isDark),
          _digitKey('2', isDark),
          _digitKey('3', isDark),
          _key(
            '+',
            isDark,
            textColor: green,
            bgColor: isDark
                ? green.withValues(alpha: 0.16)
                : const Color(0xFFECFDF5),
            onTap: () => _onOperator('+'),
          ),
        ]),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(flex: 2, child: _digitKey('0', isDark)),
            const SizedBox(width: 6),
            Expanded(
              child: _key(
                _wordLabel,
                isDark,
                fontSize: 11,
                onTap: _cycleWordSize,
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: _key(
                '=',
                isDark,
                textColor: Colors.white,
                bgColor: green,
                onTap: _onEquals,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _baseRow(
    String label,
    ProgBase base,
    String value,
    bool isDark,
    Color purple,
  ) {
    final selected = _base == base;
    return InkWell(
      onTap: () {
        setState(() {
          _base = base;
          _freshEntry = true;
        });
        _syncDisplay();
      },
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: selected
              ? purple.withValues(alpha: isDark ? 0.22 : 0.1)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 36,
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: selected
                      ? purple
                      : (isDark
                            ? const Color(0xFF94A3B8)
                            : const Color(0xFF64748B)),
                ),
              ),
            ),
            Expanded(
              child: Text(
                value,
                textAlign: TextAlign.right,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                  fontFamily: 'monospace',
                  color: selected
                      ? purple
                      : (isDark ? Colors.white : const Color(0xFF0F172A)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _bitOpBtn(
    String label,
    bool isDark,
    Color purple,
    VoidCallback onTap,
  ) {
    return Expanded(
      child: Material(
        color: purple.withValues(alpha: isDark ? 0.16 : 0.07),
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            height: 36,
            alignment: Alignment.center,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: purple,
              ),
            ),
          ),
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

  Widget _digitKey(String d, bool isDark) {
    final enabled = _isDigitEnabled(d);
    return _key(
      d,
      isDark,
      textColor: enabled
          ? (isDark ? Colors.white : const Color(0xFF0F172A))
          : (isDark ? const Color(0xFF475569) : const Color(0xFFCBD5E1)),
      onTap: enabled ? () => _onDigitTap(d) : () {},
    );
  }

  Widget _key(
    String label,
    bool isDark, {
    Color? textColor,
    Color? bgColor,
    double fontSize = 15,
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
              fontSize: isMobile ? (fontSize - 2) : fontSize,
              fontWeight: FontWeight.w700,
              color:
                  textColor ??
                  (isDark ? Colors.white : const Color(0xFF0F172A)),
            ),
          ),
        ),
      ),
    );
  }

  Widget _iconKey(IconData icon, bool isDark, {required VoidCallback onTap}) {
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
