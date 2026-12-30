import '../../data/all_inboxes_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'avatar_widget.dart';
import 'bnx_animations.dart';
import 'label_chip.dart';
import '../../models/email_model.dart';
import '../../models/label_model.dart';
import '../../data/email_provider.dart';
import '../../data/app_state_provider.dart';
import '../../data/settings_provider.dart';
import 'wallpaper_image.dart';
import '../constants/constants.dart';
import '../theme/colors.dart';
import '../../features/inbox/presentation/snooze_scheduler_dialog.dart';
import 'trash_action_dialogs.dart';

class EmailTile extends ConsumerStatefulWidget {
  final EmailModel email;
  final bool isSelected;
  final VoidCallback onTap;
  final VoidCallback? onOpen;

  const EmailTile({
    super.key,
    required this.email,
    this.isSelected = false,
    required this.onTap,
    this.onOpen,
  });

  @override
  ConsumerState<EmailTile> createState() => _EmailTileState();
}

class _EmailTileState extends ConsumerState<EmailTile> {
  bool _isHovered = false;

  String _formatDate(DateTime date) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final emailDate = DateTime(date.year, date.month, date.day);
    final diffDays = today.difference(emailDate).inDays;

    if (diffDays == 0) {
      final hour = date.hour > 12
          ? date.hour - 12
          : (date.hour == 0 ? 12 : date.hour);
      final period = date.hour >= 12 ? 'PM' : 'AM';
      final min = date.minute.toString().padLeft(2, '0');
      return '$hour:$min $period';
    } else if (diffDays == 1) {
      return 'Yesterday';
    } else if (diffDays > 1 && diffDays < 7) {
      const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
      return weekdays[date.weekday - 1];
    } else {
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
      final monthStr = months[date.month - 1];
      if (date.year == now.year) {
        return '$monthStr ${date.day}';
      } else {
        return '$monthStr ${date.day}, ${date.year}';
      }
    }
  }

  String _resolveStarFolder(AppUiState uiState, EmailModel email) {
    final active = uiState.activeFolder;
    if (email.isDraft ||
        email.memberOfFolders.contains('Draft') ||
        active == 'Draft') {
      return 'Drafts';
    }
    if (email.isSent ||
        email.memberOfFolders.contains('Sent') ||
        active == 'Sent') {
      return 'Sent';
    }
    if (email.isArchive ||
        email.memberOfFolders.contains('Archive') ||
        active == 'Archive') {
      return 'Archive';
    }
    if (email.isSpam ||
        email.memberOfFolders.contains('Spam') ||
        active == 'Spam') {
      return 'Spam';
    }
    if (email.isTrash ||
        email.memberOfFolders.contains('Trash') ||
        active == 'Trash') {
      return 'Trash';
    }
    if (email.isSnoozed ||
        email.memberOfFolders.contains('Snoozed') ||
        active == 'Snoozed') {
      return 'Snoozed';
    }
    if (active == 'Starred' ||
        active == 'All Mail' ||
        active == 'Unread' ||
        active == 'Important') {
      if (email.memberOfFolders.contains('Inbox')) return 'Inbox';
      if (email.memberOfFolders.contains('Sent')) return 'Sent';
      if (email.memberOfFolders.contains('Draft')) return 'Drafts';
    }
    return 'Inbox';
  }

  String _displayDateLabel(EmailModel email, AppUiState uiState) {
    final isSnoozedRow =
        uiState.activeFolder == 'Snoozed' ||
        email.isSnoozed ||
        email.memberOfFolders.contains('Snoozed');
    if (isSnoozedRow && email.snoozeUntil != null) {
      return _formatSnoozeDate(email.snoozeUntil!);
    }
    return _formatDate(email.date);
  }

  String _formatSnoozeDate(DateTime date) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final snoozeDay = DateTime(date.year, date.month, date.day);
    final diff = snoozeDay.difference(today).inDays;
    final hh = date.hour.toString().padLeft(2, '0');
    final mm = date.minute.toString().padLeft(2, '0');
    if (diff == 0) return 'Today, $hh:$mm';
    if (diff == 1) return 'Tomorrow, $hh:$mm';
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
    return '${date.day} ${months[date.month - 1]}, $hh:$mm';
  }

  String _displayNameOnly(String raw) {
    var s = raw.trim();
    final ltIdx = s.indexOf('<');
    if (ltIdx > 0) {
      s = s.substring(0, ltIdx).trim().replaceAll('"', '');
    }
    if (s.contains('@') && !s.contains(' ')) {
      final atIdx = s.indexOf('@');
      if (atIdx > 0) return s.substring(0, atIdx);
    }
    return s;
  }

  Future<void> _aggregateAction(
    Future<void> Function(AllInboxesNotifier all) action,
  ) async {
    final all = ref.read(allInboxesProvider.notifier);
    try {
      await action(all);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not update the message.')),
        );
      }
    }
  }

  void _toggleStar(EmailModel email, AppUiState ui) {
    if (AllInboxesNotifier.isFolder(ui.activeFolder)) {
      _aggregateAction((all) => all.toggleStar(email, 'Inbox'));
    } else {
      ref
          .read(emailProvider.notifier)
          .toggleStar(email.id, _resolveStarFolder(ui, email));
    }
  }

  void _archive(EmailModel email, AppUiState ui) {
    if (AllInboxesNotifier.isFolder(ui.activeFolder)) {
      _aggregateAction((all) => all.archive(email, 'Inbox'));
    } else {
      ref.read(emailProvider.notifier).archiveEmail(email.id, ui.activeFolder);
    }
  }

  void _trash(EmailModel email, AppUiState ui) {
    if (AllInboxesNotifier.isFolder(ui.activeFolder)) {
      _aggregateAction((all) => all.trash(email, 'Inbox'));
    } else {
      ref.read(emailProvider.notifier).deleteEmail(email.id, ui.activeFolder);
    }
  }

  @override
  Widget build(BuildContext context) {
    final uiState = ref.watch(appUiProvider);
    final isDark = uiState.isDarkMode;
    final email = widget.email;
    final isSelectedForBulk = uiState.selectedEmailIds.contains(AllInboxesNotifier.selectionKey(email, uiState.activeFolder));
    final bool isAllInboxes =
        uiState.activeFolder.toLowerCase() == 'all inboxes';

    final bool isDraftItem = email.isDraft || email.memberOfFolders.contains('Draft');
    final bool isScheduledItem = email.isScheduled || email.memberOfFolders.contains('Scheduled');
    final bool isSentFolderView = uiState.activeFolder == 'Sent';
    final bool isSentItem = isSentFolderView || (email.isSent && !email.memberOfFolders.contains('Inbox'));
    final bool hideReadUnread = isAllInboxes || isSentItem;

    final FontWeight textWeight = (hideReadUnread || email.isRead)
        ? FontWeight.normal
        : FontWeight.bold;
    final Color textColor = (hideReadUnread || email.isRead)
        ? (isDark ? BNXColors.darkTextSecondary : BNXColors.lightTextSecondary)
        : (isDark ? Colors.white : BNXColors.lightTextPrimary);

    final double screenWidth = MediaQuery.of(context).size.width;
    final bool isMobile = screenWidth < 600;

    final String rawSender = (email.senderName.isNotEmpty &&
            email.senderName != 'Bnx Mail' &&
            email.senderName != 'Bnx mail')
        ? email.senderName
        : (email.senderEmail.isNotEmpty ? email.senderEmail : 'Bnx Mail');
    final String displaySender = _displayNameOnly(rawSender);
    final String displayRecipient = _displayNameOnly(email.recipient);

    final String tileSenderName = isScheduledItem
        ? (displayRecipient.isNotEmpty
            ? 'Scheduled: $displayRecipient'
            : 'Scheduled Mail')
        : isDraftItem
            ? 'Draft'
            : isSentItem
                ? (displayRecipient.isNotEmpty ? 'To: $displayRecipient' : displaySender)
                : displaySender;

    final String avatarName = isScheduledItem
        ? (displayRecipient.isNotEmpty ? displayRecipient : 'Scheduled')
        : isDraftItem
            ? (displayRecipient.isNotEmpty ? displayRecipient : 'Draft')
            : isSentItem
                ? (displayRecipient.isNotEmpty ? displayRecipient : displaySender)
                : displaySender;

    if (isMobile) {
      return MouseRegion(
        onEnter: (_) => setState(() => _isHovered = true),
        onExit: (_) => setState(() => _isHovered = false),
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: () {
            if (uiState.selectedEmailIds.isNotEmpty) {
              ref.read(appUiProvider.notifier).toggleEmailSelection(AllInboxesNotifier.selectionKey(email, uiState.activeFolder));
            } else {
              widget.onTap();
            }
          },
          onLongPress: () {
            ref.read(appUiProvider.notifier).toggleEmailSelection(AllInboxesNotifier.selectionKey(email, uiState.activeFolder));
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            decoration: BoxDecoration(
              color: widget.isSelected
                  ? (isDark ? const Color(0xFF1E293B) : const Color(0xFFEAF1FB))
                  : (_isHovered
                        ? (isDark
                              ? const Color(0xFF334155)
                              : const Color(0xFFF1F5F9))
                        : Colors.transparent),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 1. LEFT SIDE: AVATAR
                GestureDetector(
                  onTap: () {
                    ref
                        .read(appUiProvider.notifier)
                        .toggleEmailSelection(AllInboxesNotifier.selectionKey(email, uiState.activeFolder));
                  },
                  child: SizedBox(
                    width: 36,
                    height: 36,
                    child: isSelectedForBulk
                        ? Container(
                            decoration: const BoxDecoration(
                              color: BNXColors.lightPrimary,
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.check,
                              color: Colors.white,
                              size: 18,
                            ),
                          )
                        : AvatarWidget(
                            name: avatarName,
                            size: 36,
                            fontSize: 13,
                          ),
                  ),
                ),
                const SizedBox(width: 14),

                // 2. CENTER: EMAIL CONTENTS
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Sender + Date row
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Expanded(
                            child: Text(
                              tileSenderName,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: isDraftItem
                                    ? FontWeight.w600
                                    : textWeight,
                                fontStyle: isDraftItem
                                    ? FontStyle.italic
                                    : FontStyle.normal,
                                color: isDraftItem
                                    ? const Color(0xFFDC2626)
                                    : textColor,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            _displayDateLabel(email, uiState),
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: textWeight,
                              color: isDark
                                  ? BNXColors.darkTextSecondary
                                  : BNXColors.lightTextSecondary,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 3),

                      // Subject
                      Text(
                        email.subject,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: textWeight,
                          color: isDark
                              ? Colors.white
                              : BNXColors.lightTextPrimary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),

                      // Body / Snippet + Labels + Star / Unread dot
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  emailBodyPlainText(email.body)
                                      .replaceAll(RegExp(r'\s+'), ' ')
                                      .trim(),
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: isDark
                                        ? BNXColors.darkTextSecondary
                                        : BNXColors.lightTextSecondary,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                if (email.labels.isNotEmpty) ...[
                                  () {
                                    final customLabels = isAllInboxes ? const <LabelModel>[] : ref.watch(customLabelsProvider);
                                    final activeChips = email.labels.where((l) {
                                      final norm = l.trim().toLowerCase();
                                      const system = {
                                        'work',
                                        'personal',
                                        'important',
                                        'promotions',
                                        'social',
                                        'updates',
                                        'purchases',
                                      };
                                      if (isAllInboxes || system.contains(norm)) return true;
                                      return customLabels.any(
                                        (cl) =>
                                            cl.name.trim().toLowerCase() == norm ||
                                            cl.id.trim().toLowerCase() == norm,
                                      );
                                    }).map((l) {
                                      final matched = customLabels.firstWhere(
                                        (cl) =>
                                            cl.name.trim().toLowerCase() ==
                                                l.trim().toLowerCase() ||
                                            cl.id.trim().toLowerCase() ==
                                                l.trim().toLowerCase(),
                                        orElse: () => LabelModel(
                                          id: l,
                                          name: l,
                                          color: Colors.blueGrey,
                                        ),
                                      );
                                      return LabelChip(
                                        labelName: matched.name,
                                        customColor: matched.color,
                                      );
                                    }).toList();

                                    if (activeChips.isEmpty) {
                                      return const SizedBox.shrink();
                                    }
                                    return Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: Wrap(
                                        spacing: 4,
                                        runSpacing: 4,
                                        children: activeChips,
                                      ),
                                    );
                                  }(),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),

                          // Attachment Icon
                          if (email.hasAttachment) ...[
                            Icon(
                              Icons.attachment_rounded,
                              size: 15,
                              color: isDark
                                  ? BNXColors.darkTextSecondary
                                  : BNXColors.lightTextSecondary,
                            ),
                            const SizedBox(width: 8),
                          ],

                          // Unread Dot (never show for All Inboxes, Sent, Drafts, or Scheduled items)
                          if (!hideReadUnread &&
                              !email.isRead &&
                              !isDraftItem &&
                              !isScheduledItem) ...[
                            Container(
                              width: 8,
                              height: 8,
                              decoration: const BoxDecoration(
                                shape: BoxShape.circle,
                                color: BNXColors.lightPrimary,
                              ),
                            ),
                            const SizedBox(width: 8),
                          ],

                          // Open Button (Only visible if selected for bulk / selection mode active)
                          if (isSelectedForBulk) ...[
                            GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: widget.onOpen ?? widget.onTap,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF195BAC),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: const Text(
                                  'Open',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                          ],

                          // Star Icon
                          GestureDetector(
                            onTap: () {
                              _toggleStar(email, uiState);
                            },
                            child: AnimatedStarIcon(
                              isStarred: email.isStarred,
                              size: 20,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final bool isDesktopOS =
        (!kIsWeb &&
            (defaultTargetPlatform == TargetPlatform.macOS ||
                defaultTargetPlatform == TargetPlatform.windows ||
                defaultTargetPlatform == TargetPlatform.linux)) ||
        (kIsWeb && screenWidth >= 600);

    if (isDesktopOS) {
      return LayoutBuilder(
        builder: (context, constraints) {
          final double maxW = constraints.maxWidth;
          if (maxW < 520) {
            return _buildCompactDesktopEmailTile(
              context: context,
              ref: ref,
              uiState: uiState,
              email: email,
              isDark: isDark,
              textWeight: textWeight,
              textColor: textColor,
              isSelectedForBulk: isSelectedForBulk,
              tileSenderName: tileSenderName,
              avatarName: avatarName,
            );
          }
          return _buildDesktopEmailTile(
            context: context,
            ref: ref,
            uiState: uiState,
            email: email,
            isDark: isDark,
            textWeight: textWeight,
            textColor: textColor,
            isSelectedForBulk: isSelectedForBulk,
            tileSenderName: tileSenderName,
            isDraftItem: isDraftItem,
            isScheduledItem: isScheduledItem,
            maxWidth: maxW,
          );
        },
      );
    }

    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: () {
          if (uiState.selectedEmailIds.isNotEmpty) {
            ref.read(appUiProvider.notifier).toggleEmailSelection(AllInboxesNotifier.selectionKey(email, uiState.activeFolder));
          } else {
            widget.onTap();
          }
        },
        onLongPress: () {
          ref.read(appUiProvider.notifier).toggleEmailSelection(AllInboxesNotifier.selectionKey(email, uiState.activeFolder));
        },
        child: AnimatedContainer(
          duration: defaultTargetPlatform == TargetPlatform.macOS
              ? Duration.zero
              : const Duration(milliseconds: 200),
          decoration: BoxDecoration(
            color: widget.isSelected
                ? (isDark ? const Color(0xFF1E293B) : const Color(0xFFEAF1FB))
                : (_isHovered
                      ? (isDark
                            ? const Color(0xFF334155)
                            : const Color(0xFFF1F5F9))
                      : (WallpaperImage.isValidSource(ref.watch(settingsProvider.select((s) => s.wallpaper)))
                            ? Colors.transparent
                            : (isDark ? const Color(0xFF0F172A) : Colors.white))),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: widget.isSelected
                  ? BNXColors.lightPrimary.withValues(alpha: 0.4)
                  : (isDark
                        ? Colors.white.withValues(alpha: 0.05)
                        : Colors.grey.shade200),
              width: 1,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.03),
                blurRadius: 4,
                offset: const Offset(0, 1),
              ),
            ],
          ),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
          child: Row(
            children: [
              Container(
                width: 8,
                height: 8,
                margin: const EdgeInsets.only(right: 8),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: (!hideReadUnread && !email.isRead)
                      ? (isDark
                            ? BNXColors.darkPrimary
                            : BNXColors.lightPrimary)
                      : Colors.transparent,
                ),
              ),
              IconButton(
                icon: AnimatedStarIcon(
                  isStarred: email.isStarred,
                  size: 20,
                ),
                onPressed: () {
                  _toggleStar(email, uiState);
                },
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
              ),
              const SizedBox(width: 12),
              GestureDetector(
                onTap: () {
                  ref
                      .read(appUiProvider.notifier)
                      .toggleEmailSelection(AllInboxesNotifier.selectionKey(email, uiState.activeFolder));
                },
                child: MouseRegion(
                  child: Container(
                    width: 28,
                    height: 28,
                    decoration: isSelectedForBulk
                        ? const BoxDecoration(
                            color: BNXColors.lightPrimary,
                            shape: BoxShape.circle,
                          )
                        : null,
                    alignment: Alignment.center,
                    child: isSelectedForBulk
                        ? const Icon(Icons.check, color: Colors.white, size: 14)
                        : (_isHovered
                              ? Transform.scale(
                                  scale: 0.7,
                                  child: Checkbox(
                                    value: isSelectedForBulk,
                                    activeColor: BNXColors.lightPrimary,
                                    onChanged: (val) {
                                      ref
                                          .read(appUiProvider.notifier)
                                          .toggleEmailSelection(AllInboxesNotifier.selectionKey(email, uiState.activeFolder));
                                    },
                                  ),
                                )
                              : AvatarWidget(
                                  name: email.senderName,
                                  size: 28,
                                  fontSize: 11,
                                )),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: Text(
                        tileSenderName,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: textWeight,
                          color: textColor,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 6,
                      child: RichText(
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        text: TextSpan(
                          style: TextStyle(
                            fontSize: 13,
                            color: isDark
                                ? Colors.white
                                : BNXColors.lightTextPrimary,
                          ),
                          children: [
                            TextSpan(
                              text: email.subject,
                              style: TextStyle(fontWeight: textWeight),
                            ),
                            TextSpan(
                              text:
                                  ' — ${emailBodyPlainText(email.body).replaceAll(RegExp(r'\s+'), ' ').trim()}',
                              style: TextStyle(
                                color: isDark
                                    ? BNXColors.darkTextSecondary
                                    : BNXColors.lightTextSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    // ── Trailing: attachment + bulk + date/actions ──────
                    // Kept inside the Expanded Row so everything participates
                    // in flex layout — no rigid width outside causes overflow.
                    if (email.hasAttachment) ...[
                      const SizedBox(width: 8),
                      Icon(
                        Icons.attachment_rounded,
                        size: 15,
                        color: isDark
                            ? BNXColors.darkTextSecondary
                            : BNXColors.lightTextSecondary,
                      ),
                    ],
                    if (isSelectedForBulk) ...[
                      const SizedBox(width: 8),
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: widget.onOpen ?? widget.onTap,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFF195BAC),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Text(
                            'Open',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 112,
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: AnimatedCrossFade(
                          duration: defaultTargetPlatform == TargetPlatform.macOS
                              ? Duration.zero
                              : BNXConstants.animationDurationFast,
                          crossFadeState: _isHovered
                              ? CrossFadeState.showSecond
                              : CrossFadeState.showFirst,
                          firstChild: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerRight,
                            child: Text(
                              _displayDateLabel(email, uiState),
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: textWeight,
                                color: isDark
                                    ? BNXColors.darkTextSecondary
                                    : BNXColors.lightTextSecondary,
                              ),
                            ),
                          ),
                          secondChild: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerRight,
                            child: Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            mainAxisSize: MainAxisSize.min,
                            children: isScheduledItem
                                ? [
                                    _buildQuickAction(
                                      icon: Icons.send_rounded,
                                      tooltip: 'Send now',
                                      onTap: () {
                                        ref
                                            .read(emailProvider.notifier)
                                            .sendScheduledEmailNow(email);
                                        ScaffoldMessenger.of(context).showSnackBar(
                                          const SnackBar(
                                            content: Text('Sending scheduled mail now...'),
                                          ),
                                        );
                                      },
                                    ),
                                    _buildQuickAction(
                                      icon: Icons.delete_outline_rounded,
                                      tooltip: 'Cancel schedule',
                                      onTap: () {
                                        ref
                                            .read(emailProvider.notifier)
                                            .cancelScheduledEmail(email.id);
                                        ScaffoldMessenger.of(context).showSnackBar(
                                          const SnackBar(
                                            content: Text('Schedule cancelled.'),
                                          ),
                                        );
                                      },
                                    ),
                                  ]
                                : (email.isTrash || email.memberOfFolders.contains('Trash') || uiState.activeFolder == 'Trash')
                                    ? [
                                        Tooltip(
                                          message: 'Restore',
                                          child: InkWell(
                                            onTap: () async {
                                              final messenger =
                                                  ScaffoldMessenger.maybeOf(
                                                    context,
                                                  );
                                              final confirmed =
                                                  await confirmRestoreEmails(
                                                    context,
                                                  );
                                              if (!confirmed) return;
                                              ref
                                                  .read(emailProvider.notifier)
                                                  .restoreEmail(email.id);
                                              messenger?.showSnackBar(
                                                const SnackBar(
                                                  content: Text(
                                                    'Restored email to Inbox.',
                                                  ),
                                                ),
                                              );
                                            },
                                            borderRadius:
                                                BorderRadius.circular(14),
                                            child: Container(
                                              width: 26,
                                              height: 26,
                                              decoration: const BoxDecoration(
                                                color: Color(0xFFDCFCE7),
                                                shape: BoxShape.circle,
                                              ),
                                              alignment: Alignment.center,
                                              child: const Icon(
                                                Icons.restore_rounded,
                                                size: 16,
                                                color: Color(0xFF16A34A),
                                              ),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 4),
                                        Tooltip(
                                          message: 'Delete permanently',
                                          child: InkWell(
                                            onTap: () async {
                                              final messenger =
                                                  ScaffoldMessenger.maybeOf(
                                                    context,
                                                  );
                                              final confirmed =
                                                  await confirmPermanentDeleteEmails(
                                                    context,
                                                  );
                                              if (!confirmed) return;
                                              ref
                                                  .read(emailProvider.notifier)
                                                  .permanentlyDeleteEmail(
                                                    email.id,
                                                    folder:
                                                        uiState.activeFolder,
                                                  );
                                              messenger?.showSnackBar(
                                                const SnackBar(
                                                  content: Text(
                                                    'Permanently deleted.',
                                                  ),
                                                ),
                                              );
                                            },
                                            borderRadius:
                                                BorderRadius.circular(14),
                                            child: Container(
                                              width: 26,
                                              height: 26,
                                              decoration: const BoxDecoration(
                                                color: Color(0xFFFEE2E2),
                                                shape: BoxShape.circle,
                                              ),
                                              alignment: Alignment.center,
                                              child: const Icon(
                                                Icons.delete_forever_rounded,
                                                size: 16,
                                                color: Color(0xFFDC2626),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ]
                                    : [
                                        _buildQuickAction(
                                          icon: (email.isArchive ||
                                                  email.memberOfFolders.contains('Archive'))
                                              ? Icons.unarchive_outlined
                                              : Icons.archive_outlined,
                                          tooltip: (email.isArchive ||
                                                  email.memberOfFolders.contains('Archive'))
                                              ? 'Unarchive'
                                              : 'Archive',
                                          onTap: () {
                                            if (email.isArchive ||
                                                email.memberOfFolders.contains('Archive')) {
                                              ref
                                                  .read(emailProvider.notifier)
                                                  .unarchiveEmail(email.id);
                                            } else {
                                              _archive(email, uiState);
                                            }
                                          },
                                        ),
                                        _buildQuickAction(
                                          icon: Icons.delete_outline_rounded,
                                          tooltip: 'Delete',
                                          onTap: () {
                                            _trash(email, uiState);
                                          },
                                        ),
                                        if (!hideReadUnread)
                                          _buildQuickAction(
                                            icon: email.isRead
                                                ? Icons.mark_email_unread_outlined
                                                : Icons.mark_email_read_outlined,
                                            tooltip: email.isRead
                                                ? 'Mark as unread'
                                                : 'Mark as read',
                                            onTap: () {
                                              ref
                                                  .read(emailProvider.notifier)
                                                  .toggleRead(
                                                    email.id,
                                                    uiState.activeFolder,
                                                  );
                                            },
                                          ),
                                      ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildQuickAction({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5.0, vertical: 4.0),
          child: Icon(icon, size: 18, color: Colors.grey),
        ),
      ),
    );
  }

  Widget _buildCompactDesktopEmailTile({
    required BuildContext context,
    required WidgetRef ref,
    required AppUiState uiState,
    required EmailModel email,
    required bool isDark,
    required FontWeight textWeight,
    required Color textColor,
    required bool isSelectedForBulk,
    required String tileSenderName,
    required String avatarName,
  }) {
    final bool hasWallpaper = WallpaperImage.isValidSource(
      ref.watch(settingsProvider.select((s) => s.wallpaper)),
    );
    final bool rowSelected = widget.isSelected || isSelectedForBulk;
    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      cursor: SystemMouseCursors.click,
      child: InkWell(
        onTap: () {
          if (uiState.selectedEmailIds.isNotEmpty) {
            ref.read(appUiProvider.notifier).toggleEmailSelection(AllInboxesNotifier.selectionKey(email, uiState.activeFolder));
          } else {
            widget.onTap();
          }
        },
        child: Container(
          padding: EdgeInsets.fromLTRB(rowSelected ? 9 : 12, 10, 12, 10),
          decoration: BoxDecoration(
            color: rowSelected
                ? (isDark
                    ? const Color(0xFF1E293B).withValues(
                        alpha: hasWallpaper ? 0.85 : 1.0,
                      )
                    : const Color(0xFFEAF2FF).withValues(
                        alpha: hasWallpaper ? 0.82 : 1.0,
                      ))
                : (_isHovered
                    ? (hasWallpaper
                        ? Colors.white.withValues(alpha: isDark ? 0.08 : 0.28)
                        : (isDark
                            ? const Color(0xFF1E293B)
                            : const Color(0xFFF8FAFC)))
                    : Colors.transparent),
            border: rowSelected
                ? const Border(
                    left: BorderSide(color: Color(0xFF195BAC), width: 3),
                  )
                : null,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              GestureDetector(
                onTap: () {
                  ref
                      .read(appUiProvider.notifier)
                      .toggleEmailSelection(AllInboxesNotifier.selectionKey(email, uiState.activeFolder));
                },
                child: SizedBox(
                  width: 32,
                  height: 32,
                  child: isSelectedForBulk
                      ? Container(
                          decoration: const BoxDecoration(
                            color: BNXColors.lightPrimary,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.check,
                            color: Colors.white,
                            size: 16,
                          ),
                        )
                      : AvatarWidget(
                          name: avatarName,
                          size: 32,
                          fontSize: 12,
                        ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            tileSenderName,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: textWeight,
                              color: textColor,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (email.hasAttachment) ...[
                          Icon(
                            Icons.attach_file_rounded,
                            size: 14,
                            color: isDark ? Colors.white38 : Colors.grey.shade500,
                          ),
                          const SizedBox(width: 4),
                        ],
                        Text(
                          _displayDateLabel(email, uiState),
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: textWeight,
                            color: isDark
                                ? BNXColors.darkTextSecondary
                                : Colors.grey.shade600,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        Expanded(
                          child: RichText(
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            text: TextSpan(
                              style: TextStyle(
                                fontSize: 12.5,
                                color: isDark
                                    ? Colors.white
                                    : BNXColors.lightTextPrimary,
                              ),
                              children: [
                                TextSpan(
                                  text: email.subject.isNotEmpty
                                      ? email.subject
                                      : '(No Subject)',
                                  style: TextStyle(
                                    fontWeight: textWeight,
                                    color: isDark ? Colors.white : Colors.black87,
                                  ),
                                ),
                                TextSpan(
                                  text:
                                      ' — ${emailBodyPlainText(email.body).replaceAll(RegExp(r'\s+'), ' ').trim()}',
                                  style: TextStyle(
                                    fontWeight: FontWeight.normal,
                                    color: isDark
                                        ? BNXColors.darkTextSecondary
                                        : BNXColors.lightTextSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (!(uiState.activeFolder == 'Trash' ||
                            email.isTrash ||
                            email.memberOfFolders.contains('Trash'))) ...[
                          const SizedBox(width: 6),
                          GestureDetector(
                            onTap: () {
                              _toggleStar(email, uiState);
                            },
                            child: Icon(
                              email.isStarred
                                  ? Icons.star_rounded
                                  : Icons.star_border_rounded,
                              color: email.isStarred
                                  ? const Color(0xFFF59E0B)
                                  : (isDark
                                      ? Colors.white38
                                      : Colors.grey.shade400),
                              size: 18,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDesktopEmailTile({
    required BuildContext context,
    required WidgetRef ref,
    required AppUiState uiState,
    required EmailModel email,
    required bool isDark,
    required FontWeight textWeight,
    required Color textColor,
    required bool isSelectedForBulk,
    required String tileSenderName,
    required bool isDraftItem,
    required bool isScheduledItem,
    double maxWidth = 900,
  }) {
    final bool isTight = maxWidth < 680;
    final bool isTrashRow =
        uiState.activeFolder == 'Trash' ||
        email.isTrash ||
        email.memberOfFolders.contains('Trash');
    final bool isArchiveRow =
        uiState.activeFolder == 'Archive' ||
        email.isArchive ||
        email.memberOfFolders.contains('Archive');
    final bool isSnoozedRow =
        uiState.activeFolder == 'Snoozed' ||
        email.isSnoozed ||
        email.memberOfFolders.contains('Snoozed');
    final double senderWidth = isTight ? 105.0 : 150.0;
    final double dateWidth = isTight ? 84.0 : 110.0;
    final bool hasWallpaper = WallpaperImage.isValidSource(
      ref.watch(settingsProvider.select((s) => s.wallpaper)),
    );
    final bool rowSelected = widget.isSelected || isSelectedForBulk;
    final Color idleOutlineColor = hasWallpaper && !isDark
        ? const Color(0xFF64748B)
        : (isDark ? Colors.white38 : Colors.grey.shade400);
    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: () {
          if (uiState.selectedEmailIds.isNotEmpty) {
            ref.read(appUiProvider.notifier).toggleEmailSelection(AllInboxesNotifier.selectionKey(email, uiState.activeFolder));
          } else {
            widget.onTap();
          }
        },
        child: Container(
          height: 44,
          padding: EdgeInsets.only(left: rowSelected ? 13 : 16, right: 16),
          decoration: BoxDecoration(
            color: rowSelected
                ? (isDark
                    ? const Color(0xFF1E293B).withValues(
                        alpha: hasWallpaper ? 0.85 : 1.0,
                      )
                    : const Color(0xFFEAF2FF).withValues(
                        alpha: hasWallpaper ? 0.82 : 1.0,
                      ))
                : (_isHovered
                    ? (hasWallpaper
                        ? Colors.white.withValues(alpha: isDark ? 0.08 : 0.28)
                        : (isDark
                            ? const Color(0xFF1E293B)
                            : const Color(0xFFF8FAFC)))
                    : Colors.transparent),
            border: rowSelected
                ? const Border(
                    left: BorderSide(color: Color(0xFF195BAC), width: 3),
                  )
                : null,
          ),
          child: Row(
            children: [
              // 1. Checkbox
              GestureDetector(
                onTap: () {
                  ref
                      .read(appUiProvider.notifier)
                      .toggleEmailSelection(AllInboxesNotifier.selectionKey(email, uiState.activeFolder));
                },
                child: Icon(
                  isSelectedForBulk
                      ? Icons.check_box_rounded
                      : Icons.check_box_outline_blank_rounded,
                  size: 18,
                  color: isSelectedForBulk
                      ? const Color(0xFF195BAC)
                      : idleOutlineColor,
                ),
              ),
              const SizedBox(width: 14),

              // 2. Star (hidden in Trash to match Web layout)
              if (!isTrashRow) ...[
                GestureDetector(
                  onTap: () {
                    _toggleStar(email, uiState);
                  },
                  child: Icon(
                    email.isStarred
                        ? Icons.star_rounded
                        : Icons.star_border_rounded,
                    color: email.isStarred
                        ? const Color(0xFFF59E0B)
                        : idleOutlineColor,
                    size: 19,
                  ),
                ),
                const SizedBox(width: 16),
              ],

              // 3. Sender Name
              SizedBox(
                width: senderWidth,
                child: Text(
                  tileSenderName,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: isDraftItem ? FontWeight.w600 : textWeight,
                    fontStyle: isDraftItem
                        ? FontStyle.italic
                        : FontStyle.normal,
                    color: isDraftItem ? const Color(0xFFDC2626) : textColor,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              SizedBox(width: isTight ? 10 : 16),

              // 4. Subject + Body snippet
              Expanded(
                child: RichText(
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  text: TextSpan(
                    style: TextStyle(
                      fontSize: 13,
                      color: isDark ? Colors.white : BNXColors.lightTextPrimary,
                    ),
                    children: [
                      TextSpan(
                        text: email.subject,
                        style: TextStyle(
                          fontWeight: textWeight,
                          color: isDark ? Colors.white : Colors.black87,
                        ),
                      ),
                      TextSpan(
                        text:
                            ' — ${emailBodyPlainText(email.body).replaceAll(RegExp(r'\s+'), ' ').trim()}',
                        style: TextStyle(
                          fontWeight: FontWeight.normal,
                          color: isDark
                              ? BNXColors.darkTextSecondary
                              : BNXColors.lightTextSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // 5. Custom Label pills (matching web label row badges)
              if (!isTight && email.labels.isNotEmpty)
                _buildDesktopCustomLabelPills(email, uiState, ref),

              // 6. Attachment icon (if any)
              if (email.hasAttachment) ...[
                const SizedBox(width: 8),
                Icon(
                  Icons.attach_file_rounded,
                  size: 16,
                  color: isDark ? Colors.white38 : Colors.grey.shade500,
                ),
              ],

              SizedBox(width: isTight ? 8 : 16),

              // 7. Right side: Date or Quick Actions on Hover
              SizedBox(
                width: _isHovered ? (dateWidth < 104 ? 104 : dateWidth) : dateWidth,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: _isHovered
                      ? Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: isDark
                                ? const Color(0xFF1E293B).withValues(alpha: 0.92)
                                : Colors.white.withValues(alpha: 0.94),
                            borderRadius: BorderRadius.circular(18),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.06),
                                blurRadius: 6,
                                offset: const Offset(0, 1),
                              ),
                            ],
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: isTrashRow
                                  ? [
                                      Tooltip(
                                        message: 'Restore',
                                        child: InkWell(
                                          onTap: () async {
                                            final messenger =
                                                ScaffoldMessenger.maybeOf(
                                                  context,
                                                );
                                            final confirmed =
                                                await confirmRestoreEmails(
                                                  context,
                                                );
                                            if (!confirmed) return;
                                            ref
                                                .read(emailProvider.notifier)
                                                .restoreEmail(email.id);
                                            messenger?.showSnackBar(
                                              const SnackBar(
                                                content: Text(
                                                  'Restored email to Inbox.',
                                                ),
                                              ),
                                            );
                                          },
                                          borderRadius:
                                              BorderRadius.circular(14),
                                          child: Container(
                                            width: 26,
                                            height: 26,
                                            decoration: const BoxDecoration(
                                              color: Color(0xFFDCFCE7),
                                              shape: BoxShape.circle,
                                            ),
                                            alignment: Alignment.center,
                                            child: const Icon(
                                              Icons.restore_rounded,
                                              size: 16,
                                              color: Color(0xFF16A34A),
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      Tooltip(
                                        message: 'Delete forever',
                                        child: InkWell(
                                          onTap: () async {
                                            final messenger =
                                                ScaffoldMessenger.maybeOf(
                                                  context,
                                                );
                                            final confirmed =
                                                await confirmPermanentDeleteEmails(
                                                  context,
                                                );
                                            if (!confirmed) return;
                                            ref
                                                .read(emailProvider.notifier)
                                                .permanentlyDeleteEmail(
                                                  email.id,
                                                  folder: uiState.activeFolder,
                                                );
                                            messenger?.showSnackBar(
                                              const SnackBar(
                                                content: Text(
                                                  'Permanently deleted.',
                                                ),
                                              ),
                                            );
                                          },
                                          borderRadius:
                                              BorderRadius.circular(14),
                                          child: Container(
                                            width: 26,
                                            height: 26,
                                            decoration: const BoxDecoration(
                                              color: Color(0xFFFEE2E2),
                                              shape: BoxShape.circle,
                                            ),
                                            alignment: Alignment.center,
                                            child: const Icon(
                                              Icons.delete_forever_rounded,
                                              size: 16,
                                              color: Color(0xFFDC2626),
                                            ),
                                          ),
                                        ),
                                      ),
                                      _buildQuickAction(
                                        icon: Icons.access_time_rounded,
                                        tooltip: 'Snooze',
                                        onTap: () {
                                          ref
                                              .read(emailProvider.notifier)
                                              .snoozeEmail(
                                                email.id,
                                                DateTime.now().add(
                                                  const Duration(hours: 4),
                                                ),
                                                uiState.activeFolder,
                                              );
                                        },
                                      ),
                                    ]
                                  : isScheduledItem
                                  ? [
                                      _buildQuickAction(
                                        icon: Icons.send_rounded,
                                        tooltip: 'Send now',
                                        onTap: () {
                                          ref
                                              .read(emailProvider.notifier)
                                              .sendScheduledEmailNow(email);
                                        },
                                      ),
                                      _buildQuickAction(
                                        icon: Icons.delete_outline_rounded,
                                        tooltip: 'Cancel schedule',
                                        onTap: () {
                                          ref
                                              .read(emailProvider.notifier)
                                              .cancelScheduledEmail(email.id);
                                        },
                                      ),
                                    ]
                                  : [
                                      _buildQuickAction(
                                        icon: isArchiveRow
                                            ? Icons.unarchive_outlined
                                            : Icons.archive_outlined,
                                        tooltip:
                                            isArchiveRow ? 'Unarchive' : 'Archive',
                                        onTap: () {
                                          if (isArchiveRow) {
                                            ref
                                                .read(emailProvider.notifier)
                                                .unarchiveEmail(email.id);
                                          } else {
                                            _archive(email, uiState);
                                          }
                                        },
                                      ),
                                      _buildQuickAction(
                                        icon: Icons.delete_outline_rounded,
                                        tooltip: 'Delete',
                                        onTap: () {
                                          _trash(email, uiState);
                                        },
                                      ),
                                      _buildQuickAction(
                                        icon: isSnoozedRow
                                            ? Icons.notifications_off_outlined
                                            : Icons.access_time_rounded,
                                        tooltip:
                                            isSnoozedRow ? 'Unsnooze' : 'Snooze',
                                        onTap: () {
                                          if (isSnoozedRow) {
                                            final messenger =
                                                ScaffoldMessenger.maybeOf(context);
                                            ref
                                                .read(emailProvider.notifier)
                                                .unsnoozeEmail(
                                                  email.id,
                                                  folder: uiState.activeFolder,
                                                )
                                                .then((ok) {
                                              messenger?.showSnackBar(
                                                SnackBar(
                                                  content: Text(
                                                    ok
                                                        ? 'Email unsnoozed and moved to Inbox.'
                                                        : 'Failed to unsnooze email.',
                                                  ),
                                                ),
                                              );
                                            });
                                          } else {
                                            SnoozeSchedulerDialog.show(
                                              context,
                                              emailIds: [email.id],
                                              emailSubject: email.subject,
                                              folder: uiState.activeFolder,
                                            );
                                          }
                                        },
                                      ),
                                    ],
                            ),
                          ),
                        )
                      : Text(
                          _displayDateLabel(email, uiState),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: textWeight,
                            color: isDark
                                ? BNXColors.darkTextSecondary
                                : Colors.grey.shade600,
                          ),
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDesktopCustomLabelPills(
    EmailModel email,
    AppUiState uiState,
    WidgetRef ref,
  ) {
    final customLabels = ref.watch(customLabelsProvider);
    final pills = <Widget>[];
    for (final rawLabel in email.labels) {
      final norm = rawLabel.trim().toLowerCase();
      if (norm.isEmpty || norm == 'casbox') continue;
      final matchedIdx = customLabels.indexWhere(
        (cl) =>
            cl.name.trim().toLowerCase() == norm ||
            cl.id.trim().toLowerCase() == norm,
      );
      if (matchedIdx == -1 &&
          uiState.activeLabel?.trim().toLowerCase() != norm) {
        continue;
      }
      final LabelModel labelModel = matchedIdx != -1
          ? customLabels[matchedIdx]
          : LabelModel(
              id: norm,
              name: rawLabel.trim(),
              color: const Color(0xFF7C3AED),
            );
      pills.add(
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 132),
          child: Container(
            margin: const EdgeInsets.only(left: 6),
            padding: const EdgeInsets.symmetric(
              horizontal: 8,
              vertical: 2.5,
            ),
            decoration: BoxDecoration(
              color: labelModel.color,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              labelModel.name.toUpperCase(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 9.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.2,
              ),
            ),
          ),
        ),
      );
      if (pills.length >= 2) break;
    }
    if (pills.isEmpty) return const SizedBox.shrink();
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: pills,
    );
  }
}
