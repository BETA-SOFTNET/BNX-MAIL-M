import 'dart:ui' show ImageFilter;
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../data/email_provider.dart';
import '../../../data/app_state_provider.dart';
import '../../../data/settings_provider.dart';
import '../../../core/network/session_coordinator.dart';
import '../../../core/widgets/email_body.dart';
import '../../../core/widgets/email_tile.dart';
import '../../../core/widgets/trash_action_dialogs.dart';
import '../../../core/widgets/wallpaper_image.dart';
import '../../../core/widgets/create_label_dialog.dart';
import 'snooze_scheduler_dialog.dart';
import '../../../core/widgets/bnx_animations.dart';
import '../../../core/theme/colors.dart';
import '../../../models/email_model.dart';
import '../../../models/label_model.dart';
import '../../../models/account_model.dart';
import '../../../data/account_provider.dart';
import '../../../data/all_inboxes_provider.dart';
import '../../../data/account_scoped_selector.dart';
import 'templates_view.dart';
import 'subscriptions_view.dart';

final _mailboxPages = Provider((ref) => <(String, int, String, int), int>{});

class EmailListScreen extends ConsumerStatefulWidget {
  const EmailListScreen({super.key});

  @override
  ConsumerState<EmailListScreen> createState() => _EmailListScreenState();
}

class _EmailListScreenState extends ConsumerState<EmailListScreen>
    with SingleTickerProviderStateMixin {
  static const List<String> _tabs = ['Primary', 'Unread', 'Sent', 'Draft'];
  late TabController _tabController;
  final ScrollController _desktopScrollController = ScrollController();
  final ScrollController _mobileScrollController = ScrollController();
  final ScrollController _headerTabsScrollController = ScrollController();
  int _desktopCurrentPage = 1;
  (String, int, String, int)? _pageKey;

  void _changeDesktopPage(int page) {
    final key = _pageKey;
    if (key != null) ref.read(_mailboxPages)[key] = page;
    setState(() => _desktopCurrentPage = page);
  }

  List<String> _lastPublishedVisibleIds = const [];
  String? _lastTrackedFolder;
  String? _lastTrackedLabel;
  String? _lastTrackedSearch;
  int? _lastTrackedTab;
  EmailDateFilterOption? _lastTrackedDateFilter;
  DateTimeRange? _lastTrackedCustomRange;

  bool _isCustomizeTabsOpen = false;
  final Set<String> _enabledTabs = {'All', 'Important', 'Promotions', 'Social'};
  String _selectedDesktopTab = 'All';

  // All Mail filter state (Web toolbar: From, To, Date, More Filters)
  final GlobalKey _fromBtnKey = GlobalKey();
  final GlobalKey _toBtnKey = GlobalKey();
  final GlobalKey _dateBtnKey = GlobalKey();
  final GlobalKey _moreFiltersBtnKey = GlobalKey();
  final TextEditingController _fromFilterController = TextEditingController();
  final TextEditingController _toFilterController = TextEditingController();

  String? _allMailFromFilter;
  String? _allMailToFilter;
  String _allMailReadStatus = 'all'; // 'all', 'unread', 'read'
  bool _allMailHasAttachmentOnly = false;
  bool _allMailStarredOnly = false;
  String? _lastTrackedFromFilter;
  String? _lastTrackedToFilter;
  String _lastTrackedReadStatus = 'all';
  bool _lastTrackedHasAttachmentOnly = false;
  bool _lastTrackedStarredOnly = false;

  static const List<Map<String, dynamic>> _allAvailableTabs = [
    {
      'key': 'All',
      'label': 'All',
      'icon': Icons.check_box_outlined,
      'color': Color(0xFF64748B),
    },
    {
      'key': 'Important',
      'label': 'Important',
      'icon': Icons.play_arrow_rounded,
      'color': Color(0xFFF59E0B),
    },
    {
      'key': 'Promotions',
      'label': 'Promotions',
      'icon': Icons.local_offer_rounded,
      'color': Color(0xFF10B981),
    },
    {
      'key': 'Social',
      'label': 'Social',
      'icon': Icons.people_rounded,
      'color': Color(0xFF2563EB),
    },
    {
      'key': 'Updates',
      'label': 'Updates',
      'icon': Icons.info_rounded,
      'color': Color(0xFFF97316),
    },
    {
      'key': 'Job',
      'label': 'Job',
      'icon': Icons.work_rounded,
      'color': Color(0xFF0D9488),
    },
    {
      'key': 'Sent',
      'label': 'Sent',
      'icon': Icons.send_rounded,
      'color': Color(0xFF8B5CF6),
    },
    {
      'key': 'Drafts',
      'label': 'Drafts',
      'icon': Icons.folder_rounded,
      'color': Color(0xFF64748B),
    },
    {
      'key': 'Starred',
      'label': 'Starred',
      'icon': Icons.star_rounded,
      'color': Color(0xFFEAB308),
    },
    {
      'key': 'Trash',
      'label': 'Trash',
      'icon': Icons.delete_rounded,
      'color': Color(0xFFEF4444),
    },
  ];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: _tabs.length, vsync: this);
    _tabController.addListener(() {
      if (mounted && !_tabController.indexIsChanging) {
        if (_tabController.index == 1) {
          ref.read(emailProvider.notifier).forceRefreshFolder('Unread');
        }
        setState(() {});
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        var initialFolder = ref.read(appUiProvider).activeFolder;
        if (initialFolder == 'Casbox' ||
            initialFolder == 'Chat' ||
            initialFolder == 'Colab' ||
            initialFolder.trim().isEmpty) {
          initialFolder = 'Inbox';
        }
        if (initialFolder != 'Subscriptions' &&
            initialFolder != 'Templates' &&
            initialFolder != 'Storage') {
          _loadMailboxView(initialFolder);
        }
      }
    });
  }

  @override
  void dispose() {
    _desktopScrollController.dispose();
    _mobileScrollController.dispose();
    _headerTabsScrollController.dispose();
    _fromFilterController.dispose();
    _toFilterController.dispose();
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadMailboxView(String folder, {bool refresh = false}) {
    final notifier = ref.read(emailProvider.notifier);
    if (EmailModel.categoryName(folder) != null) {
      return notifier.fetchCategory(folder);
    }
    return (refresh || folder == 'Unread' || folder == 'Important')
        ? notifier.forceRefreshFolder(folder)
        : notifier.loadFolder(folder);
  }

  Future<void> _openDraftInCompose(EmailModel email, bool isDesktopOS) async {
    if (!email.isRead) {
      ref
          .read(emailProvider.notifier)
          .toggleRead(email.id, 'Draft', forceValue: true);
    }
    var resolved = email;
    if (!resolved.id.startsWith('local_') &&
        resolved.body.trim().isEmpty &&
        resolved.htmlBody.trim().isEmpty) {
      await ref
          .read(emailProvider.notifier)
          .fetchFullEmailDetails(resolved.id, 'Draft');
      if (!mounted) return;
      for (final e in ref.read(emailProvider).emails) {
        if (e.id == resolved.id || e.canonicalKey == resolved.canonicalKey) {
          resolved = e;
          break;
        }
      }
    }

    final cleanTo = resolved.recipient.trim() == '(No Recipient)'
        ? ''
        : resolved.recipient.trim();
    final cleanCc = resolved.cc.trim();
    final cleanBcc = resolved.bcc.trim();
    final cleanSubject = resolved.subject.trim() == '(No Subject)'
        ? ''
        : resolved.subject.trim();
    final cleanBody = resolved.htmlBody.isNotEmpty
        ? resolved.htmlBody
        : (resolved.body.trim() == '(No Content)' ? '' : resolved.body);

    ref.read(appUiProvider.notifier).clearComposeDraft();
    ref
        .read(appUiProvider.notifier)
        .updateComposeDraft(
          to: cleanTo,
          cc: cleanCc,
          bcc: cleanBcc,
          subject: cleanSubject,
          body: cleanBody,
          draftId: resolved.id,
        );

    if (isDesktopOS) {
      ref.read(appUiProvider.notifier).setComposeStatus(ComposeStatus.normal);
    } else {
      context.push('/compose');
    }
  }

  bool _isIncomingOrSelf(EmailModel e, AccountModel activeAccount) {
    // Assert folder provenance before any inbox/unread classification: the
    // merged cache also holds Sent/Draft rows which must never render here.
    if (!e.memberOfFolders.contains('Inbox') &&
        !e.memberOfFolders.contains('Unread')) {
      return false;
    }
    final userEmail = activeAccount.email.trim().toLowerCase();
    if (userEmail.isEmpty) return true;
    final senderEmail = e.senderEmail.trim().toLowerCase();
    final recipient = e.recipient.trim().toLowerCase();
    if (recipient == userEmail) return true;
    if (senderEmail != userEmail) return true;
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final uiState = ref.watch(appUiProvider);
    final activeAccount = ref.watch(activeAccountProvider);
    final activeEmailClean = activeAccount.email.trim().toLowerCase();
    final emails = ref.watch(emailListProvider).where((e) {
      if (activeEmailClean.isEmpty) return true;
      final owner = e.ownerEmail?.trim().toLowerCase() ?? '';
      return owner.isEmpty || owner == activeEmailClean;
    }).toList();
    final isDark = uiState.isDarkMode;
    final bool isDesktopOS =
        (!kIsWeb &&
            (defaultTargetPlatform == TargetPlatform.macOS ||
                defaultTargetPlatform == TargetPlatform.windows ||
                defaultTargetPlatform == TargetPlatform.linux)) ||
        (kIsWeb && MediaQuery.of(context).size.width >= 600);

    final String effectiveFolder;
    if (uiState.activeFolder == 'Casbox' ||
        uiState.activeFolder == 'Chat' ||
        uiState.activeFolder == 'Colab' ||
        uiState.activeFolder.trim().isEmpty) {
      effectiveFolder = 'Inbox';
    } else {
      effectiveFolder = uiState.activeFolder;
    }

    String rowSelectionKey(EmailModel email) =>
        AllInboxesNotifier.selectionKey(email, effectiveFolder);

    // Reactively load folder or category only when activeFolder changes
    ref.listen<String>(appUiProvider.select((s) => s.activeFolder), (
      previous,
      next,
    ) {
      if (previous != next) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!context.mounted) return;
          if (_isCustomizeTabsOpen ||
              (next == 'Inbox' || next == 'Primary') &&
                  _selectedDesktopTab != 'All') {
            setState(() {
              _isCustomizeTabsOpen = false;
              if (next == 'Inbox' || next == 'Primary') {
                _selectedDesktopTab = 'All';
              }
            });
          }
          if (next == 'All Inboxes' || next == 'All inboxes') {
            ref.read(allInboxesProvider.notifier).loadAllInboxes();
          } else if (next == 'Subscriptions' || next == 'Templates') {
            // Frontend views do not trigger mailbox folder loads
          } else if (next == 'Casbox' || next == 'Chat' || next == 'Colab') {
            // Non-mail sections do not trigger mailbox folder loads
          } else {
            _loadMailboxView(next);
          }
        });
      }
    });
    ref.listen<String?>(appUiProvider.select((s) => s.activeLabel), (
      previous,
      next,
    ) {
      if (previous != next && _isCustomizeTabsOpen) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            setState(() => _isCustomizeTabsOpen = false);
          }
        });
      }
    });

    final int currentTabIndex = _tabController.index;

    // 1. FILTER EMAILS BY FOLDER / CATEGORY
    List<EmailModel> filtered = emails;

    final bool isInboxView =
        (effectiveFolder == 'Inbox' || effectiveFolder == 'Primary') &&
        uiState.activeLabel == null;
    final bool isLabelView = uiState.activeLabel != null;
    final String activeLabelDisplayName;
    final Color activeLabelColor;
    if (uiState.activeLabel != null) {
      final labelQuery = uiState.activeLabel!.trim().toLowerCase();
      final customLabels = ref.watch(customLabelsProvider);
      final matchingLabel = customLabels.firstWhere(
        (l) =>
            l.name.trim().toLowerCase() == labelQuery ||
            l.id.trim().toLowerCase() == labelQuery,
        orElse: () => LabelModel(
          id: labelQuery,
          name: uiState.activeLabel!.trim(),
          color: const Color(0xFF7C3AED),
        ),
      );
      activeLabelDisplayName = matchingLabel.name;
      activeLabelColor = matchingLabel.color;
      final targetId = matchingLabel.id.trim().toLowerCase();
      final targetName = matchingLabel.name.trim().toLowerCase();

      filtered = emails
          .where(
            (e) =>
                !e.isTrash &&
                e.labels.any((l) {
                  final norm = l.trim().toLowerCase();
                  return norm == targetId || norm == targetName;
                }),
          )
          .toList();
    } else {
      activeLabelDisplayName = '';
      activeLabelColor = const Color(0xFF195BAC);
      if (effectiveFolder == 'All Inboxes' ||
          effectiveFolder == 'All inboxes') {
        final allInboxesState = ref.watch(allInboxesProvider);
        if (!allInboxesState.hasLoadedOnce && !allInboxesState.isLoading) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              ref.read(allInboxesProvider.notifier).loadAllInboxes();
            }
          });
        }
        filtered = allInboxesState.emails
            .where((e) => !e.isTrash && !e.isDraft && !e.isArchive && !e.isSpam)
            .toList();
      } else if (effectiveFolder == 'Inbox' || effectiveFolder == 'Primary') {
        if (isDesktopOS) {
          filtered = _filterByFolderKey(
            emails,
            _selectedDesktopTab == 'All' ? 'Primary' : _selectedDesktopTab,
            activeAccount,
          );
        } else if (currentTabIndex == 1) {
          filtered = emails
              .where(
                (e) =>
                    !e.isRead &&
                    !e.isTrash &&
                    !e.isDraft &&
                    !e.isScheduled &&
                    !e.isArchive &&
                    !e.isSpam &&
                    !e.memberOfFolders.contains('Trash') &&
                    !e.memberOfFolders.contains('Archive') &&
                    !e.memberOfFolders.contains('Draft') &&
                    !e.memberOfFolders.contains('Scheduled') &&
                    !e.memberOfFolders.contains('Spam') &&
                    _isIncomingOrSelf(e, activeAccount),
              )
              .toList();
        } else if (currentTabIndex == 2) {
          filtered = _filterByFolderKey(emails, 'Sent', activeAccount);
        } else if (currentTabIndex == 3) {
          filtered = _filterByFolderKey(emails, 'Draft', activeAccount);
        } else {
          filtered = _filterByFolderKey(emails, 'Primary', activeAccount);
        }
      } else {
        filtered = _filterByFolderKey(emails, effectiveFolder, activeAccount);
      }
    }

    final important =
        effectiveFolder == 'Important' && uiState.activeLabel == null;
    final importantMessages = important
        ? emails.where(AccountScopedSelector.isImportant).toList()
        : const <EmailModel>[];
    final preCasboxCount = filtered.length;
    if (effectiveFolder != 'All Mail' &&
        effectiveFolder != 'Trash' &&
        effectiveFolder != 'Starred') {
      filtered = filtered
          .where((e) => !e.labels.any((l) => l.toLowerCase() == 'casbox'))
          .toList();
    }
    final casboxExcluded = preCasboxCount - filtered.length;

    // 2. FILTER EMAILS BY SEARCH QUERY
    if (uiState.searchQuery.isNotEmpty) {
      final query = uiState.searchQuery.toLowerCase();
      filtered = filtered.where((e) {
        return e.senderName.toLowerCase().contains(query) ||
            e.senderEmail.toLowerCase().contains(query) ||
            e.subject.toLowerCase().contains(query) ||
            e.body.toLowerCase().contains(query);
      }).toList();
    }

    // 2b. FILTER EMAILS BY DATE FILTER
    final dateFilter = ref.watch(emailDateFilterProvider);
    if (dateFilter.option != EmailDateFilterOption.allTime) {
      final now = DateTime.now();
      final todayStart = DateTime(now.year, now.month, now.day);
      final yesterdayStart = todayStart.subtract(const Duration(days: 1));
      final monthStart = DateTime(now.year, now.month, 1);

      filtered = filtered.where((e) {
        switch (dateFilter.option) {
          case EmailDateFilterOption.today:
            return !e.date.isBefore(todayStart);
          case EmailDateFilterOption.yesterday:
            return !e.date.isBefore(yesterdayStart) &&
                e.date.isBefore(todayStart);
          case EmailDateFilterOption.last1Day:
            return e.date.isAfter(now.subtract(const Duration(days: 1)));
          case EmailDateFilterOption.last1Week:
            return e.date.isAfter(now.subtract(const Duration(days: 7)));
          case EmailDateFilterOption.last1Month:
            return e.date.isAfter(now.subtract(const Duration(days: 30)));
          case EmailDateFilterOption.thisMonth:
            return !e.date.isBefore(monthStart);
          case EmailDateFilterOption.custom:
            if (dateFilter.customRange != null) {
              final start = DateTime(
                dateFilter.customRange!.start.year,
                dateFilter.customRange!.start.month,
                dateFilter.customRange!.start.day,
              );
              final end = DateTime(
                dateFilter.customRange!.end.year,
                dateFilter.customRange!.end.month,
                dateFilter.customRange!.end.day,
                23,
                59,
                59,
              );
              return e.date.isAfter(
                    start.subtract(const Duration(seconds: 1)),
                  ) &&
                  e.date.isBefore(end.add(const Duration(seconds: 1)));
            }
            return true;
          case EmailDateFilterOption.allTime:
            return true;
        }
      }).toList();
    }

    final bool isAllMailView =
        effectiveFolder == 'All Mail' && uiState.activeLabel == null;
    final bool isFilterToolbarView = isAllMailView || isLabelView;
    if (isFilterToolbarView) {
      if (_allMailFromFilter != null && _allMailFromFilter!.isNotEmpty) {
        final targetFrom = _allMailFromFilter!.trim().toLowerCase();
        filtered = filtered.where((e) {
          final email = e.senderEmail.trim().toLowerCase();
          final name = e.senderName.trim().toLowerCase();
          return email.contains(targetFrom) || name.contains(targetFrom);
        }).toList();
      }
      if (_allMailToFilter != null && _allMailToFilter!.isNotEmpty) {
        final targetTo = _allMailToFilter!.trim().toLowerCase();
        filtered = filtered.where((e) {
          return e.recipient.trim().toLowerCase().contains(targetTo);
        }).toList();
      }
      final bool isSentFilterView =
          effectiveFolder.toLowerCase() == 'sent' ||
          (!isDesktopOS &&
              (effectiveFolder == 'Inbox' || effectiveFolder == 'Primary') &&
              currentTabIndex == 2);
      if (effectiveFolder.toLowerCase() != 'all inboxes' && !isSentFilterView) {
        if (_allMailReadStatus == 'unread') {
          filtered = filtered.where((e) => !e.isRead).toList();
        } else if (_allMailReadStatus == 'read') {
          filtered = filtered.where((e) => e.isRead).toList();
        }
      }
      if (_allMailHasAttachmentOnly) {
        filtered = filtered
            .where((e) => e.hasAttachment || e.attachments.isNotEmpty)
            .toList();
      }
      if (_allMailStarredOnly) {
        filtered = filtered.where((e) => e.isStarred).toList();
      }
    }

    final session = ref.watch(accountSessionProvider);
    final pageKey = session == null
        ? null
        : (
            session.email,
            session.credentialVersion,
            effectiveFolder,
            currentTabIndex,
          );
    final changedPageScope = _pageKey != pageKey;
    _pageKey = pageKey;
    // Reset desktop pagination to page 1 if folder, label, search, subtab, or filters change
    final String currentFolder = effectiveFolder;
    final String? currentLabel = uiState.activeLabel;
    final String currentSearch = uiState.searchQuery;
    final EmailDateFilterOption currentDateFilter = dateFilter.option;
    final DateTimeRange? currentCustomRange = dateFilter.customRange;
    if (_lastTrackedFolder != currentFolder ||
        _lastTrackedLabel != currentLabel ||
        _lastTrackedSearch != currentSearch ||
        _lastTrackedTab != currentTabIndex ||
        _lastTrackedDateFilter != currentDateFilter ||
        _lastTrackedCustomRange != currentCustomRange ||
        _lastTrackedFromFilter != _allMailFromFilter ||
        _lastTrackedToFilter != _allMailToFilter ||
        _lastTrackedReadStatus != _allMailReadStatus ||
        _lastTrackedHasAttachmentOnly != _allMailHasAttachmentOnly ||
        _lastTrackedStarredOnly != _allMailStarredOnly) {
      _lastTrackedFolder = currentFolder;
      _lastTrackedLabel = currentLabel;
      _lastTrackedSearch = currentSearch;
      _lastTrackedTab = currentTabIndex;
      _lastTrackedDateFilter = currentDateFilter;
      _lastTrackedCustomRange = currentCustomRange;
      _lastTrackedFromFilter = _allMailFromFilter;
      _lastTrackedToFilter = _allMailToFilter;
      _lastTrackedReadStatus = _allMailReadStatus;
      _lastTrackedHasAttachmentOnly = _allMailHasAttachmentOnly;
      _lastTrackedStarredOnly = _allMailStarredOnly;
      _desktopCurrentPage = changedPageScope && pageKey != null
          ? ref.read(_mailboxPages)[pageKey] ?? 1
          : 1;
    }

    final selection = AccountScopedSelector(
      filtered,
      requestedPage: _desktopCurrentPage,
    );
    filtered = selection.rows;
    final totalEmailCount = selection.rows.length;
    final totalPages = selection.totalPages;
    final safePage = selection.page;
    final startItem = selection.start;
    final endItem = selection.end;
    final desktopPagedList = selection.pageRows;

    // Publish exact visible IDs so mobile Select All matches the displayed list.
    final visibleIdsNow = filtered.map(rowSelectionKey).toList(growable: false);
    if (!listEquals(visibleIdsNow, _lastPublishedVisibleIds)) {
      _lastPublishedVisibleIds = visibleIdsNow;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          ref.read(visibleFolderEmailIdsProvider.notifier).state =
              visibleIdsNow;
        }
      });
    }

    if (kDebugMode && important) {
      final spamExcluded = importantMessages
          .where(AccountScopedSelector.isSpam)
          .length;
      final trashExcluded = importantMessages
          .where(
            (item) =>
                !AccountScopedSelector.isSpam(item) &&
                AccountScopedSelector.isTrash(item),
          )
          .length;
      debugPrint(
        '[MAIL_SELECTOR] epoch=${AccountSessionManager.instance.epoch} '
        'folder=Important candidates=${importantMessages.length} spamExcluded=$spamExcluded '
        'trashExcluded=$trashExcluded casboxExcluded=$casboxExcluded '
        'duplicates=${selection.duplicates} rows=$totalEmailCount '
        'page=$safePage/$totalPages showing=$startItem-$endItem',
      );
    }

    void openEmailDetails(EmailModel email) {
      // On mobile, the Sent/Unread/Draft sub-tabs live under effectiveFolder='Inbox'.
      // Pass the actual sub-tab folder into EmailDetailNavigation so EmailBody
      // resolves and fetches the exact message (never colliding with an Inbox
      // message that shares the same numeric IMAP UID).
      final String detailFolder;
      if (!isDesktopOS &&
          (effectiveFolder == 'Inbox' || effectiveFolder == 'Primary') &&
          uiState.activeLabel == null) {
        detailFolder = switch (currentTabIndex) {
          1 => 'Unread',
          2 => 'Sent',
          3 => 'Draft',
          _ => effectiveFolder,
        };
      } else {
        detailFolder = effectiveFolder;
      }
      final detailMessages = [
        for (final candidate in filtered)
          if (!candidate.isDraft &&
              !candidate.memberOfFolders.contains('Draft'))
            (id: candidate.id, ownerEmail: candidate.ownerEmail),
      ];
      final index = detailMessages.indexOf((
        id: email.id,
        ownerEmail: email.ownerEmail,
      ));
      context.push(
        '/email/${Uri.encodeComponent(email.id)}',
        extra: index < 0
            ? null
            : EmailDetailNavigation(
                folder: detailFolder,
                messages: detailMessages,
                index: index,
              ).toExtra(),
      );
    }

    // 4. HANDLE VIEW TOGGLING: DETAIL VIEW vs. LIST VIEW
    final Widget mainBody;

    if (effectiveFolder == 'Templates' && uiState.activeLabel == null) {
      mainBody = const TemplatesView();
    } else if (effectiveFolder == 'Subscriptions' &&
        uiState.activeLabel == null) {
      mainBody = const SubscriptionsView();
    } else {
      // Otherwise render the Email List
      mainBody = Column(
        children: [
          // --- INBOX TAB / ACTION BAR ---
          if (isDesktopOS)
            (uiState.selectedEmailIds.isNotEmpty
                ? _buildDesktopSelectionHeaderBar(
                    context: context,
                    ref: ref,
                    uiState: uiState,
                    isDark: isDark,
                    visibleEmails: desktopPagedList,
                    effectiveFolder: effectiveFolder,
                  )
                : (isFilterToolbarView
                      ? _buildDesktopAllMailHeaderBar(
                          context: context,
                          ref: ref,
                          isDark: isDark,
                          totalCount: totalEmailCount,
                          dateFilter: dateFilter,
                          pillText: isLabelView
                              ? '${activeLabelDisplayName.toUpperCase()} ($totalEmailCount)'
                              : 'ALL MAIL ($totalEmailCount)',
                          pillColor: isLabelView
                              ? activeLabelColor
                              : const Color(0xFF195BAC),
                          pillIcon: isLabelView ? Icons.label_rounded : null,
                          refreshTooltip: isLabelView
                              ? 'Refresh $activeLabelDisplayName'
                              : 'Refresh All Mail',
                          onRefresh: () {
                            ref
                                .read(emailProvider.notifier)
                                .forceRefreshFolder(
                                  isLabelView ? 'All Mail' : 'All Mail',
                                );
                          },
                        )
                      : (isInboxView
                            ? _buildDesktopEmailHeaderBar(
                                context,
                                ref,
                                uiState,
                                isDark,
                                filtered,
                              )
                            : _buildDesktopSectionHeaderBar(
                                ref: ref,
                                isDark: isDark,
                                sectionTitle: effectiveFolder,
                                totalCount: totalEmailCount,
                                effectiveFolder: effectiveFolder,
                                isLabelView: false,
                              ))))
          else if ((effectiveFolder == 'Inbox' ||
                  effectiveFolder == 'Primary') &&
              uiState.activeLabel == null &&
              uiState.searchQuery.isEmpty)
            Container(
              color:
                  WallpaperImage.isValidSource(
                    ref.watch(settingsProvider.select((s) => s.wallpaper)),
                  )
                  ? Colors.transparent
                  : (isDark ? BNXColors.darkBg : Colors.white),
              child: TabBar(
                controller: _tabController,
                onTap: (index) {
                  setState(() {});
                  if (index == 2 || index == 3) _loadMailboxView(_tabs[index]);
                },
                isScrollable: false,
                indicatorColor: const Color(0xFF195bac),
                indicatorWeight: 3,
                indicatorSize: TabBarIndicatorSize.tab,
                labelColor: const Color(0xFF195bac),
                unselectedLabelColor: isDark
                    ? Colors.white54
                    : Colors.grey.shade500,
                labelStyle: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                ),
                unselectedLabelStyle: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
                dividerColor: isDark
                    ? BNXColors.darkBorder
                    : BNXColors.lightBorder,
                padding: EdgeInsets.zero,
                labelPadding: EdgeInsets.zero,
                tabs: const [
                  Tab(
                    icon: Icon(Icons.inbox_rounded, size: 20),
                    text: 'Primary',
                    iconMargin: EdgeInsets.only(bottom: 3),
                  ),
                  Tab(
                    icon: Icon(Icons.mark_email_unread_rounded, size: 20),
                    text: 'Unread',
                    iconMargin: EdgeInsets.only(bottom: 3),
                  ),
                  Tab(
                    icon: Icon(Icons.send_rounded, size: 20),
                    text: 'Sent',
                    iconMargin: EdgeInsets.only(bottom: 3),
                  ),
                  Tab(
                    icon: Icon(Icons.drafts_rounded, size: 20),
                    text: 'Draft',
                    iconMargin: EdgeInsets.only(bottom: 3),
                  ),
                ],
              ),
            ),

          // List Content
          Expanded(
            child: isDesktopOS
                ? () {
                    final isSwitching = ref.watch(
                      appUiProvider.select((s) => s.isSwitchingAccount),
                    );
                    final isAllInboxesView =
                        effectiveFolder == 'All Inboxes' ||
                        effectiveFolder == 'All inboxes';
                    final isFolderLoading = isAllInboxesView
                        ? ref.watch(
                            allInboxesProvider.select(
                              (s) => s.isInitialSyncPending || s.isLoading,
                            ),
                          )
                        : ref.watch(emailProvider).isLoading;

                    if (isSwitching ||
                        (filtered.isEmpty && isFolderLoading)) {
                      return _buildLoadingState(isDark);
                    }
                    if (filtered.isEmpty) {
                      return _buildEmptyState(
                        (effectiveFolder == 'Inbox' ||
                                    effectiveFolder == 'Primary') &&
                                uiState.activeLabel == null
                            ? _tabs[currentTabIndex]
                            : effectiveFolder,
                        isDark,
                      );
                    }
                    return ListView.separated(
                      key: PageStorageKey((
                        effectiveFolder,
                        _selectedDesktopTab,
                        safePage,
                      )),
                      controller: _desktopScrollController,
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      itemCount: desktopPagedList.length,
                      separatorBuilder: (context, idx) => Divider(
                        height: 1,
                        thickness: 0.6,
                        color:
                            WallpaperImage.isValidSource(
                              ref.watch(
                                settingsProvider.select((s) => s.wallpaper),
                              ),
                            )
                            ? (isDark
                                  ? Colors.white.withValues(alpha: 0.10)
                                  : Colors.white.withValues(alpha: 0.55))
                            : (isDark
                                  ? BNXColors.darkBorder
                                  : const Color(0xFFF1F5F9)),
                      ),
                      itemBuilder: (context, idx) {
                        final email = desktopPagedList[idx];
                        return EmailTile(
                          email: email,
                          isSelected: uiState.selectedEmailIds.contains(
                            rowSelectionKey(email),
                          ),
                          onTap: () {
                            if (uiState.isSelectionMode) {
                              ref
                                  .read(appUiProvider.notifier)
                                  .toggleEmailSelection(rowSelectionKey(email));
                            } else if (email.isDraft ||
                                email.memberOfFolders.contains('Draft') ||
                                effectiveFolder == 'Draft') {
                              _openDraftInCompose(email, isDesktopOS);
                            } else {
                              openEmailDetails(email);
                            }
                          },
                          onOpen: () {
                            if (email.isDraft ||
                                email.memberOfFolders.contains('Draft') ||
                                effectiveFolder == 'Draft') {
                              _openDraftInCompose(email, isDesktopOS);
                            } else {
                              openEmailDetails(email);
                            }
                          },
                        );
                      },
                    );
                  }()
                : () {
                    final isSwitching = ref.watch(
                      appUiProvider.select((s) => s.isSwitchingAccount),
                    );
                    final isAllInboxesView =
                        effectiveFolder == 'All Inboxes' ||
                        effectiveFolder == 'All inboxes';
                    final isFolderLoading = isAllInboxesView
                        ? ref.watch(
                            allInboxesProvider.select(
                              (s) => s.isInitialSyncPending || s.isLoading,
                            ),
                          )
                        : ref.watch(emailProvider).isLoading;

                    if (isSwitching ||
                        (filtered.isEmpty && isFolderLoading)) {
                      return _buildLoadingState(isDark);
                    }

                    final isInbox =
                        effectiveFolder == 'Inbox' ||
                        effectiveFolder == 'Primary';
                    return RefreshIndicator(
                      onRefresh: () async {
                        if (effectiveFolder == 'All Inboxes' ||
                            effectiveFolder == 'All inboxes') {
                          await ref
                              .read(allInboxesProvider.notifier)
                              .loadAllInboxes(forceRefresh: true);
                        } else if (isInbox && currentTabIndex < 2) {
                          await ref.read(emailProvider.notifier).initialLoad();
                        } else {
                          await _loadMailboxView(
                            isInbox ? _tabs[currentTabIndex] : effectiveFolder,
                            refresh: true,
                          );
                        }
                      },
                      child: filtered.isEmpty
                          ? LayoutBuilder(
                              builder: (context, constraints) => ListView(
                                physics: const AlwaysScrollableScrollPhysics(),
                                children: [
                                  SizedBox(
                                    height: constraints.maxHeight,
                                    child: _buildEmptyState(
                                      isInbox
                                          ? _tabs[currentTabIndex]
                                          : effectiveFolder,
                                      isDark,
                                    ),
                                  ),
                                ],
                              ),
                            )
                          : NotificationListener<UserScrollNotification>(
                              onNotification: (notification) {
                                if (notification.direction ==
                                    ScrollDirection.reverse) {
                                  if (ref.read(fabExtensionProvider)) {
                                    ref
                                            .read(fabExtensionProvider.notifier)
                                            .state =
                                        false;
                                  }
                                } else if (notification.direction ==
                                    ScrollDirection.forward) {
                                  if (!ref.read(fabExtensionProvider)) {
                                    ref
                                            .read(fabExtensionProvider.notifier)
                                            .state =
                                        true;
                                  }
                                }
                                return true;
                              },
                              child: ListView.builder(
                                key: PageStorageKey((
                                  effectiveFolder,
                                  currentTabIndex,
                                )),
                                controller: _mobileScrollController,
                                physics: const AlwaysScrollableScrollPhysics(),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 8,
                                ),
                                itemCount: desktopPagedList.length + 1,
                                itemBuilder: (context, idx) {
                                  if (idx == desktopPagedList.length) {
                                    return const SizedBox(
                                      height: 16,
                                    ); // Bottom breathing room above pinned pagination
                                  }
                                  final email = desktopPagedList[idx];
                                  final isFirst = idx == 0;
                                  final isLast =
                                      idx == desktopPagedList.length - 1;

                                  final borderColor = isDark
                                      ? Colors.white.withValues(alpha: 0.1)
                                      : Colors.grey.shade300;

                                  return Container(
                                    decoration: BoxDecoration(
                                      color: isDark
                                          ? const Color(0xFF1E293B)
                                          : Colors.white,
                                      borderRadius: BorderRadius.vertical(
                                        top: isFirst
                                            ? const Radius.circular(16)
                                            : Radius.zero,
                                        bottom: isLast
                                            ? const Radius.circular(16)
                                            : Radius.zero,
                                      ),
                                      border: Border(
                                        top: isFirst
                                            ? BorderSide(color: borderColor)
                                            : BorderSide.none,
                                        bottom: isLast
                                            ? BorderSide(color: borderColor)
                                            : BorderSide.none,
                                        left: BorderSide(color: borderColor),
                                        right: BorderSide(color: borderColor),
                                      ),
                                      boxShadow: [
                                        BoxShadow(
                                          color: Colors.black.withValues(
                                            alpha: isDark ? 0.1 : 0.02,
                                          ),
                                          blurRadius: 4,
                                          offset: const Offset(0, 1),
                                        ),
                                      ],
                                    ),
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.vertical(
                                        top: isFirst
                                            ? const Radius.circular(16)
                                            : Radius.zero,
                                        bottom: isLast
                                            ? const Radius.circular(16)
                                            : Radius.zero,
                                      ),
                                      child: Column(
                                        key: ValueKey((
                                          email.ownerEmail,
                                          email.canonicalKey,
                                        )),
                                        children: [
                                          EmailTile(
                                            email: email,
                                            isSelected: uiState.selectedEmailIds
                                                .contains(
                                                  rowSelectionKey(email),
                                                ),
                                            onTap: () {
                                              if (uiState.isSelectionMode) {
                                                ref
                                                    .read(
                                                      appUiProvider.notifier,
                                                    )
                                                    .toggleEmailSelection(
                                                      rowSelectionKey(email),
                                                    );
                                              } else if (email.isDraft ||
                                                  email.memberOfFolders
                                                      .contains('Draft') ||
                                                  effectiveFolder == 'Draft') {
                                                _openDraftInCompose(
                                                  email,
                                                  isDesktopOS,
                                                );
                                              } else {
                                                openEmailDetails(email);
                                              }
                                            },
                                            onOpen: () {
                                              if (email.isDraft ||
                                                  email.memberOfFolders
                                                      .contains('Draft') ||
                                                  effectiveFolder == 'Draft') {
                                                _openDraftInCompose(
                                                  email,
                                                  isDesktopOS,
                                                );
                                              } else {
                                                openEmailDetails(email);
                                              }
                                            },
                                          ),
                                          if (!isLast)
                                            Divider(
                                              height: 1,
                                              thickness: 0.8,
                                              color: isDark
                                                  ? Colors.white.withValues(
                                                      alpha: 0.08,
                                                    )
                                                  : Colors.grey.shade200,
                                              indent: 0,
                                              endIndent: 0,
                                            ),
                                        ],
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                    );
                  }(),
          ),
          if (isDesktopOS)
            _buildDesktopPaginationBar(
              isDark: isDark,
              startItem: startItem,
              endItem: endItem,
              totalCount: totalEmailCount,
              currentPage: safePage,
              totalPages: totalPages,
            )
          else if (totalEmailCount > 0)
            Padding(
              padding: EdgeInsets.fromLTRB(
                6,
                4,
                6,
                // Scaffold(extendBody: true) already includes the floating
                // bottom navigation bar + SafeArea in MediaQuery.padding.bottom.
                // Adding only 10px keeps the pagination bar neatly above the
                // bottom main tab and completely clear of the Compose FAB.
                MediaQuery.paddingOf(context).bottom + 10,
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: _buildDesktopPaginationBar(
                  isDark: isDark,
                  startItem: startItem,
                  endItem: endItem,
                  totalCount: totalEmailCount,
                  currentPage: safePage,
                  totalPages: totalPages,
                ),
              ),
            ),
        ],
      );
    }

    final Widget finalBody = isDesktopOS
        ? Stack(
            children: [
              mainBody,
              if (isInboxView && _isCustomizeTabsOpen) ...[
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      setState(() {
                        _isCustomizeTabsOpen = false;
                      });
                    },
                    child: Container(color: Colors.transparent),
                  ),
                ),
                Positioned(
                  top: 48,
                  left: 14,
                  child: _buildCustomizeTabsPopup(isDark),
                ),
              ],
            ],
          )
        : mainBody;

    final hasWallpaper = WallpaperImage.isValidSource(
      ref.watch(settingsProvider.select((s) => s.wallpaper)),
    );
    final Widget container = Container(
      color: hasWallpaper
          ? (isDark
                ? BNXColors.darkBg.withValues(alpha: 0.58)
                : Colors.white.withValues(alpha: 0.54))
          : (isDark
                ? Colors.transparent
                : (isDesktopOS ? Colors.white : const Color(0xFFE9F4FF))),
      child: finalBody,
    );
    if (!hasWallpaper) return container;
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
        child: container,
      ),
    );
  }

  Widget _buildEmptyState(String folder, bool isDark) {
    final aggregate = AllInboxesNotifier.isFolder(folder);
    final error = aggregate
        ? ref.watch(allInboxesProvider).error
        : ref.watch(emailProvider.select((state) => state.error));
    if (error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(error),
            TextButton(
              onPressed: () async {
                if (aggregate) {
                  await ref
                      .read(allInboxesProvider.notifier)
                      .loadAllInboxes(forceRefresh: true);
                } else {
                  await ref.read(emailProvider.notifier).refresh(folder);
                }
              },
              child: const Text('Retry'),
            ),
          ],
        ),
      );
    }
    final bool isDesktop =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.macOS ||
            defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.linux);
    if (isDesktop) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Text('\u{1F4EC}', style: TextStyle(fontSize: 44)),
            const SizedBox(height: 12),
            Text(
              'Your folder is empty',
              style: TextStyle(
                color: isDark ? Colors.white70 : const Color(0xFF64748B),
                fontSize: 14,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      );
    }
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: isDark ? Colors.white10 : BNXColors.lightBg,
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.mail_outline_rounded,
              size: 48,
              color: isDark ? Colors.white30 : Colors.grey,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            'No emails in $folder',
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
          ),
          const SizedBox(height: 4),
          const Text(
            'Everything is clear and up to date!',
            style: TextStyle(color: Colors.grey, fontSize: 13),
          ),
        ],
      ),
    );
  }

  Widget _buildLoadingState(bool isDark) {
    return ListView.builder(
      itemCount: 7,
      padding: const EdgeInsets.symmetric(vertical: 8),
      physics: const NeverScrollableScrollPhysics(),
      itemBuilder: (context, index) {
        return Container(
          margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF1E293B) : Colors.white,
            borderRadius: BorderRadius.vertical(
              top: index == 0 ? const Radius.circular(16) : Radius.zero,
              bottom: index == 6 ? const Radius.circular(16) : Radius.zero,
            ),
          ),
          child: EmailSkeletonTile(isDark: isDark),
        );
      },
    );
  }

  Widget _buildDesktopSelectionHeaderBar({
    required BuildContext context,
    required WidgetRef ref,
    required AppUiState uiState,
    required bool isDark,
    required List<EmailModel> visibleEmails,
    required String effectiveFolder,
  }) {
    final bool hasWallpaper = WallpaperImage.isValidSource(
      ref.watch(settingsProvider.select((s) => s.wallpaper)),
    );
    final selectedIds = uiState.selectedEmailIds;
    final aggregate = AllInboxesNotifier.isFolder(effectiveFolder);
    String selectionKey(EmailModel email) =>
        AllInboxesNotifier.selectionKey(email, effectiveFolder);
    final visibleIds = visibleEmails.map(selectionKey).toList();
    final bool allSelected =
        visibleIds.isNotEmpty && visibleIds.every(selectedIds.contains);
    final bool isArchiveSection = effectiveFolder == 'Archive';
    final bool isTrashSection = effectiveFolder == 'Trash';
    final bool isSpamSection = effectiveFolder == 'Spam';
    final bool isAllInboxesSection =
        effectiveFolder.toLowerCase() == 'all inboxes' ||
        effectiveFolder.toLowerCase() == 'sent';

    final selectedEmails = visibleEmails
        .where((e) => selectedIds.contains(selectionKey(e)))
        .toList();
    final bool allSelectedRead =
        selectedEmails.isNotEmpty && selectedEmails.every((e) => e.isRead);

    final bool isSnoozedSection =
        effectiveFolder == 'Snoozed' ||
        (selectedEmails.isNotEmpty &&
            selectedEmails.every(
              (e) => e.isSnoozed || e.memberOfFolders.contains('Snoozed'),
            ));

    Future<void> unsnoozeSelected() async {
      final messenger = ScaffoldMessenger.maybeOf(context);
      final ids = selectedIds.toList();
      ref.read(appUiProvider.notifier).clearSelection();
      final results = await Future.wait(
        ids.map(
          (id) => ref
              .read(emailProvider.notifier)
              .unsnoozeEmail(id, folder: effectiveFolder),
        ),
      );
      final allOk = results.every((ok) => ok);
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            allOk
                ? (ids.length > 1
                      ? '${ids.length} emails unsnoozed and moved to Inbox.'
                      : 'Email unsnoozed and moved to Inbox.')
                : 'Failed to unsnooze email. Please try again.',
          ),
        ),
      );
    }

    Future<void> actOnOwners(
      Future<void> Function(AllInboxesNotifier, EmailModel) action,
    ) async {
      final all = ref.read(allInboxesProvider.notifier);
      final ui = ref.read(appUiProvider.notifier);
      try {
        await Future.wait(selectedEmails.map((email) => action(all, email)));
        if (context.mounted) ui.clearSelection();
      } catch (_) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Some selected messages could not be updated.'),
            ),
          );
        }
      }
    }

    final Color iconColor = isDark ? Colors.white70 : const Color(0xFF475569);

    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        color: hasWallpaper
            ? Colors.transparent
            : (isDark ? BNXColors.darkBg : Colors.white),
        border: Border(
          bottom: BorderSide(
            color: hasWallpaper
                ? (isDark
                      ? Colors.white.withValues(alpha: 0.16)
                      : Colors.white.withValues(alpha: 0.60))
                : (isDark
                      ? const Color(0xFF1D4ED8).withValues(alpha: 0.5)
                      : const Color(0xFF93C5FD)),
            width: 1.5,
          ),
        ),
      ),
      child: Row(
        children: [
          Tooltip(
            message: allSelected ? 'Deselect all' : 'Select all',
            child: InkWell(
              onTap: () =>
                  ref.read(appUiProvider.notifier).selectAllEmails(visibleIds),
              borderRadius: BorderRadius.circular(4),
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Icon(
                  allSelected
                      ? Icons.check_box_rounded
                      : Icons.check_box_outline_blank_rounded,
                  size: 18,
                  color: allSelected
                      ? const Color(0xFF195BAC)
                      : (hasWallpaper && !isDark
                            ? const Color(0xFF475569)
                            : (isDark
                                  ? Colors.white60
                                  : const Color(0xFF64748B))),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '${selectedIds.length} selected',
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: isDark ? Colors.white : const Color(0xFF1E293B),
            ),
          ),
          const SizedBox(width: 4),
          IconButton(
            icon: Icon(Icons.close_rounded, size: 17, color: iconColor),
            tooltip: 'Clear selection',
            onPressed: () => ref.read(appUiProvider.notifier).clearSelection(),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
          ),
          const Spacer(),
          if (isTrashSection) ...[
            IconButton(
              icon: const Icon(
                Icons.restore_rounded,
                size: 19,
                color: Color(0xFF16A34A),
              ),
              tooltip: 'Restore',
              onPressed: () async {
                final ids = selectedIds.toList();
                if (ids.isEmpty) return;
                final messenger = ScaffoldMessenger.maybeOf(context);
                final confirmed = await confirmRestoreEmails(
                  context,
                  count: ids.length,
                );
                if (!confirmed) return;
                for (final id in ids) {
                  ref.read(emailProvider.notifier).restoreEmail(id);
                }
                ref.read(appUiProvider.notifier).clearSelection();
                messenger?.showSnackBar(
                  const SnackBar(content: Text('Restored email(s) to Inbox.')),
                );
              },
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
            ),
            if (!isAllInboxesSection) ...[
              const SizedBox(width: 4),
              IconButton(
                icon: Icon(
                  allSelectedRead
                      ? Icons.mark_email_unread_outlined
                      : Icons.mark_email_read_outlined,
                  size: 18,
                  color: iconColor,
                ),
                tooltip: allSelectedRead ? 'Mark as unread' : 'Mark as read',
                onPressed: () {
                  for (final id in selectedIds) {
                    ref
                        .read(emailProvider.notifier)
                        .toggleRead(
                          id,
                          effectiveFolder,
                          forceValue: !allSelectedRead,
                        );
                  }
                  ref.read(appUiProvider.notifier).clearSelection();
                },
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
              ),
            ],
            const SizedBox(width: 4),
            IconButton(
              icon: const Icon(
                Icons.delete_forever_rounded,
                size: 19,
                color: Color(0xFFDC2626),
              ),
              tooltip: 'Delete forever',
              onPressed: () async {
                final ids = selectedIds.toList();
                if (ids.isEmpty) return;
                final messenger = ScaffoldMessenger.maybeOf(context);
                final confirmed = await confirmPermanentDeleteEmails(
                  context,
                  count: ids.length,
                );
                if (!confirmed) return;
                for (final id in ids) {
                  ref
                      .read(emailProvider.notifier)
                      .permanentlyDeleteEmail(id, folder: uiState.activeFolder);
                }
                ref.read(appUiProvider.notifier).clearSelection();
                messenger?.showSnackBar(
                  const SnackBar(content: Text('Permanently deleted.')),
                );
              },
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
            ),
          ] else ...[
            if (isSnoozedSection) ...[
              IconButton(
                icon: const Icon(
                  Icons.alarm_off_outlined,
                  size: 19,
                  color: Color(0xFF2563EB),
                ),
                tooltip: 'Unsnooze / Move to Inbox',
                onPressed: unsnoozeSelected,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
              ),
              const SizedBox(width: 4),
            ] else ...[
              IconButton(
                icon: Icon(Icons.push_pin_outlined, size: 18, color: iconColor),
                tooltip: 'Pin / Star',
                onPressed: () async {
                  if (aggregate) {
                    await actOnOwners(
                      (all, email) => all.toggleStar(email, 'Inbox'),
                    );
                    return;
                  }
                  for (final id in selectedIds) {
                    ref
                        .read(emailProvider.notifier)
                        .toggleStar(id, effectiveFolder);
                  }
                  ref.read(appUiProvider.notifier).clearSelection();
                },
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
              ),
              const SizedBox(width: 4),
              IconButton(
                icon: Icon(
                  isArchiveSection
                      ? Icons.unarchive_outlined
                      : Icons.archive_outlined,
                  size: 18,
                  color: iconColor,
                ),
                tooltip: isArchiveSection ? 'Unarchive' : 'Archive',
                onPressed: () async {
                  if (aggregate) {
                    await actOnOwners(
                      (all, email) => all.archive(email, 'Inbox'),
                    );
                    return;
                  }
                  for (final id in selectedIds) {
                    if (isArchiveSection) {
                      ref.read(emailProvider.notifier).unarchiveEmail(id);
                    } else {
                      ref
                          .read(emailProvider.notifier)
                          .archiveEmail(id, uiState.activeFolder);
                    }
                  }
                  ref.read(appUiProvider.notifier).clearSelection();
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        isArchiveSection
                            ? 'Unarchived (Moved back to Inbox).'
                            : 'Archived.',
                      ),
                    ),
                  );
                },
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
              ),
              const SizedBox(width: 4),
            ],
            if (isSpamSection)
              IconButton(
                icon: const Icon(
                  Icons.restore_rounded,
                  size: 18,
                  color: Color(0xFF16A34A),
                ),
                tooltip: 'Not spam',
                onPressed: () {
                  for (final id in selectedIds) {
                    ref.read(emailProvider.notifier).restoreFromSpam(id);
                  }
                  ref.read(appUiProvider.notifier).clearSelection();
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Email restored from spam.')),
                  );
                },
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
              )
            else if (!isTrashSection)
              IconButton(
                icon: Icon(
                  Icons.report_gmailerrorred_outlined,
                  size: 18,
                  color: iconColor,
                ),
                tooltip: 'Report spam',
                onPressed: () async {
                  if (aggregate) {
                    await actOnOwners((all, email) => all.markSpam(email));
                    return;
                  }
                  for (final id in selectedIds) {
                    ref
                        .read(emailProvider.notifier)
                        .markSpam(id, uiState.activeFolder);
                  }
                  ref.read(appUiProvider.notifier).clearSelection();
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Marked as spam.')),
                  );
                },
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
              ),
            if (!isAllInboxesSection) ...[
              const SizedBox(width: 4),
              IconButton(
                icon: Icon(
                  allSelectedRead
                      ? Icons.mark_email_unread_outlined
                      : Icons.mark_email_read_outlined,
                  size: 18,
                  color: iconColor,
                ),
                tooltip: allSelectedRead ? 'Mark as unread' : 'Mark as read',
                onPressed: () {
                  for (final id in selectedIds) {
                    ref
                        .read(emailProvider.notifier)
                        .toggleRead(
                          id,
                          effectiveFolder,
                          forceValue: !allSelectedRead,
                        );
                  }
                  ref.read(appUiProvider.notifier).clearSelection();
                },
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
              ),
            ],
            const SizedBox(width: 4),
            IconButton(
              icon: Icon(
                isTrashSection
                    ? Icons.delete_forever_rounded
                    : Icons.delete_outline_rounded,
                size: 19,
                color: const Color(0xFFDC2626),
              ),
              tooltip: isTrashSection ? 'Delete permanently' : 'Delete',
              onPressed: () async {
                if (aggregate) {
                  await actOnOwners((all, email) => all.trash(email, 'Inbox'));
                  return;
                }
                final ids = selectedIds.toList();
                if (ids.isEmpty) return;
                final messenger = ScaffoldMessenger.maybeOf(context);
                if (isTrashSection) {
                  final confirmed = await confirmPermanentDeleteEmails(
                    context,
                    count: ids.length,
                  );
                  if (!confirmed) return;
                }
                for (final id in ids) {
                  ref
                      .read(emailProvider.notifier)
                      .deleteEmail(id, uiState.activeFolder);
                }
                ref.read(appUiProvider.notifier).clearSelection();
                messenger?.showSnackBar(
                  SnackBar(
                    content: Text(
                      isTrashSection
                          ? 'Permanently deleted.'
                          : 'Moved to Trash.',
                    ),
                  ),
                );
              },
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
            ),
            const SizedBox(width: 2),
          ],
          PopupMenuButton<String>(
            icon: Icon(Icons.more_vert_rounded, size: 18, color: iconColor),
            tooltip: 'More actions',
            color: isDark ? const Color(0xFF1E293B) : Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            offset: const Offset(0, 40),
            padding: EdgeInsets.zero,
            onSelected: (val) {
              if (aggregate && val == 'report_spam') {
                actOnOwners((all, email) => all.markSpam(email));
                return;
              }
              if (val == 'read') {
                for (final id in selectedIds) {
                  ref
                      .read(emailProvider.notifier)
                      .toggleRead(id, effectiveFolder, forceValue: true);
                }
                ref.read(appUiProvider.notifier).clearSelection();
              } else if (val == 'unread') {
                for (final id in selectedIds) {
                  ref
                      .read(emailProvider.notifier)
                      .toggleRead(id, effectiveFolder, forceValue: false);
                }
                ref.read(appUiProvider.notifier).clearSelection();
              } else if (val == 'restore') {
                final ids = selectedIds.toList();
                if (ids.isEmpty) return;
                confirmRestoreEmails(context, count: ids.length).then((ok) {
                  if (!ok) return;
                  for (final id in ids) {
                    ref.read(emailProvider.notifier).restoreEmail(id);
                  }
                  ref.read(appUiProvider.notifier).clearSelection();
                });
              } else if (val == 'unsnooze') {
                unsnoozeSelected();
              } else if (val == 'snooze') {
                if (selectedIds.isNotEmpty) {
                  SnoozeSchedulerDialog.show(
                    context,
                    emailIds: selectedIds.toList(),
                    emailSubject: '${selectedIds.length} emails selected',
                    folder: effectiveFolder,
                    onSnoozed: () =>
                        ref.read(appUiProvider.notifier).clearSelection(),
                  );
                }
              } else if (val == 'label') {
                _showBulkLabelDialog(context, ref, selectedIds);
              } else if (val == 'report_spam') {
                for (final id in selectedIds) {
                  ref
                      .read(emailProvider.notifier)
                      .markSpam(id, uiState.activeFolder);
                }
                ref.read(appUiProvider.notifier).clearSelection();
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Marked as spam.')),
                );
              } else if (val == 'restore_spam') {
                for (final id in selectedIds) {
                  ref.read(emailProvider.notifier).restoreFromSpam(id);
                }
                ref.read(appUiProvider.notifier).clearSelection();
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Email restored from spam.')),
                );
              }
            },
            itemBuilder: (_) => [
              if (isSnoozedSection)
                const PopupMenuItem<String>(
                  value: 'unsnooze',
                  child: Row(
                    children: [
                      Icon(
                        Icons.alarm_off_outlined,
                        size: 18,
                        color: Color(0xFF2563EB),
                      ),
                      SizedBox(width: 10),
                      Text(
                        'Unsnooze / Move to Inbox',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF2563EB),
                        ),
                      ),
                    ],
                  ),
                ),
              if (isTrashSection)
                const PopupMenuItem<String>(
                  value: 'restore',
                  child: Row(
                    children: [
                      Icon(
                        Icons.restore_rounded,
                        size: 18,
                        color: Color(0xFF16A34A),
                      ),
                      SizedBox(width: 10),
                      Text(
                        'Restore to Inbox',
                        style: TextStyle(fontSize: 13.5),
                      ),
                    ],
                  ),
                ),
              if (!isAllInboxesSection) ...[
                const PopupMenuItem<String>(
                  value: 'read',
                  child: Row(
                    children: [
                      Icon(Icons.mark_email_read_outlined, size: 18),
                      SizedBox(width: 10),
                      Text('Mark as read', style: TextStyle(fontSize: 13.5)),
                    ],
                  ),
                ),
                const PopupMenuItem<String>(
                  value: 'unread',
                  child: Row(
                    children: [
                      Icon(Icons.mark_email_unread_outlined, size: 18),
                      SizedBox(width: 10),
                      Text('Mark as unread', style: TextStyle(fontSize: 13.5)),
                    ],
                  ),
                ),
              ],
              PopupMenuItem<String>(
                value: 'snooze',
                child: Row(
                  children: [
                    Icon(Icons.access_time_rounded, size: 18),
                    SizedBox(width: 10),
                    Text('Snooze...', style: TextStyle(fontSize: 13.5)),
                  ],
                ),
              ),
              PopupMenuItem<String>(
                value: 'label',
                child: Row(
                  children: [
                    Icon(Icons.label_outlined, size: 18),
                    SizedBox(width: 10),
                    Text('Label as...', style: TextStyle(fontSize: 13.5)),
                  ],
                ),
              ),
              if (!isTrashSection && !isSpamSection)
                const PopupMenuItem<String>(
                  value: 'report_spam',
                  child: Row(
                    children: [
                      Icon(Icons.report_gmailerrorred_outlined, size: 18),
                      SizedBox(width: 10),
                      Text('Report spam', style: TextStyle(fontSize: 13.5)),
                    ],
                  ),
                ),
              if (isSpamSection)
                const PopupMenuItem<String>(
                  value: 'restore_spam',
                  child: Row(
                    children: [
                      Icon(
                        Icons.restore_rounded,
                        size: 18,
                        color: Color(0xFF16A34A),
                      ),
                      SizedBox(width: 10),
                      Text(
                        'Not spam',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF16A34A),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _showBulkLabelDialog(
    BuildContext context,
    WidgetRef ref,
    Set<String> selectedIds,
  ) async {
    final aggregated = AllInboxesNotifier.isFolder(
      ref.read(appUiProvider).activeFolder,
    );
    final all = ref.read(allInboxesProvider.notifier);
    final selected = aggregated
        ? all.selected(selectedIds)
        : const <EmailModel>[];
    final customLabels = aggregated
        ? await all.commonLabels(selected)
        : ref.read(customLabelsProvider);
    if (!context.mounted) return;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text(
          'Label as...',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 320, maxWidth: 340),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ...customLabels.map(
                  (l) => ListTile(
                    leading: Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: l.color,
                        shape: BoxShape.circle,
                      ),
                    ),
                    title: Text(l.name),
                    onTap: () async {
                      if (aggregated) {
                        Navigator.pop(ctx);
                        try {
                          await Future.wait(
                            selected.map(
                              (message) => all.applyLabel(message, l.name),
                            ),
                          );
                          if (context.mounted) {
                            ref.read(appUiProvider.notifier).clearSelection();
                          }
                        } catch (_) {
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Some labels could not be applied.',
                                ),
                              ),
                            );
                          }
                        }
                        return;
                      }
                      final allLabels = ref.read(customLabelsProvider);
                      ref
                          .read(emailProvider.notifier)
                          .bulkApplyLabel(
                            selectedIds.toList(),
                            l.name,
                            allLabels: allLabels,
                          );
                      ref.read(appUiProvider.notifier).clearSelection();
                      Navigator.pop(ctx);
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            'Applied label "${l.name}" to selected emails.',
                          ),
                        ),
                      );
                    },
                  ),
                ),
                if (!aggregated) const Divider(),
                if (!aggregated)
                  ListTile(
                    leading: const Icon(Icons.add, color: Color(0xFF2563EB)),
                    title: const Text(
                      'Create New Label',
                      style: TextStyle(
                        color: Color(0xFF2563EB),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    onTap: () async {
                      Navigator.pop(ctx);
                      await CreateLabelDialog.show(context);
                    },
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDesktopEmailHeaderBar(
    BuildContext context,
    WidgetRef ref,
    AppUiState uiState,
    bool isDark,
    List<EmailModel> currentEmails,
  ) {
    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        color:
            WallpaperImage.isValidSource(
              ref.watch(settingsProvider.select((s) => s.wallpaper)),
            )
            ? Colors.transparent
            : (isDark ? BNXColors.darkBg : Colors.white),
        border: Border(
          bottom: BorderSide(
            color: isDark ? BNXColors.darkBorder : const Color(0xFFF1F5F9),
            width: 1,
          ),
        ),
      ),
      child: Row(
        children: [
          IconButton(
            icon: Icon(
              Icons.edit_outlined,
              size: 18,
              color: _isCustomizeTabsOpen
                  ? const Color(0xFF195BAC)
                  : (isDark ? Colors.white70 : const Color(0xFF475569)),
            ),
            tooltip: 'Customize tabs',
            onPressed: () {
              setState(() {
                _isCustomizeTabsOpen = !_isCustomizeTabsOpen;
              });
            },
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
          ),
          const SizedBox(width: 6),
          IconButton(
            icon: const Icon(Icons.refresh_rounded, size: 20),
            color: isDark ? Colors.white70 : const Color(0xFF475569),
            tooltip: 'Refresh',
            onPressed: () {
              final targetFolder =
                  (uiState.activeFolder == 'Casbox' ||
                      uiState.activeFolder == 'Chat' ||
                      uiState.activeFolder == 'Colab' ||
                      uiState.activeFolder.trim().isEmpty)
                  ? 'Inbox'
                  : uiState.activeFolder;
              ref.read(emailProvider.notifier).forceRefreshFolder(targetFolder);
            },
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
          ),
          if (uiState.activeFolder == 'Trash') ...[
            IconButton(
              icon: const Icon(Icons.delete_sweep_outlined, size: 19),
              color: const Color(0xFFDC2626),
              tooltip: 'Empty Trash',
              onPressed: () async {
                final ok = await ref.read(emailProvider.notifier).emptyTrash();
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      ok ? 'Trash emptied.' : 'Could not empty trash.',
                    ),
                  ),
                );
              },
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            ),
            const SizedBox(width: 6),
          ],
          const SizedBox(width: 10),
          // Enabled tabs list (All, Important, Promotions, Social, etc.) - horizontally scrollable on all desktop OSes (mouse drag, wheel, trackpad)
          Expanded(
            child: Listener(
              onPointerSignal: (event) {
                if (event is PointerScrollEvent &&
                    _headerTabsScrollController.hasClients) {
                  final double delta = event.scrollDelta.dy != 0
                      ? event.scrollDelta.dy
                      : event.scrollDelta.dx;
                  final double maxExtent =
                      _headerTabsScrollController.position.maxScrollExtent;
                  if (maxExtent > 0) {
                    final double target =
                        (_headerTabsScrollController.offset + delta).clamp(
                          0.0,
                          maxExtent,
                        );
                    _headerTabsScrollController.jumpTo(target);
                  }
                }
              },
              child: ScrollConfiguration(
                behavior: ScrollConfiguration.of(context).copyWith(
                  dragDevices: {
                    PointerDeviceKind.touch,
                    PointerDeviceKind.mouse,
                    PointerDeviceKind.trackpad,
                    PointerDeviceKind.stylus,
                  },
                ),
                child: SingleChildScrollView(
                  controller: _headerTabsScrollController,
                  scrollDirection: Axis.horizontal,
                  physics: const BouncingScrollPhysics(),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: _allAvailableTabs
                        .where((t) => _enabledTabs.contains(t['key']))
                        .map((tab) {
                          final String key = tab['key'];
                          final String label = tab['label'];
                          final IconData icon = tab['icon'];
                          final bool isSelected = _selectedDesktopTab == key;
                          final Color tabColor = isSelected
                              ? const Color(0xFF195BAC)
                              : (isDark
                                    ? Colors.white70
                                    : const Color(0xFF475569));

                          return InkWell(
                            onTap: () {
                              setState(() {
                                _selectedDesktopTab = key;
                                _isCustomizeTabsOpen = false;
                              });
                              if (EmailModel.categoryName(key) != null ||
                                  key == 'Important') {
                                _loadMailboxView(key);
                              }
                            },
                            child: Container(
                              height: 48,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                              ),
                              decoration: BoxDecoration(
                                border: Border(
                                  bottom: BorderSide(
                                    color: isSelected
                                        ? const Color(0xFF195BAC)
                                        : Colors.transparent,
                                    width: 2.5,
                                  ),
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (key == 'All') ...[
                                    Icon(
                                      Icons.check_box_outlined,
                                      size: 16,
                                      color: tabColor,
                                    ),
                                    const SizedBox(width: 6),
                                  ] else ...[
                                    Icon(icon, size: 16, color: tabColor),
                                    const SizedBox(width: 6),
                                  ],
                                  Text(
                                    label,
                                    style: TextStyle(
                                      color: tabColor,
                                      fontWeight: isSelected
                                          ? FontWeight.bold
                                          : FontWeight.w500,
                                      fontSize: 13.5,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        })
                        .toList(),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDesktopSectionHeaderBar({
    required WidgetRef ref,
    required bool isDark,
    required String sectionTitle,
    required int totalCount,
    required String effectiveFolder,
    required bool isLabelView,
  }) {
    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: BoxDecoration(
        color:
            WallpaperImage.isValidSource(
              ref.watch(settingsProvider.select((s) => s.wallpaper)),
            )
            ? Colors.transparent
            : (isDark ? BNXColors.darkBg : Colors.white),
        border: Border(
          bottom: BorderSide(
            color: isDark ? BNXColors.darkBorder : const Color(0xFFF1F5F9),
            width: 1,
          ),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (effectiveFolder == 'Snoozed') ...[
                  const Icon(
                    Icons.access_time_rounded,
                    size: 18,
                    color: Color(0xFF195BAC),
                  ),
                  const SizedBox(width: 8),
                ] else if (effectiveFolder == 'Draft') ...[
                  const Icon(
                    Icons.drafts_outlined,
                    size: 18,
                    color: Color(0xFF195BAC),
                  ),
                  const SizedBox(width: 8),
                ],
                Flexible(
                  child: Text(
                    effectiveFolder == 'Draft' && sectionTitle == 'Draft'
                        ? 'Drafts'
                        : sectionTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: isDark ? Colors.white : const Color(0xFF0F172A),
                    ),
                  ),
                ),
                if (totalCount > 0) ...[
                  const SizedBox(width: 8),
                  Text(
                    '($totalCount)',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: isDark ? Colors.white54 : const Color(0xFF64748B),
                    ),
                  ),
                ],
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.refresh_rounded, size: 19),
            color: isDark ? Colors.white70 : const Color(0xFF475569),
            tooltip: 'Refresh $sectionTitle',
            onPressed: () {
              if (isLabelView) {
                ref.read(emailProvider.notifier).forceRefreshFolder('All Mail');
              } else if (effectiveFolder == 'All Inboxes' ||
                  effectiveFolder == 'All inboxes') {
                ref
                    .read(allInboxesProvider.notifier)
                    .loadAllInboxes(forceRefresh: true);
              } else {
                ref
                    .read(emailProvider.notifier)
                    .forceRefreshFolder(effectiveFolder);
              }
            },
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
          ),
        ],
      ),
    );
  }

  List<EmailModel> _filterByFolderKey(
    List<EmailModel> emails,
    String folderKey,
    AccountModel activeAccount,
  ) {
    switch (folderKey) {
      case 'Important':
        return emails
            .where(
              (email) =>
                  AccountScopedSelector.isImportant(email) &&
                  !AccountScopedSelector.isSpam(email) &&
                  !AccountScopedSelector.isTrash(email),
            )
            .toList();
      case 'Job':
      case 'Job Mails':
        final jobKeywords = activeAccount.getKeywords();
        return emails.where((e) => e.matchesJobMail(jobKeywords)).toList();
      case 'Purchases':
        return emails
            .where(
              (e) =>
                  e.labels.contains('Purchases') ||
                  e.subject.toLowerCase().contains('payment') ||
                  e.subject.toLowerCase().contains('order'),
            )
            .toList();
      case 'Primary':
      case 'Promotions':
      case 'Social':
      case 'Updates':
        return emails
            .where((e) => e.isInInboxCategory(folderKey, activeAccount.email))
            .toList();
      case 'Outbox':
        return emails.where((e) => e.isScheduled && !e.isTrash).toList();
      case 'Starred':
        return emails
            .where(
              (e) =>
                  (e.isStarred || e.memberOfFolders.contains('Starred')) &&
                  !e.isTrash &&
                  !e.memberOfFolders.contains('Trash'),
            )
            .toList();
      case 'Snoozed':
        return emails
            .where(
              (e) =>
                  (e.isSnoozed || e.memberOfFolders.contains('Snoozed')) &&
                  !e.isTrash &&
                  !e.memberOfFolders.contains('Trash'),
            )
            .toList();
      case 'Sent':
        return emails
            .where(
              (e) =>
                  ((e.isSent || e.memberOfFolders.contains('Sent')) &&
                      !e.isTrash &&
                      !e.memberOfFolders.contains('Trash') &&
                      !e.isSpam &&
                      !e.memberOfFolders.contains('Spam') &&
                      !e.isDraft &&
                      !e.isScheduled &&
                      !e.memberOfFolders.contains('Scheduled')) ||
                  e.isSentFrom(activeAccount.email),
            )
            .toList();
      case 'Draft':
      case 'Drafts':
        return emails
            .where(
              (e) =>
                  (e.isDraft || e.memberOfFolders.contains('Draft')) &&
                  !e.isScheduled &&
                  !e.memberOfFolders.contains('Scheduled') &&
                  !e.isTrash &&
                  !e.memberOfFolders.contains('Trash'),
            )
            .toList();
      case 'Trash':
        return emails
            .where((e) => e.isTrash || e.memberOfFolders.contains('Trash'))
            .toList();
      case 'Archive':
        return emails
            .where(
              (e) =>
                  (e.isArchive || e.memberOfFolders.contains('Archive')) &&
                  !e.isTrash &&
                  !e.memberOfFolders.contains('Trash'),
            )
            .toList();
      case 'Scheduled':
        return emails
            .where(
              (e) =>
                  (e.isScheduled || e.memberOfFolders.contains('Scheduled')) &&
                  !e.isTrash &&
                  !e.memberOfFolders.contains('Trash'),
            )
            .toList();
      case 'Spam':
        return emails
            .where(
              (e) =>
                  (e.isSpam || e.memberOfFolders.contains('Spam')) &&
                  !e.isTrash &&
                  !e.memberOfFolders.contains('Trash'),
            )
            .toList();
      case 'Unread':
        return emails
            .where(
              (e) =>
                  !e.isRead &&
                  !e.isSnoozed &&
                  !e.isDraft &&
                  !e.isScheduled &&
                  !e.isArchive &&
                  !e.isSpam &&
                  !e.isTrash &&
                  !e.memberOfFolders.contains('Snoozed') &&
                  !e.memberOfFolders.contains('Draft') &&
                  !e.memberOfFolders.contains('Scheduled') &&
                  !e.memberOfFolders.contains('Archive') &&
                  !e.memberOfFolders.contains('Spam') &&
                  !e.memberOfFolders.contains('Trash'),
            )
            .toList();
      case 'All Mail':
        return emails.where((e) => !e.isTrash).toList();
      case 'Templates':
        return emails
            .where(
              (e) =>
                  e.labels.contains('Templates') ||
                  e.subject.toLowerCase().contains('template'),
            )
            .toList();
      case 'Subscriptions':
        return emails
            .where(
              (e) =>
                  e.senderEmail.contains('newsletter') ||
                  e.senderEmail.contains('digest') ||
                  e.senderEmail.contains('noreply'),
            )
            .toList();
      default:
        return emails
            .where(
              (e) =>
                  !e.isTrash &&
                  !e.isDraft &&
                  !e.isScheduled &&
                  !e.isSnoozed &&
                  !e.isArchive &&
                  !e.isSpam &&
                  !e.memberOfFolders.contains('Trash') &&
                  !e.memberOfFolders.contains('Archive') &&
                  !e.memberOfFolders.contains('Draft') &&
                  !e.memberOfFolders.contains('Scheduled') &&
                  !e.memberOfFolders.contains('Snoozed') &&
                  !e.memberOfFolders.contains('Spam') &&
                  _isIncomingOrSelf(e, activeAccount),
            )
            .toList();
    }
  }

  Widget _buildDesktopAllMailHeaderBar({
    required BuildContext context,
    required WidgetRef ref,
    required bool isDark,
    required int totalCount,
    required EmailDateFilterState dateFilter,
    String? pillText,
    Color? pillColor,
    IconData? pillIcon,
    String? refreshTooltip,
    VoidCallback? onRefresh,
  }) {
    final int extraFilterCount =
        (_allMailStarredOnly ? 1 : 0) +
        (_allMailHasAttachmentOnly ? 1 : 0) +
        (_allMailReadStatus != 'all' ? 1 : 0);

    String dateLabel = 'Date';
    switch (dateFilter.option) {
      case EmailDateFilterOption.today:
        dateLabel = 'Today';
        break;
      case EmailDateFilterOption.yesterday:
        dateLabel = 'Yesterday';
        break;
      case EmailDateFilterOption.last1Day:
        dateLabel = 'Last 1 Day';
        break;
      case EmailDateFilterOption.last1Week:
        dateLabel = 'Last 7 days';
        break;
      case EmailDateFilterOption.last1Month:
        dateLabel = 'Last 30 days';
        break;
      case EmailDateFilterOption.thisMonth:
        dateLabel = 'This month';
        break;
      case EmailDateFilterOption.custom:
        if (dateFilter.customRange != null) {
          final r = dateFilter.customRange!;
          dateLabel =
              '${r.start.month}/${r.start.day}-${r.end.month}/${r.end.day}';
        } else {
          dateLabel = 'Custom date range';
        }
        break;
      case EmailDateFilterOption.allTime:
        dateLabel = 'Date';
        break;
    }

    final Widget leftCluster = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(
            color: pillColor ?? const Color(0xFF195BAC),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (pillIcon != null) ...[
                Icon(pillIcon, size: 13.5, color: Colors.white),
                const SizedBox(width: 6),
              ],
              Text(
                pillText ?? 'ALL MAIL ($totalCount)',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11.5,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.3,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        IconButton(
          icon: const Icon(Icons.refresh_rounded, size: 19),
          color: isDark ? Colors.white70 : const Color(0xFF475569),
          tooltip: refreshTooltip ?? 'Refresh All Mail',
          onPressed:
              onRefresh ??
              () {
                ref.read(emailProvider.notifier).forceRefreshFolder('All Mail');
              },
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
        ),
      ],
    );

    final Widget rightFilters = Wrap(
      spacing: 8,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        _buildAllMailFilterPill(
          key: _fromBtnKey,
          label: (_allMailFromFilter?.isNotEmpty ?? false)
              ? _allMailFromFilter!
              : 'From',
          isActive: _allMailFromFilter?.isNotEmpty ?? false,
          isDark: isDark,
          onTap: () => _showTextFilterPopover(
            anchorKey: _fromBtnKey,
            title: 'Filter by sender',
            hintText: 'Sender name or email...',
            controller: _fromFilterController,
            isDark: isDark,
            onChangedValue: (val) {
              setState(() {
                _allMailFromFilter = val.trim().isEmpty ? null : val.trim();
              });
            },
          ),
        ),
        _buildAllMailFilterPill(
          key: _toBtnKey,
          label: (_allMailToFilter?.isNotEmpty ?? false)
              ? _allMailToFilter!
              : 'To',
          isActive: _allMailToFilter?.isNotEmpty ?? false,
          isDark: isDark,
          onTap: () => _showTextFilterPopover(
            anchorKey: _toBtnKey,
            title: 'Filter by recipient',
            hintText: 'Recipient name or email...',
            controller: _toFilterController,
            isDark: isDark,
            onChangedValue: (val) {
              setState(() {
                _allMailToFilter = val.trim().isEmpty ? null : val.trim();
              });
            },
          ),
        ),
        _buildAllMailFilterPill(
          key: _dateBtnKey,
          label: dateLabel,
          isActive: dateFilter.option != EmailDateFilterOption.allTime,
          isDark: isDark,
          onTap: () => _showDateFilterPopover(isDark: isDark),
        ),
        _buildAllMailFilterPill(
          key: _moreFiltersBtnKey,
          label: extraFilterCount > 0
              ? 'More Filters ($extraFilterCount)'
              : 'More Filters',
          isActive: extraFilterCount > 0,
          isDark: isDark,
          onTap: () => _showMoreFiltersPopover(isDark: isDark),
        ),
      ],
    );

    return Container(
      constraints: const BoxConstraints(minHeight: 48),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color:
            WallpaperImage.isValidSource(
              ref.watch(settingsProvider.select((s) => s.wallpaper)),
            )
            ? Colors.transparent
            : (isDark ? BNXColors.darkBg : Colors.white),
        border: Border(
          bottom: BorderSide(
            color: isDark ? BNXColors.darkBorder : const Color(0xFFF1F5F9),
            width: 1,
          ),
        ),
      ),
      child: SizedBox(
        width: double.infinity,
        child: Wrap(
          spacing: 12,
          runSpacing: 8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [leftCluster, rightFilters],
        ),
      ),
    );
  }

  Widget _buildAllMailFilterPill({
    Key? key,
    required String label,
    required bool isActive,
    required bool isDark,
    required VoidCallback onTap,
  }) {
    final Color borderColor = isActive
        ? const Color(0xFF195BAC)
        : (isDark ? BNXColors.darkBorder : const Color(0xFFE2E8F0));
    final Color bgColor = isActive
        ? (isDark
              ? const Color(0xFF1E3A8A).withValues(alpha: 0.35)
              : const Color(0xFFEFF6FF))
        : (isDark ? const Color(0xFF1E293B) : Colors.white);
    final Color textColor = isActive
        ? const Color(0xFF195BAC)
        : (isDark ? Colors.white70 : const Color(0xFF334155));

    return Material(
      key: key,
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: borderColor, width: 1),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 110),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: textColor,
                    fontSize: 12.5,
                    fontWeight: isActive ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Icon(Icons.arrow_drop_down_rounded, size: 16, color: textColor),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showAnchoredFilterPopover({
    required GlobalKey anchorKey,
    required double desiredWidth,
    required bool isDark,
    required Widget Function(BuildContext dialogCtx) builder,
  }) async {
    final RenderBox? box =
        anchorKey.currentContext?.findRenderObject() as RenderBox?;
    final Size screenSize = MediaQuery.of(context).size;
    final double width = desiredWidth.clamp(180.0, screenSize.width - 24.0);

    double top = 112.0;
    double left = screenSize.width - width - 16.0;
    if (box != null) {
      final Offset pos = box.localToGlobal(Offset.zero);
      top = (pos.dy + box.size.height + 8.0).clamp(
        8.0,
        (screenSize.height - 220.0).clamp(8.0, screenSize.height),
      );
      left = (pos.dx + box.size.width - width).clamp(
        12.0,
        (screenSize.width - width - 12.0).clamp(12.0, screenSize.width),
      );
    }

    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss filter popover',
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 120),
      pageBuilder: (dialogCtx, _, _) {
        return Stack(
          children: [
            Positioned(
              top: top,
              left: left,
              child: Material(
                color: Colors.transparent,
                child: Container(
                  width: width,
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF1E293B) : Colors.white,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: isDark
                          ? BNXColors.darkBorder
                          : const Color(0xFFE2E8F0),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: isDark ? 0.35 : 0.12,
                        ),
                        blurRadius: 24,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  child: builder(dialogCtx),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _showTextFilterPopover({
    required GlobalKey anchorKey,
    required String title,
    required String hintText,
    required TextEditingController controller,
    required bool isDark,
    required ValueChanged<String> onChangedValue,
  }) async {
    await _showAnchoredFilterPopover(
      anchorKey: anchorKey,
      desiredWidth: 265,
      isDark: isDark,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.white : const Color(0xFF1E293B),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                autofocus: true,
                style: TextStyle(
                  fontSize: 13,
                  color: isDark ? Colors.white : const Color(0xFF1E293B),
                ),
                decoration: InputDecoration(
                  hintText: hintText,
                  hintStyle: TextStyle(
                    fontSize: 12.5,
                    color: isDark ? Colors.white54 : const Color(0xFF94A3B8),
                  ),
                  filled: true,
                  fillColor: isDark
                      ? const Color(0xFF0F172A)
                      : const Color(0xFFF8FAFC),
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 11,
                  ),
                  suffixIcon: controller.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.close_rounded, size: 16),
                          color: isDark
                              ? Colors.white54
                              : const Color(0xFF64748B),
                          onPressed: () {
                            controller.clear();
                            onChangedValue('');
                            setDialogState(() {});
                          },
                        )
                      : null,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(
                      color: isDark
                          ? BNXColors.darkBorder
                          : const Color(0xFFE2E8F0),
                    ),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(
                      color: isDark
                          ? BNXColors.darkBorder
                          : const Color(0xFFE2E8F0),
                    ),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(
                      color: Color(0xFF195BAC),
                      width: 1.3,
                    ),
                  ),
                ),
                onChanged: (val) {
                  onChangedValue(val);
                  setDialogState(() {});
                },
                onSubmitted: (_) => Navigator.of(dialogCtx).pop(),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _showDateFilterPopover({required bool isDark}) async {
    const List<(EmailDateFilterOption, String)> dateChoices = [
      (EmailDateFilterOption.allTime, 'Any time'),
      (EmailDateFilterOption.today, 'Today'),
      (EmailDateFilterOption.yesterday, 'Yesterday'),
      (EmailDateFilterOption.last1Week, 'Last 7 days'),
      (EmailDateFilterOption.last1Month, 'Last 30 days'),
      (EmailDateFilterOption.thisMonth, 'This month'),
      (EmailDateFilterOption.custom, 'Custom date range'),
    ];

    await _showAnchoredFilterPopover(
      anchorKey: _dateBtnKey,
      desiredWidth: 235,
      isDark: isDark,
      builder: (dialogCtx) {
        final current = ref.read(emailDateFilterProvider);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Filter by date',
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: isDark ? Colors.white : const Color(0xFF1E293B),
              ),
            ),
            const SizedBox(height: 10),
            ...dateChoices.map((entry) {
              final EmailDateFilterOption option = entry.$1;
              final String title = entry.$2;
              final bool isSelected = current.option == option;
              return InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () async {
                  Navigator.of(dialogCtx).pop();
                  if (option == EmailDateFilterOption.custom) {
                    final picked = await showDateRangePicker(
                      context: context,
                      firstDate: DateTime(2020),
                      lastDate: DateTime.now().add(const Duration(days: 365)),
                      initialDateRange:
                          current.customRange ??
                          DateTimeRange(
                            start: DateTime.now().subtract(
                              const Duration(days: 7),
                            ),
                            end: DateTime.now(),
                          ),
                    );
                    if (!mounted || picked == null) return;
                    ref
                        .read(emailDateFilterProvider.notifier)
                        .state = EmailDateFilterState(
                      option: EmailDateFilterOption.custom,
                      customRange: picked,
                    );
                  } else {
                    ref.read(emailDateFilterProvider.notifier).state =
                        EmailDateFilterState(option: option);
                  }
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 7,
                    horizontal: 4,
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 16,
                        height: 16,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: isSelected
                                ? const Color(0xFF195BAC)
                                : (isDark
                                      ? Colors.white38
                                      : const Color(0xFF94A3B8)),
                            width: isSelected ? 4.5 : 1.5,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          title,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: isSelected
                                ? FontWeight.w600
                                : FontWeight.w400,
                            color: isDark
                                ? Colors.white
                                : const Color(0xFF1E293B),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }),
          ],
        );
      },
    );
  }

  Future<void> _showMoreFiltersPopover({required bool isDark}) async {
    await _showAnchoredFilterPopover(
      anchorKey: _moreFiltersBtnKey,
      desiredWidth: 255,
      isDark: isDark,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final bool anyExtraActive =
              _allMailStarredOnly ||
              _allMailHasAttachmentOnly ||
              _allMailReadStatus != 'all';

          Widget buildCheckboxRow({
            required String label,
            required bool value,
            required ValueChanged<bool> onChanged,
          }) {
            return InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () {
                onChanged(!value);
                setDialogState(() {});
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
                child: Row(
                  children: [
                    Container(
                      width: 18,
                      height: 18,
                      decoration: BoxDecoration(
                        color: value
                            ? const Color(0xFF195BAC)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(5),
                        border: Border.all(
                          color: value
                              ? const Color(0xFF195BAC)
                              : (isDark
                                    ? Colors.white38
                                    : const Color(0xFF94A3B8)),
                          width: 1.5,
                        ),
                      ),
                      child: value
                          ? const Icon(
                              Icons.check,
                              size: 13,
                              color: Colors.white,
                            )
                          : null,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        label,
                        style: TextStyle(
                          fontSize: 13,
                          color: isDark
                              ? Colors.white
                              : const Color(0xFF1E293B),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          }

          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'More filters',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: isDark ? Colors.white : const Color(0xFF1E293B),
                      ),
                    ),
                    if (anyExtraActive ||
                        (_allMailFromFilter?.isNotEmpty ?? false) ||
                        (_allMailToFilter?.isNotEmpty ?? false) ||
                        ref.read(emailDateFilterProvider).option !=
                            EmailDateFilterOption.allTime)
                      InkWell(
                        onTap: () {
                          _fromFilterController.clear();
                          _toFilterController.clear();
                          setState(() {
                            _allMailFromFilter = null;
                            _allMailToFilter = null;
                            _allMailStarredOnly = false;
                            _allMailHasAttachmentOnly = false;
                            _allMailReadStatus = 'all';
                          });
                          ref
                              .read(emailDateFilterProvider.notifier)
                              .state = const EmailDateFilterState(
                            option: EmailDateFilterOption.allTime,
                          );
                          setDialogState(() {});
                        },
                        child: const Text(
                          'Clear all',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF195BAC),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              buildCheckboxRow(
                label: 'Starred messages only',
                value: _allMailStarredOnly,
                onChanged: (v) {
                  setState(() => _allMailStarredOnly = v);
                },
              ),
              buildCheckboxRow(
                label: 'Has attachment',
                value: _allMailHasAttachmentOnly,
                onChanged: (v) {
                  setState(() => _allMailHasAttachmentOnly = v);
                },
              ),
              if (ref.read(appUiProvider).activeFolder.toLowerCase() !=
                      'all inboxes' &&
                  ref.read(appUiProvider).activeFolder.toLowerCase() !=
                      'sent') ...[
                const SizedBox(height: 12),
                Text(
                  'MESSAGE STATUS',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.6,
                    color: isDark ? Colors.white60 : const Color(0xFF64748B),
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: isDark
                        ? const Color(0xFF0F172A)
                        : const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: isDark
                          ? BNXColors.darkBorder
                          : const Color(0xFFE2E8F0),
                    ),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: _allMailReadStatus,
                      isExpanded: true,
                      borderRadius: BorderRadius.circular(12),
                      dropdownColor: isDark
                          ? const Color(0xFF1E293B)
                          : Colors.white,
                      style: TextStyle(
                        fontSize: 13,
                        color: isDark ? Colors.white : const Color(0xFF1E293B),
                      ),
                      icon: Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 18,
                        color: isDark
                            ? Colors.white70
                            : const Color(0xFF475569),
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'all',
                          child: Text('All Messages'),
                        ),
                        DropdownMenuItem(
                          value: 'unread',
                          child: Text('Unread only'),
                        ),
                        DropdownMenuItem(
                          value: 'read',
                          child: Text('Read only'),
                        ),
                      ],
                      onChanged: (val) {
                        if (val == null) return;
                        setState(() {
                          _allMailReadStatus = val;
                        });
                        setDialogState(() {});
                      },
                    ),
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _buildCustomizeTabsPopup(bool isDark) {
    return Material(
      elevation: 12,
      borderRadius: BorderRadius.circular(16),
      color: isDark ? const Color(0xFF1E293B) : Colors.white,
      shadowColor: Colors.black.withValues(alpha: 0.15),
      child: Container(
        width: 195,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF1E293B) : Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isDark ? BNXColors.darkBorder : const Color(0xFFE2E8F0),
            width: 1,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.08),
              blurRadius: 18,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 6, bottom: 8),
              child: Text(
                'CUSTOMIZE TABS',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  color: isDark ? Colors.white60 : const Color(0xFF64748B),
                  letterSpacing: 0.8,
                ),
              ),
            ),
            ..._allAvailableTabs.map((tab) {
              final String key = tab['key'];
              final String label = tab['label'];
              final IconData icon = tab['icon'];
              final Color color = tab['color'];
              final bool isChecked = _enabledTabs.contains(key);
              final bool isHighlighted = isChecked && key == 'Social';

              return InkWell(
                onTap: () {
                  setState(() {
                    if (key == 'All') return;
                    if (_enabledTabs.contains(key)) {
                      _enabledTabs.remove(key);
                    } else {
                      _enabledTabs.add(key);
                    }
                  });
                },
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  height: 32,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  margin: const EdgeInsets.symmetric(vertical: 1.5),
                  decoration: BoxDecoration(
                    color: isHighlighted
                        ? const Color(0xFFEBF5FF)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(8),
                    border: isHighlighted
                        ? Border.all(color: const Color(0xFF2563EB), width: 1.2)
                        : null,
                  ),
                  child: Row(
                    children: [
                      Icon(icon, size: 16, color: color),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          label,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: isChecked
                                ? FontWeight.w600
                                : FontWeight.w500,
                            color: isDark
                                ? Colors.white
                                : const Color(0xFF1E293B),
                          ),
                        ),
                      ),
                      if (isChecked)
                        const Icon(
                          Icons.check,
                          size: 15,
                          color: Color(0xFF2563EB),
                        ),
                    ],
                  ),
                ),
              );
            }),
          ],
        ),
      ),
    );
  }

  Widget _buildDesktopPaginationBar({
    required bool isDark,
    required int startItem,
    required int endItem,
    required int totalCount,
    required int currentPage,
    required int totalPages,
  }) {
    final bool canPrev = currentPage > 1;
    final bool canNext = currentPage < totalPages;

    return Container(
      height: 44,
      padding: EdgeInsets.symmetric(
        horizontal: MediaQuery.sizeOf(context).width < 600 ? 12 : 20,
      ),
      decoration: BoxDecoration(
        color:
            WallpaperImage.isValidSource(
              ref.watch(settingsProvider.select((s) => s.wallpaper)),
            )
            ? Colors.transparent
            : (isDark ? BNXColors.darkBg : Colors.white),
        border: Border(
          top: BorderSide(
            color: isDark ? BNXColors.darkBorder : const Color(0xFFF1F5F9),
            width: 1,
          ),
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(
              'Showing $startItem to $endItem of $totalCount emails',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                color: isDark ? Colors.white54 : Colors.grey.shade600,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                icon: const Icon(Icons.chevron_left_rounded, size: 20),
                color: canPrev
                    ? (isDark ? Colors.white70 : Colors.black87)
                    : (isDark ? Colors.white24 : Colors.grey.shade300),
                onPressed: canPrev
                    ? () {
                        _changeDesktopPage(currentPage - 1);
                        if (_desktopScrollController.hasClients) {
                          _desktopScrollController.jumpTo(0);
                        }
                        if (_mobileScrollController.hasClients) {
                          _mobileScrollController.jumpTo(0);
                        }
                      }
                    : null,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                tooltip: canPrev ? 'Previous page' : null,
              ),
              const SizedBox(width: 6),
              Text(
                '$currentPage/$totalPages',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: isDark ? Colors.white70 : Colors.black87,
                ),
              ),
              const SizedBox(width: 6),
              IconButton(
                icon: const Icon(Icons.chevron_right_rounded, size: 20),
                color: canNext
                    ? (isDark ? Colors.white70 : Colors.black87)
                    : (isDark ? Colors.white24 : Colors.grey.shade300),
                onPressed: canNext
                    ? () {
                        _changeDesktopPage(currentPage + 1);
                        if (_desktopScrollController.hasClients) {
                          _desktopScrollController.jumpTo(0);
                        }
                        if (_mobileScrollController.hasClients) {
                          _mobileScrollController.jumpTo(0);
                        }
                      }
                    : null,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                tooltip: canNext ? 'Next page' : null,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
