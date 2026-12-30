import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/foundation.dart' show kIsWeb, kDebugMode, debugPrint;
import '../../models/attachment_model.dart';
import '../../core/network/api_client.dart';
import '../../core/network/local_cache_service.dart';
import '../../core/network/session_coordinator.dart';
import '../../core/network/token_service.dart';
import '../colab_provider.dart';

class CasboxRepository {
  static List<dynamic>? _extractList(dynamic json) {
    if (json is List) return json;
    if (json is Map) {
      final listKeys = [
        'emails',
        'messages',
        'threads',
        'items',
        'content',
        'data',
        'list',
        'mailboxes',
        'tickets',
        'conversations',
        'casbox',
        'casboxMessages',
        'results',
        'payload',
        'connections',
        'aliases',
        'blockedContacts',
        'blockedUsers',
      ];
      for (final key in listKeys) {
        if (json.containsKey(key)) {
          final val = json[key];
          if (val is List) return val;
          if (val is Map) {
            final nested = _extractList(val);
            if (nested is List) return nested;
          }
        }
      }
      for (final val in json.values) {
        if (val is List) return val;
        if (val is Map) {
          final nested = _extractList(val);
          if (nested is List) return nested;
        }
      }
    }
    return null;
  }

  static List<CasboxMessage> _parseMessagesFromResponse(
    dynamic res, [
    String? currentUserEmail,
  ]) {
    final rawList = _extractList(res);
    if (rawList == null) return [];
    return _parseMessages(rawList, currentUserEmail);
  }

  static List<CasboxMessage> _parseMessages(
    List<dynamic> rawList,
    String? currentUserEmail,
  ) {
    final result = <CasboxMessage>[];
    for (final item in rawList) {
      if (item is Map) {
        final itemMap = Map<String, dynamic>.from(item);
        final innerMessages =
            itemMap['messages'] ??
            itemMap['threadMessages'] ??
            itemMap['chatMessages'];
        if (innerMessages is List && innerMessages.isNotEmpty) {
          final contactEmail =
              itemMap['contactEmail']?.toString() ??
              itemMap['sender']?.toString() ??
              itemMap['email']?.toString() ??
              itemMap['senderEmail']?.toString() ??
              '';
          final status = itemMap['status']?.toString() ?? 'SENT';
          final threadId =
              itemMap['id']?.toString() ??
              itemMap['threadId']?.toString() ??
              '';

          for (final msg in innerMessages) {
            if (msg is Map) {
              final msgMap = Map<String, dynamic>.from(msg);
              result.add(
                CasboxMessage.fromJson({
                  ...msgMap,
                  if (!msgMap.containsKey('contactEmail') &&
                      contactEmail.isNotEmpty)
                    'contactEmail': contactEmail,
                  if (!msgMap.containsKey('status')) 'status': status,
                  if (!msgMap.containsKey('threadId') && threadId.isNotEmpty)
                    'threadId': threadId,
                  if (currentUserEmail != null && currentUserEmail.isNotEmpty)
                    'currentUserEmail': currentUserEmail,
                }, currentUserEmail),
              );
            }
          }
        } else {
          result.add(
            CasboxMessage.fromJson({
              ...itemMap,
              if (currentUserEmail != null && currentUserEmail.isNotEmpty)
                'currentUserEmail': currentUserEmail,
            }, currentUserEmail),
          );
        }
      }
    }
    return result;
  }

  static Future<List<CasboxMessage>> _parseMessageList(
    List<dynamic> messages,
    String email,
  ) async {
    if (!kIsWeb && messages.length >= 200) {
      return Isolate.run(() => _parseMessages(messages, email));
    }
    return _parseMessages(messages, email);
  }

  // ── 1. Core Cashbox Messaging APIs (/api/casbox) ───────────────────────────

  /// API 1: Fetch All Messages: GET /api/casbox
  /// Retrieves incoming and outgoing Cashbox messages for authenticated user.
  static Future<List<CasboxMessage>> fetchCasbox([
    String? userEmail,
    int? switchEpoch,
  ]) async {
    final coordinator = AccountSessionManager.instance;
    final int epoch = switchEpoch ?? coordinator.epoch;
    final curEmail = (userEmail != null && userEmail.trim().isNotEmpty)
        ? userEmail.trim().toLowerCase()
        : (await TokenService.getUserEmail() ?? '').trim().toLowerCase();

    final res = await ApiClient.get(
      '/api/casbox',
      accountEmail: curEmail.isNotEmpty ? curEmail : null,
      switchEpoch: epoch,
    );
    if (!coordinator.isCurrent(epoch, curEmail.isNotEmpty ? curEmail : null)) {
      return [];
    }
    final rawList = _extractList(res);
    if (rawList != null && rawList.isNotEmpty && curEmail.isNotEmpty) {
      // Background write so the next cold start can show Casbox instantly.
      unawaited(
        LocalCacheService.instance.writeRawFolder(
          curEmail,
          'Casbox',
          rawList,
          isCurrent: () => coordinator.isCurrent(epoch, curEmail),
        ),
      );
    }
    if (rawList == null) return [];
    return _parseMessageList(rawList, curEmail);
  }

  /// Returns the last successfully fetched Casbox messages from disk, or an
  /// empty list when there is no usable cache. Never throws.
  static Future<List<CasboxMessage>> readCachedCasbox([
    String? userEmail,
  ]) async {
    final curEmail = (userEmail != null && userEmail.trim().isNotEmpty)
        ? userEmail.trim()
        : (await TokenService.getUserEmail() ?? '');
    if (curEmail.isEmpty) return const [];
    final rawList = await LocalCacheService.instance.readRawFolder(
      curEmail,
      'Casbox',
    );
    if (rawList == null || rawList.isEmpty) return const [];
    try {
      return await _parseMessageList(rawList, curEmail);
    } catch (_) {
      return const [];
    }
  }

  /// API 2: Fetch Conversation Thread: GET /api/casbox/thread/{contactEmail}
  /// Retrieves historical messages between user and counterpart sorted timestamp ASC.
  static Future<List<CasboxMessage>> fetchThread(
    String contactEmail, [
    String? userEmail,
  ]) async {
    final cleanContact = contactEmail.trim();
    if (cleanContact.isEmpty) return [];

    final curEmail = (userEmail != null && userEmail.trim().isNotEmpty)
        ? userEmail.trim()
        : (await TokenService.getUserEmail() ?? '');

    final encoded = Uri.encodeComponent(cleanContact);
    final res = await ApiClient.get('/api/casbox/thread/$encoded');
    return _parseMessagesFromResponse(res, curEmail);
  }

  /// API 3: Send Message: POST /api/casbox/send
  /// Body: {"receiverEmail":"...","subject":"...","body":"...","attachmentsJson":"..."}
  static Future<Map<String, dynamic>> sendCasboxMessage({
    required String contactEmail,
    required String message,
    String? subject,
    List<AttachmentModel> attachments = const [],
  }) async {
    final cleanRecipient = contactEmail.trim();
    final body = <String, dynamic>{
      'receiverEmail': cleanRecipient,
      'body': message,
      if (subject != null && subject.trim().isNotEmpty)
        'subject': subject.trim(),
    };

    if (attachments.isNotEmpty) {
      final attachList = <Map<String, dynamic>>[];
      String? uploadDraftId;

      for (final a in attachments) {
        final rawPath = a.filePath?.trim() ?? '';
        final isRemote =
            rawPath.startsWith('http://') ||
            rawPath.startsWith('https://') ||
            rawPath.startsWith('data:');

        if (rawPath.isNotEmpty && !isRemote && !kIsWeb) {
          // Upload local device file to object store so web clients can load it.
          try {
            if (uploadDraftId == null) {
              final draftRes = await ApiClient.post(
                '/api/mail/drafts',
                body: {
                  'to': cleanRecipient,
                  'subject': subject?.trim() ?? '',
                  'content': message,
                  'body': message,
                  'isHtml': false,
                  'attachments': const [],
                },
              );
              uploadDraftId =
                  (draftRes['data']?['id'] ??
                          draftRes['id'] ??
                          draftRes['data']?['uid'] ??
                          draftRes['uid'])
                      ?.toString();
            }
            if (uploadDraftId != null && uploadDraftId.isNotEmpty) {
              final uploaded = await ApiClient.uploadAttachment(
                uploadDraftId,
                rawPath,
              );
              if (uploaded != null) {
                final remoteUrl = (uploaded['filePath'] ?? uploaded['url'] ?? '')
                    .toString();
                final remoteName =
                    (uploaded['fileName'] ?? a.fileName).toString();
                final remoteSize = uploaded['size'] ?? a.fileSize;
                attachList.add({
                  'fileName': remoteName,
                  'fileSize': remoteSize,
                  'size': remoteSize,
                  if (remoteUrl.isNotEmpty) ...{
                    'url': remoteUrl,
                    'filePath': remoteUrl,
                  },
                });
                continue;
              }
            }
          } catch (e) {
            if (kDebugMode) debugPrint('[CASBOX_REPO_WARNING]');
          }
        }

        attachList.add({
          'fileName': a.fileName,
          'fileSize': a.fileSize,
          'size': a.fileSize,
          if (rawPath.isNotEmpty) ...{
            'url': rawPath,
            'filePath': rawPath,
          },
        });
      }

      if (uploadDraftId != null && uploadDraftId.isNotEmpty) {
        unawaited(
          ApiClient.delete('/api/mail/drafts/$uploadDraftId')
              .catchError((_) => <String, dynamic>{}),
        );
      }

      body['attachmentsJson'] = jsonEncode(attachList);
    }

    try {
      final res = await ApiClient.post('/api/casbox/send', body: body);
      return (res['data'] as Map<String, dynamic>?) ?? res;
    } catch (e) {
      if (kDebugMode) debugPrint('[CASBOX_REPO_WARNING]');
      rethrow;
    }
  }

  /// API 4: Batch Archive / Unarchive Messages: PATCH /api/casbox/archive
  /// Body: {"messageIds":[1040,1041],"archived":true}
  static Future<void> batchArchiveMessages(
    List<dynamic> messageIds,
    bool archived,
  ) async {
    if (messageIds.isEmpty) return;
    final validIds = messageIds
        .map((id) => int.tryParse(id.toString()))
        .whereType<int>()
        .toList();
    if (validIds.isEmpty) return;

    await ApiClient.patch(
      '/api/casbox/archive',
      body: {'messageIds': validIds, 'archived': archived},
    );
  }

  /// API 5: Single Message Archive / Unarchive: PATCH /api/casbox/{id}/archive?archived={bool}
  static Future<void> archiveMessage(dynamic messageId, bool archived) async {
    final parsedId = int.tryParse(messageId.toString());
    if (parsedId == null) {
      print(
        '[CASBOX REPO WARNING] archiveMessage: non-numeric id "$messageId", skipping',
      );
      return;
    }

    await ApiClient.patch(
      '/api/casbox/$parsedId/archive?archived=$archived',
      body: {'archived': archived},
    );
  }

  /// API 6: Update Delivery and Read Status: PATCH /api/casbox/status
  static Future<void> updateStatus(dynamic messageId, String status) async {
    final parsedInt = int.tryParse(messageId.toString());
    if (parsedInt == null) return;
    await updateStatusBatch([parsedInt], status);
  }

  /// API 6 (Batch): Update multiple message status
  static Future<void> updateStatusBatch(
    List<dynamic> messageIds,
    String status,
  ) async {
    if (messageIds.isEmpty) return;
    final intIds = messageIds
        .map((id) => int.tryParse(id.toString()))
        .whereType<int>()
        .toList();
    if (intIds.isEmpty) return;

    final targetStatus =
        (status.toUpperCase() == 'READ' || status.toUpperCase() == 'SEEN')
        ? 'SEEN'
        : status.toUpperCase();

    await ApiClient.patch(
      '/api/casbox/status',
      body: {'messageIds': intIds, 'status': targetStatus},
    );
  }

  /// Backward-compatible alias.
  static Future<void> updateMessagesStatus(
    List<dynamic> messageIds,
    String status,
  ) async {
    await updateStatusBatch(messageIds, status);
  }

  static final Map<String, Future<void>> _inFlightDelivered = {};

  /// API 7: Mark Unseen Messages as Delivered: POST /api/casbox/delivered
  /// Guarded with a per-(account, epoch) in-flight guard so concurrent callers
  /// never fan out duplicate POST requests.
  static Future<void> markAllDelivered({
    String? accountEmail,
    int? switchEpoch,
  }) async {
    final coordinator = AccountSessionManager.instance;
    final int epoch = switchEpoch ?? coordinator.epoch;
    final email = (accountEmail != null && accountEmail.trim().isNotEmpty)
        ? accountEmail.trim().toLowerCase()
        : (await TokenService.getUserEmail() ?? '').trim().toLowerCase();
    final key = '$email|e$epoch';
    final existing = _inFlightDelivered[key];
    if (existing != null) return existing;

    final future = ApiClient.post(
      '/api/casbox/delivered',
      accountEmail: email.isNotEmpty ? email : null,
      switchEpoch: epoch,
    ).then((_) {});
    _inFlightDelivered[key] = future;
    try {
      await future;
    } finally {
      if (identical(_inFlightDelivered[key], future)) {
        _inFlightDelivered.remove(key);
      }
    }
  }

  /// Mark message(s) delivered. Uses documented endpoint POST /api/casbox/delivered.
  static Future<void> markDelivered([dynamic messageId]) async {
    if (messageId != null) {
      final parsedId = int.tryParse(messageId.toString());
      if (parsedId != null) {
        await updateStatusBatch([parsedId], 'DELIVERED');
        return;
      }
    }
    await markAllDelivered();
  }

  /// API 8: Edit Sent Message: PATCH /api/casbox/{id}
  /// Body: {"body":"New content"}
  static Future<void> editMessage(dynamic messageId, String newBody) async {
    await ApiClient.patch('/api/casbox/$messageId', body: {'body': newBody});
  }

  /// API 11: Delete Conversation: DELETE /api/casbox/conversation/{contactEmail}
  static Future<void> deleteConversation(String contactEmail) async {
    final cleanContact = contactEmail.trim();
    if (cleanContact.isEmpty) return;
    final encoded = Uri.encodeComponent(cleanContact);
    await ApiClient.delete('/api/casbox/conversation/$encoded');
  }

  // ── 2. Contact & Connection APIs (/api/connections) ─────────────────────────

  /// API 12: Get Accepted Connections: GET /api/connections/accepted
  /// Returns contacts with CONNECTED status; populates Cashbox "Accepted" list.
  static Future<List<Map<String, dynamic>>> getAcceptedConnections({
    String? accountEmail,
    int? switchEpoch,
  }) async {
    final coordinator = AccountSessionManager.instance;
    final int epoch = switchEpoch ?? coordinator.epoch;
    final email = (accountEmail != null && accountEmail.trim().isNotEmpty)
        ? accountEmail.trim().toLowerCase()
        : (await TokenService.getUserEmail() ?? '').trim().toLowerCase();
    final res = await ApiClient.get(
      '/api/connections/accepted',
      accountEmail: email.isNotEmpty ? email : null,
      switchEpoch: epoch,
    );
    if (!coordinator.isCurrent(epoch, email.isNotEmpty ? email : null)) {
      return const [];
    }
    final rawList = _extractList(res) ?? const [];
    return rawList
        .whereType<Map>()
        .map((m) => Map<String, dynamic>.from(m))
        .toList();
  }

  /// API 13: Get All User Connections: GET /api/connections
  /// Returns all connection records (CONNECTED and DISCONNECTED).
  static Future<List<Map<String, dynamic>>> getAllConnections() async {
    final res = await ApiClient.get('/api/connections');
    final rawList = _extractList(res) ?? const [];
    return rawList
        .whereType<Map>()
        .map((m) => Map<String, dynamic>.from(m))
        .toList();
  }

  /// API 14: Update Connection Status: PATCH /api/connections/{connectionId}/status
  /// Body: {"status":"DISCONNECTED" | "CONNECTED"}
  static Future<void> updateConnectionStatus(
    dynamic connectionId,
    String status,
  ) async {
    final parsedId = int.tryParse(connectionId.toString());
    if (parsedId == null) {
      throw ArgumentError(
        'updateConnectionStatus requires numeric connectionId',
      );
    }
    await ApiClient.patch(
      '/api/connections/$parsedId/status',
      body: {'status': status.toUpperCase()},
    );
  }

  // ── 3. Contact Customization / Alias APIs (/api/contact-aliases) ───────────

  /// API 15: Get All Aliases: GET /api/contact-aliases
  /// Returns custom contact names created by the user.
  static Future<Map<String, String>> getContactAliases() async {
    final result = <String, String>{};
    final res = await ApiClient.get('/api/contact-aliases');
    final rawList = _extractList(res);
    if (rawList == null) return result;
    for (final item in rawList) {
      if (item is! Map) continue;
      final id =
          item['contactUserId']?.toString() ??
          item['email']?.toString() ??
          item['userId']?.toString();
      final name =
          item['customName']?.toString() ??
          item['alias']?.toString() ??
          item['name']?.toString();
      if (id != null &&
          id.trim().isNotEmpty &&
          name != null &&
          name.trim().isNotEmpty) {
        result[id.trim()] = name.trim();
      }
    }
    return result;
  }

  /// API 16: Get Single Alias: GET /api/contact-aliases/{contactUserId}
  static Future<String?> getContactAlias(dynamic contactUserId) async {
    try {
      final res = await ApiClient.get('/api/contact-aliases/$contactUserId');
      return res['customName']?.toString() ??
          res['alias']?.toString() ??
          res['name']?.toString();
    } catch (e) {
      if (kDebugMode) debugPrint('[CASBOX_REPO_ERROR]');
    }
    return null;
  }

  /// API 17: Set/Update Alias: PUT /api/contact-aliases/{contactUserId}
  /// Body: {"customName":"Alice (CEO Office)"}
  static Future<void> setContactAlias(
    dynamic contactUserId,
    String customName,
  ) async {
    try {
      await ApiClient.put(
        '/api/contact-aliases/$contactUserId',
        body: {'customName': customName},
      );
      print('[CASBOX REPO] setContactAlias succeeded for $contactUserId');
    } catch (e) {
      if (kDebugMode) debugPrint('[CASBOX_REPO_ERROR]');
      rethrow;
    }
  }

  /// API 18: Delete Alias: DELETE /api/contact-aliases/{contactUserId}
  static Future<void> deleteContactAlias(dynamic contactUserId) async {
    try {
      await ApiClient.delete('/api/contact-aliases/$contactUserId');
      print('[CASBOX REPO] deleteContactAlias succeeded for $contactUserId');
    } catch (e) {
      if (kDebugMode) debugPrint('[CASBOX_REPO_ERROR]');
      rethrow;
    }
  }

  // ── 4. Contact Safety & Block APIs (/api/blocked-contacts) ─────────────────

  /// API 19: Get Blocked Contacts: GET /api/blocked-contacts
  /// Lists email addresses blocked by the user.
  static Future<List<String>> getBlockedContacts() async {
    try {
      final res = await ApiClient.get('/api/blocked-contacts');
      final rawList = _extractList(res);
      if (rawList != null) {
        final emails = <String>[];
        for (final item in rawList) {
          if (item is String) {
            emails.add(item.trim().toLowerCase());
          } else if (item is Map) {
            final email =
                item['email']?.toString() ??
                item['contactEmail']?.toString() ??
                item['blockedEmail']?.toString();
            if (email != null && email.trim().isNotEmpty) {
              emails.add(email.trim().toLowerCase());
            }
          }
        }
        return emails;
      }
    } catch (e) {
      if (kDebugMode) debugPrint('[CASBOX_REPO_ERROR]');
    }
    return [];
  }

  /// API 20: Check Blocked Status: GET /api/blocked-contacts/check?email={email}
  static Future<bool> isBlocked(String email) async {
    final clean = email.trim().toLowerCase();
    if (clean.isEmpty) return false;
    final res = await ApiClient.get(
      '/api/blocked-contacts/check',
      queryParams: {'email': clean},
    );
    final data = res['data'];
    if (data is Map) {
      return data['blocked'] == true || data['isBlocked'] == true;
    }
    return res['blocked'] == true || res['isBlocked'] == true;
  }

  /// API 21: Block Contact: POST /api/blocked-contacts
  /// Body: {"email":"spammer@bnxmail.com","reason":"Spam"}
  static Future<void> blockContact(
    String email, {
    String reason = 'Spam',
  }) async {
    final clean = email.trim().toLowerCase();
    try {
      await ApiClient.post(
        '/api/blocked-contacts',
        body: {'email': clean, 'reason': reason},
      );
      if (kDebugMode) debugPrint('[CASBOX_REPO]');
    } catch (e) {
      if (kDebugMode) debugPrint('[CASBOX_REPO_ERROR]');
      rethrow;
    }
  }

  /// API 22: Unblock Contact: DELETE /api/blocked-contacts/{email}
  static Future<void> unblockContact(String email) async {
    final clean = email.trim().toLowerCase();
    final encoded = Uri.encodeComponent(clean);
    try {
      await ApiClient.delete('/api/blocked-contacts/$encoded');
      if (kDebugMode) debugPrint('[CASBOX_REPO]');
    } catch (e) {
      if (kDebugMode) debugPrint('[CASBOX_REPO_ERROR]');
      rethrow;
    }
  }

  // ── 5. Message Requests & Accepted Senders (/api/users/settings) ───────────

  /// API 23: Get User Settings: GET /api/users/settings
  /// Returns casboxAccepted string array of approved senders.
  static Future<List<String>> getAuthorizedContacts() async {
    return await fetchAuthorizedContacts() ?? [];
  }

  // Short-lived dedupe so multiple startup callers (CasboxMessagesNotifier and
  // the Casbox screen) share one GET /api/users/settings response per account/epoch.
  static String? _authorizedContactsAccount;
  static int? _authorizedContactsEpoch;
  static Future<List<String>?>? _authorizedContactsInFlight;
  static List<String>? _cachedAuthorizedContacts;
  static DateTime? _authorizedContactsFetchedAt;
  static const Duration _authorizedContactsTtl = Duration(seconds: 8);

  static Future<List<String>?> fetchAuthorizedContacts([
    String? email,
    int? switchEpoch,
  ]) async {
    final coordinator = AccountSessionManager.instance;
    final int epoch = switchEpoch ?? coordinator.epoch;
    final account = (email ?? await TokenService.getUserEmail() ?? '')
        .trim()
        .toLowerCase();
    if (account.isEmpty || !await TokenService.hasToken()) return null;
    if (_authorizedContactsAccount != account ||
        _authorizedContactsEpoch != epoch) {
      _authorizedContactsAccount = account;
      _authorizedContactsEpoch = epoch;
      _authorizedContactsInFlight = null;
      _cachedAuthorizedContacts = null;
      _authorizedContactsFetchedAt = null;
    }
    final cached = _cachedAuthorizedContacts;
    final fetchedAt = _authorizedContactsFetchedAt;
    if (cached != null &&
        fetchedAt != null &&
        DateTime.now().difference(fetchedAt) < _authorizedContactsTtl) {
      return cached;
    }
    final inFlight = _authorizedContactsInFlight;
    if (inFlight != null) return inFlight;

    final future = _fetchAuthorizedContactsImpl(account, epoch);
    _authorizedContactsInFlight = future;
    try {
      final contacts = await future;
      if (contacts != null &&
          identical(_authorizedContactsInFlight, future) &&
          coordinator.isCurrent(epoch, account)) {
        _cachedAuthorizedContacts = contacts;
        _authorizedContactsFetchedAt = DateTime.now();
      }
      return contacts;
    } finally {
      if (identical(_authorizedContactsInFlight, future)) {
        _authorizedContactsInFlight = null;
      }
    }
  }

  static Future<List<String>?> _fetchAuthorizedContactsImpl(
    String account,
    int epoch,
  ) async {
    try {
      final res = await ApiClient.get(
        '/api/users/settings',
        accountEmail: account,
        switchEpoch: epoch,
      );
      if (!AccountSessionManager.instance.isCurrent(epoch, account)) {
        return null;
      }
      final data = (res['data'] as Map<String, dynamic>?) ?? res;
      final accepted = data['casboxAccepted'];
      if (accepted == null) return const [];
      if (accepted is List) {
        return accepted
            .map((e) => e.toString().trim().toLowerCase())
            .where((e) => e.isNotEmpty)
            .toList();
      }
    } catch (e) {
      if (kDebugMode) debugPrint('[CASBOX_REPO_ERROR]');
    }
    return null;
  }

  /// API 24: Update Accepted Senders: PATCH /api/users/settings
  /// Body: {"casboxAccepted":["alice@bnxmail.com","bob@bnxmail.com"]}
  static Future<void> updateAuthorizedContacts(
    List<String> emails, {
    bool reportFailure = false,
  }) async {
    final cleanEmails = emails
        .map((e) => e.trim().toLowerCase())
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList();
    try {
      final account = (await TokenService.getUserEmail() ?? '')
          .trim()
          .toLowerCase();
      await ApiClient.patch(
        '/api/users/settings',
        body: {'casboxAccepted': cleanEmails},
      );
      if (_authorizedContactsAccount == account) {
        _authorizedContactsInFlight = null;
        _cachedAuthorizedContacts = cleanEmails;
        _authorizedContactsFetchedAt = DateTime.now();
      }
    } catch (e) {
      if (kDebugMode) debugPrint('[CASBOX_REPO_ERROR]');
      if (reportFailure) rethrow;
    }
  }
}
