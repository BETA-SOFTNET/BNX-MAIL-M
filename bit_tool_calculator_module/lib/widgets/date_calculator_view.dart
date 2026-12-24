import 'package:flutter/material.dart';

/// Date Calculation View matching Image 3.
class DateCalculatorView extends StatefulWidget {
  final ValueChanged<double> onUseDaysInStandard;

  const DateCalculatorView({
    super.key,
    required this.onUseDaysInStandard,
  });

  @override
  State<DateCalculatorView> createState() => _DateCalculatorViewState();
}

class _DateCalculatorViewState extends State<DateCalculatorView> {
  DateTime _fromDate = DateTime(2026, 11, 11);
  TimeOfDay _fromTime = const TimeOfDay(hour: 9, minute: 0);
  DateTime _toDate = DateTime(2026, 12, 25);
  TimeOfDay _toTime = const TimeOfDay(hour: 18, minute: 30);
  bool _includeTime = true;

  DateTime _combined(DateTime date, TimeOfDay time) {
    if (!_includeTime) {
      return DateTime(date.year, date.month, date.day);
    }
    return DateTime(date.year, date.month, date.day, time.hour, time.minute);
  }

  String _formatDate(DateTime d) {
    final dd = d.day.toString().padLeft(2, '0');
    final mm = d.month.toString().padLeft(2, '0');
    return '$dd/$mm/${d.year}';
  }

  String _formatTime(TimeOfDay t) {
    final hour12 = t.hourOfPeriod == 0 ? 12 : t.hourOfPeriod;
    final hh = hour12.toString().padLeft(2, '0');
    final mm = t.minute.toString().padLeft(2, '0');
    final period = t.period == DayPeriod.am ? 'AM' : 'PM';
    return '$hh:$mm $period';
  }

  String _formatInt(int value) {
    final s = value.toString();
    final buf = StringBuffer();
    for (int i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) {
        buf.write(',');
      }
      buf.write(s[i]);
    }
    return buf.toString();
  }

  Future<void> _pickDate(bool isFrom) async {
    final initial = isFrom ? _fromDate : _toDate;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(1900),
      lastDate: DateTime(2150),
    );
    if (picked != null && mounted) {
      setState(() {
        if (isFrom) {
          _fromDate = picked;
        } else {
          _toDate = picked;
        }
      });
    }
  }

  Future<void> _pickTime(bool isFrom) async {
    final initial = isFrom ? _fromTime : _toTime;
    final picked = await showTimePicker(
      context: context,
      initialTime: initial,
    );
    if (picked != null && mounted) {
      setState(() {
        if (isFrom) {
          _fromTime = picked;
        } else {
          _toTime = picked;
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const purple = Color(0xFF7C3AED);

    final start = _combined(_fromDate, _fromTime);
    final end = _combined(_toDate, _toTime);
    final earlier = start.isBefore(end) ? start : end;
    final later = start.isBefore(end) ? end : start;

    final diff = later.difference(earlier);
    final totalDays = diff.inDays;
    final totalHours = diff.inHours;
    final totalMinutes = diff.inMinutes;

    // Calendar-aware years / months / days breakdown
    int years = later.year - earlier.year;
    int months = later.month - earlier.month;
    int days = later.day - earlier.day;
    int remHours = later.hour - earlier.hour;
    int remMinutes = later.minute - earlier.minute;

    if (remMinutes < 0) {
      remMinutes += 60;
      remHours -= 1;
    }
    if (remHours < 0) {
      remHours += 24;
      days -= 1;
    }
    if (days < 0) {
      final prevMonthEnd = DateTime(later.year, later.month, 0);
      days += prevMonthEnd.day;
      months -= 1;
    }
    if (months < 0) {
      months += 12;
      years -= 1;
    }

    final breakdownParts = <String>[];
    if (years > 0) breakdownParts.add('$years yr');
    if (months > 0) breakdownParts.add('$months mo');
    if (days > 0) breakdownParts.add('$days ${days == 1 ? 'day' : 'days'}');
    if (_includeTime) {
      if (remHours > 0) breakdownParts.add('$remHours hrs');
      if (remMinutes > 0) breakdownParts.add('$remMinutes min');
    }
    final breakdownText =
        breakdownParts.isEmpty ? 'Same date & time' : breakdownParts.join(', ');

    final approxYears = (totalDays / 365.25).toStringAsFixed(2);
    final approxMonths = (totalDays / 30.4375).toStringAsFixed(1);
    final weeks = totalDays ~/ 7;
    final remDays = totalDays % 7;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Header + Include Time toggle
        Row(
          children: [
            const Expanded(
              child: Text(
                'Calculate Difference Between Dates',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: purple,
                ),
              ),
            ),
            const SizedBox(width: 8),
            InkWell(
              onTap: () => setState(() => _includeTime = !_includeTime),
              borderRadius: BorderRadius.circular(16),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: _includeTime
                      ? purple.withValues(alpha: isDark ? 0.2 : 0.08)
                      : (isDark ? const Color(0xFF0F172A) : Colors.white),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: _includeTime
                        ? purple.withValues(alpha: 0.35)
                        : (isDark
                              ? const Color(0xFF334155)
                              : const Color(0xFFE2E8F0)),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_includeTime) ...[
                      const Icon(Icons.check_rounded, size: 13, color: purple),
                      const SizedBox(width: 4),
                    ],
                    Text(
                      'Include Time',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: _includeTime
                            ? purple
                            : (isDark
                                  ? const Color(0xFF94A3B8)
                                  : const Color(0xFF64748B)),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),

        // Date & Time Input Card
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'From Date & Time:',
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
                    flex: 6,
                    child: _pickerField(
                      isDark: isDark,
                      text: _formatDate(_fromDate),
                      icon: Icons.calendar_today_outlined,
                      onTap: () => _pickDate(true),
                    ),
                  ),
                  if (_includeTime) ...[
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 5,
                      child: _pickerField(
                        isDark: isDark,
                        text: _formatTime(_fromTime),
                        icon: Icons.access_time_rounded,
                        onTap: () => _pickTime(true),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 12),
              Text(
                'To Date & Time:',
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
                    flex: 6,
                    child: _pickerField(
                      isDark: isDark,
                      text: _formatDate(_toDate),
                      icon: Icons.calendar_today_outlined,
                      onTap: () => _pickDate(false),
                    ),
                  ),
                  if (_includeTime) ...[
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 5,
                      child: _pickerField(
                        isDark: isDark,
                        text: _formatTime(_toTime),
                        icon: Icons.access_time_rounded,
                        onTap: () => _pickTime(false),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Purple Difference Summary Card
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: purple.withValues(alpha: isDark ? 0.16 : 0.07),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: purple.withValues(alpha: 0.25)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Difference:',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: isDark
                          ? const Color(0xFFCBD5E1)
                          : const Color(0xFF475569),
                    ),
                  ),
                  Text(
                    '$totalDays ${totalDays == 1 ? 'day' : 'days'}',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: purple,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                breakdownText,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: purple,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // Breakdown Stat Grid
        Row(
          children: [
            Expanded(
              child: _statTile(isDark, 'Years:', '$approxYears yrs'),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _statTile(isDark, 'Months:', '$approxMonths mo'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: _statTile(isDark, 'Weeks:', '$weeks wk, $remDays d'),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _statTile(
                isDark,
                'Hours:',
                '${_formatInt(totalHours)} hrs',
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        _statTile(isDark, 'Minutes:', '${_formatInt(totalMinutes)} mins'),
        const SizedBox(height: 12),

        // Use Days in Standard Calc Button
        SizedBox(
          height: 44,
          child: ElevatedButton(
            onPressed: () => widget.onUseDaysInStandard(totalDays.toDouble()),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF9333EA),
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: const Text(
              'Use Days in Standard Calc',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
            ),
          ),
        ),
      ],
    );
  }

  Widget _pickerField({
    required bool isDark,
    required String text,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF1E293B) : Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                text,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                ),
              ),
            ),
            Icon(
              icon,
              size: 15,
              color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569),
            ),
          ],
        ),
      ),
    );
  }

  Widget _statTile(bool isDark, String label, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F172A) : Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: isDark ? Colors.white : const Color(0xFF0F172A),
            ),
          ),
        ],
      ),
    );
  }
}
