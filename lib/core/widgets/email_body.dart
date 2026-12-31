import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';
import '../network/dio_client.dart';
import 'avatar_widget.dart';
import 'label_chip.dart';
import '../../models/email_model.dart';
import '../../models/attachment_model.dart';
import '../../models/signature_model.dart';
import '../../data/email_provider.dart';
import '../../data/all_inboxes_provider.dart';
import '../../data/app_state_provider.dart';
import '../../data/settings_provider.dart';
import '../../data/repositories/mail_repository.dart';
import '../../data/repositories/settings_repository.dart';
import '../network/api_client.dart';
import '../network/api_exception.dart';
import '../network/session_coordinator.dart';
import '../../data/repositories/label_repository.dart';
import '../theme/colors.dart';

import 'compose_dialog.dart';
import 'create_label_dialog.dart';
import 'send_undo_snackbar.dart';
import '../../features/inbox/presentation/snooze_scheduler_dialog.dart';
import 'trash_action_dialogs.dart';
import 'email_html_view.dart';
import '../../data/account_provider.dart';
import '../../data/colab_provider.dart';
import '../../data/subscription_provider.dart';
import '../utils/recipient_suggestions.dart';

typedef EmailDetailMessage = ({String id, String? ownerEmail});

class EmailDetailNavigation {
  final String folder;
  final List<EmailDetailMessage> messages;
  final int index;

  const EmailDetailNavigation({
    required this.folder,
    required this.messages,
    required this.index,
  });

  Map<String, Object> toExtra() => {
    'folder': folder,
    'messages': [
      for (final message in messages) [message.id, message.ownerEmail],
    ],
    'index': index,
  };

  static EmailDetailNavigation? fromExtra(Object? extra, String emailId) {
    if (extra is! Map ||
        extra['folder'] is! String ||
        extra['messages'] is! List ||
        extra['index'] is! int) {
      return null;
    }
    final messages = <EmailDetailMessage>[];
    for (final entry in extra['messages'] as List) {
      if (entry is! List ||
          entry.length != 2 ||
          entry[0] is! String ||
          (entry[1] != null && entry[1] is! String)) {
        return null;
      }
      messages.add((id: entry[0] as String, ownerEmail: entry[1] as String?));
    }
    final index = extra['index'] as int;
    if (index < 0 ||
        index >= messages.length ||
        messages[index].id != emailId) {
      return null;
    }
    return EmailDetailNavigation(
      folder: extra['folder'] as String,
      messages: messages,
      index: index,
    );
  }
}

typedef _EmailAction = ({String label, IconData icon, VoidCallback run});

class EmailBody extends ConsumerStatefulWidget {
  final String emailId;

  final EmailDetailNavigation? navigation;

  const EmailBody({super.key, required this.emailId, this.navigation});

  @override
  ConsumerState<EmailBody> createState() => _EmailBodyState();
}

enum _InlineComposerMode { reply, replyAll, forward }

class _EmailBodyState extends ConsumerState<EmailBody> {
  bool _showInlineComposer = false;
  _InlineComposerMode _composerMode = _InlineComposerMode.reply;
  bool _performingMove = false;
  bool _openedFromList = false;
  final GlobalKey _inlineComposerKey = GlobalKey();
  (String, String, String, String)? _requestedDetails;

  @override
  void didUpdateWidget(covariant EmailBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.emailId != widget.emailId) {
      _openedFromList = false;
    }
  }

  void _openInlineComposer(_InlineComposerMode mode) {
    setState(() {
      _showInlineComposer = true;
      _composerMode = mode;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _inlineComposerKey.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(
          ctx,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
          alignment: 0.2,
        );
      }
    });
  }

  String _resolveSenderDisplayName(String name, String address) {
    final cleanName = name.replaceAll('"', '').trim();
    final cleanEmail = address.trim();
    final lowerEmail = cleanEmail.toLowerCase();
    if (cleanEmail.isNotEmpty) {
      final lowerName = cleanName.toLowerCase();
      if (cleanName.isEmpty ||
          lowerName == lowerEmail ||
          lowerName == '<$lowerEmail>') {
        final localPart = cleanEmail.split('@').first.trim();
        return localPart.isNotEmpty ? localPart : cleanEmail;
      }
      final angleIdx = cleanName.indexOf('<');
      if (angleIdx > 0 && lowerName.contains(lowerEmail)) {
        final beforeAngle = cleanName.substring(0, angleIdx).trim();
        if (beforeAngle.isNotEmpty) return beforeAngle;
      }
    }
    if (cleanName.contains('@') && !cleanName.contains(' ')) {
      final localPart = cleanName.split('@').first.trim();
      if (localPart.isNotEmpty) return localPart;
    }
    return cleanName;
  }

  String _formatFullDate(DateTime date) {
    final months = [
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
    final hour = date.hour > 12
        ? date.hour - 12
        : (date.hour == 0 ? 12 : date.hour);
    final period = date.hour >= 12 ? 'PM' : 'AM';
    final min = date.minute.toString().padLeft(2, '0');
    return '${months[date.month - 1]} ${date.day}, ${date.year}, $hour:$min $period';
  }

  Future<void> _unsnoozeAndClose(
    BuildContext context,
    WidgetRef ref,
    EmailModel email,
  ) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final ok = await ref.read(emailProvider.notifier).unsnoozeEmail(email.id);
    if (context.mounted && context.canPop()) {
      context.pop();
    }
    messenger?.showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'Email unsnoozed and moved to Inbox.'
              : 'Failed to unsnooze email. Please try again.',
        ),
      ),
    );
  }

  void _closeDetail() {
    final router = GoRouter.maybeOf(context);
    if (router == null) {
      Navigator.of(context).maybePop();
    } else if (router.canPop()) {
      router.pop();
    } else {
      router.go('/home');
    }
  }

  Future<void> _moveMessage(
    Future<bool> Function() move, {
    required String success,
    required String failure,
  }) async {
    if (_performingMove) return;
    setState(() => _performingMove = true);
    final bool moved;
    try {
      moved = await move();
    } catch (_) {
      if (!mounted) return;
      setState(() => _performingMove = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(failure)));
      return;
    }
    if (!mounted) return;
    setState(() => _performingMove = false);
    final messenger = ScaffoldMessenger.of(context);
    if (moved) _closeDetail();
    messenger.showSnackBar(SnackBar(content: Text(moved ? success : failure)));
  }

  Future<void> _showLabels(EmailModel email, String folder) async {
    final all = ref.read(allInboxesProvider.notifier);
    final manager = AccountSessionManager.instance;
    final session = manager.activeSession;
    final crossAccount =
        email.ownerEmail != null && email.ownerEmail != session?.email;
    final labels = crossAccount
        ? await all.withOwner(email, LabelRepository.fetchLabels)
        : ref.read(customLabelsProvider);
    if (!mounted || (session != null && !manager.owns(session))) return;
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Labels'),
        children: [
          for (final label in labels)
            ListTile(
              leading: Icon(Icons.label_rounded, color: label.color),
              title: Text(label.name),
              trailing:
                  email.labels.any(
                    (value) =>
                        value.toLowerCase() == label.name.toLowerCase() ||
                        value == label.id,
                  )
                  ? const Icon(Icons.check_rounded)
                  : null,
              onTap: () => Navigator.of(context).pop(label.name),
            ),
          if (!crossAccount)
            ListTile(
              leading: const Icon(Icons.add_rounded),
              title: const Text('Create New Label'),
              onTap: () => Navigator.of(context).pop('__create_new_label__'),
            ),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == '__create_new_label__') {
      CreateLabelDialog.show(context);
      return;
    }
    try {
      if (crossAccount) {
        final label = labels.firstWhere((label) => label.name == choice);
        final existing = email.labels.any(
          (value) => value == label.id || value == label.name,
        );
        final updated = await all.withOwner(
          email,
          () => existing
              ? LabelRepository.removeLabel(
                  MailRepository.cleanUid(email.id),
                  label.id,
                  folder: folder,
                )
              : LabelRepository.applyLabel(
                  MailRepository.cleanUid(email.id),
                  label.id,
                  folder: folder,
                ),
        );
        if (!updated) {
          throw StateError('Account label update failed');
        }
        if (mounted) {
          all.updateEmail(
            email,
            (mail) => mail.copyWith(
              labels: [
                for (final value in mail.labels)
                  if (value != label.id && value != label.name) value,
                if (!existing) label.name,
              ],
            ),
          );
        }
        return;
      }
      await ref
          .read(emailProvider.notifier)
          .toggleEmailLabel(
            email.id,
            choice,
            folder: folder,
            allLabels: labels,
          );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not update the label.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) =>
        _buildReader(context, constraints.maxWidth),
  );

  Widget _buildReader(BuildContext context, double screenWidth) {
    final uiState = ref.watch(appUiProvider);
    final isDark = uiState.isDarkMode;
    final textTheme = Theme.of(context).textTheme;
    final bool isMobile = screenWidth < 600;

    final emails = ref.watch(emailListProvider);
    final allInboxes = ref.watch(allInboxesProvider).emails;
    final navigation = widget.navigation;
    final reference = navigation?.messages[navigation.index];
    final targetFolder = (navigation?.folder ?? uiState.activeFolder)
        .trim()
        .toLowerCase();
    final fromAllInboxes = targetFolder == 'all inboxes';
    final combined = fromAllInboxes
        ? [...allInboxes, ...emails]
        : [...emails, ...allInboxes];

    bool matchesFolder(EmailModel e) {
      return switch (targetFolder) {
        'sent' => e.isSent || e.memberOfFolders.contains('Sent'),
        'draft' || 'drafts' => e.isDraft || e.memberOfFolders.contains('Draft'),
        'trash' => e.isTrash || e.memberOfFolders.contains('Trash'),
        'spam' || 'bulk mail' => e.isSpam || e.memberOfFolders.contains('Spam'),
        'archive' => e.isArchive || e.memberOfFolders.contains('Archive'),
        'snoozed' => e.isSnoozed || e.memberOfFolders.contains('Snoozed'),
        'scheduled' => e.isScheduled || e.memberOfFolders.contains('Scheduled'),
        'starred' => e.isStarred || e.memberOfFolders.contains('Starred'),
        'inbox' || 'primary' || 'unread' =>
          e.memberOfFolders.contains('Inbox') || (!e.isSent && !e.isDraft),
        _ => true,
      };
    }

    final activeAccount = ref.watch(activeAccountProvider);
    final accountEmail = activeAccount.email.trim().toLowerCase();

    bool matchesIdAndOwner(EmailModel e) =>
        e.id == widget.emailId &&
        (reference?.ownerEmail == null ||
            e.ownerEmail == reference!.ownerEmail ||
            (e.ownerEmail == null &&
                reference.ownerEmail?.trim().toLowerCase() == accountEmail));

    // Prefer an exact match within the active folder first so an Inbox mail
    // and a Sent mail sharing the same numeric IMAP UID never collide.
    final email = combined.firstWhere(
      (e) => matchesIdAndOwner(e) && matchesFolder(e),
      orElse: () => combined.firstWhere(
        matchesIdAndOwner,
        orElse: () => EmailModel(
          id: 'error',
          senderName: 'System',
          senderEmail: 'system@bnxmail.com',
          recipient: 'user@bnxmail.com',
          subject: 'Email Not Found',
          body: 'The requested email was not found or was permanently deleted.',
          date: DateTime.now(),
        ),
      ),
    );

    final ownerEmail = email.ownerEmail?.trim().toLowerCase() ?? '';
    final isAllInboxesMessage = fromAllInboxes || !emails.contains(email);
    final canViewBcc =
        (ownerEmail.isEmpty || ownerEmail == accountEmail) &&
        email.isSentFrom(accountEmail);
    final subscriptionState = ref.watch(subscriptionProvider);
    final senderEmailClean = email.senderEmail.trim().toLowerCase();
    final isUnsubscribed = subscriptionState.blockedEmailsSet.contains(
      senderEmailClean,
    );
    final isPending = subscriptionState.pendingEmails.contains(
      senderEmailClean,
    );
    final isOwnEmail =
        email.isSent ||
        senderEmailClean == activeAccount.email.trim().toLowerCase();

    const mailboxFolders = {
      'Inbox',
      'Sent',
      'Draft',
      'Trash',
      'Spam',
      'Archive',
      'Snoozed',
      'Scheduled',
    };
    final listFolder = navigation?.folder ?? uiState.activeFolder;
    final folder =
        email.memberOfFolders.contains(listFolder) &&
            mailboxFolders.contains(listFolder)
        ? listFolder
        : email.memberOfFolders.where(mailboxFolders.contains).firstOrNull ??
              (email.isSent ? 'Sent' : 'Inbox');
    final bool isSentView =
        (navigation?.folder ?? uiState.activeFolder).toLowerCase() == 'sent' ||
        folder == 'Sent';
    final canManage =
        email.id != 'error' &&
        !fromAllInboxes &&
        !isAllInboxesMessage &&
        (ownerEmail.isEmpty || ownerEmail == accountEmail);

    if (!_openedFromList && canManage && !isSentView) {
      _openedFromList = true;
      if (!email.isRead) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            ref
                .read(emailProvider.notifier)
                .toggleRead(email.id, folder, forceValue: true);
          }
        });
      }
    }

    final detailKey = (
      activeAccount.id,
      ownerEmail,
      email.id,
      email.canonicalKey,
    );
    final needsBodyDetails =
        email.htmlBody.isEmpty || !EmailHtmlView.looksLikeHtml(email.htmlBody);
    final bool needsFullDetails =
        email.id != 'error' &&
        !email.id.startsWith('local_') &&
        _requestedDetails != detailKey &&
        (needsBodyDetails ||
            (canViewBcc &&
                (email.cc.trim().isEmpty || email.bcc.trim().isEmpty)));

    if (needsFullDetails) {
      _requestedDetails = detailKey;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted || _requestedDetails != detailKey) return;
        final currentFolder = folder;

        if (isAllInboxesMessage && ownerEmail.isNotEmpty) {
          try {
            final all = ref.read(allInboxesProvider.notifier);
            final detail = await all.withOwner(
              email,
              () => MailRepository.fetchEmail(email.id, folder: currentFolder),
            );
            if (detail != null && mounted && _requestedDetails == detailKey) {
              ref
                  .read(allInboxesProvider.notifier)
                  .updateEmail(
                    email,
                    (existing) => existing.copyWith(
                      recipient: detail.recipient.isNotEmpty
                          ? detail.recipient
                          : existing.recipient,
                      cc: detail.cc.isNotEmpty ? detail.cc : existing.cc,
                      bcc: detail.bcc.isNotEmpty ? detail.bcc : existing.bcc,
                      body: detail.body.isNotEmpty
                          ? detail.body
                          : existing.body,
                      htmlBody: detail.htmlBody.isNotEmpty
                          ? detail.htmlBody
                          : existing.htmlBody,
                      attachments: detail.attachments.isNotEmpty
                          ? detail.attachments
                          : existing.attachments,
                      hasAttachment:
                          detail.hasAttachment || existing.hasAttachment,
                    ),
                  );
            }
          } on ApiException catch (e) {
            if (e.isNotFound &&
                needsBodyDetails &&
                mounted &&
                _requestedDetails == detailKey) {
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      'This email is no longer available. Refreshing $currentFolder...',
                    ),
                    duration: const Duration(seconds: 4),
                    behavior: SnackBarBehavior.floating,
                  ),
                );
                if (email.body.isEmpty && email.htmlBody.isEmpty) {
                  Navigator.of(context).maybePop();
                }
              }
              ref
                  .read(allInboxesProvider.notifier)
                  .loadAllInboxes(forceRefresh: true);
            }
          } catch (_) {}
        } else if (ownerEmail.isEmpty || ownerEmail == accountEmail) {
          ref
              .read(emailProvider.notifier)
              .fetchFullEmailDetails(
                email.id,
                currentFolder,
                messageKey: email.canonicalKey,
                handleNotFound: needsBodyDetails,
                onStaleEmail: (msg) {
                  if (context.mounted && _requestedDetails == detailKey) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(msg),
                        duration: const Duration(seconds: 4),
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                    if (email.body.isEmpty && email.htmlBody.isEmpty) {
                      Navigator.of(context).maybePop();
                    }
                  }
                },
              );
        }
      });
    }

    final borderColor = isDark ? BNXColors.darkBorder : BNXColors.lightBorder;
    final surfaceColor = isDark
        ? BNXColors.darkSurface
        : BNXColors.lightSurface;
    final mutedColor = isDark
        ? BNXColors.darkTextSecondary
        : BNXColors.lightTextSecondary;
    final bool isTrash = email.isTrash || folder == 'Trash';
    final bool isArchived = email.isArchive || folder == 'Archive';
    final bool isSnoozed = email.isSnoozed || folder == 'Snoozed';
    final bool isScheduled = email.isScheduled || folder == 'Scheduled';
    final showSubscription =
        !isOwnEmail &&
        !isTrash &&
        !isScheduled &&
        email.senderEmail.trim().isNotEmpty;
    EmailNotifier mail() => ref.read(emailProvider.notifier);

    final all = ref.read(allInboxesProvider.notifier);
    final canManageAggregate =
        isAllInboxesMessage && ownerEmail.isNotEmpty && email.id != 'error';
    final isReplyAllDefault =
        ref.watch(settingsProvider).settings?.isReplyAllDefault ?? false;
    final _EmailAction reply = (
      label: isReplyAllDefault ? 'Reply all' : 'Reply',
      icon: isReplyAllDefault ? Icons.reply_all_rounded : Icons.reply_rounded,
      run: () => _openInlineComposer(
        isReplyAllDefault
            ? _InlineComposerMode.replyAll
            : _InlineComposerMode.reply,
      ),
    );
    final _EmailAction replyOnly = (
      label: 'Reply',
      icon: Icons.reply_rounded,
      run: () => _openInlineComposer(_InlineComposerMode.reply),
    );
    final _EmailAction replyAll = (
      label: 'Reply all',
      icon: Icons.reply_all_rounded,
      run: () => _openInlineComposer(_InlineComposerMode.replyAll),
    );
    final _EmailAction forward = (
      label: 'Forward',
      icon: Icons.forward_rounded,
      run: () => _openInlineComposer(_InlineComposerMode.forward),
    );
    final _EmailAction readAction = (
      label: email.isRead ? 'Mark as unread' : 'Mark as read',
      icon: email.isRead
          ? Icons.mark_email_unread_outlined
          : Icons.mark_email_read_outlined,
      run: () {
        mail().toggleRead(email.id, folder, forceValue: !email.isRead);
        _closeDetail();
      },
    );
    final _EmailAction deleteAction = (
      label: isTrash ? 'Delete permanently' : 'Delete message',
      icon: isTrash
          ? Icons.delete_forever_outlined
          : Icons.delete_outline_rounded,
      run: () async {
        if (isTrash) {
          final confirmed = await confirmPermanentDeleteEmails(context);
          if (!confirmed || !mounted) return;
        }
        await _moveMessage(
          () => isTrash
              ? mail().permanentlyDeleteEmail(email.id, folder: folder)
              : mail().deleteEmail(email.id, folder),
          success: isTrash ? 'Message permanently deleted.' : 'Moved to trash.',
          failure: 'Could not delete the message.',
        );
      },
    );
    final _EmailAction star = (
      label: email.isStarred ? 'Remove star' : 'Add star',
      icon: email.isStarred ? Icons.star_rounded : Icons.star_border_rounded,
      run: () => mail().toggleStar(email.id, folder),
    );
    final _EmailAction important = (
      label: email.isImportant ? 'Mark as not important' : 'Mark as important',
      icon: email.isImportant
          ? Icons.label_important_rounded
          : Icons.label_important_outline_rounded,
      run: () async {
        try {
          await mail().toggleImportant(email.id, folder);
        } catch (_) {
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Could not update important status.'),
              ),
            );
          }
        }
      },
    );
    final _EmailAction snooze = (
      label: 'Snooze',
      icon: Icons.access_time_rounded,
      run: () => SnoozeSchedulerDialog.show(
        context,
        emailIds: [
          AllInboxesNotifier.selectionKey(
            email,
            canManageAggregate ? 'All Inboxes' : folder,
          ),
        ],
        emailSubject: email.subject,
        folder: canManageAggregate ? 'All Inboxes' : folder,
        onSnoozed: _closeDetail,
      ),
    );
    final _EmailAction labels = (
      label: 'Labels',
      icon: Icons.label_outline_rounded,
      run: () => _showLabels(email, folder),
    );
    final secondaryActions = <_EmailAction>[
      star,
      important,
      if (!isSnoozed) snooze,
      labels,
    ];

    Widget actionButton(_EmailAction action) => IconButton(
      tooltip: action.label,
      color:
          (action.label == 'Remove star' ||
              action.label == 'Mark as not important')
          ? BNXColors.starActive
          : mutedColor,
      padding: isMobile ? const EdgeInsets.all(6) : null,
      constraints: isMobile
          ? const BoxConstraints(minWidth: 36, minHeight: 36)
          : null,
      onPressed: _performingMove ? null : action.run,
      icon: Icon(action.icon, size: isMobile ? 20 : 21),
    );

    Widget buildToolbar() {
      return DecoratedBox(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: borderColor)),
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: isMobile ? 4 : 18,
            vertical: 3,
          ),
          child: Row(
            children: [
              actionButton((
                label: 'Back to list',
                icon: Icons.arrow_back_rounded,
                run: _closeDetail,
              )),
              if (canManage && !isScheduled) ...[
                SizedBox(
                  height: 22,
                  child: VerticalDivider(width: 12, color: borderColor),
                ),
                if (isTrash)
                  IconButton(
                    tooltip: 'Restore',
                    color: const Color(0xFF16A34A),
                    onPressed: _performingMove
                        ? null
                        : () async {
                            final confirmed = await confirmRestoreEmails(
                              context,
                            );
                            if (!confirmed || !mounted) return;
                            await _moveMessage(
                              () => mail().restoreEmail(email.id),
                              success: 'Message restored.',
                              failure: 'Could not restore the message.',
                            );
                          },
                    icon: const Icon(Icons.restore_rounded, size: 22),
                  )
                else ...[
                  actionButton((
                    label: isArchived ? 'Unarchive' : 'Archive',
                    icon: isArchived
                        ? Icons.unarchive_outlined
                        : Icons.archive_outlined,
                    run: () => _moveMessage(
                      () => isArchived
                          ? mail().unarchiveEmail(email.id)
                          : mail().archiveEmail(email.id, folder),
                      success: isArchived
                          ? 'Message unarchived.'
                          : 'Message archived.',
                      failure: isArchived
                          ? 'Could not unarchive the message.'
                          : 'Could not archive the message.',
                    ),
                  )),
                  if (!isSentView) actionButton(readAction),
                ],
                if (isTrash || !isMobile) actionButton(deleteAction),
                const Spacer(),
                if (!isTrash) ...secondaryActions.map(actionButton),
              ],
            ],
          ),
        ),
      );
    }

    Widget buildMessageMenu() {
      final actions = <_EmailAction>[
        replyOnly,
        replyAll,
        forward,
        if (canManageAggregate) ...[
          (
            label: 'Archive',
            icon: Icons.archive_outlined,
            run: () => _moveMessage(
              () async {
                await all.archive(email, folder);
                return true;
              },
              success: 'Message archived.',
              failure: 'Could not archive the message.',
            ),
          ),
          (
            label: email.isStarred ? 'Remove star' : 'Add star',
            icon: Icons.star_border_rounded,
            run: () async {
              try {
                await all.toggleStar(email, folder);
              } catch (_) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Could not update the star.')),
                  );
                }
              }
            },
          ),
          (
            label: email.isImportant
                ? 'Mark as not important'
                : 'Mark as important',
            icon: email.isImportant
                ? Icons.label_important_rounded
                : Icons.label_important_outline_rounded,
            run: () async {
              try {
                await all.toggleImportant(email, folder);
              } catch (_) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Could not update important status.'),
                    ),
                  );
                }
              }
            },
          ),
          (
            label: 'Delete message',
            icon: Icons.delete_outline_rounded,
            run: () => _moveMessage(
              () async {
                await all.trash(email, folder);
                return true;
              },
              success: 'Moved to trash.',
              failure: 'Could not delete the message.',
            ),
          ),
          labels,
        ],
      ];
      final canRestoreSpam =
          canManage && !isTrash && (email.isSpam || folder == 'Spam');
      final canReportSpam =
          canManage &&
          !isTrash &&
          !email.isSpam &&
          folder != 'Spam' &&
          !isOwnEmail;
      final destructiveActions = <_EmailAction>[
        if (canManage && isMobile && !isTrash) deleteAction,
        if (canRestoreSpam)
          (
            label: 'Not spam',
            icon: Icons.restore_rounded,
            run: () => _moveMessage(
              () => mail().restoreFromSpam(email.id),
              success: 'Email restored from spam.',
              failure: 'Could not restore the message from spam.',
            ),
          ),
        if (canReportSpam)
          (
            label: 'Report spam',
            icon: Icons.report_gmailerrorred_rounded,
            run: () => _moveMessage(
              () => mail().markSpam(email.id, folder),
              success: 'Reported as spam.',
              failure: 'Could not report the message as spam.',
            ),
          ),
      ];

      PopupMenuItem<_EmailAction> item(
        _EmailAction action, {
        bool destructive = false,
      }) {
        final color = destructive
            ? Theme.of(context).colorScheme.error
            : mutedColor;
        return PopupMenuItem<_EmailAction>(
          value: action,
          child: Row(
            children: [
              Icon(action.icon, color: color, size: 19),
              const SizedBox(width: 12),
              Flexible(
                child: Text(
                  action.label,
                  style: TextStyle(color: destructive ? color : null),
                ),
              ),
            ],
          ),
        );
      }

      return PopupMenuButton<_EmailAction>(
        tooltip: 'Message actions',
        enabled: !_performingMove,
        icon: Icon(Icons.more_vert_rounded, color: mutedColor, size: 22),
        position: PopupMenuPosition.under,
        color: surfaceColor,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: borderColor),
        ),
        onSelected: (action) => action.run(),
        itemBuilder: (context) => [
          ...actions.map(item),
          if (destructiveActions.isNotEmpty) const PopupMenuDivider(),
          ...destructiveActions.map(
            (action) => item(action, destructive: true),
          ),
        ],
      );
    }

    String formatSnoozeUntil(DateTime dt) {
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
      final local = dt.toLocal();
      final min = local.minute.toString().padLeft(2, '0');
      return '${local.day} ${months[local.month - 1]} ${local.year}, ${local.hour}:$min';
    }

    Widget buildSnoozeBannerPill() {
      final label = email.snoozeUntil != null
          ? 'Snoozed until ${formatSnoozeUntil(email.snoozeUntil!)}'
          : 'Snoozed';
      final pillBg = isDark
          ? const Color(0xFF1E3A8A).withValues(alpha: 0.28)
          : const Color(0xFFEFF6FF);
      final pillBorder = isDark
          ? const Color(0xFF3B82F6).withValues(alpha: 0.45)
          : const Color(0xFFBFDBFE);
      final accentBlue = isDark
          ? const Color(0xFF93C5FD)
          : const Color(0xFF1D4ED8);
      return Container(
        padding: const EdgeInsets.fromLTRB(10, 4, 4, 4),
        decoration: BoxDecoration(
          color: pillBg,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: pillBorder),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.access_time_rounded, size: 14, color: accentBlue),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: accentBlue,
                ),
              ),
            ),
            if (canManage) ...[
              const SizedBox(width: 8),
              Material(
                color: const Color(0xFF2563EB),
                borderRadius: BorderRadius.circular(999),
                child: InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: _performingMove
                      ? null
                      : () => _unsnoozeAndClose(context, ref, email),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.notifications_off_outlined,
                          size: 13,
                          color: Colors.white,
                        ),
                        SizedBox(width: 4),
                        Text(
                          'Unsnooze',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      );
    }

    Widget buildSubject() {
      final status = isTrash
          ? 'Trash'
          : isScheduled
          ? 'Scheduled'
          : isSnoozed
          ? 'Snoozed'
          : isArchived
          ? 'Archived'
          : email.isSent && isOwnEmail
          ? 'Sent'
          : null;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(
                        email.subject.isEmpty ? '(No Subject)' : email.subject,
                        style: textTheme.titleLarge?.copyWith(
                          fontSize: isMobile ? 21 : 24,
                          fontWeight: FontWeight.w700,
                          height: 1.22,
                        ),
                      ),
                    ),
                    if (isSnoozed) ...[
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: isDark ? BNXColors.darkBg : BNXColors.lightBg,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Snoozed',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: mutedColor,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (canManage) ...[
                              const SizedBox(width: 4),
                              InkWell(
                                borderRadius: BorderRadius.circular(999),
                                onTap: _performingMove
                                    ? null
                                    : () => _unsnoozeAndClose(
                                        context,
                                        ref,
                                        email,
                                      ),
                                child: Icon(
                                  Icons.close_rounded,
                                  size: 13,
                                  color: mutedColor,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      buildSnoozeBannerPill(),
                    ],
                  ],
                ),
              ),
              if (status != null) ...[
                const SizedBox(width: 10),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: isDark ? BNXColors.darkBg : BNXColors.lightBg,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    isSnoozed ? 'SNOOZED' : status,
                    style: TextStyle(
                      fontSize: 11,
                      color: mutedColor,
                      fontWeight: FontWeight.w600,
                      letterSpacing: isSnoozed ? 0.5 : 0,
                    ),
                  ),
                ),
              ],
            ],
          ),
          if (email.labels.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final label in email.labels)
                  LabelChip(
                    labelName: label,
                    customColor:
                        ref
                            .watch(customLabelsProvider)
                            .where(
                              (item) =>
                                  item.name.toLowerCase() ==
                                      label.toLowerCase() ||
                                  item.id.toLowerCase() == label.toLowerCase(),
                            )
                            .firstOrNull
                            ?.color ??
                        BNXColors.lightPrimary,
                  ),
              ],
            ),
          ],
        ],
      );
    }

    Widget buildSender() {
      final date = Text(
        _formatFullDate(email.date),
        style: TextStyle(color: mutedColor, fontSize: 12),
      );
      final rawSenderEmail = email.senderEmail.trim();
      final displaySenderName = _resolveSenderDisplayName(
        email.senderName,
        rawSenderEmail,
      );
      final showSenderEmail =
          rawSenderEmail.isNotEmpty &&
          rawSenderEmail.toLowerCase() != displaySenderName.toLowerCase();
      final fromLabel = showSenderEmail
          ? (displaySenderName.isNotEmpty
                ? '$displaySenderName <$rawSenderEmail>'
                : rawSenderEmail)
          : (displaySenderName.isNotEmpty ? displaySenderName : rawSenderEmail);

      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AvatarWidget(
            name: displaySenderName,
            avatarUrl: email.avatar,
            size: 42,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 3,
                    children: [
                      Text(
                        displaySenderName,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (showSenderEmail)
                        Text(
                          '<$rawSenderEmail>',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: mutedColor, fontSize: 12),
                        ),
                      if (showSubscription)
                        _buildUnsubscribeBadge(
                          context: context,
                          ref: ref,
                          email: email,
                          isUnsubscribed: isUnsubscribed,
                          isPending: isPending,
                          isDark: isDark,
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  _RecipientDetailsDropdown(
                    fromLabel: fromLabel,
                    toLabel: email.recipient.isEmpty ? 'me' : email.recipient,
                    ccLabel: email.cc.trim(),
                    bccLabel: canViewBcc ? email.bcc.trim() : '',
                    dateLabel: _formatFullDate(email.date),
                    subjectLabel: email.subject,
                    isDark: isDark,
                  ),
                ],
              ),
            ),
          ),
          if (!isMobile) ...[
            const SizedBox(width: 12),
            Padding(padding: const EdgeInsets.only(top: 8), child: date),
          ],
          if (!isScheduled) buildMessageMenu(),
        ],
      );
    }

    Widget buildScheduleActions() => Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          'Scheduled for ${_formatFullDate(email.date)}',
          style: TextStyle(color: mutedColor),
        ),
        if (canManage) ...[
          TextButton.icon(
            onPressed: () {
              mail().sendScheduledEmailNow(email);
              _closeDetail();
            },
            icon: const Icon(Icons.send_outlined, size: 17),
            label: const Text('Send Now'),
          ),
          TextButton(
            onPressed: () {
              mail().cancelScheduledEmail(email.id);
              _closeDetail();
            },
            child: const Text('Cancel schedule'),
          ),
        ],
      ],
    );

    Widget buildPlaceholderPreview(AttachmentModel att, bool isDark) {
      final isPdf =
          att.fileType == 'PDF' || att.fileName.toLowerCase().endsWith('.pdf');
      return Container(
        height: 180,
        width: double.infinity,
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF1F5F9),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              isPdf
                  ? Icons.picture_as_pdf_rounded
                  : Icons.insert_drive_file_rounded,
              size: 48,
              color: isPdf ? Colors.red : const Color(0xFF195BAC),
            ),
            const SizedBox(height: 8),
            Text(
              att.fileName,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white70 : Colors.black87,
              ),
            ),
            Text(
              att.fileType,
              style: TextStyle(
                fontSize: 11,
                color: isDark ? Colors.white38 : Colors.grey.shade600,
              ),
            ),
          ],
        ),
      );
    }

    final attachmentFolder = email.isSent
        ? 'Sent'
        : email.isTrash
        ? 'Trash'
        : email.isArchive
        ? 'Archive'
        : email.isDraft
        ? 'Drafts'
        : 'INBOX';

    Future<void> triggerAttachmentDownload(
      BuildContext context,
      AttachmentModel att,
    ) async {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(child: Text('Downloading "${att.fileName}"...')),
            ],
          ),
          duration: const Duration(seconds: 15),
        ),
      );

      final savedPath = await AttachmentDownloader.downloadAndSave(
        att,
        emailId: email.id,
        folder: attachmentFolder,
        ownerEmail: email.ownerEmail,
      );

      if (!context.mounted) return;
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      if (savedPath != null) {
        final displayName = savedPath
            .split(kIsWeb ? '/' : Platform.pathSeparator)
            .last;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFF16A34A),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '✓ Downloaded $displayName',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 2),
                Text(
                  savedPath,
                  style: const TextStyle(fontSize: 11, color: Colors.white70),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
            duration: const Duration(seconds: 5),
            action: SnackBarAction(
              label: 'OK',
              textColor: Colors.white,
              onPressed: () {},
            ),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.red,
            content: Text(
              'Failed to download ${att.fileName}. Please check connection.',
            ),
          ),
        );
      }
    }

    void showAttachmentPreviewDialog(
      BuildContext context,
      AttachmentModel att,
      bool isDark,
    ) {
      final isImage =
          att.fileType == 'IMG' ||
          att.fileName.toLowerCase().endsWith('.png') ||
          att.fileName.toLowerCase().endsWith('.jpg') ||
          att.fileName.toLowerCase().endsWith('.jpeg') ||
          att.fileName.toLowerCase().endsWith('.webp') ||
          att.fileName.toLowerCase().endsWith('.gif');
      final isPdf =
          att.fileType == 'PDF' || att.fileName.toLowerCase().endsWith('.pdf');

      showDialog(
        context: context,
        builder: (ctx) => Dialog(
          backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          child: Container(
            constraints: const BoxConstraints(maxWidth: 550),
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      isImage
                          ? Icons.image_rounded
                          : (isPdf
                                ? Icons.picture_as_pdf_rounded
                                : Icons.insert_drive_file_rounded),
                      color: isImage
                          ? Colors.blue
                          : (isPdf ? Colors.red : Colors.amber.shade700),
                      size: 24,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        att.fileName,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: isDark ? Colors.white : Colors.black87,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () => Navigator.of(ctx).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (isImage) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: SmartImageWidget(
                      attachment: att,
                      emailId: email.id,
                      ownerEmail: email.ownerEmail,
                      folder: attachmentFolder,
                      height: 320,
                      width: double.infinity,
                      fit: BoxFit.contain,
                    ),
                  ),
                ] else ...[
                  buildPlaceholderPreview(att, isDark),
                ],
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Size: ${att.fileSize}',
                      style: TextStyle(
                        fontSize: 12,
                        color: isDark ? Colors.white60 : Colors.grey.shade700,
                      ),
                    ),
                    ElevatedButton.icon(
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        triggerAttachmentDownload(context, att);
                      },
                      icon: const Icon(Icons.download_rounded, size: 18),
                      label: const Text('Download'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF195BAC),
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    }

    // Attachments Section
    Widget buildAttachments() {
      if (email.attachments.isEmpty) return const SizedBox.shrink();

      final cardWidth = isMobile
          ? ((screenWidth - 72) / 2).clamp(112.0, 180.0)
          : 210.0;

      return Padding(
        padding: const EdgeInsets.only(bottom: 20.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'ATTACHMENTS (${email.attachments.length})',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 12,
                letterSpacing: 0.5,
                color: isDark
                    ? BNXColors.darkTextSecondary
                    : BNXColors.lightTextSecondary,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: email.attachments.map((att) {
                final isImage =
                    att.fileType == 'IMG' ||
                    att.fileName.toLowerCase().endsWith('.png') ||
                    att.fileName.toLowerCase().endsWith('.jpg') ||
                    att.fileName.toLowerCase().endsWith('.jpeg') ||
                    att.fileName.toLowerCase().endsWith('.webp') ||
                    att.fileName.toLowerCase().endsWith('.gif');

                return Container(
                  width: cardWidth,
                  height: 152,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF1E293B) : Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: isDark
                          ? const Color(0xFF334155)
                          : const Color(0xFFE2E8F0),
                      width: 1,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: isDark ? 0.2 : 0.03,
                        ),
                        blurRadius: 4,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Top Half: Preview Area (Thumbnail or File Icon with Badge)
                      Expanded(
                        child: GestureDetector(
                          onTap: () =>
                              showAttachmentPreviewDialog(context, att, isDark),
                          child: Container(
                            width: double.infinity,
                            color: isDark
                                ? const Color(0xFF0F172A)
                                : const Color(0xFFF1F5F9),
                            child: isImage
                                ? SmartImageWidget(
                                    attachment: att,
                                    emailId: email.id,
                                    ownerEmail: email.ownerEmail,
                                    folder: attachmentFolder,
                                    height: double.infinity,
                                    width: double.infinity,
                                    fit: BoxFit.cover,
                                  )
                                : Center(
                                    child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Transform.rotate(
                                          angle: -0.5,
                                          child: Icon(
                                            Icons.attach_file_rounded,
                                            size: 28,
                                            color: isDark
                                                ? const Color(0xFF94A3B8)
                                                : const Color(0xFF64748B),
                                          ),
                                        ),
                                        const SizedBox(height: 6),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: isDark
                                                ? const Color(0xFF334155)
                                                : const Color(0xFFE2E8F0),
                                            borderRadius: BorderRadius.circular(
                                              8,
                                            ),
                                          ),
                                          child: Text(
                                            att.fileType.isNotEmpty
                                                ? att.fileType.toUpperCase()
                                                : 'FILE',
                                            style: TextStyle(
                                              fontSize: 9,
                                              fontWeight: FontWeight.bold,
                                              letterSpacing: 0.5,
                                              color: isDark
                                                  ? Colors.white70
                                                  : const Color(0xFF475569),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                          ),
                        ),
                      ),
                      // Bottom Half: File Name, Subtitle and Action Icons
                      Container(
                        height: 56,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: isDark
                              ? const Color(0xFF1E293B)
                              : Colors.white,
                          border: Border(
                            top: BorderSide(
                              color: isDark
                                  ? const Color(0xFF334155)
                                  : const Color(0xFFE2E8F0),
                              width: 0.8,
                            ),
                          ),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    att.fileName,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: isDark
                                          ? Colors.white
                                          : const Color(0xFF0F172A),
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    isImage
                                        ? 'Image File'
                                        : (att.fileType.isNotEmpty &&
                                                  att.fileType != 'FILE'
                                              ? '${att.fileType} File'
                                              : 'File File'),
                                    style: TextStyle(
                                      fontSize: 10,
                                      color: isDark
                                          ? BNXColors.darkTextSecondary
                                          : BNXColors.lightTextSecondary,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 4),
                            // Preview / Eye Button
                            Material(
                              color: Colors.transparent,
                              child: InkWell(
                                onTap: () => showAttachmentPreviewDialog(
                                  context,
                                  att,
                                  isDark,
                                ),
                                borderRadius: BorderRadius.circular(16),
                                child: Padding(
                                  padding: const EdgeInsets.all(5),
                                  child: Icon(
                                    Icons.visibility_outlined,
                                    size: 16,
                                    color: isDark
                                        ? BNXColors.darkTextSecondary
                                        : const Color(0xFF64748B),
                                  ),
                                ),
                              ),
                            ),
                            // Download Button
                            Material(
                              color: Colors.transparent,
                              child: InkWell(
                                onTap: () =>
                                    triggerAttachmentDownload(context, att),
                                borderRadius: BorderRadius.circular(16),
                                child: Padding(
                                  padding: const EdgeInsets.all(5),
                                  child: Icon(
                                    Icons.download_rounded,
                                    size: 16,
                                    color: isDark
                                        ? BNXColors.darkTextSecondary
                                        : const Color(0xFF64748B),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
          ],
        ),
      );
    }

    void openAdjacent(int offset) {
      if (navigation == null) return;
      final index = navigation.index + offset;
      final target = navigation.messages[index];
      context.pushReplacement(
        '/email/${Uri.encodeComponent(target.id)}',
        extra: EmailDetailNavigation(
          folder: navigation.folder,
          messages: navigation.messages,
          index: index,
        ).toExtra(),
      );
    }

    Widget buildBottomActions() => Container(
      decoration: BoxDecoration(
        color: isDark
            ? BNXColors.darkBg.withValues(alpha: 0.35)
            : BNXColors.lightBg,
        borderRadius: BorderRadius.circular(12),
      ),
      padding: EdgeInsets.symmetric(horizontal: isMobile ? 8 : 14, vertical: 6),
      child: Wrap(
        spacing: 10,
        runSpacing: 2,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (!isScheduled)
            for (final action in [reply, forward])
              OutlinedButton.icon(
                onPressed: action.run,
                icon: Icon(action.icon, size: 18),
                label: Text(action.label),
                style: OutlinedButton.styleFrom(
                  foregroundColor: isDark
                      ? BNXColors.darkTextPrimary
                      : BNXColors.lightTextPrimary,
                  backgroundColor: surfaceColor,
                  side: BorderSide(color: borderColor),
                ),
              ),
          if (navigation != null && navigation.messages.length > 1)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${navigation.index + 1} of ${navigation.messages.length}',
                  style: TextStyle(color: mutedColor),
                ),
                IconButton(
                  tooltip: 'Previous message',
                  onPressed: navigation.index > 0
                      ? () => openAdjacent(-1)
                      : null,
                  icon: const Icon(Icons.chevron_left_rounded),
                ),
                IconButton(
                  tooltip: 'Next message',
                  onPressed: navigation.index + 1 < navigation.messages.length
                      ? () => openAdjacent(1)
                      : null,
                  icon: const Icon(Icons.chevron_right_rounded),
                ),
              ],
            ),
        ],
      ),
    );

    final contentInset = isMobile ? 14.0 : 28.0;
    return Column(
      children: [
        buildToolbar(),
        Expanded(
          child: ListView(
            key: ValueKey(email.id),
            padding: EdgeInsets.fromLTRB(
              isMobile ? 10 : 28,
              isMobile ? 12 : 30,
              isMobile ? 10 : 28,
              MediaQuery.paddingOf(context).bottom + 24,
            ),
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1060),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Card(
                        color: surfaceColor,
                        surfaceTintColor: Colors.transparent,
                        shadowColor: isDark
                            ? Colors.black
                            : const Color(0x24334460),
                        elevation: isMobile ? 0 : 2,
                        margin: EdgeInsets.zero,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(
                            isMobile ? 14 : 22,
                          ),
                          side: BorderSide(color: borderColor),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: contentInset,
                                vertical: isMobile ? 14 : 20,
                              ),
                              child: buildSubject(),
                            ),
                            Divider(height: 1, color: borderColor),
                            Padding(
                              padding: EdgeInsets.fromLTRB(
                                contentInset,
                                16,
                                contentInset,
                                isMobile ? 18 : 26,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  buildSender(),
                                  if (isScheduled) buildScheduleActions(),
                                  const SizedBox(height: 12),
                                  Divider(height: 1, color: borderColor),
                                  const SizedBox(height: 16),
                                  EmailHtmlView(
                                    html: email.htmlBody,
                                    text: email.body,
                                    isDark: isDark,
                                  ),
                                  if (email.attachments.isNotEmpty) ...[
                                    const SizedBox(height: 16),
                                    Divider(height: 1, color: borderColor),
                                    const SizedBox(height: 12),
                                    buildAttachments(),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (_showInlineComposer)
                        Padding(
                          key: _inlineComposerKey,
                          padding: const EdgeInsets.only(top: 12),
                          child: _InlineReplyCard(
                            email: email,
                            isDark: isDark,
                            isMobile: isMobile,
                            mode: _composerMode,
                            formattedDate: _formatFullDate(email.date),
                            onSwitchMode: (mode) =>
                                setState(() => _composerMode = mode),
                            onClose: () =>
                                setState(() => _showInlineComposer = false),
                          ),
                        )
                      else if (!isScheduled ||
                          (navigation?.messages.length ?? 0) > 1) ...[
                        const SizedBox(height: 10),
                        buildBottomActions(),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildUnsubscribeBadge({
    required BuildContext context,
    required WidgetRef ref,
    required EmailModel email,
    required bool isUnsubscribed,
    required bool isPending,
    required bool isDark,
  }) {
    final bgColor = isUnsubscribed
        ? (isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9))
        : (isDark
              ? const Color(0xFF451A1A).withValues(alpha: 0.6)
              : const Color(0xFFFDE8E8));
    final textColor = isUnsubscribed
        ? (isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B))
        : (isDark ? const Color(0xFFF87171) : const Color(0xFFE53935));
    final labelText = isUnsubscribed ? 'Unsubscribed' : 'Unsubscribe';

    return Tooltip(
      message: isUnsubscribed
          ? 'Sender is unsubscribed. Click to resubscribe.'
          : 'Unsubscribe from this sender',
      child: MouseRegion(
        cursor: isPending ? SystemMouseCursors.basic : SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: isPending
              ? null
              : () => _handleSubscriptionAction(
                  context,
                  ref,
                  email: email,
                  isUnsubscribed: isUnsubscribed,
                ),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
            decoration: BoxDecoration(
              color: bgColor,
              borderRadius: BorderRadius.circular(14),
              border: isUnsubscribed
                  ? Border.all(
                      color: isDark
                          ? const Color(0xFF334155)
                          : const Color(0xFFCBD5E1),
                      width: 0.5,
                    )
                  : null,
            ),
            child: isPending
                ? SizedBox(
                    width: 10,
                    height: 10,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.5,
                      valueColor: AlwaysStoppedAnimation<Color>(textColor),
                    ),
                  )
                : Text(
                    labelText,
                    style: TextStyle(
                      color: textColor,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.1,
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  Future<void> _handleSubscriptionAction(
    BuildContext context,
    WidgetRef ref, {
    required EmailModel email,
    required bool isUnsubscribed,
  }) async {
    final senderEmail = email.senderEmail.trim();
    if (senderEmail.isEmpty) return;
    final displayName = email.senderName.trim().isNotEmpty
        ? email.senderName.trim()
        : senderEmail;

    final scaffoldMessenger = ScaffoldMessenger.of(context);

    if (!isUnsubscribed) {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          title: Text(
            'Unsubscribe from $displayName?',
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
          ),
          content: Text(
            'Are you sure you want to unsubscribe from $senderEmail?\n\nYou can manage your subscriptions at any time in the Subscriptions section.',
            style: const TextStyle(fontSize: 14),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFE53935),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Unsubscribe'),
            ),
          ],
        ),
      );

      if (confirm != true) return;

      scaffoldMessenger.hideCurrentSnackBar();
      final res = await ref
          .read(subscriptionProvider.notifier)
          .unsubscribe(senderEmail);

      if (res.success) {
        final messenger = scaffoldMessenger;
        messenger.showSnackBar(
          SnackBar(
            content: Text('Unsubscribed from $displayName'),
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 4),
            persist: false,
            action: SnackBarAction(
              label: 'Undo',
              textColor: Colors.amberAccent,
              onPressed: () {
                ref.read(subscriptionProvider.notifier).subscribe(senderEmail);
              },
            ),
          ),
        );
        Future.delayed(const Duration(seconds: 4, milliseconds: 200), () {
          if (context.mounted) {
            try {
              messenger.hideCurrentSnackBar();
            } catch (_) {}
          }
        });
      } else {
        scaffoldMessenger.showSnackBar(
          SnackBar(
            content: Text(
              res.message ?? 'Failed to unsubscribe from $displayName',
            ),
            backgroundColor: Colors.redAccent,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } else {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          title: Text(
            'Resubscribe to $displayName?',
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
          ),
          content: Text(
            'Do you want to resubscribe to $senderEmail and receive messages again?',
            style: const TextStyle(fontSize: 14),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF10B981),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Resubscribe'),
            ),
          ],
        ),
      );

      if (confirm != true) return;

      scaffoldMessenger.hideCurrentSnackBar();
      final res = await ref
          .read(subscriptionProvider.notifier)
          .subscribe(senderEmail);

      if (res.success) {
        final messenger = scaffoldMessenger;
        messenger.showSnackBar(
          SnackBar(
            content: Text('Resubscribed to $displayName'),
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 4),
            persist: false,
            action: SnackBarAction(
              label: 'Undo',
              textColor: Colors.amberAccent,
              onPressed: () {
                ref
                    .read(subscriptionProvider.notifier)
                    .unsubscribe(senderEmail);
              },
            ),
          ),
        );
        Future.delayed(const Duration(seconds: 4, milliseconds: 200), () {
          if (context.mounted) {
            try {
              messenger.hideCurrentSnackBar();
            } catch (_) {}
          }
        });
      } else {
        scaffoldMessenger.showSnackBar(
          SnackBar(
            content: Text(
              res.message ?? 'Failed to resubscribe to $displayName',
            ),
            backgroundColor: Colors.redAccent,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }
}

class SmartImageWidget extends StatefulWidget {
  final AttachmentModel attachment;
  final String? emailId;
  final String? folder;
  final String? ownerEmail;
  final double? height;
  final double? width;
  final BoxFit fit;

  const SmartImageWidget({
    super.key,
    required this.attachment,
    this.emailId,
    this.folder,
    this.ownerEmail,
    this.height,
    this.width,
    this.fit = BoxFit.cover,
  });

  @override
  State<SmartImageWidget> createState() => _SmartImageWidgetState();
}

class _SmartImageWidgetState extends State<SmartImageWidget> {
  Uint8List? _bytes;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(SmartImageWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.attachment.fileName != widget.attachment.fileName ||
        oldWidget.attachment.filePath != widget.attachment.filePath) {
      _load();
    }
  }

  Future<void> _load() async {
    final b = await AttachmentDownloader.getAttachmentBytes(
      widget.attachment,
      emailId: widget.emailId,
      folder: widget.folder,
      ownerEmail: widget.ownerEmail,
    );
    if (mounted) {
      setState(() {
        _bytes = b;
        _loading = false;
      });
    }
  }

  Widget _errorPlaceholder() {
    return Container(
      height: widget.height ?? 240,
      width: widget.width ?? double.infinity,
      color: const Color(0xFFF1F5F9),
      child: const Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.photo_size_select_actual_outlined,
            size: 44,
            color: Colors.grey,
          ),
          SizedBox(height: 8),
          Text(
            'Image Attachment',
            style: TextStyle(fontSize: 12, color: Colors.grey),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return Container(
        height: widget.height ?? 240,
        width: widget.width ?? double.infinity,
        color: const Color(0xFFF1F5F9),
        child: const Center(
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: Color(0xFF195BAC),
          ),
        ),
      );
    }

    if (_bytes == null || _bytes!.isEmpty) {
      return _errorPlaceholder();
    }

    return Image.memory(
      _bytes!,
      height: widget.height,
      width: widget.width,
      fit: widget.fit,
      errorBuilder: (_, _, _) => _errorPlaceholder(),
    );
  }
}

class AttachmentDownloader {
  static final Map<
    (String?, int?, String?, String?, String, String?),
    Uint8List
  >
  _memoryCache = {};

  static Future<Uint8List?> getAttachmentBytes(
    AttachmentModel att, {
    String? emailId,
    String? folder,
    String? ownerEmail,
  }) async {
    final manager = AccountSessionManager.instance;
    final session = manager.requestSession;
    if (ownerEmail != null && ownerEmail != session?.email) {
      return manager.runForAccount(
        ownerEmail,
        () => getAttachmentBytes(att, emailId: emailId, folder: folder),
      );
    }
    final cacheKey = (
      session?.email,
      session?.credentialVersion,
      emailId,
      folder,
      att.fileName,
      att.filePath,
    );
    if (_memoryCache.containsKey(cacheKey)) {
      return _memoryCache[cacheKey];
    }

    final rawPath = att.filePath?.trim() ?? '';
    Uint8List? bytes;

    // 1. Base64
    if (rawPath.startsWith('data:image/') || _looksLikeBase64(rawPath)) {
      try {
        final cleanBase64 = rawPath.contains(',')
            ? rawPath.split(',').last
            : rawPath;
        final decoded = base64Decode(
          cleanBase64.replaceAll(RegExp(r'\s+'), ''),
        );
        if (decoded.isNotEmpty) {
          bytes = decoded;
        }
      } catch (_) {}
    }

    // 2. Local File
    if (bytes == null && rawPath.isNotEmpty && !rawPath.startsWith('http')) {
      try {
        final file = File(rawPath);
        if (await file.exists()) {
          bytes = await file.readAsBytes();
        }
      } catch (_) {}
    }

    // 3. Network API URLs using GET /api/mail/{uid}/attachments/{fileName}?folder={folder}
    if (bytes == null) {
      final cleanName = att.fileName.split('/').last.split('\\').last;
      final cleanUid = emailId != null ? MailRepository.cleanUid(emailId) : '';

      // Try the caller's folder first, then the common IMAP folders.
      final folders = <String>{
        if (folder != null && folder.isNotEmpty) folder,
        'INBOX',
        'Sent',
        'Archive',
        'Trash',
        'Drafts',
      }.toList();

      final candidateUrls = <String>[
        // Direct raw path if provided
        if (rawPath.startsWith('http://') || rawPath.startsWith('https://'))
          rawPath,
        if (rawPath.isNotEmpty && !rawPath.startsWith('http'))
          '${ApiClient.baseUrl}/${rawPath.startsWith('/') ? rawPath.substring(1) : rawPath}',

        // Documented download endpoint: /api/mail/{uid}/attachments/{fileName}?folder={folder}
        if (cleanUid.isNotEmpty)
          for (final f in folders) ...[
            '${ApiClient.baseUrl}/api/mail/$cleanUid/attachments/${Uri.encodeComponent(cleanName)}?folder=${Uri.encodeQueryComponent(f)}',
          ],
      ];

      for (final url in candidateUrls) {
        try {
          final res = await DioClient.instance.get<List<int>>(
            url,
            options: Options(
              extra: {'_session': session},
              responseType: ResponseType.bytes,
              receiveTimeout: const Duration(seconds: 60),
            ),
          );
          final data = res.data;
          if (res.statusCode == 200 && data != null && data.isNotEmpty) {
            bytes = Uint8List.fromList(data);
            break;
          }
        } catch (_) {}
      }
    }

    // Never fabricate bytes: a failed fetch must surface as a failed download.
    if (session != null && !manager.owns(session)) return null;
    if (session != null && bytes != null && bytes.isNotEmpty) {
      _memoryCache[cacheKey] = bytes;
    }
    return bytes;
  }

  static bool _looksLikeBase64(String str) {
    if (str.length < 40) return false;
    final clean = str.replaceAll(RegExp(r'\s+'), '');
    return RegExp(r'^[A-Za-z0-9+/=]+$').hasMatch(clean);
  }

  static Future<List<Directory>> _resolveDownloadDirs() async {
    final dirs = <Directory>[];
    if (!kIsWeb) {
      if (Platform.isAndroid) {
        // 1. Try public Download folder
        for (final p in const [
          '/storage/emulated/0/Download',
          '/sdcard/Download',
        ]) {
          dirs.add(Directory(p));
        }
        // 2. Try app-specific external Downloads folder (always accessible on Android without storage permissions)
        try {
          final appExtDownloads = await getExternalStorageDirectories(
            type: StorageDirectory.downloads,
          );
          if (appExtDownloads != null && appExtDownloads.isNotEmpty) {
            dirs.addAll(appExtDownloads);
          }
        } catch (_) {}
        // 3. Try app-specific external files folder
        try {
          final extDir = await getExternalStorageDirectory();
          if (extDir != null) {
            dirs.add(Directory('${extDir.path}/Download'));
            dirs.add(extDir);
          }
        } catch (_) {}
      } else if (Platform.isMacOS || Platform.isLinux || Platform.isWindows) {
        try {
          final d = await getDownloadsDirectory();
          if (d != null) dirs.add(d);
        } catch (_) {}
        final home =
            Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'];
        if (home != null) {
          dirs.add(Directory('$home${Platform.pathSeparator}Downloads'));
        }
      } else if (Platform.isIOS) {
        try {
          final docs = await getApplicationDocumentsDirectory();
          dirs.add(Directory('${docs.path}/Downloads'));
          dirs.add(docs);
        } catch (_) {}
      }

      // Universal fallbacks
      try {
        final docs = await getApplicationDocumentsDirectory();
        dirs.add(docs);
      } catch (_) {}
      dirs.add(Directory.systemTemp);
    }
    return dirs;
  }

  static Future<String?> downloadAndSave(
    AttachmentModel att, {
    String? emailId,
    String? folder,
    String? ownerEmail,
  }) async {
    try {
      final bytes = await getAttachmentBytes(
        att,
        emailId: emailId,
        folder: folder,
        ownerEmail: ownerEmail,
      );
      if (bytes == null || bytes.isEmpty) {
        debugPrint(
          '[DOWNLOAD ATTACHMENT ERROR] No bytes retrieved for ${att.fileName}',
        );
        return null;
      }

      final candidateDirs = await _resolveDownloadDirs();

      // Keep spaces/unicode; only strip characters illegal on any OS.
      var name = att.fileName
          .split('/')
          .last
          .split('\\')
          .last
          .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '_')
          .trim();
      if (name.isEmpty) name = 'attachment';

      // Never overwrite an existing file: report (1), (2), ...
      final dot = name.lastIndexOf('.');
      final stem = dot > 0 ? name.substring(0, dot) : name;
      final ext = dot > 0 ? name.substring(dot) : '';

      // Try writing to each candidate directory in order until one succeeds!
      for (final downloadDir in candidateDirs) {
        try {
          if (!await downloadDir.exists()) {
            await downloadDir.create(recursive: true);
          }

          var savePath = '${downloadDir.path}${Platform.pathSeparator}$name';
          var n = 1;
          while (await File(savePath).exists()) {
            savePath =
                '${downloadDir.path}${Platform.pathSeparator}$stem ($n)$ext';
            n++;
          }

          final file = File(savePath);
          await file.writeAsBytes(bytes, flush: true);
          debugPrint('[DOWNLOAD ATTACHMENT SUCCESS] Saved to $savePath');
          return savePath;
        } catch (e) {
          debugPrint(
            '[DOWNLOAD CANDIDATE ATTEMPT FAILED] ${downloadDir.path}: $e',
          );
          // Proceed to next directory candidate
        }
      }

      return null;
    } catch (e) {
      debugPrint('[DOWNLOAD ATTACHMENT ERROR] $e');
      return null;
    }
  }
}

class _RecipientDetailsDropdown extends StatefulWidget {
  final String fromLabel;
  final String toLabel;
  final String ccLabel;
  final String bccLabel;
  final String dateLabel;
  final String subjectLabel;
  final bool isDark;

  const _RecipientDetailsDropdown({
    required this.fromLabel,
    required this.toLabel,
    required this.ccLabel,
    required this.bccLabel,
    required this.dateLabel,
    required this.subjectLabel,
    required this.isDark,
  });

  @override
  State<_RecipientDetailsDropdown> createState() =>
      _RecipientDetailsDropdownState();
}

class _RecipientDetailsDropdownState extends State<_RecipientDetailsDropdown> {
  final LayerLink _layerLink = LayerLink();
  OverlayEntry? _overlayEntry;
  bool _isOpen = false;

  @override
  void dispose() {
    _closeOverlay(notify: false);
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _RecipientDetailsDropdown oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_overlayEntry == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _overlayEntry?.markNeedsBuild();
    });
  }

  void _toggleOverlay() {
    if (_isOpen) {
      _closeOverlay();
    } else {
      _openOverlay();
    }
  }

  void _openOverlay() {
    _closeOverlay(notify: false);
    final overlay = Overlay.of(context, rootOverlay: true);
    final mediaSize = MediaQuery.of(context).size;
    final screenW = mediaSize.width;
    final screenH = mediaSize.height;
    final cardWidth = screenW < 420
        ? (screenW - 32).clamp(240.0, 340.0)
        : 340.0;

    final box = context.findRenderObject() as RenderBox?;
    final anchorPos = box != null
        ? box.localToGlobal(Offset.zero)
        : Offset.zero;
    final anchorSize = box?.size ?? const Size(0, 20);
    final double left = (anchorPos.dx).clamp(
      16.0,
      (screenW - cardWidth - 16.0).clamp(16.0, screenW),
    );
    final double top = (anchorPos.dy + anchorSize.height + 6).clamp(
      16.0,
      (screenH - 220.0).clamp(16.0, screenH),
    );

    _overlayEntry = OverlayEntry(
      builder: (ctx) => Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: _closeOverlay,
              child: const SizedBox.expand(),
            ),
          ),
          Positioned(
            left: left,
            top: top,
            width: cardWidth,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: screenH - top - 12),
              child: Material(
                color: Colors.transparent,
                child: Container(
                  width: cardWidth,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    color: widget.isDark
                        ? const Color(0xFF1E293B)
                        : Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: widget.isDark
                          ? Colors.white.withValues(alpha: 0.12)
                          : const Color(0xFFE2E8F0),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: widget.isDark ? 0.35 : 0.12,
                        ),
                        blurRadius: 18,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _buildMetaRow(
                          'from:',
                          widget.fromLabel,
                          boldValue: true,
                        ),
                        _buildDivider(),
                        _buildMetaRow('to:', widget.toLabel),
                        if (widget.ccLabel.isNotEmpty) ...[
                          _buildDivider(),
                          _buildMetaRow('cc:', widget.ccLabel),
                        ],
                        if (widget.bccLabel.isNotEmpty) ...[
                          _buildDivider(),
                          _buildMetaRow('bcc:', widget.bccLabel),
                        ],
                        _buildDivider(),
                        _buildMetaRow('date:', widget.dateLabel),
                        _buildDivider(),
                        _buildMetaRow(
                          'subject:',
                          widget.subjectLabel,
                          boldValue: true,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
    overlay.insert(_overlayEntry!);
    if (mounted) setState(() => _isOpen = true);
  }

  void _closeOverlay({bool notify = true}) {
    _overlayEntry?.remove();
    _overlayEntry = null;
    if (notify && mounted) setState(() => _isOpen = false);
  }

  Widget _buildDivider() {
    return Divider(
      height: 12,
      thickness: 0.6,
      color: widget.isDark
          ? Colors.white.withValues(alpha: 0.08)
          : const Color(0xFFF1F5F9),
    );
  }

  Widget _buildMetaRow(String label, String value, {bool boldValue = false}) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 54,
          child: Text(
            label,
            textAlign: TextAlign.right,
            style: TextStyle(
              fontSize: 12,
              color: widget.isDark ? Colors.white54 : const Color(0xFF64748B),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: SelectableText(
            value,
            style: TextStyle(
              fontSize: 12,
              fontWeight: boldValue ? FontWeight.w600 : FontWeight.w400,
              color: widget.isDark ? Colors.white : const Color(0xFF0F172A),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return CompositedTransformTarget(
      link: _layerLink,
      child: InkWell(
        onTap: _toggleOverlay,
        borderRadius: BorderRadius.circular(4),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  'to ${widget.toLabel}',
                  style: TextStyle(
                    fontSize: 12,
                    color: widget.isDark
                        ? Colors.white54
                        : const Color(0xFF64748B),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 2),
              Icon(
                _isOpen
                    ? Icons.arrow_drop_up_rounded
                    : Icons.arrow_drop_down_rounded,
                size: 16,
                color: widget.isDark ? Colors.white54 : const Color(0xFF64748B),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InlineReplyCard extends ConsumerStatefulWidget {
  final EmailModel email;
  final bool isDark;
  final bool isMobile;
  final _InlineComposerMode mode;
  final String formattedDate;
  final ValueChanged<_InlineComposerMode> onSwitchMode;
  final VoidCallback onClose;

  const _InlineReplyCard({
    required this.email,
    required this.isDark,
    required this.isMobile,
    required this.mode,
    required this.formattedDate,
    required this.onSwitchMode,
    required this.onClose,
  });

  @override
  ConsumerState<_InlineReplyCard> createState() => _InlineReplyCardState();
}

class _InlineReplyCardState extends ConsumerState<_InlineReplyCard> {
  static const List<Color> _suggestionAvatarPalette = [
    Color(0xFF059669),
    Color(0xFF4F46E5),
    Color(0xFF0D9488),
    Color(0xFF2563EB),
    Color(0xFF7C3AED),
    Color(0xFF0284C7),
  ];

  late final TextEditingController _toCtrl;
  late final TextEditingController _ccCtrl;
  late final FocusNode _toFocus;
  late final RichTextEditingController _bodyCtrl;
  late final FocusNode _bodyFocus;
  final Object _forwardTapGroupId = Object();
  final Object _sigTapGroupId = Object();
  bool _showForwardSuggestions = false;
  int _highlightedSuggestionIndex = 0;
  final List<AttachmentModel> _attachments = [];
  (String, String)? _signature;
  List<SignatureModel> _fetchedSignatures = [];
  String? _signatureAccount;
  bool _loadingSignatures = false;
  bool _showSignaturePopover = false;
  bool _isSending = false;

  bool get _isForward => widget.mode == _InlineComposerMode.forward;
  bool get _isReplyAll => widget.mode == _InlineComposerMode.replyAll;

  static List<String> _extractEmails(String raw) {
    final result = <String>[];
    for (final part in raw.split(RegExp(r'[,;]'))) {
      final trimmed = part.trim();
      if (trimmed.isEmpty) continue;
      final match = RegExp(r'<([^>]+)>').firstMatch(trimmed);
      final addr = (match?.group(1) ?? trimmed).trim();
      if (addr.isNotEmpty) result.add(addr);
    }
    return result;
  }

  String get _replyRecipient {
    final account = ref.read(activeAccountProvider);
    return widget.email.isSentFrom(account.email)
        ? widget.email.recipient
        : widget.email.senderEmail;
  }

  ({String to, String cc}) _replyAllRecipients() {
    final account = ref.read(activeAccountProvider);
    final myEmail = account.email.trim().toLowerCase();
    final isFromMe = widget.email.isSentFrom(account.email);

    final toList = <String>[];
    final seen = <String>{};

    void addTo(String addr) {
      final norm = addr.trim().toLowerCase();
      if (norm.isEmpty || !seen.add(norm)) return;
      toList.add(addr.trim());
    }

    if (isFromMe) {
      for (final addr in _extractEmails(widget.email.recipient)) {
        addTo(addr);
      }
    } else if (widget.email.senderEmail.trim().isNotEmpty) {
      addTo(widget.email.senderEmail);
    }

    final ccList = <String>[];
    void addCc(String addr) {
      final norm = addr.trim().toLowerCase();
      if (norm.isEmpty || norm == myEmail || !seen.add(norm)) return;
      ccList.add(addr.trim());
    }

    for (final addr in _extractEmails(widget.email.recipient)) {
      addCc(addr);
    }
    for (final addr in _extractEmails(widget.email.cc)) {
      addCc(addr);
    }

    if (toList.isEmpty && ccList.isNotEmpty) {
      toList.addAll(ccList);
      ccList.clear();
    }

    return (to: toList.join(', '), cc: ccList.join(', '));
  }

  @override
  void initState() {
    super.initState();
    final ra = _isReplyAll ? _replyAllRecipients() : (to: '', cc: '');
    _toCtrl = TextEditingController(
      text: _isForward ? '' : (_isReplyAll ? ra.to : _replyRecipient),
    );
    _ccCtrl = TextEditingController(text: _isReplyAll ? ra.cc : '');
    _toFocus = FocusNode();
    _toFocus.addListener(_onToFocusChanged);
    _bodyCtrl = RichTextEditingController(
      text: _isForward
          ? '\n\n---------- Forwarded message ---------\n'
                'From: ${widget.email.senderName} <${widget.email.senderEmail}>\n'
                'Date: ${widget.formattedDate}\n'
                'Subject: ${widget.email.subject}\n\n${widget.email.body}'
          : '',
    );
    _bodyFocus = FocusNode();
  }

  void _onToFocusChanged() {
    if (!mounted) return;
    if (_toFocus.hasFocus && _isForward) {
      if (_toCtrl.text.trim().isNotEmpty) {
        setState(() => _showForwardSuggestions = true);
      }
    }
  }

  @override
  void didUpdateWidget(covariant _InlineReplyCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mode != widget.mode) {
      if (_isForward) {
        final ra = _replyAllRecipients();
        final currentTo = _toCtrl.text.trim();
        if (currentTo == _replyRecipient || currentTo == ra.to) {
          _toCtrl.clear();
        }
        _ccCtrl.clear();
        if (_bodyCtrl.text.trim().isEmpty) {
          _bodyCtrl.text =
              '\n\n---------- Forwarded message ---------\n'
              'From: ${widget.email.senderName} <${widget.email.senderEmail}>\n'
              'Date: ${widget.formattedDate}\n'
              'Subject: ${widget.email.subject}\n\n${widget.email.body}';
        }
      } else if (_isReplyAll) {
        final ra = _replyAllRecipients();
        _toCtrl.text = ra.to;
        _ccCtrl.text = ra.cc;
      } else {
        _toCtrl.text = _replyRecipient;
        _ccCtrl.clear();
      }
    }
  }

  @override
  void dispose() {
    _toFocus.removeListener(_onToFocusChanged);
    _toFocus.dispose();
    _toCtrl.dispose();
    _ccCtrl.dispose();
    _bodyCtrl.dispose();
    _bodyFocus.dispose();
    super.dispose();
  }

  List<RecipientSuggestion> _getForwardSuggestions() {
    if (!_isForward || !_showForwardSuggestions) return const [];
    final raw = _toCtrl.text;
    final parts = raw.split(',');
    final query = parts.last.trim();
    if (query.isEmpty) return const [];

    final existing = parts
        .take(parts.length - 1)
        .map((e) => e.trim().toLowerCase())
        .where((e) => e.isNotEmpty)
        .toSet();

    return collectRecipientSuggestions(
      query: query,
      emails: ref.watch(emailListProvider),
      connections: ref.watch(casboxConnectionsProvider),
      casboxMessages: ref.watch(casboxMessagesProvider),
      accounts: ref.watch(accountsProvider),
      currentUserEmail: ref.watch(activeAccountProvider).email,
      excludeEmails: existing,
    );
  }

  void _selectForwardSuggestion(RecipientSuggestion item) {
    final raw = _toCtrl.text;
    final lastComma = raw.lastIndexOf(',');
    final nextText = lastComma >= 0
        ? '${raw.substring(0, lastComma + 1).trimRight()} ${item.email}'
        : item.email;
    _toCtrl.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: nextText.length),
    );
    setState(() {
      _showForwardSuggestions = false;
      _highlightedSuggestionIndex = 0;
    });
  }

  Widget _buildForwardSuggestionTile(
    RecipientSuggestion item, {
    required bool isDark,
    required bool isHighlighted,
    required VoidCallback onTap,
  }) {
    final Color avatarColor = item.isNewEntry
        ? const Color(0xFF2563EB)
        : _suggestionAvatarPalette[item.email.hashCode.abs() %
              _suggestionAvatarPalette.length];

    final (Color badgeBg, Color badgeFg) = switch (item.source) {
      'Sent' =>
        isDark
            ? (
                const Color(0xFF064E3B).withValues(alpha: 0.45),
                const Color(0xFF6EE7B7),
              )
            : (const Color(0xFFECFDF5), const Color(0xFF059669)),
      'Contact' || 'Casbox' =>
        isDark
            ? (
                const Color(0xFF4C1D95).withValues(alpha: 0.45),
                const Color(0xFFC4B5FD),
              )
            : (const Color(0xFFF3E8FF), const Color(0xFF7C3AED)),
      'Draft' =>
        isDark
            ? (
                const Color(0xFF78350F).withValues(alpha: 0.45),
                const Color(0xFFFCD34D),
              )
            : (const Color(0xFFFEF3C7), const Color(0xFFD97706)),
      _ =>
        isDark
            ? (
                const Color(0xFF1E3A8A).withValues(alpha: 0.45),
                const Color(0xFF93C5FD),
              )
            : (const Color(0xFFEFF6FF), const Color(0xFF2563EB)),
    };

    final Color titleColor = item.isNewEntry
        ? (isDark ? const Color(0xFF93C5FD) : const Color(0xFF2563EB))
        : (isDark ? Colors.white : const Color(0xFF0F172A));

    return InkWell(
      canRequestFocus: false,
      onTap: onTap,
      hoverColor: isDark
          ? Colors.white.withValues(alpha: 0.06)
          : const Color(0xFFF1F6FF),
      child: Container(
        color: isHighlighted
            ? (isDark
                  ? Colors.white.withValues(alpha: 0.08)
                  : const Color(0xFFF1F6FF))
            : Colors.transparent,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: avatarColor,
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: item.isNewEntry
                  ? const Icon(
                      Icons.person_add_alt_1_outlined,
                      color: Colors.white,
                      size: 17,
                    )
                  : Text(
                      item.initials,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    item.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: titleColor,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    item.email,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: isDark ? Colors.white60 : const Color(0xFF64748B),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 3.5,
              ),
              decoration: BoxDecoration(
                color: badgeBg,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                item.source,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: badgeFg,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _normalizedSubject() {
    final subj = widget.email.subject.trim();
    if (_isForward) {
      return subj.toLowerCase().startsWith('fwd:') ? subj : 'Fwd: $subj';
    }
    return subj.toLowerCase().startsWith('re:') ? subj : 'Re: $subj';
  }

  Future<void> _sendReply() async {
    if (_isSending) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final to = _toCtrl.text.trim();
    final cc = _ccCtrl.text.trim();
    if (to.isEmpty || !to.contains('@')) {
      messenger?.showSnackBar(
        const SnackBar(content: Text('Please enter a valid recipient email.')),
      );
      return;
    }
    final rawText = _bodyCtrl.text.trim();
    if (rawText.isEmpty) {
      messenger?.showSnackBar(
        const SnackBar(content: Text('Please write a message before sending.')),
      );
      return;
    }

    setState(() => _isSending = true);
    final rawHtml = _bodyCtrl.toHtml();
    final sigText = _signature?.$1;
    final sigHtml = _signature?.$2;
    final htmlBody = (sigText == null || sigText.trim().isEmpty)
        ? rawHtml
        : '$rawHtml<br><br>--<br>${(sigHtml == null || sigHtml.isEmpty) ? sigText.replaceAll('\n', '<br>') : sigHtml}';

    try {
      final message = widget.email;
      final owner = message.ownerEmail;
      final appUiNotifier = ref.read(appUiProvider.notifier);
      final emailNotifier = ref.read(emailProvider.notifier);
      final activeEmail = ref.read(activeAccountProvider).email;
      final subject = _normalizedSubject();
      final attachmentsCopy = List<AttachmentModel>.from(_attachments);
      EmailModel? sentEmail;

      if (owner != null &&
          owner != AccountSessionManager.instance.activeAccountEmail) {
        await ref.read(allInboxesProvider.notifier).withOwner(
          message,
          () async {
            await MailRepository.sendEmail(
              to: to,
              cc: cc.isNotEmpty ? cc : null,
              subject: subject,
              content: htmlBody,
              isHtml: true,
              attachments: attachmentsCopy,
            );
          },
        );
      } else {
        sentEmail = await emailNotifier.composeEmail(
          to: to,
          cc: cc.isNotEmpty ? cc : null,
          subject: subject,
          body: htmlBody,
          isHtml: true,
          attachments: attachmentsCopy,
        );
      }
      if (!mounted) return;
      widget.onClose();
      if (sentEmail != null && messenger != null) {
        final capturedSent = sentEmail;
        showSendUndoSnackBar(
          messenger: messenger,
          sentEmail: capturedSent,
          sendId: emailNotifier.lastPendingSendId,
          ownerEmail: activeEmail,
          onUndo: (id) =>
              emailNotifier.undoSend(id, optimisticEmailId: capturedSent.id),
          onRestoreCompose: (undoData) {
            final restoredAttachments = parseUndoAttachments(
              undoData?['attachments'],
            );
            appUiNotifier.updateComposeDraft(
              to: undoData?['to']?.toString() ?? to,
              cc: undoData?['cc']?.toString() ?? cc,
              bcc: undoData?['bcc']?.toString() ?? '',
              subject: undoData?['subject']?.toString() ?? subject,
              body: undoData?['body']?.toString() ?? htmlBody,
              draftId:
                  (undoData?['draftUid'] ?? undoData?['draftId'] ?? '')
                      ?.toString() ??
                  '',
              attachments: restoredAttachments.isNotEmpty
                  ? restoredAttachments
                  : attachmentsCopy,
            );
            appUiNotifier.setComposeStatus(ComposeStatus.normal);
          },
        );
      } else {
        messenger?.showSnackBar(
          SnackBar(
            content: Text(
              _isForward ? 'Message forwarded.' : 'Reply sent.',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) setState(() => _isSending = false);
      if (e is ApiException && e.suppressToast) return;
      final errMsg = e is ApiException
          ? e.message
          : e.toString().replaceFirst('Exception: ', '').trim();
      final displayMsg = errMsg.isEmpty
          ? 'Failed to send. Please try again.'
          : (errMsg.toLowerCase().startsWith('failed to send')
                ? errMsg
                : 'Failed to send email: $errMsg');
      messenger?.showSnackBar(
        SnackBar(
          content: Text(displayMsg),
          backgroundColor: mounted ? Theme.of(context).colorScheme.error : null,
          duration: const Duration(seconds: 6),
        ),
      );
    }
  }

  Future<void> _pickAttachments() async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final r = await FilePicker.platform.pickFiles(allowMultiple: true);
      if (r != null && r.files.isNotEmpty && mounted) {
        setState(() {
          for (final f in r.files) {
            if (f.path == null) continue;
            _attachments.add(
              AttachmentModel(
                fileName: f.name,
                fileType: f.extension ?? 'bin',
                fileSize: f.size >= 1 << 20
                    ? '${(f.size / (1 << 20)).toStringAsFixed(1)} MB'
                    : f.size >= 1 << 10
                    ? '${(f.size / (1 << 10)).toStringAsFixed(0)} KB'
                    : '${f.size} B',
                filePath: f.path,
              ),
            );
          }
        });
      }
    } catch (e) {
      messenger?.showSnackBar(
        SnackBar(content: Text('Failed to pick file: $e')),
      );
    }
  }

  String _cleanHtml(String html) {
    if (html.isEmpty) return '';
    return html
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'</p>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'<[^>]*>'), '')
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .trim();
  }

  Future<void> _toggleSignaturePopover() async {
    final opening = !_showSignaturePopover;
    setState(() {
      _showSignaturePopover = opening;
    });
    if (opening &&
        ref.read(settingsProvider).signatures.isEmpty &&
        !_loadingSignatures) {
      setState(() => _loadingSignatures = true);
      try {
        final account = ref.read(activeAccountProvider).email;
        final sigs = await SettingsRepository.getSignatures();
        if (mounted && ref.read(activeAccountProvider).email == account) {
          setState(() {
            _fetchedSignatures = sigs;
            _signatureAccount = account;
          });
        }
      } catch (_) {
      } finally {
        if (mounted) setState(() => _loadingSignatures = false);
      }
    }
  }

  void _selectSignature(SignatureModel sig) {
    var cleaned = _cleanHtml(sig.content);
    if (cleaned.isEmpty && sig.name.isNotEmpty) {
      cleaned = sig.name;
    }
    setState(() {
      _signature = (cleaned, sig.content);
      _showSignaturePopover = false;
    });
  }

  Widget _buildSignaturePopover({
    required bool isDark,
    required List<SignatureModel> signatures,
  }) {
    final activeSigText = _signature?.$1;
    return Positioned(
      right: 0,
      bottom: 44,
      child: TapRegion(
        groupId: _sigTapGroupId,
        onTapOutside: (_) {
          if (_showSignaturePopover) {
            setState(() => _showSignaturePopover = false);
          }
        },
        child: Material(
          color: isDark ? const Color(0xFF1E293B) : Colors.white,
          elevation: 10,
          shadowColor: Colors.black.withValues(alpha: isDark ? 0.45 : 0.16),
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: Container(
            width: 248,
            constraints: const BoxConstraints(maxHeight: 220),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF1E293B) : Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                  child: Text(
                    'SIGNATURES',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.6,
                      color: isDark ? Colors.white54 : const Color(0xFF64748B),
                    ),
                  ),
                ),
                Divider(
                  height: 1,
                  color: isDark ? Colors.white10 : const Color(0xFFF1F5F9),
                ),
                if (_loadingSignatures)
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Center(
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  )
                else if (signatures.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text(
                      'No signatures configured',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: isDark
                            ? Colors.white54
                            : const Color(0xFF64748B),
                      ),
                    ),
                  )
                else
                  Flexible(
                    child: ListView(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      shrinkWrap: true,
                      children: [
                        for (final sig in signatures)
                          InkWell(
                            onTap: () => _selectSignature(sig),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Row(
                                          children: [
                                            Flexible(
                                              child: Text(
                                                sig.name.isNotEmpty
                                                    ? sig.name
                                                    : 'Signature',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 12.5,
                                                  fontWeight: FontWeight.w600,
                                                  color: isDark
                                                      ? Colors.white
                                                      : const Color(0xFF0F172A),
                                                ),
                                              ),
                                            ),
                                            if (sig.isDefault) ...[
                                              const SizedBox(width: 6),
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 6,
                                                      vertical: 1.5,
                                                    ),
                                                decoration: BoxDecoration(
                                                  color: const Color(
                                                    0xFF2563EB,
                                                  ).withValues(alpha: 0.12),
                                                  borderRadius:
                                                      BorderRadius.circular(6),
                                                ),
                                                child: const Text(
                                                  'Default',
                                                  style: TextStyle(
                                                    fontSize: 10,
                                                    fontWeight: FontWeight.w600,
                                                    color: Color(0xFF2563EB),
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                        if (_cleanHtml(sig.content).isNotEmpty)
                                          Padding(
                                            padding: const EdgeInsets.only(
                                              top: 2,
                                            ),
                                            child: Text(
                                              _cleanHtml(
                                                sig.content,
                                              ).replaceAll('\n', ' '),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 11,
                                                color: isDark
                                                    ? Colors.white54
                                                    : const Color(0xFF64748B),
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                  if (activeSigText == _cleanHtml(sig.content))
                                    const Icon(
                                      Icons.check_rounded,
                                      size: 15,
                                      color: Color(0xFF2563EB),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        if (activeSigText != null &&
                            activeSigText.trim().isNotEmpty) ...[
                          Divider(
                            height: 8,
                            color: isDark
                                ? Colors.white10
                                : const Color(0xFFF1F5F9),
                          ),
                          InkWell(
                            onTap: () => setState(() {
                              _signature = null;
                              _showSignaturePopover = false;
                            }),
                            child: const Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 7,
                              ),
                              child: Text(
                                'Remove signature',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFFEF4444),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = widget.isDark;
    final borderClr = isDark
        ? Colors.white.withValues(alpha: 0.10)
        : const Color(0xFFE2E8F0);
    final forwardSuggestions = _getForwardSuggestions();
    final settingsSigs = ref.watch(settingsProvider).signatures;
    final activeAcc = ref.watch(activeAccountProvider).email;
    final signatures = settingsSigs.isNotEmpty
        ? settingsSigs
        : (_signatureAccount == activeAcc
              ? _fetchedSignatures
              : const <SignatureModel>[]);
    return Container(
      padding: EdgeInsets.all(widget.isMobile ? 12 : 18),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderClr),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.04),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Top header: mode selector + recipient + close (X)
              Row(
                children: [
                  PopupMenuButton<_InlineComposerMode>(
                    tooltip: 'Switch Reply / Reply all / Forward',
                    onSelected: widget.onSwitchMode,
                    itemBuilder: (_) => const [
                      PopupMenuItem<_InlineComposerMode>(
                        value: _InlineComposerMode.reply,
                        child: Row(
                          children: [
                            Icon(Icons.reply_rounded, size: 18),
                            SizedBox(width: 8),
                            Text('Reply'),
                          ],
                        ),
                      ),
                      PopupMenuItem<_InlineComposerMode>(
                        value: _InlineComposerMode.replyAll,
                        child: Row(
                          children: [
                            Icon(Icons.reply_all_rounded, size: 18),
                            SizedBox(width: 8),
                            Text('Reply all'),
                          ],
                        ),
                      ),
                      PopupMenuItem<_InlineComposerMode>(
                        value: _InlineComposerMode.forward,
                        child: Row(
                          children: [
                            Icon(Icons.forward_rounded, size: 18),
                            SizedBox(width: 8),
                            Text('Forward'),
                          ],
                        ),
                      ),
                    ],
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 4,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _isForward
                                ? Icons.forward_rounded
                                : (_isReplyAll
                                      ? Icons.reply_all_rounded
                                      : Icons.reply_rounded),
                            size: 18,
                            color: isDark
                                ? Colors.white70
                                : const Color(0xFF475569),
                          ),
                          Icon(
                            Icons.arrow_drop_down_rounded,
                            size: 18,
                            color: isDark
                                ? Colors.white54
                                : const Color(0xFF64748B),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: _isForward
                        ? TapRegion(
                            groupId: _forwardTapGroupId,
                            onTapOutside: (_) {
                              if (_showForwardSuggestions) {
                                setState(() => _showForwardSuggestions = false);
                              }
                            },
                            child: TextField(
                              controller: _toCtrl,
                              focusNode: _toFocus,
                              keyboardType: TextInputType.emailAddress,
                              onChanged: (_) => setState(() {
                                _showForwardSuggestions = true;
                                _highlightedSuggestionIndex = 0;
                              }),
                              onSubmitted: (_) {
                                if (forwardSuggestions.isNotEmpty) {
                                  final idx = _highlightedSuggestionIndex.clamp(
                                    0,
                                    forwardSuggestions.length - 1,
                                  );
                                  _selectForwardSuggestion(
                                    forwardSuggestions[idx],
                                  );
                                }
                              },
                              style: TextStyle(
                                fontSize: 13.5,
                                color: isDark
                                    ? Colors.white
                                    : const Color(0xFF0F172A),
                              ),
                              decoration: InputDecoration(
                                isDense: true,
                                hintText: 'To recipient email...',
                                hintStyle: TextStyle(
                                  fontSize: 13,
                                  color: isDark
                                      ? Colors.white38
                                      : const Color(0xFF94A3B8),
                                ),
                                border: InputBorder.none,
                                contentPadding: const EdgeInsets.symmetric(
                                  vertical: 4,
                                ),
                              ),
                            ),
                          )
                        : Text(
                            _toCtrl.text.trim().isNotEmpty
                                ? _toCtrl.text.trim()
                                : _replyRecipient,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w500,
                              color: isDark
                                  ? Colors.white
                                  : const Color(0xFF1E293B),
                            ),
                          ),
                  ),
                  IconButton(
                    icon: Icon(
                      Icons.close_rounded,
                      size: 18,
                      color: isDark ? Colors.white54 : const Color(0xFF64748B),
                    ),
                    tooltip: 'Close',
                    onPressed: widget.onClose,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 30,
                      minHeight: 30,
                    ),
                  ),
                ],
              ),
              if (_isReplyAll && _ccCtrl.text.trim().isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4, left: 6, right: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Text(
                        'Cc:',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: isDark
                              ? Colors.white54
                              : const Color(0xFF64748B),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: _ccCtrl,
                          keyboardType: TextInputType.emailAddress,
                          style: TextStyle(
                            fontSize: 13,
                            color: isDark
                                ? Colors.white
                                : const Color(0xFF1E293B),
                          ),
                          decoration: const InputDecoration(
                            isDense: true,
                            border: InputBorder.none,
                            contentPadding: EdgeInsets.symmetric(vertical: 2),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 8),
              // Inline rich-text editor + ComposeDialog formatting toolbar
              Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: borderClr),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: _bodyCtrl,
                      focusNode: _bodyFocus,
                      minLines: 4,
                      maxLines: 10,
                      style: TextStyle(
                        fontSize: 14,
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                      ),
                      decoration: InputDecoration(
                        hintText: 'Write your email here...',
                        hintStyle: TextStyle(
                          fontSize: 14,
                          fontStyle: FontStyle.italic,
                          color: isDark
                              ? Colors.white38
                              : const Color(0xFF94A3B8),
                        ),
                        border: InputBorder.none,
                        contentPadding: const EdgeInsets.all(12),
                      ),
                    ),
                    Divider(height: 1, color: borderClr),
                    ComposeRichTextToolbar(
                      controller: _bodyCtrl,
                      focusNode: _bodyFocus,
                      isDark: isDark,
                      roundedTop: false,
                      roundedBottom: true,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              if (_signature != null && _signature!.$1.trim().isNotEmpty) ...[
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.04)
                        : const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: borderClr),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          '--\n${_signature!.$1}',
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: isDark
                                ? Colors.white60
                                : const Color(0xFF475569),
                          ),
                        ),
                      ),
                      InkWell(
                        onTap: () => setState(() => _signature = null),
                        borderRadius: BorderRadius.circular(4),
                        child: Padding(
                          padding: const EdgeInsets.all(2),
                          child: Icon(
                            Icons.close_rounded,
                            size: 15,
                            color: isDark
                                ? Colors.white54
                                : const Color(0xFF64748B),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
              ],
              if (_attachments.isNotEmpty) ...[
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (var i = 0; i < _attachments.length; i++)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.06)
                              : const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: borderClr),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.attach_file_rounded,
                              size: 14,
                              color: isDark
                                  ? Colors.white70
                                  : const Color(0xFF475569),
                            ),
                            const SizedBox(width: 4),
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 150),
                              child: Text(
                                _attachments[i].fileName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                  color: isDark
                                      ? Colors.white
                                      : const Color(0xFF1E293B),
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '(${_attachments[i].fileSize})',
                              style: TextStyle(
                                fontSize: 11,
                                color: isDark
                                    ? Colors.white54
                                    : const Color(0xFF64748B),
                              ),
                            ),
                            const SizedBox(width: 4),
                            InkWell(
                              onTap: () =>
                                  setState(() => _attachments.removeAt(i)),
                              borderRadius: BorderRadius.circular(4),
                              child: Icon(
                                Icons.close_rounded,
                                size: 14,
                                color: isDark
                                    ? Colors.white54
                                    : const Color(0xFF64748B),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
              ],
              // Bottom bar: Send pill + attach + insert signature + discard
              Row(
                children: [
                  Material(
                    color: const Color(0xFF1D4ED8),
                    borderRadius: BorderRadius.circular(20),
                    child: InkWell(
                      onTap: _isSending ? null : _sendReply,
                      borderRadius: BorderRadius.circular(20),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 9,
                        ),
                        child: Text(
                          _isSending ? 'Sending...' : 'Send',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    icon: Icon(
                      Icons.attach_file_rounded,
                      size: 19,
                      color: _attachments.isNotEmpty
                          ? const Color(0xFF2563EB)
                          : (isDark ? Colors.white60 : const Color(0xFF475569)),
                    ),
                    tooltip: 'Attach files',
                    onPressed: _isSending ? null : _pickAttachments,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 34,
                      minHeight: 34,
                    ),
                  ),
                  TapRegion(
                    groupId: _sigTapGroupId,
                    child: IconButton(
                      icon: Icon(
                        Icons.border_color_outlined,
                        size: 18,
                        color: (_signature != null || _showSignaturePopover)
                            ? const Color(0xFF2563EB)
                            : (isDark
                                  ? Colors.white60
                                  : const Color(0xFF475569)),
                      ),
                      tooltip: 'Insert signature',
                      onPressed: _isSending ? null : _toggleSignaturePopover,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 34,
                        minHeight: 34,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(
                      Icons.delete_outline_rounded,
                      size: 19,
                      color: Color(0xFFEF4444),
                    ),
                    tooltip: 'Discard draft',
                    onPressed: () async {
                      final confirmed = await confirmDiscardDraft(context);
                      if (confirmed && mounted) widget.onClose();
                    },
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 34,
                      minHeight: 34,
                    ),
                  ),
                ],
              ),
            ],
          ),
          if (_showSignaturePopover)
            _buildSignaturePopover(isDark: isDark, signatures: signatures),
          if (_isForward &&
              _showForwardSuggestions &&
              forwardSuggestions.isNotEmpty)
            Positioned(
              top: 44,
              left: 0,
              right: 0,
              child: TapRegion(
                groupId: _forwardTapGroupId,
                onTapOutside: (_) {
                  if (_showForwardSuggestions) {
                    setState(() => _showForwardSuggestions = false);
                  }
                },
                child: Material(
                  color: isDark ? const Color(0xFF1E293B) : Colors.white,
                  elevation: 10,
                  shadowColor: Colors.black.withValues(
                    alpha: isDark ? 0.45 : 0.16,
                  ),
                  borderRadius: BorderRadius.circular(14),
                  clipBehavior: Clip.antiAlias,
                  child: Container(
                    constraints: const BoxConstraints(maxHeight: 210),
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF1E293B) : Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: isDark
                            ? Colors.white12
                            : const Color(0xFFE2E8F0),
                      ),
                    ),
                    child: ListView.separated(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      shrinkWrap: true,
                      itemCount: forwardSuggestions.length,
                      separatorBuilder: (_, _) => Divider(
                        height: 1,
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.06)
                            : const Color(0xFFF1F5F9),
                      ),
                      itemBuilder: (context, index) {
                        final item = forwardSuggestions[index];
                        final isHighlighted =
                            index == _highlightedSuggestionIndex;
                        return _buildForwardSuggestionTile(
                          item,
                          isDark: isDark,
                          isHighlighted: isHighlighted,
                          onTap: () => _selectForwardSuggestion(item),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
