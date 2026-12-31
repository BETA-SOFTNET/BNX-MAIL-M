import 'dart:async';
import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/network/session_coordinator.dart';
import '../core/network/api_exception.dart';
import '../core/network/token_service.dart';
import '../models/email_model.dart';
import 'repositories/mail_repository.dart';
import 'repositories/label_repository.dart';
import '../models/label_model.dart';

class AllInboxesState {
  final List<EmailModel> emails;
  final bool isLoading;
  final bool hasLoadedOnce;
  final String? error;
  final Set<String> failedAccounts;

  const AllInboxesState({
    this.emails = const [],
    this.isLoading = false,
    this.hasLoadedOnce = false,
    this.error,
    this.failedAccounts = const {},
  });

  /// True until the very first synchronization completes with a definite result.
  /// Prevents flashing the empty state before initial sync finishes.
  bool get isInitialSyncPending =>
      !hasLoadedOnce || (isLoading && emails.isEmpty);

  AllInboxesState copyWith({
    List<EmailModel>? emails,
    bool? isLoading,
    bool? hasLoadedOnce,
    String? error,
    Set<String>? failedAccounts,
    bool clearError = false,
  }) => AllInboxesState(
    emails: emails ?? this.emails,
    isLoading: isLoading ?? this.isLoading,
    hasLoadedOnce: hasLoadedOnce ?? this.hasLoadedOnce,
    error: clearError ? null : (error ?? this.error),
    failedAccounts: failedAccounts ?? this.failedAccounts,
  );
}

class AllInboxesNotifier extends StateNotifier<AllInboxesState> {
  Timer? _autoRefreshTimer;
  bool _isFetching = false;
  int _fetchGeneration = 0;

  AllInboxesNotifier() : super(const AllInboxesState()) {
    // Start background auto-refresh timer every 45 seconds to reduce network
    // and battery overhead while keeping multi-account inboxes fresh.
    _startAutoRefresh();
  }

  void _startAutoRefresh() {
    _autoRefreshTimer?.cancel();
    _autoRefreshTimer = Timer.periodic(const Duration(seconds: 45), (_) {
      if (mounted && state.emails.isNotEmpty) {
        loadAllInboxes(silent: true);
      }
    });
  }

  @override
  void dispose() {
    _fetchGeneration++;
    _autoRefreshTimer?.cancel();
    super.dispose();
  }

  Future<void> loadAllInboxes({
    bool forceRefresh = false,
    bool silent = false,
  }) async {
    if (_isFetching && !forceRefresh) return;
    final generation = ++_fetchGeneration;
    _isFetching = true;
    bool current() => mounted && generation == _fetchGeneration;
    if (!silent || !state.hasLoadedOnce) {
      state = state.copyWith(isLoading: true, clearError: true);
    }
    final manager = AccountSessionManager.instance;
    try {
      final accounts = await TokenService.vault.getAllAccounts();
      if (!current()) return;
      final results = await Future.wait(
        accounts.map((account) async {
          final owner = account.email;
          try {
            final messages = await manager.runForAccount(
              owner,
              () => MailRepository.fetchFolder(
                'Inbox',
                limit: silent ? 50 : 100,
                expandPagination: false,
              ),
            );
            return MapEntry(owner, messages);
          } catch (_) {
            return MapEntry<String, List<EmailModel>?>(owner, null);
          }
        }),
      );
      if (!current()) return;
      final saved = await TokenService.vault.getAllAccounts();
      if (!current()) return;
      final included = saved.map((account) => account.email).toSet();
      final failed = <String>{};
      final merged = <(String, String), EmailModel>{};
      for (final result in results) {
        final owner = result.key;
        if (!included.contains(owner)) continue;
        if (result.value == null) failed.add(owner);
        final messages =
            result.value ??
            state.emails.where((item) => item.ownerEmail == owner);
        for (final item in messages) {
          if (item.ownerEmail != null && item.ownerEmail != owner) continue;
          merged[(owner, item.canonicalKey)] = item.copyWith(ownerEmail: owner);
        }
      }
      state = AllInboxesState(
        emails: merged.values.toList()
          ..sort((a, b) => b.date.compareTo(a.date)),
        hasLoadedOnce: true,
        failedAccounts: failed,
        error: failed.isEmpty ? null : 'Some inboxes could not be loaded.',
      );
    } catch (_) {
      if (current()) {
        state = state.copyWith(
          isLoading: false,
          hasLoadedOnce: true,
          error: 'Could not synchronize inboxes.',
        );
      }
    } finally {
      if (current()) _isFetching = false;
    }
  }

  void removeAccount(String email) {
    _fetchGeneration++;
    _isFetching = false;
    state = state.copyWith(
      isLoading: false,
      emails: state.emails.where((item) => item.ownerEmail != email).toList(),
      failedAccounts: state.failedAccounts.difference({email}),
    );
  }

  static bool isFolder(String folder) => folder.toLowerCase() == 'all inboxes';

  static String selectionKey(EmailModel message, String folder) =>
      isFolder(folder)
      ? jsonEncode([message.ownerEmail, message.id])
      : message.id;

  List<EmailModel> selected(Iterable<String> keys) => state.emails
      .where((message) => keys.contains(selectionKey(message, 'All Inboxes')))
      .toList();

  Future<void> setRead(EmailModel message, bool read) async {
    await withOwner(
      message,
      () => read
          ? MailRepository.markRead(message.id, 'Inbox')
          : MailRepository.markUnread(message.id, 'Inbox'),
    );
    if (mounted) updateEmail(message, (mail) => mail.copyWith(isRead: read));
  }

  Future<void> markSpam(EmailModel message) async {
    await withOwner(
      message,
      () => MailRepository.markSpam(message.id, 'Inbox'),
    );
    if (mounted) removeEmail(message);
  }

  Future<void> snooze(EmailModel message, DateTime until) async {
    await withOwner(
      message,
      () => MailRepository.snoozeEmail(message.id, until, 'Inbox'),
    );
    if (mounted) removeEmail(message);
  }

  Future<List<LabelModel>> commonLabels(List<EmailModel> messages) async {
    final owners = <String>{};
    final catalogs = await Future.wait([
      for (final mail in messages)
        if (mail.ownerEmail != null && owners.add(mail.ownerEmail!))
          withOwner(mail, LabelRepository.fetchLabels),
    ]);
    if (catalogs.isEmpty) return [];
    return catalogs.first
        .where(
          (label) => catalogs.every(
            (catalog) => catalog.any(
              (entry) => entry.name.toLowerCase() == label.name.toLowerCase(),
            ),
          ),
        )
        .toList();
  }

  Future<void> applyLabel(EmailModel message, String name) async {
    await withOwner(message, () async {
      final labels = await LabelRepository.fetchLabels();
      final ownerLabel = labels
          .where((label) => label.name.toLowerCase() == name.toLowerCase())
          .firstOrNull;
      if (ownerLabel == null ||
          !await LabelRepository.applyLabel(
            MailRepository.cleanUid(message.id),
            ownerLabel.id,
          )) {
        throw const ApiException(
          statusCode: 400,
          message: 'Label could not be applied',
        );
      }
    });
    if (mounted) {
      updateEmail(
        message,
        (mail) => mail.copyWith(labels: {...mail.labels, name}.toList()),
      );
    }
  }

  Future<T> withOwner<T>(EmailModel message, Future<T> Function() operation) {
    final owner = message.ownerEmail;
    if (owner == null || owner.isEmpty) {
      throw const ApiException(
        statusCode: 400,
        message: 'Mailbox owner is missing',
      );
    }
    return AccountSessionManager.instance.runForAccount(owner, operation);
  }

  Future<void> toggleStar(EmailModel message, String folder) async {
    await withOwner(
      message,
      () => MailRepository.toggleStar(message.id, folder),
    );
    if (mounted) {
      updateEmail(message, (mail) => mail.copyWith(isStarred: !mail.isStarred));
    }
  }

  Future<void> toggleImportant(EmailModel message, String folder) async {
    final nextImportant = !message.isImportant;
    await withOwner(
      message,
      () => MailRepository.toggleImportant(message.id, folder, nextImportant),
    );
    if (mounted) {
      updateEmail(message, (mail) {
        final nextFolders = Set<String>.from(mail.memberOfFolders);
        if (nextImportant) {
          nextFolders.add('Important');
        } else {
          nextFolders.remove('Important');
        }
        return mail.copyWith(memberOfFolders: nextFolders);
      });
    }
  }

  Future<void> archive(EmailModel message, String folder) async {
    await withOwner(
      message,
      () => MailRepository.archiveEmail(message.id, folder),
    );
    if (mounted) removeEmail(message);
  }

  Future<void> trash(EmailModel message, String folder) async {
    await withOwner(
      message,
      () => MailRepository.trashEmail(message.id, folder),
    );
    if (mounted) removeEmail(message);
  }

  void updateEmail(EmailModel target, EmailModel Function(EmailModel) update) {
    final updatedList = state.emails.map((email) {
      final matches =
          email.ownerEmail == target.ownerEmail &&
          email.canonicalKey == target.canonicalKey;
      return matches ? update(email) : email;
    }).toList();
    state = state.copyWith(emails: updatedList);
  }

  void removeEmail(EmailModel target) {
    state = state.copyWith(
      emails: state.emails
          .where(
            (item) =>
                item.ownerEmail != target.ownerEmail ||
                item.canonicalKey != target.canonicalKey,
          )
          .toList(),
    );
  }

  void clear() {
    _fetchGeneration++;
    _isFetching = false;
    state = const AllInboxesState();
  }
}

final allInboxesProvider =
    StateNotifierProvider<AllInboxesNotifier, AllInboxesState>((ref) {
      return AllInboxesNotifier();
    });
