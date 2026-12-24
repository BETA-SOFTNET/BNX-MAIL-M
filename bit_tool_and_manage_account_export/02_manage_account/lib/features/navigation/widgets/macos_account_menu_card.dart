import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../../core/navigation/navigation_provider.dart';
import '../../../core/widgets/avatar_widget.dart';
import '../../../data/account_provider.dart';
import '../../auth/pages/login_screen.dart';
import '../../profile/presentation/manage_account_screen.dart';
import '../../subscription/models/route_access.dart';
import '../../subscription/models/subscription_limits.dart';
import '../../subscription/providers/subscription_provider.dart';

final macosAccountMenuVisibleProvider = StateProvider<bool>((ref) => false);

class MacOSAccountMenuCard extends ConsumerWidget {
  const MacOSAccountMenuCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activeAccount = ref.watch(activeAccountProvider);
    final email = activeAccount.email.trim().isNotEmpty
        ? activeAccount.email.trim()
        : '';
    final username = email.contains('@')
        ? email.split('@').first
        : (activeAccount.name.isNotEmpty ? activeAccount.name : 'User');
    final canUseSubIds = ref.watch(currentSubscriptionLimitsProvider).maybeWhen(
          data: (limits) => limits.limit(BusinessQuota.subIds) > 0,
          orElse: () => false,
        );
    final canAccessBranches = ref.watch(currentSubscriptionLimitsProvider).maybeWhen(
          data: (limits) => canAccessRoute(limits, AppRoute.showrooms),
          orElse: () => false,
        );

    return Material(
      color: Colors.transparent,
      child: Container(
        width: 320,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: const Color(0xFFE5E7EB), width: 1.2),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.10),
              blurRadius: 28,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
          child: SizedBox(
            width: double.infinity,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
              // Avatar with camera badge
              Stack(
                alignment: Alignment.bottomRight,
                children: [
                  AvatarWidget(
                    name: username,
                    avatarUrl: activeAccount.avatarUrl,
                    size: 72,
                    fontSize: 32,
                  ),
                  Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      shape: BoxShape.circle,
                      border: Border.all(color: const Color(0xFFD1D5DB), width: 1),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.08),
                          blurRadius: 4,
                          offset: const Offset(0, 1),
                        ),
                      ],
                    ),
                    alignment: Alignment.center,
                    child: const Icon(
                      LucideIcons.camera,
                      size: 11,
                      color: Color(0xFF6B7280),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // Username & Email
              Text(
                username,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF111827),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                email,
                style: const TextStyle(
                  fontSize: 12.5,
                  color: Color(0xFF6B7280),
                ),
              ),
              const SizedBox(height: 8),

              // Make it Primary
              InkWell(
                onTap: () {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Account is set as Primary.'),
                      duration: Duration(seconds: 1),
                    ),
                  );
                },
                borderRadius: BorderRadius.circular(12),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: const [
                      Icon(
                        LucideIcons.checkCircle2,
                        size: 13,
                        color: Color(0xFF16A34A),
                      ),
                      SizedBox(width: 5),
                      Text(
                        'Make it Primary',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF16A34A),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),

              // Manage your account button
              InkWell(
                onTap: () {
                  ref.read(macosAccountMenuVisibleProvider.notifier).state = false;
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const ManageAccountScreen(initialTab: 0),
                    ),
                  );
                },
                borderRadius: BorderRadius.circular(20),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6.5),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: const Color(0xFFE5E7EB), width: 1.2),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: const [
                      Icon(
                        LucideIcons.user,
                        size: 13,
                        color: Color(0xFF374151),
                      ),
                      SizedBox(width: 6),
                      Text(
                        'Manage your account',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF374151),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // Switch Account: Other Available Accounts List
              Builder(
                builder: (context) {
                  final allAccounts = ref.watch(accountsProvider);
                  final otherAccounts = allAccounts
                      .where((a) => !a.isActive && a.id != 'loading' && a.email.isNotEmpty)
                      .toList();

                  if (otherAccounts.isEmpty) return const SizedBox.shrink();

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 14),
                      const Divider(height: 1, thickness: 1, color: Color(0xFFF3F4F6)),
                      const SizedBox(height: 8),
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        child: Text(
                          'SWITCH ACCOUNT',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.5,
                            color: Color(0xFF9CA3AF),
                          ),
                        ),
                      ),
                      ...otherAccounts.map((acc) {
                        final accDisplayName = acc.name.isNotEmpty
                            ? acc.name
                            : acc.email.split('@').first;
                        return InkWell(
                          onTap: () async {
                            ref.read(macosAccountMenuVisibleProvider.notifier).state = false;
                            final targetId = acc.email.isNotEmpty ? acc.email : acc.id;
                            await ref.read(accountsProvider.notifier).switchAccount(targetId, ref);
                          },
                          borderRadius: BorderRadius.circular(10),
                          hoverColor: const Color(0xFFF9FAFB),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                            child: Row(
                              children: [
                                AvatarWidget(
                                  name: accDisplayName,
                                  avatarUrl: acc.avatarUrl,
                                  size: 28,
                                  fontSize: 11,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        acc.name.isNotEmpty ? acc.name : acc.email.split('@').first,
                                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFF1F2937)),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      Text(
                                        acc.email,
                                        style: const TextStyle(fontSize: 11, color: Color(0xFF6B7280)),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ],
                                  ),
                                ),
                                const Icon(LucideIcons.arrowRightLeft, size: 14, color: Color(0xFF9CA3AF)),
                              ],
                            ),
                          ),
                        );
                      }),
                    ],
                  );
                },
              ),

              const SizedBox(height: 16),
              const Divider(height: 1, thickness: 1, color: Color(0xFFF3F4F6)),
              const SizedBox(height: 8),

              // 1. Manage Branches (hidden for lower subscription tiers)
              if (canAccessBranches)
                _buildMenuItem(
                  icon: LucideIcons.building2,
                  title: 'Manage Branches',
                  onTap: () {
                    ref.read(macosAccountMenuVisibleProvider.notifier).state = false;
                    ref.read(navigationProvider.notifier).setModuleAndRoute(
                          AppModule.books,
                          AppRoute.showrooms,
                        );
                  },
                ),

              // 2. Manage SubIDs (visible only for allowed subscription plans)
              if (canUseSubIds)
                _buildMenuItem(
                  icon: LucideIcons.users,
                  title: 'Manage SubIDs',
                  onTap: () {
                    ref.read(macosAccountMenuVisibleProvider.notifier).state = false;
                    ref.read(navigationProvider.notifier).setModuleAndRoute(
                          AppModule.books,
                          AppRoute.subIds,
                        );
                  },
                ),

              // 3. Add another account
              _buildMenuItem(
                icon: LucideIcons.userPlus,
                title: 'Add another account',
                onTap: () {
                  ref.read(macosAccountMenuVisibleProvider.notifier).state = false;
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const LoginScreen(appendAccount: true),
                    ),
                  );
                },
              ),

              // 4. Sign out of all accounts
              _buildMenuItem(
                icon: LucideIcons.logOut,
                title: 'Sign out of all accounts',
                onTap: () async {
                  ref.read(macosAccountMenuVisibleProvider.notifier).state = false;
                  final confirmed = await showDialog<bool>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      title: const Text('Sign out of all accounts?'),
                      content: const Text(
                        'This will sign you out of every saved account on this device and clear local session tokens.',
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.of(ctx).pop(false),
                          child: const Text('Cancel'),
                        ),
                        TextButton(
                          onPressed: () => Navigator.of(ctx).pop(true),
                          child: const Text('Sign out all'),
                        ),
                      ],
                    ),
                  );
                  if (confirmed == true && context.mounted) {
                    await ref.read(accountsProvider.notifier).signOutAllAccounts(
                          ref: ref,
                          context: context,
                        );
                  }
                },
              ),

              const SizedBox(height: 12),

              // Sign out button (single active account)
              InkWell(
                onTap: () async {
                  ref.read(macosAccountMenuVisibleProvider.notifier).state = false;
                  await ref.read(accountsProvider.notifier).signOutSingleAccount(
                        targetEmail: email,
                        ref: ref,
                        context: context,
                      );
                },
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 20),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFE5E7EB), width: 1.1),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: const [
                      Icon(
                        LucideIcons.logOut,
                        size: 15,
                        color: Color(0xFFDC2626),
                      ),
                      SizedBox(width: 8),
                      Text(
                        'Sign out',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFFDC2626),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 4),
            ],
          ),
        ),
      ),
    ),
  );
  }

  Widget _buildMenuItem({
    required IconData icon,
    required String title,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      hoverColor: const Color(0xFFF9FAFB),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        child: Row(
          children: [
            Icon(
              icon,
              size: 16,
              color: const Color(0xFF4B5563),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: Color(0xFF374151),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
