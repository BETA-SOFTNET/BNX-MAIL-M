import '../../../data/all_inboxes_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../data/email_provider.dart';

class SnoozeSchedulerDialog extends ConsumerStatefulWidget {
  final List<String> emailIds;
  final String emailSubject;
  final String folder;
  final VoidCallback? onSnoozed;

  const SnoozeSchedulerDialog({
    super.key,
    required this.emailIds,
    required this.emailSubject,
    this.folder = 'Inbox',
    this.onSnoozed,
  });

  static Future<void> show(
    BuildContext context, {
    String? emailId,
    List<String>? emailIds,
    required String emailSubject,
    String folder = 'Inbox',
    VoidCallback? onSnoozed,
  }) {
    final ids = (emailIds != null && emailIds.isNotEmpty)
        ? emailIds
        : (emailId != null && emailId.isNotEmpty ? [emailId] : <String>[]);
    if (ids.isEmpty) return Future.value();

    final isDesktop = MediaQuery.of(context).size.width >= 600;
    if (isDesktop) {
      return showDialog(
        context: context,
        barrierColor: Colors.black26,
        builder: (_) => Dialog(
          backgroundColor: Colors.transparent,
          elevation: 0,
          insetPadding: const EdgeInsets.all(24),
          child: SnoozeSchedulerDialog(
            emailIds: ids,
            emailSubject: emailSubject,
            folder: folder,
            onSnoozed: onSnoozed,
          ),
        ),
      );
    }

    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => SnoozeSchedulerDialog(
        emailIds: ids,
        emailSubject: emailSubject,
        folder: folder,
        onSnoozed: onSnoozed,
      ),
    );
  }

  @override
  ConsumerState<SnoozeSchedulerDialog> createState() =>
      _SnoozeSchedulerDialogState();
}

class _SnoozeSchedulerDialogState extends ConsumerState<SnoozeSchedulerDialog> {
  bool _isSubmitting = false;

  String _formatPresetTime(DateTime dt) {
    const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    final wd = weekdays[dt.weekday - 1];
    final hour = dt.hour > 12 ? dt.hour - 12 : (dt.hour == 0 ? 12 : dt.hour);
    final period = dt.hour >= 12 ? 'PM' : 'AM';
    final min = dt.minute.toString().padLeft(2, '0');
    return '$wd, $hour:$min $period';
  }

  String _formatConfirmationTime(DateTime dt) {
    final now = DateTime.now();
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final hour = dt.hour > 12 ? dt.hour - 12 : (dt.hour == 0 ? 12 : dt.hour);
    final period = dt.hour >= 12 ? 'PM' : 'AM';
    final min = dt.minute.toString().padLeft(2, '0');
    if (dt.year == now.year && dt.month == now.month && dt.day == now.day) {
      return 'Today, $hour:$min $period';
    }
    return '${months[dt.month - 1]} ${dt.day}, $hour:$min $period';
  }

  DateTime _laterToday(DateTime now) {
    if (now.hour < 15) {
      return DateTime(now.year, now.month, now.day, 18, 0);
    }
    if (now.hour < 18) {
      return DateTime(now.year, now.month, now.day, now.hour + 3, 0);
    }
    return DateTime(now.year, now.month, now.day, now.hour + 2, 0);
  }

  DateTime _tomorrowMorning(DateTime now) {
    final d = now.add(const Duration(days: 1));
    return DateTime(d.year, d.month, d.day, 8, 0);
  }

  DateTime _thisWeekend(DateTime now) {
    // Saturday = 6, Sunday = 7 in Dart DateTime
    final int offsetDays;
    if (now.weekday == DateTime.saturday) {
      offsetDays = now.hour < 8 ? 0 : 7;
    } else if (now.weekday == DateTime.sunday) {
      offsetDays = 6;
    } else {
      offsetDays = DateTime.saturday - now.weekday;
    }
    final d = now.add(Duration(days: offsetDays));
    return DateTime(d.year, d.month, d.day, 8, 0);
  }

  DateTime _nextWeek(DateTime now) {
    // Next Monday at 8:00 AM (or today 8 AM if Monday before 8 AM)
    int offsetDays = (DateTime.monday - now.weekday + 7) % 7;
    if (offsetDays == 0 && now.hour >= 8) {
      offsetDays = 7;
    }
    final d = now.add(Duration(days: offsetDays));
    return DateTime(d.year, d.month, d.day, 8, 0);
  }

  Future<void> _snoozeUntil(DateTime until) async {
    if (_isSubmitting) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (!until.isAfter(DateTime.now())) {
      messenger?.showSnackBar(
        const SnackBar(
          content: Text('Please select a future date and time.'),
          backgroundColor: Color(0xFFDC2626),
        ),
      );
      return;
    }

    setState(() => _isSubmitting = true);
    final notifier = ref.read(emailProvider.notifier);
    // Run sequentially so multi-email snooze does not cancel each other's
    // folder refresh CancelToken.
    bool allOk = true;
    if (AllInboxesNotifier.isFolder(widget.folder)) {
      final all = ref.read(allInboxesProvider.notifier);
      try {
        await Future.wait(
          all
              .selected(widget.emailIds)
              .map((email) => all.snooze(email, until)),
        );
      } catch (_) {
        allOk = false;
      }
    } else {
      for (final id in widget.emailIds) {
        final ok = await notifier.snoozeEmail(id, until, widget.folder);
        if (!ok) allOk = false;
      }
    }

    if (!mounted) return;
    Navigator.of(context).pop();
    if (allOk) {
      widget.onSnoozed?.call();
      final count = widget.emailIds.length;
      final prefix = count > 1 ? '$count emails snoozed' : 'Snoozed';
      messenger?.showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const Icon(
                Icons.access_time_rounded,
                color: Colors.white,
                size: 18,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '$prefix until ${_formatConfirmationTime(until)}',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          behavior: SnackBarBehavior.floating,
          backgroundColor: const Color(0xFF1D4ED8),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          duration: const Duration(seconds: 3),
        ),
      );
    } else {
      messenger?.showSnackBar(
        const SnackBar(
          content: Text('Failed to snooze email. Please try again.'),
          backgroundColor: Color(0xFFDC2626),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final now = DateTime.now();

    final laterToday = _laterToday(now);
    final tomorrow = _tomorrowMorning(now);
    final weekend = _thisWeekend(now);
    final nextWeek = _nextWeek(now);

    final options = <_SnoozeOption>[
      _SnoozeOption(
        label: 'Later today',
        subtitle: _formatPresetTime(laterToday),
        time: laterToday,
      ),
      _SnoozeOption(
        label: 'Tomorrow',
        subtitle: _formatPresetTime(tomorrow),
        time: tomorrow,
      ),
      _SnoozeOption(
        label: 'This weekend',
        subtitle: _formatPresetTime(weekend),
        time: weekend,
      ),
      _SnoozeOption(
        label: 'Next week',
        subtitle: _formatPresetTime(nextWeek),
        time: nextWeek,
      ),
    ];

    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 320,
          maxHeight: MediaQuery.of(context).size.height * 0.85,
        ),
        child: Material(
          color: isDark ? const Color(0xFF1E293B) : Colors.white,
          elevation: 14,
          shadowColor: Colors.black.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(16),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.08)
                    : const Color(0xFFE2E8F0),
              ),
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.access_time_rounded,
                          size: 16,
                          color: Color(0xFF2563EB),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            widget.emailIds.length > 1
                                ? 'Snooze ${widget.emailIds.length} emails'
                                : 'Snooze until...',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: isDark
                                  ? Colors.white
                                  : const Color(0xFF0F172A),
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                  ...options.map((opt) => _buildOption(opt, isDark)),
                  Divider(
                    height: 1,
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.08)
                        : const Color(0xFFE2E8F0),
                  ),
                  _buildCustomOption(isDark, now),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildOption(_SnoozeOption opt, bool isDark) {
    return InkWell(
      onTap: _isSubmitting ? null : () => _snoozeUntil(opt.time),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
        child: Row(
          children: [
            Expanded(
              child: Text(
                opt.label,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                  color: isDark ? Colors.white : const Color(0xFF1E293B),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Text(
              opt.subtitle,
              style: TextStyle(
                fontSize: 12,
                color: isDark ? Colors.white54 : const Color(0xFF64748B),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCustomOption(bool isDark, DateTime now) {
    return InkWell(
      onTap: _isSubmitting
          ? null
          : () async {
              final picked = await showDatePicker(
                context: context,
                initialDate: now.add(const Duration(days: 1)),
                firstDate: DateTime(now.year, now.month, now.day),
                lastDate: now.add(const Duration(days: 365)),
              );
              if (!mounted || picked == null) return;

              final pickedTime = await showTimePicker(
                context: context,
                initialTime: const TimeOfDay(hour: 8, minute: 0),
              );
              if (!mounted || pickedTime == null) return;

              final finalDt = DateTime(
                picked.year,
                picked.month,
                picked.day,
                pickedTime.hour,
                pickedTime.minute,
              );
              await _snoozeUntil(finalDt);
            },
      borderRadius: const BorderRadius.vertical(bottom: Radius.circular(16)),
      child: const Padding(
        padding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Icon(
              Icons.calendar_today_outlined,
              size: 15,
              color: Color(0xFF2563EB),
            ),
            SizedBox(width: 8),
            Text(
              'Select date & time',
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: Color(0xFF2563EB),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SnoozeOption {
  final String label;
  final String subtitle;
  final DateTime time;

  const _SnoozeOption({
    required this.label,
    required this.subtitle,
    required this.time,
  });
}
