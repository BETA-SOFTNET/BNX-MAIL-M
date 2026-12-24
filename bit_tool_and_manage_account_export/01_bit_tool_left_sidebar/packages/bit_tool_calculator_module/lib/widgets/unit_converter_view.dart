import 'package:flutter/material.dart';

enum ConverterKind { volume, length, weight }

/// Unit Converter View supporting Volume, Length, and Weight & Mass.
class UnitConverterView extends StatefulWidget {
  final ConverterKind kind;
  final ValueChanged<double> onUseInStandard;

  const UnitConverterView({
    super.key,
    required this.kind,
    required this.onUseInStandard,
  });

  @override
  State<UnitConverterView> createState() => _UnitConverterViewState();
}

class _UnitConverterViewState extends State<UnitConverterView> {
  final _inputCtrl = TextEditingController(text: '1');
  late String _fromUnit;
  late String _toUnit;

  static const Map<ConverterKind, Map<String, double>> _unitFactors = {
    ConverterKind.volume: {
      'Liters (L)': 1.0,
      'Milliliters (mL)': 0.001,
      'Cubic Meters (m³)': 1000.0,
      'Gallons (US)': 3.785411784,
      'Cups (US)': 0.2365882365,
      'Fluid Ounces (fl oz)': 0.0295735296,
    },
    ConverterKind.length: {
      'Meters (m)': 1.0,
      'Kilometers (km)': 1000.0,
      'Centimeters (cm)': 0.01,
      'Millimeters (mm)': 0.001,
      'Miles (mi)': 1609.344,
      'Feet (ft)': 0.3048,
      'Inches (in)': 0.0254,
    },
    ConverterKind.weight: {
      'Kilograms (kg)': 1.0,
      'Grams (g)': 0.001,
      'Milligrams (mg)': 0.000001,
      'Metric Tons (t)': 1000.0,
      'Pounds (lb)': 0.45359237,
      'Ounces (oz)': 0.028349523125,
    },
  };

  @override
  void initState() {
    super.initState();
    _initDefaults();
  }

  @override
  void didUpdateWidget(covariant UnitConverterView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.kind != widget.kind) {
      _initDefaults();
    }
  }

  void _initDefaults() {
    final keys = _unitFactors[widget.kind]!.keys.toList();
    _fromUnit = keys.first;
    _toUnit = keys.length > 1 ? keys[1] : keys.first;
  }

  @override
  void dispose() {
    _inputCtrl.dispose();
    super.dispose();
  }

  String get _title {
    switch (widget.kind) {
      case ConverterKind.volume:
        return 'Volume Converter';
      case ConverterKind.length:
        return 'Length Converter';
      case ConverterKind.weight:
        return 'Weight & Mass Converter';
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const blue = Color(0xFF2563EB);
    final units = _unitFactors[widget.kind]!;
    final inputVal = double.tryParse(_inputCtrl.text.trim()) ?? 0.0;
    final baseVal = inputVal * (units[_fromUnit] ?? 1.0);
    final result = baseVal / (units[_toUnit] ?? 1.0);
    final formattedResult = result
        .toStringAsFixed(6)
        .replaceFirst(RegExp(r'\.?0+$'), '');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          _title,
          style: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w800,
            color: blue,
          ),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'From',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: isDark
                      ? const Color(0xFF94A3B8)
                      : const Color(0xFF64748B),
                ),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    flex: 4,
                    child: TextField(
                      controller: _inputCtrl,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      onChanged: (_) => setState(() {}),
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                      ),
                      decoration: InputDecoration(
                        filled: true,
                        fillColor: isDark
                            ? const Color(0xFF1E293B)
                            : Colors.white,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 12,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(
                            color: isDark
                                ? const Color(0xFF334155)
                                : const Color(0xFFE2E8F0),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 5,
                    child: _unitDropdown(
                      value: _fromUnit,
                      units: units.keys.toList(),
                      isDark: isDark,
                      onChanged: (v) {
                        if (v != null) setState(() => _fromUnit = v);
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Center(
                child: IconButton(
                  onPressed: () {
                    setState(() {
                      final tmp = _fromUnit;
                      _fromUnit = _toUnit;
                      _toUnit = tmp;
                    });
                  },
                  icon: const Icon(Icons.swap_vert_rounded, color: blue),
                  tooltip: 'Swap units',
                ),
              ),
              Text(
                'To',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: isDark
                      ? const Color(0xFF94A3B8)
                      : const Color(0xFF64748B),
                ),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    flex: 4,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: blue.withValues(alpha: isDark ? 0.16 : 0.08),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: blue.withValues(alpha: 0.3)),
                      ),
                      child: Text(
                        formattedResult,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: blue,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 5,
                    child: _unitDropdown(
                      value: _toUnit,
                      units: units.keys.toList(),
                      isDark: isDark,
                      onChanged: (v) {
                        if (v != null) setState(() => _toUnit = v);
                      },
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 44,
          child: ElevatedButton(
            onPressed: () => widget.onUseInStandard(result),
            style: ElevatedButton.styleFrom(
              backgroundColor: blue,
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: const Text(
              'Use Value in Standard Calc',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
            ),
          ),
        ),
      ],
    );
  }

  Widget _unitDropdown({
    required String value,
    required List<String> units,
    required bool isDark,
    required ValueChanged<String?> onChanged,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
        ),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: value,
          isExpanded: true,
          dropdownColor: isDark ? const Color(0xFF1E293B) : Colors.white,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: isDark ? Colors.white : const Color(0xFF0F172A),
          ),
          items: units
              .map(
                (u) => DropdownMenuItem<String>(
                  value: u,
                  child: Text(u, overflow: TextOverflow.ellipsis),
                ),
              )
              .toList(),
          onChanged: onChanged,
        ),
      ),
    );
  }
}
