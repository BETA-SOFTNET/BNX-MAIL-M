import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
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
import 'create_label_dialog.dart';
import 'sidebar_utility_rail.dart';

class Sidebar extends ConsumerStatefulWidget {
  final bool isDrawer;
  const Sidebar({super.key, this.isDrawer = false});

  @override
  ConsumerState<Sidebar> createState() => _SidebarState();
}

class _SidebarState extends ConsumerState<Sidebar> {
  bool _isMoreExpanded = false;
  bool _isColabExpanded = true;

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
                      const SizedBox(height: 20),
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight: MediaQuery.sizeOf(context).height * 0.58,
                        ),
                        child: const SingleChildScrollView(
                          child: SidebarUtilityRail(),
                        ),
                      ),
                    ],
                  ),
                ),
                // Make the rest of the drawer scrollable to avoid overflow
                Expanded(
                  child: ListView(
                    padding: EdgeInsets.zero,
                    physics: const BouncingScrollPhysics(),
                    children: [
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
                          const SizedBox(height: 20),
                          ConstrainedBox(
                            constraints: BoxConstraints(
                              maxHeight:
                                  MediaQuery.sizeOf(context).height * 0.58,
                            ),
                            child: const SingleChildScrollView(
                              child: SidebarUtilityRail(),
                            ),
                          ),
                        ],
                      ),
              ),

              // --- MAIN LIST CONTENT ---
              const SizedBox(height: 8),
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

