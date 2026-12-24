import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Inline BMI Calculator view rendered directly inside the Calculator UI.
class BmiCalculatorView extends StatefulWidget {
  final ValueChanged<double> onUseBmiInCalc;

  const BmiCalculatorView({
    super.key,
    required this.onUseBmiInCalc,
  });

  @override
  State<BmiCalculatorView> createState() => _BmiCalculatorViewState();
}

class _BmiCalculatorViewState extends State<BmiCalculatorView> {
  bool _isMale = true;
  bool _useCm = true;
  bool _useKg = true;

  final _ageCtrl = TextEditingController(text: '25');
  final _cmCtrl = TextEditingController(text: '170');
  final _ftCtrl = TextEditingController(text: '5');
  final _inCtrl = TextEditingController(text: '7');
  final _weightCtrl = TextEditingController(text: '68');

  @override
  void dispose() {
    _ageCtrl.dispose();
    _cmCtrl.dispose();
    _ftCtrl.dispose();
    _inCtrl.dispose();
    _weightCtrl.dispose();
    super.dispose();
  }

  double get _heightMeters {
    if (_useCm) {
      final cm = double.tryParse(_cmCtrl.text.trim()) ?? 0;
      return cm > 0 ? cm / 100.0 : 0;
    } else {
      final ft = double.tryParse(_ftCtrl.text.trim()) ?? 0;
      final inches = double.tryParse(_inCtrl.text.trim()) ?? 0;
      final totalIn = (ft * 12) + inches;
      return totalIn > 0 ? totalIn * 0.0254 : 0;
    }
  }

  double get _weightKg {
    final w = double.tryParse(_weightCtrl.text.trim()) ?? 0;
    if (w <= 0) return 0;
    return _useKg ? w : w * 0.45359237;
  }

  void _reset() {
    setState(() {
      _isMale = true;
      _useCm = true;
      _useKg = true;
      _ageCtrl.text = '25';
      _cmCtrl.text = '170';
      _ftCtrl.text = '5';
      _inCtrl.text = '7';
      _weightCtrl.text = '68';
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final h = _heightMeters;
    final w = _weightKg;
    final bmi = (h > 0 && w > 0) ? w / (h * h) : 0.0;
    final ponderal = (h > 0 && w > 0) ? w / math.pow(h, 3) : 0.0;
    final minHealthyKg = h > 0 ? 18.5 * h * h : 0.0;
    final maxHealthyKg = h > 0 ? 24.9 * h * h : 0.0;

    late String statusLabel;
    late String advice;
    late Color statusColor;
    if (bmi == 0) {
      statusLabel = 'Enter valid values';
      advice = 'Enter your height and weight to calculate your BMI.';
      statusColor = const Color(0xFF64748B);
    } else if (bmi < 18.5) {
      statusLabel = 'Underweight';
      advice =
          'Consider nutrient-dense meals and strength training to reach a healthy weight range.';
      statusColor = const Color(0xFF0284C7);
    } else if (bmi < 25.0) {
      statusLabel = 'Normal\n(Healthy)';
      advice =
          'Great job! Keep up balanced nutrition & daily workouts.';
      statusColor = const Color(0xFF059669);
    } else if (bmi < 30.0) {
      statusLabel = 'Overweight';
      advice =
          'Regular cardio, portion awareness, and consistent sleep can help bring BMI into range.';
      statusColor = const Color(0xFFD97706);
    } else {
      statusLabel = 'Obese';
      advice =
          'Focus on gradual, sustainable lifestyle habits and consider consulting a healthcare professional.';
      statusColor = const Color(0xFFDC2626);
    }

    final bmiFormatted = bmi.toStringAsFixed(1);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        // Header
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: const Color(0xFF10B981).withValues(alpha: 0.14),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.monitor_heart_outlined,
                color: Color(0xFF059669),
                size: 18,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'BMI Calculator',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: isDark ? Colors.white : const Color(0xFF0F172A),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Body Mass Index, Healthy Range & Health Status',
                    style: TextStyle(
                      fontSize: 11,
                      color: isDark
                          ? const Color(0xFF94A3B8)
                          : const Color(0xFF64748B),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),

              // Gender & Age Row
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 6,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _fieldLabel('Gender:', isDark),
                        const SizedBox(height: 6),
                        Container(
                          padding: const EdgeInsets.all(3),
                          decoration: BoxDecoration(
                            color: isDark
                                ? const Color(0xFF0F172A)
                                : const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: isDark
                                  ? const Color(0xFF334155)
                                  : const Color(0xFFE2E8F0),
                            ),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: _genderTab(
                                  label: '♂ Male',
                                  selected: _isMale,
                                  onTap: () => setState(() => _isMale = true),
                                  isDark: isDark,
                                ),
                              ),
                              Expanded(
                                child: _genderTab(
                                  label: '♀ Female',
                                  selected: !_isMale,
                                  onTap: () => setState(() => _isMale = false),
                                  isDark: isDark,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 5,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _fieldLabel('Age (years):', isDark),
                        const SizedBox(height: 6),
                        _numBox(controller: _ageCtrl, isDark: isDark),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),

              // Height & Weight Row
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Flexible(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: _fieldLabel('Height:', isDark),
                              ),
                            ),
                            const SizedBox(width: 4),
                            _unitToggle(
                              left: 'cm',
                              right: 'ft/in',
                              isLeft: _useCm,
                              isDark: isDark,
                              onChanged: (v) => setState(() => _useCm = v),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        if (_useCm)
                          _numBox(
                            controller: _cmCtrl,
                            suffix: 'cm',
                            isDark: isDark,
                          )
                        else
                          Row(
                            children: [
                              Expanded(
                                child: _numBox(
                                  controller: _ftCtrl,
                                  suffix: 'ft',
                                  isDark: isDark,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: _numBox(
                                  controller: _inCtrl,
                                  suffix: 'in',
                                  isDark: isDark,
                                ),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Flexible(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: _fieldLabel('Weight:', isDark),
                              ),
                            ),
                            const SizedBox(width: 4),
                            _unitToggle(
                              left: 'kg',
                              right: 'lbs',
                              isLeft: _useKg,
                              isDark: isDark,
                              onChanged: (v) => setState(() => _useKg = v),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        _numBox(
                          controller: _weightCtrl,
                          suffix: _useKg ? 'kg' : 'lbs',
                          isDark: isDark,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // Result Card
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: isDark ? 0.14 : 0.05),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: statusColor.withValues(alpha: 0.35)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'YOUR BODY MASS INDEX\n(BMI)',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  color: statusColor,
                                  letterSpacing: 0.4,
                                ),
                              ),
                              const SizedBox(height: 4),
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.baseline,
                                  textBaseline: TextBaseline.alphabetic,
                                  children: [
                                    Text(
                                      bmiFormatted,
                                      style: TextStyle(
                                        fontSize: 32,
                                        fontWeight: FontWeight.w900,
                                        color: isDark
                                            ? Colors.white
                                            : const Color(0xFF0F172A),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      'kg/m²',
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: isDark
                                            ? const Color(0xFF94A3B8)
                                            : const Color(0xFF64748B),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: statusColor.withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(
                                  color: statusColor.withValues(alpha: 0.4),
                                ),
                              ),
                              child: Text(
                                statusLabel,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: statusColor,
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                'Target: 18.5 - 24.9',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: isDark
                                      ? const Color(0xFF94A3B8)
                                      : const Color(0xFF64748B),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),

                    // 4-Segment Scale Bar
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: SizedBox(
                        height: 8,
                        child: Row(
                          children: [
                            Expanded(
                              flex: 2,
                              child: Container(color: const Color(0xFF38BDF8)),
                            ),
                            Expanded(
                              flex: 2,
                              child: Container(color: const Color(0xFF10B981)),
                            ),
                            Expanded(
                              flex: 2,
                              child: Container(color: const Color(0xFFF59E0B)),
                            ),
                            Expanded(
                              flex: 3,
                              child: Container(color: const Color(0xFFEF4444)),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Flexible(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              '10 (Under)',
                              style: TextStyle(
                                fontSize: 10,
                                color: isDark
                                    ? const Color(0xFF94A3B8)
                                    : const Color(0xFF64748B),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        const Flexible(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              '18.5 (Normal)',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF059669),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Flexible(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              '25 (Over)',
                              style: TextStyle(
                                fontSize: 10,
                                color: isDark
                                    ? const Color(0xFF94A3B8)
                                    : const Color(0xFF64748B),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Flexible(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              '30+ (Obese)',
                              style: TextStyle(
                                fontSize: 10,
                                color: isDark
                                    ? const Color(0xFF94A3B8)
                                    : const Color(0xFF64748B),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),

                    // Healthy Weight Range & Ponderal Index
                    Row(
                      children: [
                        Expanded(
                          child: _subStatCard(
                            isDark: isDark,
                            label: 'Healthy Weight Range:',
                            value:
                                '${minHealthyKg.toStringAsFixed(1)} kg - ${maxHealthyKg.toStringAsFixed(1)} kg',
                            valueColor: const Color(0xFF059669),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _subStatCard(
                            isDark: isDark,
                            label: 'Ponderal Index:',
                            value: '${ponderal.toStringAsFixed(1)} kg/m³',
                            valueColor: isDark
                                ? Colors.white
                                : const Color(0xFF0F172A),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),

                    // Advice Card
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF0F172A) : Colors.white,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: isDark
                              ? const Color(0xFF334155)
                              : const Color(0xFFE2E8F0),
                        ),
                      ),
                      child: RichText(
                        text: TextSpan(
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.4,
                            color: isDark
                                ? const Color(0xFFCBD5E1)
                                : const Color(0xFF475569),
                          ),
                          children: [
                            TextSpan(
                              text: '💡 Advice: ',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                color: isDark
                                    ? Colors.white
                                    : const Color(0xFF0F172A),
                              ),
                            ),
                            TextSpan(text: advice),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // Bottom Buttons: Reset | Use BMI in Calc
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _reset,
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        side: BorderSide(
                          color: isDark
                              ? const Color(0xFF334155)
                              : const Color(0xFFE2E8F0),
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: Text(
                        'Reset',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: isDark
                              ? Colors.white
                              : const Color(0xFF0F172A),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: bmi > 0
                          ? () => widget.onUseBmiInCalc(
                              double.parse(bmi.toStringAsFixed(1)),
                            )
                          : null,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF059669),
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          'Use BMI ($bmiFormatted) in Calc',
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
      ],
    );
  }

  Widget _fieldLabel(String text, bool isDark) {
    return Text(
      text,
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF475569),
      ),
    );
  }

  Widget _genderTab({
    required String label,
    required bool selected,
    required VoidCallback onTap,
    required bool isDark,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(9),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? const Color(0xFF2563EB) : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: selected
                  ? Colors.white
                  : (isDark
                        ? const Color(0xFF94A3B8)
                        : const Color(0xFF475569)),
            ),
          ),
        ),
      ),
    );
  }

  Widget _unitToggle({
    required String left,
    required String right,
    required bool isLeft,
    required bool isDark,
    required ValueChanged<bool> onChanged,
  }) {
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _unitChip(left, isLeft, () => onChanged(true), isDark),
          _unitChip(right, !isLeft, () => onChanged(false), isDark),
        ],
      ),
    );
  }

  Widget _unitChip(
    String label,
    bool active,
    VoidCallback onTap,
    bool isDark,
  ) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: active
              ? (isDark ? const Color(0xFF059669) : Colors.white)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: active
                ? const Color(0xFF059669)
                : (isDark
                      ? const Color(0xFF94A3B8)
                      : const Color(0xFF64748B)),
          ),
        ),
      ),
    );
  }

  Widget _numBox({
    required TextEditingController controller,
    String? suffix,
    required bool isDark,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F172A) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: controller,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              onChanged: (_) => setState(() {}),
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: isDark ? Colors.white : const Color(0xFF0F172A),
              ),
              decoration: const InputDecoration(
                border: InputBorder.none,
                isDense: true,
                contentPadding: EdgeInsets.symmetric(vertical: 10),
              ),
            ),
          ),
          if (suffix != null)
            Text(
              suffix,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: isDark
                    ? const Color(0xFF94A3B8)
                    : const Color(0xFF94A3B8),
              ),
            ),
        ],
      ),
    );
  }

  Widget _subStatCard({
    required bool isDark,
    required String label,
    required String value,
    required Color valueColor,
  }) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F172A) : Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 11,
                color: isDark
                    ? const Color(0xFF94A3B8)
                    : const Color(0xFF64748B),
              ),
            ),
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: valueColor,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
