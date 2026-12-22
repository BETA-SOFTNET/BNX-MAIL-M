import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:bit_tool_module/bit_tool_module.dart';
import 'package:go_router/go_router.dart';
import '../../data/app_state_provider.dart';
import '../../data/settings_provider.dart';
import 'wallpaper_image.dart';
import '../../data/email_provider.dart';
import '../../data/all_inboxes_provider.dart';
import '../../data/account_provider.dart';
import '../../data/storage_provider.dart';
import '../../data/repositories/storage_repository.dart';
import '../../models/email_model.dart';
import '../../models/label_model.dart';
import '../../data/colab_provider.dart';
import '../theme/colors.dart';
import '../theme/neumorphic.dart';
import 'create_label_dialog.dart';

class Sidebar extends ConsumerStatefulWidget {
  final bool isDrawer;
  const Sidebar({super.key, this.isDrawer = false});

  @override
  ConsumerState<Sidebar> createState() => _SidebarState();
}

class _SidebarState extends ConsumerState<Sidebar> {
  bool _isMoreExpanded = false;
  bool _isColabExpanded = true;

  Set<String> get _activeToolNames => ref.watch(appUiProvider).activeToolNames;

  void _toggleTool(String toolLabel, bool isEnabled) {
    if (isEnabled) {
      ref.read(appUiProvider.notifier).removeActiveTool(toolLabel);
    } else {
      ref.read(appUiProvider.notifier).addActiveTool(toolLabel);
    }
  }

  // Master list of all available Bit-Tool utilities for mobile sidebar
  final List<Map<String, dynamic>> _allTools = [
    {
      'icon': Icons.calendar_today_rounded,
      'label': 'Calendar',
      'color': Color(0xFFF2994A),
    },
    {
      'icon': Icons.calculate_rounded,
      'label': 'Calculator',
      'color': Color(0xFF27AE60),
    },
    {
      'icon': Icons.people_alt_rounded,
      'label': 'Contacts',
      'color': Color(0xFF2F80ED),
    },
    {
      'icon': Icons.note_alt_rounded,
      'label': 'Notes',
      'color': Color(0xFF9B51E0),
    },
    {
      'icon': Icons.keyboard_rounded,
      'label': 'Keyboard',
      'color': Color(0xFF2F80ED),
    },
    {
      'icon': Icons.notifications_none_rounded,
      'label': 'Notifications',
      'color': Color(0xFF195BAC),
    },
  ];

  String? get _expandedUtilityTab => ref.watch(appUiProvider).activeLeftUtility;
  set _expandedUtilityTab(String? val) {
    ref.read(appUiProvider.notifier).setActiveLeftUtility(val);
  }

  bool _showCustomizer = false;

  @override
  Widget build(BuildContext context) {
    final uiState = ref.watch(appUiProvider);
    final emails = ref.watch(emailListProvider);
    final isDark = uiState.isDarkMode;
    final customLabels = ref.watch(customLabelsProvider);

    final activeAccount = ref.watch(activeAccountProvider);

    bool isSentEmail(EmailModel email) => email.isSentFrom(activeAccount.email);
    bool isCasboxMsg(EmailModel email) =>
        email.labels.any((l) => l.toLowerCase() == 'casbox');
    bool isNotTrashed(EmailModel email) =>
        !email.isTrash && !email.memberOfFolders.contains('Trash');

    // Compute exact sidebar counts using the same predicates as EmailListScreen
    final allInboxesState = ref.watch(allInboxesProvider);
    final int primaryCount = emails
        .where(
          (e) =>
              e.isInInboxCategory('Primary', activeAccount.email) &&
              !isCasboxMsg(e),
        )
        .length;
    final int allInboxesLocalCount = emails
        .where(
          (e) =>
              isNotTrashed(e) &&
              !e.isDraft &&
              !e.isArchive &&
              !e.isSpam &&
              !e.isSnoozed &&
              !e.isScheduled &&
              !e.memberOfFolders.contains('Draft') &&
              !e.memberOfFolders.contains('Archive') &&
              !e.memberOfFolders.contains('Spam') &&
              !e.memberOfFolders.contains('Snoozed') &&
              !e.memberOfFolders.contains('Scheduled') &&
              !isSentEmail(e) &&
              !isCasboxMsg(e),
        )
        .length;
    final int allInboxesCount = allInboxesState.hasLoadedOnce
        ? allInboxesState.emails
              .where(
                (e) =>
                    !e.isTrash &&
                    !e.isDraft &&
                    !e.isArchive &&
                    !e.isSpam &&
                    !isCasboxMsg(e),
              )
              .length
        : allInboxesLocalCount;
    final int sentCount = emails
        .where((e) => isSentEmail(e) && !isCasboxMsg(e))
        .length;
    final int draftCount = emails
        .where(
          (e) =>
              (e.isDraft || e.memberOfFolders.contains('Draft')) &&
              !e.isScheduled &&
              !e.memberOfFolders.contains('Scheduled') &&
              isNotTrashed(e) &&
              !isCasboxMsg(e),
        )
        .length;
    final int archiveCount = emails
        .where(
          (e) =>
              (e.isArchive || e.memberOfFolders.contains('Archive')) &&
              isNotTrashed(e) &&
              !isCasboxMsg(e),
        )
        .length;
    final int starredCount = emails
        .where(
          (e) =>
              (e.isStarred || e.memberOfFolders.contains('Starred')) &&
              isNotTrashed(e),
        )
        .length;
    final int spamCount = emails
        .where(
          (e) =>
              (e.isSpam || e.memberOfFolders.contains('Spam')) &&
              isNotTrashed(e) &&
              !isCasboxMsg(e),
        )
        .length;
    final int trashCount = emails.where((e) => !isNotTrashed(e)).length;
    final int snoozedCount = emails
        .where(
          (e) =>
              (e.isSnoozed || e.memberOfFolders.contains('Snoozed')) &&
              isNotTrashed(e) &&
              !isCasboxMsg(e),
        )
        .length;
    final int scheduledCount = emails
        .where(
          (e) =>
              (e.isScheduled || e.memberOfFolders.contains('Scheduled')) &&
              isNotTrashed(e) &&
              !isCasboxMsg(e),
        )
        .length;
    final int unreadCount = emails
        .where(
          (e) =>
              !e.isRead &&
              !e.isSnoozed &&
              !e.memberOfFolders.contains('Snoozed') &&
              isNotTrashed(e) &&
              !isCasboxMsg(e),
        )
        .length;
    final int allMailCount = emails.where((e) => !e.isTrash).length;
    final int outboxCount = emails
        .where((e) => e.isScheduled && !e.isTrash && !isCasboxMsg(e))
        .length;
    int categoryCount(String category) => emails
        .where(
          (email) =>
              email.isInInboxCategory(category, activeAccount.email) &&
              !isCasboxMsg(email),
        )
        .length;
    final int promotionsCount = categoryCount('Promotions');
    final int socialCount = categoryCount('Social');
    final int updatesCount = categoryCount('Updates');
    final jobKeywords = activeAccount.getKeywords();
    final int jobMailsCount = emails
        .where(
          (email) => email.matchesJobMail(jobKeywords) && !isCasboxMsg(email),
        )
        .length;
    final double screenWidth = MediaQuery.of(context).size.width;
    final bool isMobile = screenWidth < 600;
    final bool isDesktopOS =
        (!kIsWeb &&
            (defaultTargetPlatform == TargetPlatform.macOS ||
                defaultTargetPlatform == TargetPlatform.windows ||
                defaultTargetPlatform == TargetPlatform.linux)) ||
        (kIsWeb && screenWidth >= 600);
    // On desktop OS (macOS, Windows, Linux), resize < 840px collapses sidebar into icon rail instead of closing
    final bool isCollapsed = isDesktopOS
        ? (screenWidth < 840 || uiState.isSidebarCollapsed)
        : (!isMobile && uiState.isSidebarCollapsed);

    final currentRoute = GoRouterState.of(context).uri.toString();
    final labelsVis = uiState.sidebarLabelVisibility;

    final List<Widget> importantFolderTiles = [
      if (!isDesktopOS && (labelsVis['Inbox'] ?? true))
        _buildPillTile(
          icon: Icons.all_inbox_rounded,
          title: 'All Inboxes',
          isSelected: uiState.activeFolder == 'All Inboxes',
          badgeText: allInboxesCount > 0 ? '$allInboxesCount' : null,
          collapsed: isCollapsed,
          onTap: () => navigateToFolder('All Inboxes', '/'),
        ),
      if (labelsVis['Inbox'] ?? true)
        _buildPillTile(
          icon: Icons.inbox_outlined,
          title: 'Primary',
          isSelected: uiState.activeFolder == 'Inbox',
          badgeText: primaryCount > 0 ? '$primaryCount' : null,
          collapsed: isCollapsed,
          onTap: () => navigateToFolder('Inbox', '/'),
        ),
      _buildPillTile(
        icon: Icons.local_offer_outlined,
        title: 'Promotions',
        isSelected: uiState.activeFolder == 'Promotions',
        badgeText: promotionsCount > 0 ? '$promotionsCount' : null,
        collapsed: isCollapsed,
        onTap: () => navigateToFolder('Promotions', '/'),
      ),
      _buildPillTile(
        icon: Icons.people_outline_rounded,
        title: 'Social',
        isSelected: uiState.activeFolder == 'Social',
        badgeText: socialCount > 0 ? '$socialCount' : null,
        collapsed: isCollapsed,
        onTap: () => navigateToFolder('Social', '/'),
      ),
      _buildPillTile(
        icon: Icons.info_outline_rounded,
        title: 'Updates',
        isSelected: uiState.activeFolder == 'Updates',
        badgeText: updatesCount > 0 ? '$updatesCount' : null,
        collapsed: isCollapsed,
        onTap: () => navigateToFolder('Updates', '/'),
      ),
      _buildPillTile(
        icon: Icons.work_outline_rounded,
        title: 'Job Mails',
        isSelected: uiState.activeFolder == 'Job Mails',
        badgeText: jobMailsCount > 0 ? '$jobMailsCount' : null,
        collapsed: isCollapsed,
        onTap: () => navigateToFolder('Job Mails', '/'),
      ),
      if (labelsVis['Starred'] ?? true)
        _buildPillTile(
          icon: Icons.star_outline_rounded,
          title: 'Starred',
          isSelected: uiState.activeFolder == 'Starred',
          badgeText: starredCount > 0 ? '$starredCount' : null,
          collapsed: isCollapsed,
          onTap: () => navigateToFolder('Starred', '/'),
        ),
      if (labelsVis['Sent'] ?? true)
        _buildPillTile(
          icon: Icons.send_outlined,
          title: 'Sent',
          isSelected: uiState.activeFolder == 'Sent',
          badgeText: sentCount > 0 ? '$sentCount' : null,
          collapsed: isCollapsed,
          onTap: () => navigateToFolder('Sent', '/'),
        ),
      if (labelsVis['Draft'] ?? true)
        _buildPillTile(
          icon: Icons.file_present_outlined,
          title: 'Drafts',
          isSelected: uiState.activeFolder == 'Draft',
          badgeText: draftCount > 0 ? '$draftCount' : null,
          collapsed: isCollapsed,
          onTap: () => navigateToFolder('Draft', '/'),
        ),
    ];

    final int importantCount = emails.where((e) => e.isImportant).length;
    final int purchasesCount = emails
        .where(
          (e) =>
              !e.isTrash &&
              (e.labels.contains('Purchases') ||
                  e.subject.toLowerCase().contains('payment') ||
                  e.subject.toLowerCase().contains('order')),
        )
        .length;

    final List<Widget> otherFolderTiles = [
      if (labelsVis['Snoozed'] ?? true)
        _buildPillTile(
          icon: Icons.access_time_rounded,
          title: 'Snoozed',
          isSelected: uiState.activeFolder == 'Snoozed',
          badgeText: snoozedCount > 0 ? '$snoozedCount' : null,
          collapsed: isCollapsed,
          onTap: () => navigateToFolder('Snoozed', '/'),
        ),
      _buildPillTile(
        icon: Icons.label_important_outline_rounded,
        title: 'Important',
        isSelected: uiState.activeFolder == 'Important',
        badgeText: importantCount > 0 ? '$importantCount' : null,
        collapsed: isCollapsed,
        onTap: () => navigateToFolder('Important', '/'),
      ),
      _buildPillTile(
        icon: Icons.shopping_bag_outlined,
        title: 'Purchases',
        isSelected: uiState.activeFolder == 'Purchases',
        badgeText: purchasesCount > 0 ? '$purchasesCount' : null,
        collapsed: isCollapsed,
        onTap: () => navigateToFolder('Purchases', '/'),
      ),
      if (labelsVis['Scheduled'] ?? true)
        _buildPillTile(
          icon: Icons.schedule_send_outlined,
          title: 'Scheduled',
          isSelected: uiState.activeFolder == 'Scheduled',
          badgeText: scheduledCount > 0 ? '$scheduledCount' : null,
          collapsed: isCollapsed,
          onTap: () => navigateToFolder('Scheduled', '/'),
        ),
      _buildPillTile(
        icon: Icons.outbox_outlined,
        title: 'Outbox',
        isSelected: uiState.activeFolder == 'Outbox',
        badgeText: outboxCount > 0 ? '$outboxCount' : null,
        collapsed: isCollapsed,
        onTap: () => navigateToFolder('Outbox', '/'),
      ),
      if (labelsVis['Archive'] ?? true)
        _buildPillTile(
          icon: Icons.archive_outlined,
          title: 'Archive',
          isSelected: uiState.activeFolder == 'Archive',
          badgeText: archiveCount > 0 ? '$archiveCount' : null,
          collapsed: isCollapsed,
          onTap: () => navigateToFolder('Archive', '/'),
        ),
      if (labelsVis['All Mail'] ?? true)
        _buildPillTile(
          icon: Icons.mail_outline_rounded,
          title: 'All Mail',
          isSelected: uiState.activeFolder == 'All Mail',
          badgeText: allMailCount > 0 ? '$allMailCount' : null,
          collapsed: isCollapsed,
          onTap: () => navigateToFolder('All Mail', '/'),
        ),
      if (isDesktopOS &&
          (labelsVis['All Inboxes'] ?? (labelsVis['All inboxes'] ?? true)))
        _buildPillTile(
          icon: Icons.all_inbox_rounded,
          title: 'All inboxes',
          isSelected:
              uiState.activeFolder == 'All Inboxes' ||
              uiState.activeFolder == 'All inboxes',
          badgeText: allInboxesCount > 0 ? '$allInboxesCount' : null,
          collapsed: isCollapsed,
          onTap: () => navigateToFolder('All Inboxes', '/'),
        ),
      if ((labelsVis['Spam'] ?? true) && (labelsVis['Bulk Mail'] ?? true))
        _buildPillTile(
          icon: Icons.report_gmailerrorred_outlined,
          title: 'Spam',
          isSelected: uiState.activeFolder == 'Spam',
          badgeText: spamCount > 0 ? '$spamCount' : null,
          collapsed: isCollapsed,
          onTap: () => navigateToFolder('Spam', '/'),
        ),
      if (labelsVis['Trash'] ?? true)
        _buildPillTile(
          icon: Icons.delete_outline_rounded,
          title: 'Trash',
          isSelected: uiState.activeFolder == 'Trash',
          badgeText: trashCount > 0 ? '$trashCount' : null,
          collapsed: isCollapsed,
          onTap: () => navigateToFolder('Trash', '/'),
        ),
      _buildPillTile(
        icon: Icons.assignment_outlined,
        title: 'Templates',
        isSelected: uiState.activeFolder == 'Templates',
        collapsed: isCollapsed,
        onTap: () => navigateToFolder('Templates', '/'),
      ),
      _buildPillTile(
        icon: Icons.notifications_none_rounded,
        title: 'Subscriptions',
        isSelected: uiState.activeFolder == 'Subscriptions',
        collapsed: isCollapsed,
        onTap: () => navigateToFolder('Subscriptions', '/home'),
      ),
      _buildPillTile(
        icon: Icons.label_outline_rounded,
        title: 'Manage Labels',
        isSelected:
            uiState.activeFolder == 'Manage Labels' ||
            currentRoute == '/manage-labels',
        hasLeftBar: true,
        collapsed: isCollapsed,
        onTap: () => navigateToFolder('Manage Labels', '/manage-labels'),
      ),
      _buildPillTile(
        icon: Icons.bar_chart_outlined,
        title: 'Analytics',
        isSelected: uiState.activeFolder == 'Analytics',
        collapsed: isCollapsed,
        onTap: () => navigateToFolder('Analytics', '/analytics'),
      ),
      _buildPillTile(
        icon: Icons.cloud_upload_outlined,
        title: 'Mail Backup',
        isSelected: uiState.activeFolder == 'Mail Backup',
        collapsed: isCollapsed,
        onTap: () => navigateToFolder('Mail Backup', '/backup'),
      ),
    ];

    final Map<String, int> folderCounts = {
      'Inbox': primaryCount,
      'Starred': starredCount,
      'Sent': sentCount,
      'Draft': draftCount,
      'Trash': trashCount,
      'Snoozed': snoozedCount,
      'Scheduled': scheduledCount,
      'Important': importantCount,
      'Spam': spamCount,
      'All Mail': allMailCount,
      'Archive': archiveCount,
      'Unread': unreadCount,
      'All Inboxes': allInboxesCount,
    };

    if (isDesktopOS) {
      return _buildDesktopSidebar(
        context,
        uiState,
        isDark,
        isCollapsed,
        customLabels,
        allInboxesCount: allInboxesCount,
        folderCounts: folderCounts,
        emails: emails,
      );
    }

    // If Chat/Colab section is active, show the specialized sidebar as per the screenshot
    if (currentRoute == '/colab') {
      return AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: isMobile
              ? Brightness.light
              : (isDark ? Brightness.light : Brightness.dark),
          statusBarBrightness: isMobile
              ? Brightness.dark
              : (isDark ? Brightness.dark : Brightness.light),
        ),
        child: Drawer(
          backgroundColor: isDark
              ? BNXColors.darkBg
              : const Color(0xFFEAF2F9), // slightly blended background
          shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero),
          child: SafeArea(
            top: false,
            child: Column(
              children: [
                // --- TOP BLUE SECTION (SAME AS MAIN SIDEBAR) ---
                Container(
                  width: double.infinity,
                  padding: EdgeInsets.fromLTRB(
                    20,
                    MediaQuery.of(context).padding.top + 20,
                    20,
                    24,
                  ),
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Color(0xFF195bac), Color(0xFF2471D4)],
                    ),
                    borderRadius: BorderRadius.only(
                      bottomRight: Radius.circular(32),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 38,
                            height: 38,
                            decoration: const BoxDecoration(
                              color: Color(0xFFE1EFFD),
                              shape: BoxShape.circle,
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: Image.asset(
                              'assets/final_bnx_mail.png',
                              fit: BoxFit.cover,
                              errorBuilder: (c, e, s) => const Icon(
                                Icons.mail,
                                color: Color(0xFF195BAC),
                                size: 22,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          const Text(
                            'BNXmail',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 23,
                              fontWeight: FontWeight.bold,
                              letterSpacing: -0.5,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 24),
                      _buildDynamicBitToolRail(isDark),
                    ],
                  ),
                ),
                // Make the rest of the drawer scrollable to avoid overflow
                Expanded(
                  child: ListView(
                    padding: EdgeInsets.zero,
                    physics: const BouncingScrollPhysics(),
                    children: [
                      // --- UTILITY PANEL (shows when a tool is tapped) ---
                      _buildSlidingTabPanel(isDark),
                      const SizedBox(height: 8),
                      // "Casbox" section button
                      _buildPillTile(
                        icon: Icons.chat_bubble_outline_rounded,
                        title: 'Casbox',
                        isSelected: uiState.activeFolder == 'Casbox',
                        collapsed: isCollapsed,
                        onTap: () {
                          ref.read(selectedColabIdProvider.notifier).state =
                              null;
                          ref
                                  .read(selectedCasboxThreadProvider.notifier)
                                  .state =
                              null;
                          navigateToFolder('Casbox', '/colab');
                        },
                      ),
                      // "Colab" section button
                      _buildPillTile(
                        icon: Icons.people_alt_outlined,
                        title: 'Colab',
                        isSelected:
                            uiState.activeFolder == 'Chat' ||
                            uiState.activeFolder == 'Colab',
                        collapsed: isCollapsed,
                        trailing: InkWell(
                          onTap: () {
                            setState(() {
                              _isColabExpanded = !_isColabExpanded;
                            });
                          },
                          child: Icon(
                            _isColabExpanded
                                ? Icons.keyboard_arrow_up_rounded
                                : Icons.keyboard_arrow_down_rounded,
                            size: 18,
                            color:
                                (uiState.activeFolder == 'Chat' ||
                                    uiState.activeFolder == 'Colab')
                                ? const Color(0xFF195BAC)
                                : (isDark ? Colors.white60 : Colors.grey),
                          ),
                        ),
                        onTap: () {
                          ref.read(selectedColabIdProvider.notifier).state =
                              null;
                          ref
                                  .read(selectedCasboxThreadProvider.notifier)
                                  .state =
                              null;
                          if (!_isColabExpanded) {
                            setState(() => _isColabExpanded = true);
                          }
                          navigateToFolder('Colab', '/colab');
                        },
                      ),
                      if (_isColabExpanded) ...[
                        _buildPillTile(
                          icon: Icons.archive_outlined,
                          title: 'Archive',
                          isSelected:
                              uiState.activeFolder == 'ColabArchive' ||
                              uiState.activeFolder == 'Archive',
                          hasLeftBar: true,
                          indent: 14.0,
                          collapsed: isCollapsed,
                          onTap: () {
                            ref.read(selectedColabIdProvider.notifier).state =
                                null;
                            ref
                                    .read(selectedCasboxThreadProvider.notifier)
                                    .state =
                                null;
                            navigateToFolder('ColabArchive', '/colab');
                          },
                        ),
                        _buildPillTile(
                          icon: Icons.star_border_rounded,
                          title: 'Star',
                          isSelected:
                              uiState.activeFolder == 'ColabStar' ||
                              uiState.activeFolder == 'Star',
                          hasLeftBar: true,
                          indent: 14.0,
                          collapsed: isCollapsed,
                          onTap: () {
                            ref.read(selectedColabIdProvider.notifier).state =
                                null;
                            ref
                                    .read(selectedCasboxThreadProvider.notifier)
                                    .state =
                                null;
                            navigateToFolder('ColabStar', '/colab');
                          },
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                // Bottom sections: Settings and Help & Support
                _buildPillTile(
                  icon: Icons.settings_outlined,
                  title: 'Settings',
                  isSelected: uiState.activeFolder == 'Settings',
                  collapsed: isCollapsed,
                  onTap: () => navigateToFolder('Settings', '/settings'),
                ),
                _buildPillTile(
                  icon: Icons.help_outline_rounded,
                  iconColor: const Color(0xFF195BAC),
                  title: 'Support & Help',
                  isSelected:
                      uiState.activeFolder == 'Help' || currentRoute == '/help',
                  collapsed: isCollapsed,
                  onTap: () => navigateToFolder('Help', '/help'),
                ),
                const SizedBox(height: 16),
              ],
            ),
          ),
        ),
      );
    }

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: isMobile
            ? Brightness.light
            : (isDark ? Brightness.light : Brightness.dark),
        statusBarBrightness: isMobile
            ? Brightness.dark
            : (isDark ? Brightness.dark : Brightness.light),
      ),
      child: Drawer(
        backgroundColor: isDark ? BNXColors.darkBg : Colors.white,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero),
        child: SafeArea(
          top: false,
          child: ListView(
            physics: const BouncingScrollPhysics(),
            padding: EdgeInsets.zero,
            children: [
              // --- TOP BLUE SECTION (BRANDING + DYNAMIC BIT TOOL RAIL) ---
              Container(
                width: double.infinity,
                padding: EdgeInsets.fromLTRB(
                  20,
                  MediaQuery.of(context).padding.top + 20,
                  20,
                  24,
                ),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFF195bac), Color(0xFF2471D4)],
                  ),
                  borderRadius: BorderRadius.only(
                    bottomRight: Radius.circular(32),
                  ),
                ),
                // ── Collapsed header: logo only ──────────────────────────
                // When the sidebar is 80px wide, the full Row (logo + text +
                // tool rail) overflows. Show just the centred logo instead.
                child: isCollapsed
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Container(
                            width: 36,
                            height: 36,
                            decoration: const BoxDecoration(
                              color: Color(0xFFE1EFFD),
                              shape: BoxShape.circle,
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: Image.asset(
                              'assets/final_bnx_mail.png',
                              fit: BoxFit.cover,
                              errorBuilder: (c, e, s) => const Icon(
                                Icons.mail,
                                color: Color(0xFF195BAC),
                                size: 22,
                              ),
                            ),
                          ),
                        ),
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 38,
                                height: 38,
                                decoration: const BoxDecoration(
                                  color: Color(0xFFE1EFFD),
                                  shape: BoxShape.circle,
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: Image.asset(
                                  'assets/final_bnx_mail.png',
                                  fit: BoxFit.cover,
                                  errorBuilder: (c, e, s) => const Icon(
                                    Icons.mail,
                                    color: Color(0xFF195BAC),
                                    size: 22,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              const Expanded(
                                child: Text(
                                  'BNXmail',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 23,
                                    fontWeight: FontWeight.bold,
                                    letterSpacing: -0.5,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 24),
                          _buildDynamicBitToolRail(isDark),
                        ],
                      ),
              ),

              // --- MAIN LIST CONTENT ---
              const SizedBox(height: 8),
              _buildSlidingTabPanel(isDark, isCollapsed: isCollapsed),
              _buildPremiumComposeButton(
                isDark,
                uiState,
                isCollapsed: isCollapsed,
              ),
              const SizedBox(height: 8),
              ...importantFolderTiles,
              if (!_isMoreExpanded)
                _buildPillTile(
                  icon: Icons.keyboard_arrow_down_rounded,
                  title: 'Show more',
                  isSelected: false,
                  collapsed: isCollapsed,
                  onTap: () => setState(() => _isMoreExpanded = true),
                )
              else ...[
                ...otherFolderTiles,
                _buildPillTile(
                  icon: Icons.keyboard_arrow_up_rounded,
                  title: 'Show less',
                  isSelected: false,
                  collapsed: isCollapsed,
                  onTap: () => setState(() => _isMoreExpanded = false),
                ),
              ],
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Divider(indent: 16, endIndent: 16, thickness: 0.8),
              ),
              _buildLabelsHeader(isDark, isCollapsed: isCollapsed),
              ...customLabels
                  .where((l) => labelsVis[l.name] ?? true)
                  .map(
                    (l) => _buildPillTile(
                      icon: uiState.activeLabel == l.name
                          ? Icons.label_rounded
                          : Icons.label_outline_rounded,
                      iconColor: l.color,
                      title: l.name,
                      isSelected: uiState.activeLabel == l.name,
                      collapsed: isCollapsed,
                      trailing: isCollapsed
                          ? null
                          : PopupMenuButton<String>(
                              icon: Icon(
                                Icons.more_vert_rounded,
                                size: 18,
                                color: isDark ? Colors.white60 : Colors.black54,
                              ),
                              color: isDark
                                  ? const Color(0xFF1E293B)
                                  : Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                              offset: const Offset(0, 36),
                              onSelected: (val) {
                                if (val == 'edit') {
                                  CreateLabelDialog.show(
                                    context,
                                    labelToEdit: l,
                                  );
                                } else if (val == 'delete') {
                                  ref
                                      .read(customLabelsProvider.notifier)
                                      .deleteLabel(l.id);
                                }
                              },
                              itemBuilder: (ctx) => [
                                const PopupMenuItem<String>(
                                  value: 'edit',
                                  child: Row(
                                    children: [
                                      Icon(Icons.edit_outlined, size: 18),
                                      SizedBox(width: 10),
                                      Text(
                                        'Edit',
                                        style: TextStyle(fontSize: 14),
                                      ),
                                    ],
                                  ),
                                ),
                                const PopupMenuItem<String>(
                                  value: 'delete',
                                  child: Row(
                                    children: [
                                      Icon(
                                        Icons.delete_outline_rounded,
                                        size: 18,
                                        color: Colors.red,
                                      ),
                                      SizedBox(width: 10),
                                      Text(
                                        'Delete',
                                        style: TextStyle(
                                          fontSize: 14,
                                          color: Colors.red,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                      onTap: () {
                        ref.read(appUiProvider.notifier).selectLabel(l.name);
                        final scaffold = Scaffold.maybeOf(context);
                        if (scaffold != null && scaffold.isDrawerOpen) {
                          Navigator.pop(context);
                        }
                        context.go('/home');
                      },
                    ),
                  ),
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Divider(indent: 16, endIndent: 16, thickness: 0.8),
              ),
              _buildPillTile(
                icon: Icons.settings_outlined,
                title: 'Settings',
                isSelected: uiState.activeFolder == 'Settings',
                collapsed: isCollapsed,
                onTap: () => navigateToFolder('Settings', '/settings'),
              ),
              _buildPillTile(
                icon: Icons.help_outline_rounded,
                iconColor: const Color(0xFF195BAC),
                title: 'Support & Help',
                isSelected:
                    uiState.activeFolder == 'Help' || currentRoute == '/help',
                collapsed: isCollapsed,
                onTap: () => navigateToFolder('Help', '/help'),
              ),
              if (!isCollapsed) ...[
                const SizedBox(height: 32),
                const Center(
                  child: Text(
                    'Bnx Mail v1.1.0',
                    style: TextStyle(color: Colors.grey, fontSize: 11),
                  ),
                ),
                const SizedBox(height: 32),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDesktopSidebar(
    BuildContext context,
    AppUiState uiState,
    bool isDark,
    bool isCollapsed,
    List<LabelModel> customLabels, {
    int allInboxesCount = 0,
    Map<String, int> folderCounts = const {},
    List<EmailModel> emails = const [],
  }) {
    String? badgeFor(String key) {
      final c = folderCounts[key] ?? 0;
      return c > 0 ? '$c' : null;
    }
    final currentRoute = GoRouterState.of(context).uri.toString();
    final labelsVis = uiState.sidebarLabelVisibility;
    final isColab = currentRoute == '/colab';
    final wallpaper = ref.watch(settingsProvider.select((s) => s.wallpaper));
    final hasWallpaper = WallpaperImage.isValidSource(wallpaper);

    return Container(
      color: hasWallpaper
          ? Colors.transparent
          : (isDark ? BNXColors.darkBg : const Color(0xFFE9F4FF)),
      child: SafeArea(
        top: false,
        bottom: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final bool effectiveCollapsed =
                isCollapsed || constraints.maxWidth < 140;

            return Column(
              children: [
                if (widget.isDrawer && !effectiveCollapsed)
                  Container(
                    padding: const EdgeInsets.fromLTRB(16, 14, 10, 12),
                    decoration: const BoxDecoration(color: Color(0xFF195BAC)),
                    child: Row(
                      children: [
                        Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            color: const Color(0xFFE1EFFD),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: Image.asset(
                            'assets/final_bnx_mail.png',
                            fit: BoxFit.cover,
                            errorBuilder: (c, e, s) => const Icon(
                              Icons.mail_rounded,
                              color: Color(0xFF195BAC),
                              size: 18,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        const Expanded(
                          child: Text(
                            'BNXmail',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 17,
                              fontWeight: FontWeight.bold,
                              letterSpacing: -0.3,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        IconButton(
                          icon: const Icon(
                            Icons.close_rounded,
                            color: Colors.white,
                            size: 20,
                          ),
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 32,
                            minHeight: 32,
                          ),
                          tooltip: 'Close menu',
                          onPressed: () => Navigator.of(context).pop(),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 6),
                Expanded(
                  child: ListView(
                    padding: EdgeInsets.zero,
                    physics: const BouncingScrollPhysics(),
                    children: isColab
                        ? [
                            _buildPillTile(
                              icon: Icons.chat_bubble_outline_rounded,
                              title: 'Casbox',
                              isSelected: uiState.activeFolder == 'Casbox',
                              hasLeftBar: true,
                              collapsed: effectiveCollapsed,
                              onTap: () {
                                ref
                                        .read(selectedColabIdProvider.notifier)
                                        .state =
                                    null;
                                ref
                                        .read(
                                          selectedCasboxThreadProvider.notifier,
                                        )
                                        .state =
                                    null;
                                navigateToFolder('Casbox', '/colab');
                              },
                            ),
                            _buildPillTile(
                              icon: Icons.people_alt_outlined,
                              title: 'Colab',
                              isSelected:
                                  uiState.activeFolder == 'Chat' ||
                                  uiState.activeFolder == 'Colab',
                              hasLeftBar: true,
                              collapsed: effectiveCollapsed,
                              trailing: effectiveCollapsed
                                  ? null
                                  : InkWell(
                                      onTap: () {
                                        setState(() {
                                          _isColabExpanded = !_isColabExpanded;
                                        });
                                      },
                                      child: Icon(
                                        _isColabExpanded
                                            ? Icons.keyboard_arrow_up_rounded
                                            : Icons.keyboard_arrow_down_rounded,
                                        size: 18,
                                        color:
                                            (uiState.activeFolder == 'Chat' ||
                                                uiState.activeFolder == 'Colab')
                                            ? const Color(0xFF195BAC)
                                            : (isDark
                                                  ? Colors.white60
                                                  : Colors.grey),
                                      ),
                                    ),
                              onTap: () {
                                ref
                                        .read(selectedColabIdProvider.notifier)
                                        .state =
                                    null;
                                ref
                                        .read(
                                          selectedCasboxThreadProvider.notifier,
                                        )
                                        .state =
                                    null;
                                if (!_isColabExpanded) {
                                  setState(() => _isColabExpanded = true);
                                }
                                navigateToFolder('Colab', '/colab');
                              },
                            ),
                            if (_isColabExpanded) ...[
                              _buildPillTile(
                                icon: Icons.archive_outlined,
                                title: 'Archive',
                                isSelected:
                                    uiState.activeFolder == 'ColabArchive' ||
                                    uiState.activeFolder == 'Archive',
                                hasLeftBar: true,
                                indent: effectiveCollapsed ? 0.0 : 14.0,
                                collapsed: effectiveCollapsed,
                                onTap: () {
                                  ref
                                          .read(
                                            selectedColabIdProvider.notifier,
                                          )
                                          .state =
                                      null;
                                  ref
                                          .read(
                                            selectedCasboxThreadProvider
                                                .notifier,
                                          )
                                          .state =
                                      null;
                                  navigateToFolder('ColabArchive', '/colab');
                                },
                              ),
                              _buildPillTile(
                                icon: Icons.star_border_rounded,
                                title: 'Star',
                                isSelected:
                                    uiState.activeFolder == 'ColabStar' ||
                                    uiState.activeFolder == 'Star',
                                hasLeftBar: true,
                                indent: effectiveCollapsed ? 0.0 : 14.0,
                                collapsed: effectiveCollapsed,
                                onTap: () {
                                  ref
                                          .read(
                                            selectedColabIdProvider.notifier,
                                          )
                                          .state =
                                      null;
                                  ref
                                          .read(
                                            selectedCasboxThreadProvider
                                                .notifier,
                                          )
                                          .state =
                                      null;
                                  navigateToFolder('ColabStar', '/colab');
                                },
                              ),
                            ],
                          ]
                        : [
                            if (labelsVis['Inbox'] ?? true)
                              _buildPillTile(
                                icon: Icons.inbox_rounded,
                                title: 'Inbox',
                                isSelected:
                                    uiState.activeFolder == 'Inbox' &&
                                    uiState.activeLabel == null,
                                badgeText: badgeFor('Inbox'),
                                hasLeftBar: true,
                                collapsed: effectiveCollapsed,
                                onTap: () => navigateToFolder('Inbox', '/home'),
                              ),
                            if (labelsVis['Starred'] ?? true)
                              _buildPillTile(
                                icon: Icons.star_border_rounded,
                                title: 'Starred',
                                isSelected:
                                    uiState.activeFolder == 'Starred' &&
                                    uiState.activeLabel == null,
                                badgeText: badgeFor('Starred'),
                                hasLeftBar: true,
                                collapsed: effectiveCollapsed,
                                onTap: () =>
                                    navigateToFolder('Starred', '/home'),
                              ),
                            if (labelsVis['Sent'] ?? true)
                              _buildPillTile(
                                icon: Icons.send_outlined,
                                title: 'Sent',
                                isSelected:
                                    uiState.activeFolder == 'Sent' &&
                                    uiState.activeLabel == null,
                                badgeText: badgeFor('Sent'),
                                hasLeftBar: true,
                                collapsed: effectiveCollapsed,
                                onTap: () => navigateToFolder('Sent', '/home'),
                              ),
                            if (labelsVis['Draft'] ?? true)
                              _buildPillTile(
                                icon: Icons.description_outlined,
                                title: 'Draft',
                                isSelected:
                                    uiState.activeFolder == 'Draft' &&
                                    uiState.activeLabel == null,
                                badgeText: badgeFor('Draft'),
                                hasLeftBar: true,
                                collapsed: effectiveCollapsed,
                                onTap: () => navigateToFolder('Draft', '/home'),
                              ),
                            if (labelsVis['Trash'] ?? true)
                              _buildPillTile(
                                icon: Icons.delete_outline_rounded,
                                title: 'Trash',
                                isSelected:
                                    uiState.activeFolder == 'Trash' &&
                                    uiState.activeLabel == null,
                                badgeText: badgeFor('Trash'),
                                hasLeftBar: true,
                                collapsed: effectiveCollapsed,
                                onTap: () => navigateToFolder('Trash', '/home'),
                              ),
                            if (labelsVis['Snoozed'] ?? true)
                              _buildPillTile(
                                icon: Icons.access_time_rounded,
                                title: 'Snoozed',
                                isSelected:
                                    uiState.activeFolder == 'Snoozed' &&
                                    uiState.activeLabel == null,
                                badgeText: badgeFor('Snoozed'),
                                hasLeftBar: true,
                                collapsed: effectiveCollapsed,
                                onTap: () =>
                                    navigateToFolder('Snoozed', '/home'),
                              ),
                            if (!_isMoreExpanded)
                              _buildPillTile(
                                icon: Icons.keyboard_arrow_down_rounded,
                                title: 'More',
                                isSelected: false,
                                collapsed: effectiveCollapsed,
                                onTap: () =>
                                    setState(() => _isMoreExpanded = true),
                              )
                            else ...[
                              _buildPillTile(
                                icon: Icons.keyboard_arrow_up_rounded,
                                title: 'Less',
                                isSelected: false,
                                collapsed: effectiveCollapsed,
                                onTap: () =>
                                    setState(() => _isMoreExpanded = false),
                              ),
                              if (labelsVis['Scheduled'] ?? true)
                                _buildPillTile(
                                  icon: Icons.schedule_rounded,
                                  title: 'Scheduled',
                                  isSelected:
                                      uiState.activeFolder == 'Scheduled',
                                  badgeText: badgeFor('Scheduled'),
                                  hasLeftBar: true,
                                  collapsed: effectiveCollapsed,
                                  onTap: () =>
                                      navigateToFolder('Scheduled', '/home'),
                                ),
                              if (labelsVis['Important'] ?? true)
                                _buildPillTile(
                                  icon: Icons.label_important_outline_rounded,
                                  title: 'Important',
                                  isSelected:
                                      uiState.activeFolder == 'Important',
                                  badgeText: badgeFor('Important'),
                                  hasLeftBar: true,
                                  collapsed: effectiveCollapsed,
                                  onTap: () =>
                                      navigateToFolder('Important', '/home'),
                                ),
                              if ((labelsVis['Spam'] ?? true) &&
                                  (labelsVis['Bulk Mail'] ?? true))
                                _buildPillTile(
                                  icon: Icons.error_outline_rounded,
                                  title: 'Spam',
                                  isSelected: uiState.activeFolder == 'Spam',
                                  badgeText: badgeFor('Spam'),
                                  hasLeftBar: true,
                                  collapsed: effectiveCollapsed,
                                  onTap: () =>
                                      navigateToFolder('Spam', '/home'),
                                ),
                              if (labelsVis['All Mail'] ?? true)
                                _buildPillTile(
                                  icon: Icons.mail_outline_rounded,
                                  title: 'All Mail',
                                  isSelected:
                                      uiState.activeFolder == 'All Mail',
                                  badgeText: badgeFor('All Mail'),
                                  hasLeftBar: true,
                                  collapsed: effectiveCollapsed,
                                  onTap: () =>
                                      navigateToFolder('All Mail', '/home'),
                                ),
                              if (labelsVis['Archive'] ?? true)
                                _buildPillTile(
                                  icon: Icons.archive_outlined,
                                  title: 'Archive',
                                  isSelected: uiState.activeFolder == 'Archive',
                                  badgeText: badgeFor('Archive'),
                                  hasLeftBar: true,
                                  collapsed: effectiveCollapsed,
                                  onTap: () =>
                                      navigateToFolder('Archive', '/home'),
                                ),
                              if (labelsVis['Unread'] ?? true)
                                _buildPillTile(
                                  icon: Icons.mark_email_unread_outlined,
                                  title: 'Unread',
                                  isSelected: uiState.activeFolder == 'Unread',
                                  badgeText: badgeFor('Unread'),
                                  hasLeftBar: true,
                                  collapsed: effectiveCollapsed,
                                  onTap: () =>
                                      navigateToFolder('Unread', '/home'),
                                ),
                              _buildPillTile(
                                icon: Icons.assignment_outlined,
                                title: 'Templates',
                                isSelected: uiState.activeFolder == 'Templates',
                                hasLeftBar: true,
                                collapsed: effectiveCollapsed,
                                onTap: () =>
                                    navigateToFolder('Templates', '/home'),
                              ),
                              if ((labelsVis['Subscriptions'] ?? true) &&
                                  (labelsVis['Notifications'] ?? true))
                                _buildPillTile(
                                  icon: Icons.notifications_none_rounded,
                                  title: 'Subscriptions',
                                  isSelected:
                                      uiState.activeFolder == 'Subscriptions',
                                  hasLeftBar: true,
                                  collapsed: effectiveCollapsed,
                                  onTap: () => navigateToFolder(
                                    'Subscriptions',
                                    '/home',
                                  ),
                                ),
                              _buildPillTile(
                                icon: Icons.label_outline_rounded,
                                title: 'Manage Labels',
                                isSelected:
                                    uiState.activeFolder == 'Manage Labels' ||
                                    currentRoute == '/manage-labels',
                                hasLeftBar: true,
                                collapsed: effectiveCollapsed,
                                onTap: () => navigateToFolder(
                                  'Manage Labels',
                                  '/manage-labels',
                                ),
                              ),
                              _buildPillTile(
                                icon: Icons.bar_chart_outlined,
                                title: 'Analytics',
                                isSelected: uiState.activeFolder == 'Analytics',
                                hasLeftBar: true,
                                collapsed: effectiveCollapsed,
                                onTap: () =>
                                    navigateToFolder('Analytics', '/analytics'),
                              ),
                              _buildPillTile(
                                icon: Icons.cloud_upload_outlined,
                                title: 'Mail Backup',
                                isSelected:
                                    uiState.activeFolder == 'Mail Backup',
                                hasLeftBar: true,
                                collapsed: effectiveCollapsed,
                                onTap: () =>
                                    navigateToFolder('Mail Backup', '/backup'),
                              ),
                            ],
                            if (!effectiveCollapsed) ...[
                              const SizedBox(height: 6),
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  20,
                                  4,
                                  16,
                                  2,
                                ),
                                child: Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      'LABELS',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: isDark
                                            ? Colors.white60
                                            : const Color(0xFF8DA4C4),
                                        letterSpacing: 1.1,
                                      ),
                                    ),
                                    GestureDetector(
                                      onTap: () =>
                                          _showCreateLabelDialog(context),
                                      child: Icon(
                                        Icons.add,
                                        size: 17,
                                        color: isDark
                                            ? Colors.white70
                                            : const Color(0xFF195BAC),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              ...customLabels
                                  .where((l) => labelsVis[l.name] ?? true)
                                  .map(
                                    (l) => _buildDesktopLabelTile(
                                      l,
                                      uiState,
                                      isDark,
                                      emails: emails,
                                    ),
                                  ),
                            ],
                          ],
                  ),
                ),
                if (!effectiveCollapsed)
                  SidebarStorageCardWidget(
                    isDark: isDark,
                    onTap: () => navigateToFolder('Storage', '/storage'),
                  )
                else
                  _buildCollapsedStorageTile(
                    isDark: isDark,
                    isSelected: currentRoute == '/storage',
                    onTap: () => navigateToFolder('Storage', '/storage'),
                  ),
                _buildPillTile(
                  icon: Icons.settings_outlined,
                  iconColor: const Color(0xFF195BAC),
                  title: 'Settings',
                  isSelected:
                      uiState.activeFolder == 'Settings' ||
                      currentRoute == '/settings',
                  hasLeftBar: true,
                  collapsed: effectiveCollapsed,
                  onTap: () => navigateToFolder('Settings', '/settings'),
                ),
                _buildPillTile(
                  icon: Icons.help_outline_rounded,
                  iconColor: const Color(0xFF195BAC),
                  title: 'Support & Help',
                  isSelected:
                      uiState.activeFolder == 'Help' || currentRoute == '/help',
                  hasLeftBar: true,
                  collapsed: effectiveCollapsed,
                  onTap: () => navigateToFolder('Help', '/help'),
                ),
                const SizedBox(height: 6),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildCollapsedStorageTile({
    required bool isDark,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    final quotaAsync = ref.watch(storageQuotaProvider);
    final quota = quotaAsync.valueOrNull;
    final String pct = quota != null ? quota.percentageFormatted : '0.0%';
    final String tooltipText = quota != null
        ? 'Storage: ${quota.usedFormatted} of ${quota.limitFormatted} ($pct)'
        : 'Storage';

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      child: Tooltip(
        message: tooltipText,
        preferBelow: false,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
            decoration: BoxDecoration(
              color: isSelected
                  ? (isDark ? const Color(0xFF1E293B) : const Color(0xFFD6E8FD))
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.cloud_outlined,
                  size: 19,
                  color: Color(0xFF195BAC),
                ),
                const SizedBox(height: 2),
                Text(
                  pct,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                    color: isDark ? Colors.white70 : const Color(0xFF195BAC),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDesktopLabelTile(
    LabelModel l,
    AppUiState uiState,
    bool isDark, {
    List<EmailModel> emails = const [],
  }) {
    final isSelected = uiState.activeLabel == l.name;
    final labelCount = emails
        .where(
          (e) =>
              !e.isTrash &&
              e.labels.any((x) => x.toLowerCase() == l.name.toLowerCase()),
        )
        .length;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      child: InkWell(
        onTap: () {
          ref.read(appUiProvider.notifier).selectLabel(l.name);
          final scaffold = Scaffold.maybeOf(context);
          if (scaffold != null && scaffold.isDrawerOpen) {
            Navigator.pop(context);
          }
          context.go('/home');
        },
        borderRadius: BorderRadius.circular(24),
        child: Container(
          height: 38,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: isSelected
                ? const Color(0xFF195BAC).withValues(alpha: 0.08)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(24),
          ),
          child: Row(
            children: [
              Icon(Icons.folder_rounded, size: 16, color: l.color),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  l.name,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                    color: isSelected
                        ? const Color(0xFF195BAC)
                        : (isDark ? Colors.white : const Color(0xFF1E293B)),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (labelCount > 0)
                Text(
                  '$labelCount',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: isSelected
                        ? const Color(0xFF195BAC)
                        : (isDark ? Colors.white60 : const Color(0xFF64748B)),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDynamicBitToolRail(bool isDark) {
    if (_showCustomizer) {
      // Inline edit mode: shows all tools with selection indicator
      return Row(
        mainAxisAlignment: MainAxisAlignment.start,
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              child: Row(
                children: [
                  // Bit Tool static logo at the start (Customizer mode)
                  Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      padding: const EdgeInsets.all(5),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(5),
                        child: Image.asset(
                          'assets/final_bit_tool.png',
                          fit: BoxFit.contain,
                          errorBuilder: (c, e, s) => const Icon(
                            Icons.tune_rounded,
                            color: Color(0xFF195bac),
                            size: 16,
                          ),
                        ),
                      ),
                    ),
                  ),
                  ..._allTools.map((tool) {
                    final bool isEnabled = _activeToolNames.contains(
                      tool['label'],
                    );
                    return Padding(
                      padding: const EdgeInsets.only(right: 12),
                      child: GestureDetector(
                        onTap: () => _toggleTool(tool['label'], isEnabled),
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                color: isEnabled
                                    ? Colors.white
                                    : Colors.white.withValues(alpha: 0.15),
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: isEnabled
                                      ? Colors.transparent
                                      : Colors.white30,
                                  width: 1.2,
                                ),
                              ),
                              child: Icon(
                                tool['icon'],
                                color: isEnabled
                                    ? const Color(0xFF195BAC)
                                    : Colors.white.withValues(alpha: 0.4),
                                size: 16,
                              ),
                            ),
                            if (isEnabled)
                              Positioned(
                                right: -2,
                                top: -2,
                                child: Container(
                                  padding: const EdgeInsets.all(2),
                                  decoration: const BoxDecoration(
                                    color: Colors.green,
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(
                                    Icons.check,
                                    color: Colors.white,
                                    size: 10,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    );
                  }),
                  // CHECKMARK ICON TO FINISH CUSTOMIZATION
                  GestureDetector(
                    onTap: () => setState(() => _showCustomizer = false),
                    child: Container(
                      width: 34,
                      height: 34,
                      decoration: const BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.check_rounded,
                        color: Color(0xFF195BAC),
                        size: 16,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    }

    // Normal mode: shows active tools only + static logo + '+' icon
    final List<Map<String, dynamic>> activeTools = _allTools
        .where((t) => _activeToolNames.contains(t['label']))
        .toList();
    return Row(
      mainAxisAlignment: MainAxisAlignment.start,
      children: [
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            child: Row(
              children: [
                // Bit Tool static logo at the start (Normal mode)
                Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    padding: const EdgeInsets.all(5),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(5),
                      child: Image.asset(
                        'assets/final_bit_tool.png',
                        fit: BoxFit.contain,
                        errorBuilder: (c, e, s) => const Icon(
                          Icons.tune_rounded,
                          color: Color(0xFF195bac),
                          size: 16,
                        ),
                      ),
                    ),
                  ),
                ),
                ...activeTools.map((tool) {
                  final bool isActive = _expandedUtilityTab == tool['label'];
                  return Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: GestureDetector(
                      onTap: () => setState(
                        () => _expandedUtilityTab = isActive
                            ? null
                            : tool['label'],
                      ),
                      child: Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: isActive
                              ? Colors.white
                              : Colors.white.withValues(alpha: 0.15),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          tool['icon'],
                          color: isActive
                              ? const Color(0xFF195BAC)
                              : Colors.white,
                          size: 16,
                        ),
                      ),
                    ),
                  );
                }),
                // PLUS ICON FOR CUSTOMIZATION
                GestureDetector(
                  onTap: () => setState(() => _showCustomizer = true),
                  child: Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.15),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.add_rounded,
                      color: Colors.white,
                      size: 16,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPillTile({
    required IconData icon,
    required String title,
    required bool isSelected,
    String? badgeText,
    Color? iconColor,
    Widget? trailing,
    required VoidCallback onTap,
    bool collapsed = false,
    bool hasLeftBar = false,
    double indent = 0.0,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const Color activeColor = Color(0xFF195BAC);
    // Use tighter sizing on macOS to match the reference UI
    final bool isMacOS =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;
    final double tileHeight = isMacOS ? 34.0 : 40.0;
    final double iconSize = isMacOS ? 18.0 : 20.0;
    final double iconGap = isMacOS ? 12.0 : 16.0;
    final double fontSize = isMacOS ? 13.0 : 14.0;
    final double verticalPadding = isMacOS ? 1.0 : 2.0;

    // ── Collapsed (icon-only) variant ───────────────────────────────────────
    if (collapsed) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
        child: Tooltip(
          message: title,
          preferBelow: false,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(12),
            child: Container(
              height: 40,
              decoration: BoxDecoration(
                color: isSelected
                    ? (isDark
                          ? const Color(0xFF1E293B)
                          : const Color(0xFFD6E8FD))
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (hasLeftBar && isSelected) ...[
                    Container(
                      width: 3,
                      height: 18,
                      margin: const EdgeInsets.only(right: 4),
                      decoration: BoxDecoration(
                        color: activeColor,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ],
                  Icon(
                    icon,
                    size: 20,
                    color:
                        iconColor ??
                        (isSelected
                            ? activeColor
                            : (isDark
                                  ? Colors.white70
                                  : const Color(0xFF195BAC))),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    // ── Expanded variant (default) ───────────────────────────────────────────
    return Padding(
      padding: EdgeInsets.only(
        left: 12 + indent,
        right: 12,
        top: verticalPadding,
        bottom: verticalPadding,
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(24),
        child: Container(
          height: tileHeight,
          padding: EdgeInsets.only(
            left: (hasLeftBar && isSelected) ? 6 : 14,
            right: 14,
          ),
          decoration: BoxDecoration(
            color: isSelected
                ? (isDark ? const Color(0xFF1E293B) : const Color(0xFFD6E8FD))
                : Colors.transparent,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(
            children: [
              if (hasLeftBar && isSelected) ...[
                Container(
                  width: 3.5,
                  height: 18,
                  margin: const EdgeInsets.only(right: 8),
                  decoration: BoxDecoration(
                    color: activeColor,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ],
              Icon(
                icon,
                color:
                    iconColor ??
                    (isSelected
                        ? activeColor
                        : (isDark ? Colors.white70 : const Color(0xFF195BAC))),
                size: iconSize,
              ),
              SizedBox(width: iconGap),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: fontSize,
                    fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                    color: isSelected
                        ? activeColor
                        : (isDark ? Colors.white : const Color(0xFF195BAC)),
                  ),
                ),
              ),
              if (badgeText != null)
                Text(
                  badgeText,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: isSelected ? activeColor : Colors.grey,
                  ),
                ),
              ?trailing,
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPremiumComposeButton(
    bool isDark,
    dynamic uiState, {
    bool isCollapsed = false,
  }) {
    if (uiState.activeFolder == 'Templates') return const SizedBox.shrink();

    if (isCollapsed) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Tooltip(
          message: 'Compose',
          child: InkWell(
            onTap: () {
              if (!kIsWeb && Platform.isMacOS) {
                ref
                    .read(appUiProvider.notifier)
                    .setComposeStatus(ComposeStatus.normal);
              } else {
                Navigator.pop(context);
                context.push('/compose');
              }
            },
            borderRadius: BorderRadius.circular(16),
            child: Container(
              height: 48,
              width: 48,
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF1E293B) : Colors.white,
                borderRadius: BorderRadius.circular(16),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.05),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ],
                border: Border.all(
                  color: isDark ? Colors.white10 : Colors.grey.shade200,
                ),
              ),
              child: const Center(
                child: Icon(
                  Icons.edit_outlined,
                  color: Color(0xFF195BAC),
                  size: 22,
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
      child: InkWell(
        onTap: () {
          if (!kIsWeb && Platform.isMacOS) {
            ref
                .read(appUiProvider.notifier)
                .setComposeStatus(ComposeStatus.normal);
          } else {
            Navigator.pop(context);
            context.push('/compose');
          }
        },
        borderRadius: BorderRadius.circular(28),
        child: Container(
          height: 56,
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF1E293B) : Colors.white,
            borderRadius: BorderRadius.circular(28),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.05),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
            border: Border.all(
              color: isDark ? Colors.white10 : Colors.grey.shade200,
            ),
          ),
          child: const Row(
            children: [
              SizedBox(width: 20),
              Icon(Icons.edit_outlined, color: Color(0xFF195BAC), size: 24),
              SizedBox(width: 16),
              Text(
                'Compose',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF195BAC),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLabelsHeader(bool isDark, {bool isCollapsed = false}) {
    if (isCollapsed) {
      return Center(
        child: IconButton(
          onPressed: () => _showCreateLabelDialog(context),
          icon: Icon(
            Icons.add,
            size: 18,
            color: isDark ? Colors.white70 : const Color(0xFF195BAC),
          ),
          tooltip: 'Add Label',
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 8, 16, 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            'CUSTOM LABELS',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.bold,
              color: isDark ? Colors.white38 : Colors.grey.shade500,
              letterSpacing: 1.2,
            ),
          ),
          GestureDetector(
            onTap: () => _showCreateLabelDialog(context),
            child: Icon(
              Icons.add,
              size: 16,
              color: isDark ? Colors.white38 : Colors.grey.shade500,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSlidingTabPanel(bool isDark, {bool isCollapsed = false}) {
    if (isCollapsed || _expandedUtilityTab == null) {
      return const SizedBox.shrink();
    }
    Widget content;
    switch (_expandedUtilityTab) {
      case 'Calculator':
        content = const SizedBox(
          height: 460,
          child: SingleChildScrollView(child: BitToolCalculator()),
        );
        break;
      case 'Calendar':
        content = SidebarCalendarWidget(isDark: isDark);
        break;
      case 'Contacts':
        content = SidebarContactsWidget(isDark: isDark);
        break;
      case 'Translate':
        content = SidebarTranslateWidget(isDark: isDark);
        break;
      case 'Keyboard':
        content = const SizedBox(height: 360, child: KeyboardScreen());
        break;
      case 'Notes':
        content = SidebarNotesWidget(isDark: isDark);
        break;
      case 'Notifications':
        content = SidebarNotificationsWidget(isDark: isDark);
        break;
      default:
        content = const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 8.0),
      child: NeumorphicContainer(
        borderRadius: 20,
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  _expandedUtilityTab!,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                    color: isDark ? Colors.white70 : const Color(0xFF195BAC),
                  ),
                ),
                GestureDetector(
                  onTap: () => setState(() => _expandedUtilityTab = null),
                  child: const Icon(
                    Icons.close_rounded,
                    size: 18,
                    color: Colors.grey,
                  ),
                ),
              ],
            ),
            const Divider(height: 20),
            content,
          ],
        ),
      ),
    );
  }

  void _showCreateLabelDialog(BuildContext context) {
    CreateLabelDialog.show(context);
  }

  void navigateToFolder(String folderName, String routePath) {
    if (folderName == 'Storage') {
      final scaffold = Scaffold.maybeOf(context);
      if (scaffold != null && scaffold.isDrawerOpen) Navigator.pop(context);
      if (GoRouterState.of(context).uri.toString() != '/storage') {
        context.go('/storage');
      }
      return;
    }

    ref.read(appUiProvider.notifier).selectFolder(folderName);
    ref.read(appUiProvider.notifier).selectEmail(null);
    final scaffold = Scaffold.maybeOf(context);
    if (scaffold != null && scaffold.isDrawerOpen) Navigator.pop(context);

    // Normalize '/' targets to go to '/home'
    final targetRoute = routePath == '/' ? '/home' : routePath;
    if (GoRouterState.of(context).uri.toString() != targetRoute) {
      context.go(targetRoute);
    }
  }
}

// ==========================================
// --- ADDITIONAL UTILITY WIDGETS ---
// ==========================================

class SidebarCalendarWidget extends ConsumerStatefulWidget {
  final bool isDark;
  const SidebarCalendarWidget({super.key, required this.isDark});

  @override
  ConsumerState<SidebarCalendarWidget> createState() =>
      _SidebarCalendarWidgetState();
}

class _SidebarCalendarWidgetState extends ConsumerState<SidebarCalendarWidget> {
  int _selectedDay = DateTime.now().day;
  final TextEditingController _eventController = TextEditingController();

  static const List<String> _monthNames = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      if (mounted) {
        ref.read(bitToolCalendarProvider.notifier).loadForMonth(DateTime.now());
      }
    });
  }

  @override
  void dispose() {
    _eventController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final themeColor = widget.isDark ? Colors.amber : const Color(0xFF195BAC);
    final now = DateTime.now();
    final calState = ref.watch(bitToolCalendarProvider);
    final monthLabel = '${_monthNames[now.month - 1]} ${now.year}';
    final Map<int, List<String>> eventsByDay = {};
    for (final ev in calState.events) {
      if (ev.startTime.year == now.year && ev.startTime.month == now.month) {
        final timeStr =
            '${ev.startTime.hour.toString().padLeft(2, '0')}:${ev.startTime.minute.toString().padLeft(2, '0')}';
        eventsByDay.putIfAbsent(ev.startTime.day, () => []).add('$timeStr - ${ev.title}');
      }
    }
    final dayEvents = eventsByDay[_selectedDay] ?? const <String>[];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          monthLabel,
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
        ),
        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: const ['S', 'M', 'T', 'W', 'T', 'F', 'S']
              .map(
                (d) => Expanded(
                  child: Center(
                    child: Text(
                      d,
                      style: TextStyle(
                        fontSize: 10,
                        color: Colors.grey,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              )
              .toList(),
        ),
        const SizedBox(height: 6),
        _buildGrid(now, eventsByDay),
        const Divider(height: 20),
        Text(
          'SCHEDULE FOR ${_monthNames[now.month - 1].toUpperCase()} $_selectedDay',
          style: const TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.bold,
            color: Colors.grey,
            letterSpacing: 0.8,
          ),
        ),
        const SizedBox(height: 8),
        if (calState.isLoading && calState.events.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
          )
        else ...[
          ...dayEvents.map(
            (event) => Padding(
              padding: const EdgeInsets.only(bottom: 6.0),
              child: Row(
                children: [
                  Icon(Icons.lens, size: 6, color: themeColor),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(event, style: const TextStyle(fontSize: 12)),
                  ),
                ],
              ),
            ),
          ),
          if (dayEvents.isEmpty)
            const Text(
              'No events scheduled.',
              style: TextStyle(
                fontSize: 12,
                color: Colors.grey,
                fontStyle: FontStyle.italic,
              ),
            ),
        ],
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _eventController,
                style: const TextStyle(fontSize: 12),
                decoration: InputDecoration(
                  hintText: 'Add new event...',
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              icon: Icon(Icons.add_circle, color: themeColor),
              onPressed: () async {
                final txt = _eventController.text.trim();
                if (txt.isNotEmpty) {
                  final start = DateTime(
                    now.year,
                    now.month,
                    _selectedDay,
                    9,
                    0,
                  );
                  final end = start.add(const Duration(hours: 1));
                  await ref
                      .read(bitToolCalendarProvider.notifier)
                      .createEvent(
                        title: txt,
                        description: '',
                        start: start,
                        end: end,
                      );
                  if (mounted) {
                    _eventController.clear();
                  }
                }
              },
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildGrid(DateTime now, Map<int, List<String>> eventsByDay) {
    final List<Widget> days = [];
    final firstDayWeekday = DateTime(now.year, now.month, 1).weekday % 7;
    final daysInMonth = DateTime(now.year, now.month + 1, 0).day;
    for (int i = 0; i < firstDayWeekday; i++) {
      days.add(const SizedBox.shrink());
    }
    for (int d = 1; d <= daysInMonth; d++) {
      final isSelected = d == _selectedDay;
      final hasEvent = eventsByDay[d] != null && eventsByDay[d]!.isNotEmpty;
      days.add(
        GestureDetector(
          onTap: () => setState(() => _selectedDay = d),
          child: Container(
            margin: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              color: isSelected ? const Color(0xFF195BAC) : Colors.transparent,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: hasEvent && !isSelected
                    ? Colors.blue.withValues(alpha: 0.4)
                    : Colors.transparent,
              ),
            ),
            alignment: Alignment.center,
            child: Text(
              '$d',
              style: TextStyle(
                fontSize: 11,
                fontWeight: isSelected || hasEvent
                    ? FontWeight.bold
                    : FontWeight.normal,
                color: isSelected
                    ? Colors.white
                    : (widget.isDark ? Colors.white70 : Colors.black87),
              ),
            ),
          ),
        ),
      );
    }
    return GridView.count(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      crossAxisCount: 7,
      childAspectRatio: 1.2,
      children: days,
    );
  }
}

class SidebarContactsWidget extends ConsumerStatefulWidget {
  final bool isDark;
  const SidebarContactsWidget({super.key, required this.isDark});

  @override
  ConsumerState<SidebarContactsWidget> createState() =>
      _SidebarContactsWidgetState();
}

class _SidebarContactsWidgetState extends ConsumerState<SidebarContactsWidget> {
  String _searchQuery = '';
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _lastNameController = TextEditingController();
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _phoneController = TextEditingController();
  final TextEditingController _companyController = TextEditingController();
  final TextEditingController _roleController = TextEditingController();
  bool _showAddForm = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      if (mounted) {
        ref.read(bitToolContactsProvider.notifier).loadContacts();
      }
    });
  }

  @override
  void dispose() {
    _nameController.dispose();
    _lastNameController.dispose();
    _emailController.dispose();
    _phoneController.dispose();
    _companyController.dispose();
    _roleController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final contactsState = ref.watch(bitToolContactsProvider);
    final sourceContacts = contactsState.contacts.map((c) {
      final parts = c.fullName.trim().split(RegExp(r'\s+'));
      final initials = parts.length >= 2
          ? '${parts.first[0]}${parts.last[0]}'.toUpperCase()
          : (c.fullName.isNotEmpty ? c.fullName[0].toUpperCase() : '?');
      return {'name': c.fullName, 'email': c.email, 'initial': initials};
    }).toList();
    final filtered = sourceContacts
        .where(
          (c) =>
              c['name']!.toLowerCase().contains(_searchQuery.toLowerCase()) ||
              c['email']!.toLowerCase().contains(_searchQuery.toLowerCase()),
        )
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          onChanged: (val) => setState(() => _searchQuery = val),
          style: const TextStyle(fontSize: 12),
          decoration: InputDecoration(
            hintText: 'Search contacts...',
            prefixIcon: const Icon(Icons.search, size: 16),
            isDense: true,
            contentPadding: EdgeInsets.zero,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
          ),
        ),
        const SizedBox(height: 12),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 180),
          child: ListView.builder(
            padding: EdgeInsets.zero,
            shrinkWrap: true,
            itemCount: filtered.length,
            itemBuilder: (context, index) {
              final c = filtered[index];
              return ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                leading: CircleAvatar(
                  radius: 14,
                  backgroundColor: Colors.blue.withValues(alpha: 0.15),
                  child: Text(
                    c['initial']!,
                    style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color: Colors.blue,
                    ),
                  ),
                ),
                title: Text(
                  c['name']!,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                subtitle: Text(
                  c['email']!,
                  style: const TextStyle(fontSize: 10, color: Colors.grey),
                ),
                trailing: IconButton(
                  icon: const Icon(
                    Icons.mail_outline,
                    size: 16,
                    color: Color(0xFF195BAC),
                  ),
                  onPressed: () {
                    ref
                        .read(appUiProvider.notifier)
                        .updateComposeDraft(to: c['email']!);
                    if (!kIsWeb && Platform.isMacOS) {
                      ref
                          .read(appUiProvider.notifier)
                          .setComposeStatus(ComposeStatus.normal);
                    } else {
                      Navigator.pop(context);
                      context.push('/compose');
                    }
                  },
                ),
              );
            },
          ),
        ),
        const Divider(),
        if (_showAddForm) ...[
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _nameController,
                  style: const TextStyle(fontSize: 11),
                  decoration: const InputDecoration(
                    hintText: 'First Name *',
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 6,
                    ),
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: TextField(
                  controller: _lastNameController,
                  style: const TextStyle(fontSize: 11),
                  decoration: const InputDecoration(
                    hintText: 'Last Name',
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 6,
                    ),
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          TextField(
            controller: _emailController,
            style: const TextStyle(fontSize: 11),
            decoration: const InputDecoration(
              hintText: 'Email Address *',
              isDense: true,
              contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 6),
          TextField(
            controller: _phoneController,
            style: const TextStyle(fontSize: 11),
            decoration: const InputDecoration(
              hintText: 'Phone Number',
              isDense: true,
              contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _companyController,
                  style: const TextStyle(fontSize: 11),
                  decoration: const InputDecoration(
                    hintText: 'Company',
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 6,
                    ),
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: TextField(
                  controller: _roleController,
                  style: const TextStyle(fontSize: 11),
                  decoration: const InputDecoration(
                    hintText: 'Role',
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 6,
                    ),
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => setState(() => _showAddForm = false),
                child: const Text(
                  'Cancel',
                  style: TextStyle(fontSize: 11, color: Colors.grey),
                ),
              ),
              ElevatedButton(
                onPressed: () async {
                  final firstName = _nameController.text.trim();
                  final lastName = _lastNameController.text.trim();
                  final email = _emailController.text.trim();
                  if (firstName.isNotEmpty && email.isNotEmpty) {
                    final ok = await ref
                        .read(bitToolContactsProvider.notifier)
                        .addContact(
                          firstName: firstName,
                          lastName: lastName,
                          email: email,
                          phone: _phoneController.text.trim(),
                          company: _companyController.text.trim(),
                          role: _roleController.text.trim(),
                        );
                    if (ok && mounted) {
                      _nameController.clear();
                      _lastNameController.clear();
                      _emailController.clear();
                      _phoneController.clear();
                      _companyController.clear();
                      _roleController.clear();
                      setState(() => _showAddForm = false);
                    }
                  }
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF195BAC),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                ),
                child: const Text(
                  'Save Contact',
                  style: TextStyle(fontSize: 11),
                ),
              ),
            ],
          ),
        ] else
          TextButton.icon(
            onPressed: () => setState(() => _showAddForm = true),
            icon: const Icon(Icons.add, size: 14),
            label: const Text('Add Contact', style: TextStyle(fontSize: 11)),
            style: TextButton.styleFrom(
              padding: EdgeInsets.zero,
              foregroundColor: const Color(0xFF195BAC),
            ),
          ),
      ],
    );
  }
}

class SidebarTranslateWidget extends StatefulWidget {
  final bool isDark;
  const SidebarTranslateWidget({super.key, required this.isDark});

  @override
  State<SidebarTranslateWidget> createState() => _SidebarTranslateWidgetState();
}

class _SidebarTranslateWidgetState extends State<SidebarTranslateWidget> {
  final TextEditingController _inputController = TextEditingController();
  String _translatedText = '';
  String _targetLang = 'Spanish';

  final Map<String, Map<String, String>> _mockDb = {
    'hello': {
      'French': 'Bonjour',
      'Spanish': 'Hola',
      'German': 'Hallo',
      'Japanese': 'こんにちは (Konnichiwa)',
    },
    'thank you': {
      'French': 'Merci',
      'Spanish': 'Gracias',
      'German': 'Danke',
      'Japanese': 'ありがとう (Arigatou)',
    },
    'how are you': {
      'French': 'Comment ça va?',
      'Spanish': '¿Cómo estás?',
      'German': 'Wie geht es dir?',
      'Japanese': 'お元気ですか (Ogenki desu ka)',
    },
    'good morning': {
      'French': 'Bonjour',
      'Spanish': 'Buenos días',
      'German': 'Guten Morgen',
      'Japanese': 'おはようございます (Ohayou gozaimasu)',
    },
  };

  void _translate() {
    final input = _inputController.text.trim().toLowerCase();
    if (input.isEmpty) {
      setState(() => _translatedText = '');
      return;
    }
    if (_mockDb.containsKey(input)) {
      setState(() => _translatedText = _mockDb[input]![_targetLang]!);
    } else {
      setState(
        () => _translatedText =
            '[$_targetLang] ${input[0].toUpperCase()}${input.substring(1)} (Simulated)',
      );
    }
  }

  @override
  void dispose() {
    _inputController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Text(
              'To: ',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
            ),
            const SizedBox(width: 8),
            DropdownButton<String>(
              value: _targetLang,
              isDense: true,
              style: TextStyle(
                fontSize: 12,
                color: widget.isDark ? Colors.white : Colors.black87,
              ),
              dropdownColor: widget.isDark
                  ? BNXColors.darkSurface
                  : Colors.white,
              underline: const SizedBox.shrink(),
              items: ['French', 'Spanish', 'German', 'Japanese'].map((
                String lang,
              ) {
                return DropdownMenuItem<String>(value: lang, child: Text(lang));
              }).toList(),
              onChanged: (val) {
                if (val != null) {
                  setState(() {
                    _targetLang = val;
                    if (_inputController.text.isNotEmpty) _translate();
                  });
                }
              },
            ),
          ],
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _inputController,
          style: const TextStyle(fontSize: 12),
          decoration: InputDecoration(
            hintText: 'Type word (e.g. hello, thank you)...',
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 10,
              vertical: 8,
            ),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
          ),
          onChanged: (_) => _translate(),
        ),
        if (_translatedText.isNotEmpty) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.blue.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Colors.blue.withValues(alpha: 0.2)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _targetLang.toUpperCase(),
                  style: const TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.bold,
                    color: Colors.blue,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  _translatedText,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class SidebarWeatherWidget extends ConsumerStatefulWidget {
  final bool isDark;
  const SidebarWeatherWidget({super.key, required this.isDark});

  @override
  ConsumerState<SidebarWeatherWidget> createState() =>
      _SidebarWeatherWidgetState();
}

class _SidebarWeatherWidgetState extends ConsumerState<SidebarWeatherWidget> {
  String _selectedCity = 'Current';
  bool _useCelsius = true;

  final Map<String, Map<String, dynamic>> _weatherData = {
    'Current': {
      'temp': 26,
      'cond': 'Detecting...',
      'icon': Icons.my_location_rounded,
      'humidity': '--%',
      'wind': '-- km/h',
    },
    'New York': {
      'temp': 24,
      'cond': 'Partly Cloudy',
      'icon': Icons.wb_cloudy_rounded,
      'humidity': '62%',
      'wind': '12 km/h',
    },
    'London': {
      'temp': 18,
      'cond': 'Light Rain',
      'icon': Icons.grain_rounded,
      'humidity': '80%',
      'wind': '15 km/h',
    },
    'Tokyo': {
      'temp': 28,
      'cond': 'Sunny',
      'icon': Icons.wb_sunny_rounded,
      'humidity': '50%',
      'wind': '8 km/h',
    },
    'Paris': {
      'temp': 21,
      'cond': 'Clear',
      'icon': Icons.wb_sunny_outlined,
      'humidity': '58%',
      'wind': '10 km/h',
    },
    'Mumbai': {
      'temp': 30,
      'cond': 'Thunderstorm',
      'icon': Icons.thunderstorm_rounded,
      'humidity': '85%',
      'wind': '22 km/h',
    },
  };

  @override
  Widget build(BuildContext context) {
    final fallback = _weatherData[_selectedCity]!;
    final weatherAsync = _selectedCity == 'Current'
        ? ref.watch(bitToolWeatherProvider)
        : ref.watch(bitToolCityWeatherProvider(_selectedCity));
    final live = weatherAsync.valueOrNull;
    final int baseTemp = live != null
        ? live.current.temperature.round()
        : (fallback['temp'] as int);
    final String cond = live != null
        ? live.current.condition
        : (fallback['cond'] as String);
    final String humidity = live != null
        ? '${live.current.humidity.round()}%'
        : (fallback['humidity'] as String);
    final String wind = live != null
        ? '${live.current.windSpeed.round()} km/h'
        : (fallback['wind'] as String);
    final data = {
      ...fallback,
      'temp': baseTemp,
      'cond': cond,
      'humidity': humidity,
      'wind': wind,
    };
    final displayTemp = _useCelsius
        ? baseTemp
        : ((baseTemp * 9 / 5) + 32).round();
    final unit = _useCelsius ? '°C' : '°F';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: _weatherData.keys.map((city) {
              final isSel = city == _selectedCity;
              return Padding(
                padding: const EdgeInsets.only(right: 6.0),
                child: ChoiceChip(
                  label: Text(city, style: const TextStyle(fontSize: 10)),
                  selected: isSel,
                  onSelected: (val) {
                    if (val) setState(() => _selectedCity = city);
                  },
                  padding: EdgeInsets.zero,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              );
            }).toList(),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Icon(
              data['icon'] as IconData,
              size: 36,
              color: Colors.orangeAccent,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _selectedCity,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Text(
                    data['cond'] as String,
                    style: const TextStyle(fontSize: 11, color: Colors.grey),
                  ),
                ],
              ),
            ),
            Row(
              children: [
                Text(
                  '$displayTemp$unit',
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(width: 4),
                GestureDetector(
                  onTap: () => setState(() => _useCelsius = !_useCelsius),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.blue.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      _useCelsius ? '°F' : '°C',
                      style: const TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.bold,
                        color: Colors.blue,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Humidity: ${data['humidity']}',
              style: const TextStyle(fontSize: 10, color: Colors.grey),
            ),
            Text(
              'Wind: ${data['wind']}',
              style: const TextStyle(fontSize: 10, color: Colors.grey),
            ),
          ],
        ),
      ],
    );
  }
}

class SidebarNewsWidget extends StatefulWidget {
  final bool isDark;
  const SidebarNewsWidget({super.key, required this.isDark});

  @override
  State<SidebarNewsWidget> createState() => _SidebarNewsWidgetState();
}

class _SidebarNewsWidgetState extends State<SidebarNewsWidget> {
  int _expandedIndex = -1;
  final List<Map<String, String>> _news = [
    {
      'title': 'Bnx Mail v1.1.0 Released!',
      'summary':
          'The next-generation neumorphic email client now boasts inline widgets, customizable dynamic bit rails, and improved state synchronizations.',
      'time': '2h ago',
    },
    {
      'title': 'Market Hits Historic Highs',
      'summary':
          'Technology shares rally today, pushing indices to new records. AI and SaaS providers lead the market expansion.',
      'time': '5h ago',
    },
    {
      'title': 'Remote Collaboration Study',
      'summary':
          'A recent workplace survey reveals that integrated inline utilities (calendars, quick calculators) boost developer daily workflow efficiency by 24%.',
      'time': '1d ago',
    },
  ];

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: List.generate(_news.length, (idx) {
        final item = _news[idx];
        final isExpanded = _expandedIndex == idx;
        return Card(
          margin: const EdgeInsets.only(bottom: 6),
          color: widget.isDark
              ? Colors.white.withValues(alpha: 0.05)
              : Colors.grey.shade50,
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          child: InkWell(
            onTap: () => setState(() => _expandedIndex = isExpanded ? -1 : idx),
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          item['title']!,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      Text(
                        item['time']!,
                        style: const TextStyle(fontSize: 9, color: Colors.grey),
                      ),
                    ],
                  ),
                  if (isExpanded) ...[
                    const SizedBox(height: 6),
                    Text(
                      item['summary']!,
                      style: const TextStyle(fontSize: 10, color: Colors.grey),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      }),
    );
  }
}

/// Standalone, dedicated storage quota card for the desktop sidebar.
/// Subscribes directly to [storageQuotaProvider] with its own Element lifecycle,
/// guaranteeing real-time updates when quota is fetched or account changes.
class SidebarStorageCardWidget extends ConsumerWidget {
  final bool isDark;
  final VoidCallback onTap;

  const SidebarStorageCardWidget({
    super.key,
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final quotaAsync = ref.watch(storageQuotaProvider);
    StorageDebug.log(
      '[SIDEBAR STORAGE CARD] build: state=$quotaAsync, email=${quotaAsync.valueOrNull?.email}, used=${quotaAsync.valueOrNull?.usedFormatted}',
    );

    final quota = quotaAsync.valueOrNull;

    // True loading: no API data yet
    final bool isLoading = quotaAsync.isLoading && quota == null;
    // True error: API failed and no cached value
    final bool isError = quotaAsync.hasError && quota == null;

    final String usageText = isLoading
        ? 'Loading storage...'
        : isError
        ? 'Unavailable — tap to retry'
        : '${quota!.usedFormatted} of ${quota.limitFormatted} used';
    final String percentText = (isLoading || isError)
        ? '--'
        : (quota!.storagePercentage <= 0
            ? '0.0%'
            : '${quota.storagePercentage.toStringAsFixed(1)}%');
    final double barValue = (isLoading || isError) ? 0.0 : quota!.fraction;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          decoration: BoxDecoration(
            color: isDark ? BNXColors.darkSurface : Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
              width: 1,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.03),
                blurRadius: 6,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.cloud_rounded,
                    color: Color(0xFF2563EB),
                    size: 16,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Storage',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                      ),
                    ),
                  ),
                  Text(
                    percentText,
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF2563EB),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 7),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: isLoading ? null : barValue,
                  minHeight: 4,
                  backgroundColor: isDark
                      ? Colors.white12
                      : const Color(0xFFE2E8F0),
                  color: const Color(0xFF2563EB),
                ),
              ),
              const SizedBox(height: 7),
              Text(
                usageText,
                style: TextStyle(
                  fontSize: 10.5,
                  color: isDark ? Colors.white60 : const Color(0xFF64748B),
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class SidebarNotesWidget extends ConsumerStatefulWidget {
  final bool isDark;
  const SidebarNotesWidget({super.key, required this.isDark});

  @override
  ConsumerState<SidebarNotesWidget> createState() => _SidebarNotesWidgetState();
}

class _SidebarNotesWidgetState extends ConsumerState<SidebarNotesWidget> {
  final TextEditingController _titleCtrl = TextEditingController();
  final TextEditingController _contentCtrl = TextEditingController();
  bool _showAddForm = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      if (mounted) {
        ref.read(bitToolNotesProvider.notifier).loadNotes();
      }
    });
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _contentCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final notesState = ref.watch(bitToolNotesProvider);
    final notes = notesState.notes;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (notesState.isLoading && notes.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
          )
        else if (notes.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              'No notes yet',
              style: TextStyle(
                fontSize: 12,
                color: widget.isDark ? Colors.white54 : Colors.grey.shade600,
              ),
            ),
          )
        else
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 180),
            child: ListView.separated(
              padding: EdgeInsets.zero,
              shrinkWrap: true,
              itemCount: notes.length,
              separatorBuilder: (_, _) => const Divider(height: 10),
              itemBuilder: (context, idx) {
                final note = notes[idx];
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            note.title.isEmpty ? 'Untitled' : note.title,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (note.content.isNotEmpty)
                            Text(
                              note.content,
                              style: TextStyle(
                                fontSize: 11,
                                color: widget.isDark
                                    ? Colors.white70
                                    : Colors.grey.shade700,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(
                        Icons.delete_outline_rounded,
                        size: 16,
                        color: Colors.redAccent,
                      ),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 28,
                        minHeight: 28,
                      ),
                      onPressed: () {
                        ref
                            .read(bitToolNotesProvider.notifier)
                            .deleteNote(note.id);
                      },
                    ),
                  ],
                );
              },
            ),
          ),
        const SizedBox(height: 8),
        if (_showAddForm) ...[
          TextField(
            controller: _titleCtrl,
            style: const TextStyle(fontSize: 12),
            decoration: const InputDecoration(
              hintText: 'Note title',
              isDense: true,
              contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 6),
          TextField(
            controller: _contentCtrl,
            maxLines: 2,
            style: const TextStyle(fontSize: 12),
            decoration: const InputDecoration(
              hintText: 'Note content',
              isDense: true,
              contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => setState(() => _showAddForm = false),
                child: const Text('Cancel', style: TextStyle(fontSize: 11)),
              ),
              ElevatedButton(
                onPressed: () async {
                  final title = _titleCtrl.text.trim();
                  final content = _contentCtrl.text.trim();
                  if (title.isEmpty && content.isEmpty) return;
                  final ok = await ref
                      .read(bitToolNotesProvider.notifier)
                      .createNote(
                        title: title.isEmpty ? 'Untitled' : title,
                        content: content,
                      );
                  if (ok && mounted) {
                    _titleCtrl.clear();
                    _contentCtrl.clear();
                    setState(() => _showAddForm = false);
                  }
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF195BAC),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                ),
                child: const Text('Save', style: TextStyle(fontSize: 11)),
              ),
            ],
          ),
        ] else
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: () => setState(() => _showAddForm = true),
              icon: const Icon(Icons.add_rounded, size: 16),
              label: const Text('Add Note', style: TextStyle(fontSize: 11)),
            ),
          ),
      ],
    );
  }
}

class SidebarNotificationsWidget extends ConsumerStatefulWidget {
  final bool isDark;
  const SidebarNotificationsWidget({super.key, required this.isDark});

  @override
  ConsumerState<SidebarNotificationsWidget> createState() =>
      _SidebarNotificationsWidgetState();
}

class _SidebarNotificationsWidgetState
    extends ConsumerState<SidebarNotificationsWidget> {
  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      if (mounted) {
        ref.read(bitToolNotificationsProvider.notifier).loadNotifications();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final notifState = ref.watch(bitToolNotificationsProvider);
    final items = notifState.notifications;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (items.isNotEmpty)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () => ref
                  .read(bitToolNotificationsProvider.notifier)
                  .markAllAsRead(),
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: const Text(
                'Mark all read',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
              ),
            ),
          ),
        const SizedBox(height: 6),
        if (notifState.isLoading && items.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
          )
        else if (items.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              'No notifications',
              style: TextStyle(
                fontSize: 12,
                color: widget.isDark ? Colors.white54 : Colors.grey.shade600,
              ),
            ),
          )
        else
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 200),
            child: ListView.separated(
              padding: EdgeInsets.zero,
              shrinkWrap: true,
              itemCount: items.length,
              separatorBuilder: (_, _) => const Divider(height: 10),
              itemBuilder: (context, idx) {
                final item = items[idx];
                return InkWell(
                  onTap: () {
                    if (!item.isRead) {
                      ref
                          .read(bitToolNotificationsProvider.notifier)
                          .markAsRead(item.id);
                    }
                  },
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: item.isRead
                                ? Colors.transparent
                                : const Color(0xFF195BAC),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.title.isEmpty ? 'Notification' : item.title,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: item.isRead
                                    ? FontWeight.w500
                                    : FontWeight.bold,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            if (item.message.isNotEmpty)
                              Text(
                                item.message,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: widget.isDark
                                      ? Colors.white70
                                      : Colors.grey.shade700,
                                ),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
      ],
    );
  }
}
