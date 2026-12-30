import 'dart:async';
import 'dart:isolate';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../../core/network/account_switch_coordinator.dart';
import '../../core/network/api_client.dart';
import '../../core/network/api_exception.dart';
import '../../core/network/local_cache_service.dart';
import '../../core/network/token_service.dart';
import '../../core/utils/mail_addresses.dart';
import '../../models/email_model.dart';
import '../../models/attachment_model.dart';

/// Maps sidebar folder names to API endpoint paths.
const Map<String, String> _folderPaths = {
  'Inbox': '/api/mail/inbox',
  'Sent': '/api/mail/sent',
  'Draft': '/api/mail/draft',
  'Starred': '/api/mail/starred',
  'Trash': '/api/mail/trash',
  'Spam': '/api/mail/spam',
  'Snoozed': '/api/mail/snoozed',
  'Archive': '/api/mail/archive',
  'Scheduled': '/api/mail/scheduled',
  'All Mail': '/api/mail/inbox',
  'Unread': '/api/mail/unread',
  'Important': '/api/mail/important',
};

/// Handles all email-related API calls.
class MailRepository {
  static final Map<String, int> serverFolderCounts = {};

  static const Set<String> nonMailFolders = {
    'Storage',
    'Casbox',
    'Chat',
    'Colab',
    'Settings',
    'Help',
    'Templates',
    'Subscriptions',
  };
  static String cleanUid(String uid) {
    if (uid.startsWith('local_')) return uid;
    if (uid.contains('_')) {
      final parts = uid.split('_');
      if (parts.length >= 2 &&
          const [
            'Draft',
            'Sent',
            'Trash',
            'Archive',
            'Spam',
            'Inbox',
            'Starred',
            'Snoozed',
            'Scheduled',
            'Unread',
            'Important',
          ].contains(parts[0])) {
        return parts.sublist(1).join('_');
      }
    }
    return uid;
  }

  // ── Fetch Folder ─────────────────────────────────────────────────────────

  static final Map<String, Future<List<EmailModel>>> _inFlightFetches = {};

  static List<dynamic>? _extractList(dynamic json) {
    if (json is List) return json;
    if (json is Map) {
      final listKeys = [
        'emails',
        'messages',
        'items',
        'content',
        'data',
        'list',
        'mailboxes',
        'drafts',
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

  /// Fetches emails for a given [folder]. Defaults to 100 items to keep payloads lightweight.
  static Future<List<EmailModel>> fetchFolder(
    String folder, {
    int limit = 100,
    bool expandPagination = true,
    CancelToken? cancelToken,
    String? expectedAccountEmail,
    int? switchEpoch,
    String? tempToken,
  }) async {
    if (nonMailFolders.contains(folder)) {
      return [];
    }
    final accountEmail = (expectedAccountEmail != null &&
            expectedAccountEmail.trim().isNotEmpty)
        ? expectedAccountEmail.trim().toLowerCase()
        : (await TokenService.getUserEmail() ?? '').trim().toLowerCase();
    final key = '$accountEmail:$folder-$limit-$expandPagination';
    // Never reuse an in-flight Future when the caller supplies a CancelToken,
    // tempToken, or switchEpoch (e.g. account switch / folder switch),
    // otherwise rapid switching can inherit an already-cancelled request.
    final bool canDedupe =
        cancelToken == null && switchEpoch == null && tempToken == null;
    if (canDedupe && _inFlightFetches.containsKey(key)) {
      print('[STAGE 1: DEDUP] Reusing in-flight request for $key');
      return _inFlightFetches[key]!;
    }
    final future = _fetchFolderInternal(
      folder,
      limit: limit,
      expandPagination: expandPagination,
      accountEmail: accountEmail,
      cancelToken: cancelToken,
      switchEpoch: switchEpoch,
      tempToken: tempToken,
    );
    if (canDedupe) {
      _inFlightFetches[key] = future;
    }
    try {
      return await future;
    } finally {
      if (canDedupe) {
        _inFlightFetches.remove(key);
      }
    }
  }

  static Future<List<EmailModel>> _fetchFolderInternal(
    String folder, {
    int limit = 100,
    bool expandPagination = true,
    required String accountEmail,
    CancelToken? cancelToken,
    int? switchEpoch,
    String? tempToken,
  }) async {
    final int effectiveEpoch =
        switchEpoch ?? AccountSwitchCoordinator.instance.epoch;
    bool isStillCurrent() {
      if (switchEpoch == null) return true;
      return AccountSwitchCoordinator.instance.isCurrent(
        switchEpoch,
        accountEmail,
      );
    }
    final path = _folderPaths[folder] ?? '/api/mail/inbox';
    dynamic res;

    final candidates = <Map<String, dynamic>>[];

    if (folder == 'Draft') {
      candidates.add({
        'path': '/api/mail/draft',
        'queryParams': {'page': '1', 'limit': '$limit'},
      });
      candidates.add({
        'path': '/api/mail/draft',
        'queryParams': {'limit': '$limit'},
      });
      candidates.add({'path': '/api/mail/draft', 'queryParams': null});
      candidates.add({
        'path': '/api/mail/drafts',
        'queryParams': {'limit': '$limit'},
      });
      candidates.add({'path': '/api/mail/drafts', 'queryParams': null});
    } else {
      candidates.add({
        'path': path,
        'queryParams': {'limit': '$limit'},
      });
      candidates.add({'path': path, 'queryParams': null});
    }

    if (folder == 'Scheduled') {
      candidates.add({
        'path': '/api/mail/schedule',
        'queryParams': {'limit': '$limit'},
      });
      candidates.add({'path': '/api/mail/schedule', 'queryParams': null});
      candidates.add({
        'path': '/api/mail/scheduled-emails',
        'queryParams': {'limit': '$limit'},
      });
      candidates.add({
        'path': '/api/mail/scheduled-emails',
        'queryParams': null,
      });
    } else if (folder == 'Archive') {
      candidates.add({
        'path': '/api/mail/archived',
        'queryParams': {'limit': '$limit'},
      });
      candidates.add({'path': '/api/mail/archived', 'queryParams': null});
    }

    for (final candidate in candidates) {
      try {
        final candPath = candidate['path'] as String;
        final candParams = candidate['queryParams'] as Map<String, String>?;
        res = await ApiClient.get(
          candPath,
          queryParams: candParams,
          cancelToken: cancelToken,
          tempToken: tempToken,
          accountEmail: accountEmail,
          switchEpoch: effectiveEpoch,
        );
        final list = _extractList(res);
        if (list != null) {
          print(
            '[DIAGNOSTIC] fetchFolder($folder) succeeded with path "$candPath"',
          );
          break;
        }
      } catch (e) {
        print(
          '[DIAGNOSTIC WARNING] Folder "$folder" candidate path "${candidate['path']}" failed: $e',
        );
      }
    }

    if (res == null || !isStillCurrent()) {
      return [];
    }

    int? reportedTotal;
    if (res is Map) {
      final dataObj = res['data'];
      if (dataObj is Map && dataObj['totalCount'] != null) {
        final tc = int.tryParse(dataObj['totalCount'].toString());
        if (tc != null) {
          if (isStillCurrent()) {
            serverFolderCounts[folder] = tc;
          }
          reportedTotal = tc;
        }
      } else if (res['totalCount'] != null) {
        final tc = int.tryParse(res['totalCount'].toString());
        if (tc != null) {
          if (isStillCurrent()) {
            serverFolderCounts[folder] = tc;
          }
          reportedTotal = tc;
        }
      }
    }

    final initialList = _extractList(res);
    if (initialList == null) {
      return [];
    }
    List<dynamic> rawList = initialList;

    // Dynamic Pagination Expansion: If the server reports more total emails than returned,
    // immediately re-fetch using the full totalCount to guarantee 100% of emails are loaded.
    if (expandPagination &&
        reportedTotal != null &&
        reportedTotal > rawList.length &&
        limit < reportedTotal) {
      print(
        '[PAGINATION EXPANSION] Folder "$folder" reported $reportedTotal total emails but only returned ${rawList.length}. Re-fetching with expanded limit: $reportedTotal',
      );
      try {
        final expandedRes = await ApiClient.get(
          path,
          queryParams: {'limit': '$reportedTotal'},
          accountEmail: accountEmail,
          switchEpoch: effectiveEpoch,
          cancelToken: cancelToken,
          tempToken: tempToken,
        );
        final expandedList = _extractList(expandedRes);
        if (expandedList != null && expandedList.length > rawList.length) {
          rawList = expandedList;
          print(
            '[PAGINATION EXPANSION] Successfully fetched all ${rawList.length} emails for "$folder".',
          );
        }
      } catch (e) {
        print(
          '[PAGINATION EXPANSION WARNING] Failed to re-fetch with expanded limit: $e',
        );
      }
    }

    final rawCount = rawList.length;
    print(
      '[STAGE 1: BACKEND API] [epoch=$effectiveEpoch account=$accountEmail] Endpoint "$path" for folder "$folder" returned $rawCount raw items (total: ${reportedTotal ?? rawCount}).',
    );

    final parsedEmails = await parseEmailsFromRawAsync(
      rawList,
      folder,
      accountEmail: accountEmail,
    );

    // Keep the latest Inbox payload on disk for instant cold-start hydration.
    // Only write if the originating switch epoch is still current so a late
    // response from an earlier account never poisons disk cache.
    if (folder == 'Inbox' && rawList.isNotEmpty && isStillCurrent()) {
      unawaited(
        LocalCacheService.instance.writeRawFolder(
          accountEmail,
          folder,
          rawList,
        ),
      );
    }

    print(
      '[STAGE 3: REPOSITORY RESULT] [epoch=$effectiveEpoch account=$accountEmail] Folder "$folder" parsed ${parsedEmails.length} items (after excluding Casbox).',
    );
    return parsedEmails;
  }

  /// Offloads [parseEmailsFromRaw] to a background isolate for larger lists so
  /// heavy HTML stripping and date parsing never block the UI thread.
  static Future<List<EmailModel>> parseEmailsFromRawAsync(
    List<dynamic> rawList,
    String folder, {
    String? accountEmail,
  }) async {
    final resolvedAccount = accountEmail ?? '';
    if (!kIsWeb && rawList.length >= 25) {
      return Isolate.run(
        () => parseEmailsFromRaw(
          rawList,
          folder,
          accountEmail: resolvedAccount,
        ),
      );
    }
    return parseEmailsFromRaw(
      rawList,
      folder,
      accountEmail: resolvedAccount,
    );
  }

  /// Parses a raw folder JSON list with the exact same filtering rules used for
  /// live responses. Shared by live fetches and cold-start disk cache hydration.
  static List<EmailModel> parseEmailsFromRaw(
    List<dynamic> rawList,
    String folder, {
    String accountEmail = '',
  }) {
    final parsedEmails = <EmailModel>[];
    for (final item in rawList) {
      if (item is Map) {
        try {
          final jsonMap = Map<String, dynamic>.from(item);
          final parsed = EmailModel.fromJson(jsonMap, folder: folder);
          final cleanOwner = accountEmail.trim().toLowerCase();
          final email =
              (parsed.ownerEmail == null || parsed.ownerEmail!.isEmpty) &&
                  cleanOwner.isNotEmpty
              ? parsed.copyWith(ownerEmail: cleanOwner)
              : parsed;
          if (folder == 'Sent' &&
              accountEmail.isNotEmpty &&
              !email.isSentFrom(accountEmail)) {
            continue;
          }
          if (folder != 'Inbox' ||
              !email.labels.any((l) => l.toLowerCase() == 'casbox')) {
            parsedEmails.add(email);
          }
        } catch (e) {
          print('[PARSE WARNING] Folder "$folder" failed to parse item: $e');
        }
      }
    }
    return parsedEmails;
  }

  /// Fetches emails for a given [folder] using an explicit [accessToken] for All Inboxes workflow.
  static Future<List<EmailModel>> fetchFolderWithToken(
    String accessToken,
    String folder, {
    int limit = 1000,
    String? ownerEmail,
    bool throwOnError = false,
  }) async {
    if (nonMailFolders.contains(folder)) {
      return [];
    }
    final path = _folderPaths[folder] ?? '/api/mail/inbox';
    dynamic res;
    Object? lastError;
    final candidates = <Map<String, dynamic>>[
      {
        'path': path,
        'queryParams': {'limit': '$limit'},
      },
      {'path': path, 'queryParams': null},
    ];

    for (final candidate in candidates) {
      try {
        final candPath = candidate['path'] as String;
        final candParams = candidate['queryParams'] as Map<String, String>?;
        res = await ApiClient.get(
          candPath,
          queryParams: candParams,
          tempToken: accessToken,
        );
        final list = _extractList(res);
        if (list != null) break;
      } catch (e) {
        lastError = e;
        print(
          '[ALL INBOXES FETCH WARNING] Candidate "${candidate['path']}" failed: $e',
        );
      }
    }

    if (res == null) {
      if (throwOnError && lastError != null) {
        throw lastError;
      }
      return [];
    }

    int? reportedTotal;
    if (res is Map) {
      final dataObj = res['data'];
      if (dataObj is Map && dataObj['totalCount'] != null) {
        reportedTotal = int.tryParse(dataObj['totalCount'].toString());
      } else if (res['totalCount'] != null) {
        reportedTotal = int.tryParse(res['totalCount'].toString());
      }
    }

    final initialList = _extractList(res);
    if (initialList == null) return [];
    List<dynamic> rawList = initialList;

    if (reportedTotal != null &&
        reportedTotal > rawList.length &&
        limit < reportedTotal) {
      try {
        final expandedRes = await ApiClient.get(
          path,
          queryParams: {'limit': '$reportedTotal'},
          tempToken: accessToken,
        );
        final expandedList = _extractList(expandedRes);
        if (expandedList != null && expandedList.length > rawList.length) {
          rawList = expandedList;
        }
      } catch (_) {}
    }

    final list = <EmailModel>[];
    for (final item in rawList) {
      if (item is Map) {
        try {
          final jsonMap = Map<String, dynamic>.from(item);
          final model = EmailModel.fromJson(jsonMap, folder: folder);
          final finalModel = ownerEmail != null && ownerEmail.isNotEmpty
              ? model.copyWith(ownerEmail: ownerEmail)
              : model;
          if (folder != 'Inbox' ||
              !finalModel.labels.any((l) => l.toLowerCase() == 'casbox')) {
            list.add(finalModel);
          }
        } catch (_) {}
      }
    }
    return list;
  }

  // ── Fetch Single Email ────────────────────────────────────────────────────

  static Future<EmailModel?> _fetchDraftDetailFallback(
    String cleanId, {
    String? tempToken,
  }) async {
    for (final attempt in [
      () => ApiClient.get('/api/mail/draft/$cleanId', tempToken: tempToken),
      () => ApiClient.get('/api/mail/drafts/$cleanId', tempToken: tempToken),
      () => ApiClient.get(
        '/api/mail/email/$cleanId',
        queryParams: {'folder': 'Drafts'},
        tempToken: tempToken,
      ),
    ]) {
      try {
        final draftRes = await attempt();
        final draftRaw =
            (draftRes['data'] as Map<String, dynamic>?) ?? draftRes;
        final draftData =
            (draftRaw['draft'] as Map<String, dynamic>?) ??
            (draftRaw['email'] as Map<String, dynamic>?) ??
            draftRaw;
        if (draftData.isNotEmpty) {
          final parsed = EmailModel.fromJson(draftData, folder: 'Draft');
          if (parsed.body.trim().isNotEmpty ||
              parsed.htmlBody.trim().isNotEmpty) {
            return parsed;
          }
        }
      } catch (_) {}
    }
    return null;
  }

  static Future<EmailModel?> fetchEmail(
    String uid, {
    String folder = 'Inbox',
    String? tempToken,
  }) async {
    final cleanId = cleanUid(uid);
    // If cleanId is an RFC 822 Message-ID (contains '@' or non-numeric header), avoid calling
    // /api/mail/email/$cleanId which expects a numeric database UID and returns HTTP 500.
    if (cleanId.contains('@') ||
        (cleanId.length > 20 && int.tryParse(cleanId) == null)) {
      print(
        '[FETCH EMAIL WARNING] Skipping /api/mail/email/$cleanId because ID is not numeric: $cleanId',
      );
      return null;
    }
    try {
      dynamic res;
      try {
        res = await ApiClient.get(
          '/api/mail/email/$cleanId',
          queryParams: {'folder': folder},
          tempToken: tempToken,
        );
      } on ApiException catch (e) {
        if (folder == 'Draft') {
          final draftFallback = await _fetchDraftDetailFallback(
            cleanId,
            tempToken: tempToken,
          );
          if (draftFallback != null) return draftFallback;
        }
        // If the email is specifically not found OR belongs to a non-Inbox
        // folder (e.g. Sent/Draft/Trash), NEVER retry without `folder` — a
        // folder-less lookup defaults to INBOX on the backend and returns the
        // wrong message (e.g. a Bit Tool Reminder sharing the same numeric UID).
        if (e.isNotFound || folder.trim().toLowerCase() != 'inbox') {
          rethrow;
        }
        res = await ApiClient.get(
          '/api/mail/email/$cleanId',
          tempToken: tempToken,
        );
      }
      final rawData = res is Map<String, dynamic>
          ? (res['data'] as Map<String, dynamic>? ?? res)
          : <String, dynamic>{};
      final data =
          (rawData['email'] as Map<String, dynamic>?) ??
          (rawData['draft'] as Map<String, dynamic>?) ??
          rawData;
      print(
        '[FETCH EMAIL SUCCESS] $cleanId returned keys: ${data.keys.toList()}',
      );
      var parsed = EmailModel.fromJson(data, folder: folder);
      if (folder == 'Draft' &&
          parsed.body.trim().isEmpty &&
          parsed.htmlBody.trim().isEmpty) {
        final draftFallback = await _fetchDraftDetailFallback(
          cleanId,
          tempToken: tempToken,
        );
        if (draftFallback != null) {
          parsed = draftFallback;
        }
      }
      return parsed;
    } on ApiException catch (e) {
      if (e.isNotFound) {
        print(
          '[FETCH EMAIL STALE] /api/mail/email/$cleanId not found on server ($folder): ${e.message}',
        );
        rethrow;
      }
      print('[FETCH EMAIL ERROR] /api/mail/email/$cleanId failed: $e');
      return null;
    } catch (e) {
      print('[FETCH EMAIL ERROR] /api/mail/email/$cleanId failed: $e');
      return null;
    }
  }

  // ── Send Email ────────────────────────────────────────────────────────────

  static Map<String, List<String>> _recipientPayload(
    String to,
    String? cc,
    String? bcc,
  ) {
    final angleAddress = RegExp(r'<([^<>]+)>');
    List<String> addresses(String value) => splitMailAddresses(value)
        .map(
          (address) =>
              (angleAddress.firstMatch(address)?.group(1) ?? address).trim(),
        )
        .where((address) => address.isNotEmpty)
        .toList();

    return {
      'to': addresses(to),
      'cc': addresses(cc ?? ''),
      'bcc': addresses(bcc ?? ''),
    };
  }

  static Future<void> sendEmail({
    required String to,
    String? cc,
    String? bcc,
    required String subject,
    required String content,
    bool isHtml = false,
    List<AttachmentModel> attachments = const [],
  }) async {
    final hasLocalFiles = attachments.any((a) => a.filePath != null);

    if (hasLocalFiles) {
      // 1. Create database-backed draft via /api/mail/drafts (expects String to/cc/bcc)
      final body = <String, dynamic>{
        'to': to,
        'subject': subject,
        'content': content,
        'body': content,
        'isHtml': isHtml,
        'attachments': const [],
      };
      if (cc != null && cc.isNotEmpty) body['cc'] = cc;
      if (bcc != null && bcc.isNotEmpty) body['bcc'] = bcc;

      final res = await ApiClient.post('/api/mail/drafts', body: body);
      final draftId =
          (res['data']?['id'] ?? res['id'] ?? res['data']?['uid'] ?? res['uid'])
              ?.toString();
      if (draftId == null) {
        throw const ApiException(
          statusCode: 500,
          message: 'Could not create draft for attachment upload',
        );
      }

      // 2. Upload each local file to POST /api/mail/drafts/{id}/attachments
      //    and collect the server-returned object-store metadata.
      final uploadedAttachments = <Map<String, dynamic>>[];
      for (final file in attachments) {
        if (file.filePath != null) {
          final uploaded = await ApiClient.uploadAttachment(
            draftId,
            file.filePath!,
          );
          if (uploaded != null) {
            uploadedAttachments.add(uploaded);
          }
        } else {
          uploadedAttachments.add(file.toJson());
        }
      }

      // 3. Send via POST /api/mail/send with draftId + uploaded attachments
      //    (matching the web client flow so object-store URLs are used directly).
      final sendBody = <String, dynamic>{
        'to': to,
        'subject': subject,
        'body': content,
        'isHtml': isHtml,
        'attachments': uploadedAttachments,
        'draftId': int.tryParse(draftId) ?? draftId,
        'draftUid': null,
        'isStarred': false,
        'starred': false,
        'replyMode': 'compose',
        'uid': null,
      };
      if (cc != null && cc.isNotEmpty) sendBody['cc'] = cc;
      if (bcc != null && bcc.isNotEmpty) sendBody['bcc'] = bcc;

      await ApiClient.post('/api/mail/send', body: sendBody);
    } else {
      // Direct send
      final body = <String, dynamic>{
        ..._recipientPayload(to, cc, bcc),
        'subject': subject,
        'content': content,
        'body': content,
        'isHtml': isHtml,
        'attachments': attachments.map((a) => a.toJson()).toList(),
      };

      await ApiClient.post('/api/mail/send', body: body);
    }
  }

  // ── Save Draft ────────────────────────────────────────────────────────────

  static Future<EmailModel?> saveDraft({
    String? uid,
    required String to,
    required String subject,
    required String content,
    String? cc,
    String? bcc,
    bool isHtml = false,
    bool isStarred = false,
    List<AttachmentModel> attachments = const [],
  }) async {
    final cleanId =
        (uid != null && uid.trim().isNotEmpty && !uid.startsWith('local_'))
        ? cleanUid(uid)
        : null;
    final body = <String, dynamic>{
      'uid': cleanId,
      'to': to,
      'cc': cc ?? '',
      'bcc': bcc ?? '',
      'subject': subject,
      'body': content,
      'isHtml': isHtml,
      'isStarred': isStarred,
      'starred': isStarred,
      'attachments': attachments
          .where((a) => a.filePath == null)
          .map((a) => a.toJson())
          .toList(),
    };

    final res = await ApiClient.post('/api/mail/draft', body: body);
    final rawData = res['data'];
    EmailModel? savedDraft;
    if (rawData is Map<String, dynamic>) {
      savedDraft = EmailModel.fromJson(rawData, folder: 'Draft');
    } else if (res['uid'] != null || res['id'] != null) {
      savedDraft = EmailModel.fromJson(res, folder: 'Draft');
    }

    final savedId = savedDraft?.id ?? cleanId;
    if (savedId != null && savedId.isNotEmpty) {
      for (final file in attachments) {
        if (file.filePath != null) {
          await ApiClient.uploadAttachment(cleanUid(savedId), file.filePath!);
        }
      }
    }

    return savedDraft;
  }

  static Future<void> sendDraft(String draftId) async {
    final cleanId = cleanUid(draftId);
    try {
      await ApiClient.post('/api/mail/draft/$cleanId/send');
    } catch (_) {
      await ApiClient.post('/api/mail/drafts/$cleanId/send');
    }
  }

  static Future<void> uploadDraftAttachment(
    String draftId,
    String filePath,
  ) async {
    final cleanId = cleanUid(draftId);
    await ApiClient.uploadAttachment(cleanId, filePath);
  }

  static Future<void> removeDraftAttachment(
    String draftId,
    String fileName,
  ) async {
    final cleanId = cleanUid(draftId);
    await ApiClient.delete('/api/mail/drafts/$cleanId/attachments/$fileName');
  }

  // ── Mark Read / Unread ────────────────────────────────────────────────────

  static Future<void> markRead(
    String uid,
    String folder, {
    String? tempToken,
  }) async {
    final cleanId = cleanUid(uid);
    await ApiClient.post(
      '/api/mail/read/$cleanId',
      tempToken: tempToken,
    );
  }

  static Future<void> markUnread(
    String uid,
    String folder, {
    String? tempToken,
  }) async {
    final cleanId = cleanUid(uid);
    await ApiClient.post(
      '/api/mail/unread/$cleanId',
      tempToken: tempToken,
    );
  }

  // ── Star / Unstar ─────────────────────────────────────────────────────────

  /// API 3.5: Star / Unstar Email (Toggle endpoint)
  /// Both starring and unstarring call: POST /api/mail/star/{uid}?folder={FOLDER}
  static Future<void> toggleStar(
    String uid,
    String folder, [
    bool? isStarred,
  ]) async {
    final cleanId = cleanUid(uid);
    final lowerFolder = folder.trim().toLowerCase();
    final isDraftFolder = lowerFolder == 'draft' || lowerFolder == 'drafts';
    final primaryFolder = isDraftFolder
        ? 'Drafts'
        : (lowerFolder == 'inbox' ? 'INBOX' : folder.trim());

    try {
      await ApiClient.post(
        '/api/mail/star/$cleanId',
        queryParams: {'folder': primaryFolder},
      );
    } catch (_) {
      if (isDraftFolder) {
        await ApiClient.post(
          '/api/mail/star/$cleanId',
          queryParams: {'folder': 'Draft'},
        );
      } else {
        rethrow;
      }
    }
  }

  // ── Trash / Restore ───────────────────────────────────────────────────────

  static String _normalizeTrashFolder(String folder) {
    final f = folder.trim();
    if (f.isEmpty) return 'INBOX';
    switch (f.toLowerCase()) {
      case 'inbox':
      case 'primary':
      case 'all mail':
      case 'all-mail':
      case 'all inboxes':
      case 'unread':
      case 'important':
      case 'starred':
      case 'snoozed':
      case 'labels':
        return 'INBOX';
      case 'drafts':
        return 'Draft';
      default:
        return f;
    }
  }

  /// Moves an email to Trash using the live backend contract:
  /// `POST /api/mail/trash/{uid}?folder={FOLDER}`
  /// (Drafts continue to delete via `DELETE /api/mail/draft/{id}`.)
  static Future<void> trashEmail(String uid, String folder) async {
    final cleanId = cleanUid(uid);
    final normalizedFolder = _normalizeTrashFolder(folder);
    if (normalizedFolder.toLowerCase() == 'draft') {
      // Drafts are not a regular inbox message; delete the draft resource.
      try {
        await ApiClient.delete('/api/mail/draft/$cleanId');
      } catch (_) {
        await ApiClient.delete('/api/mail/drafts/$cleanId');
      }
      return;
    }
    print(
      '[TRASH REQUEST] POST /api/mail/trash/$cleanId?folder=$normalizedFolder '
      '(rawFolder="$folder")',
    );
    try {
      final res = await ApiClient.post(
        '/api/mail/trash/$cleanId',
        queryParams: {'folder': normalizedFolder},
      );
      if (res['success'] == false) {
        final msg = res['message']?.toString() ?? 'Failed to move email to trash';
        throw ApiException(statusCode: 400, message: msg);
      }
      print(
        '[TRASH SUCCESS] uid=$cleanId folder=$normalizedFolder',
      );
    } catch (e) {
      print('[TRASH ERROR] uid=$cleanId folder=$normalizedFolder failed: $e');
      rethrow;
    }
  }

  /// Restores an email from Trash using the live backend contract:
  /// `POST /api/mail/restore/{uid}`
  static Future<void> restoreFromTrash(String uid) async {
    final cleanId = cleanUid(uid);
    print('[RESTORE REQUEST] POST /api/mail/restore/$cleanId');
    try {
      final res = await ApiClient.post('/api/mail/restore/$cleanId');
      if (res['success'] == false) {
        final msg = res['message']?.toString() ?? 'Failed to restore email';
        throw ApiException(statusCode: 400, message: msg);
      }
      print('[RESTORE SUCCESS] uid=$cleanId');
    } catch (e) {
      print('[RESTORE ERROR] uid=$cleanId failed: $e');
      rethrow;
    }
  }

  static Future<void> permanentDelete(
    String uid, {
    String folder = 'Trash',
  }) async {
    await permanentlyDeleteEmail(uid, folder: folder);
  }

  static Future<void> permanentlyDeleteEmail(
    String uid, {
    String folder = 'Trash',
  }) async {
    final cleanId = cleanUid(uid);

    if (folder.toLowerCase() == 'draft') {
      try {
        await ApiClient.delete('/api/mail/draft/$cleanId');
      } catch (_) {
        await ApiClient.delete('/api/mail/drafts/$cleanId');
      }
      return;
    }

    // API 3.5: Permanent Delete => DELETE /api/mail/permanent/{uid}?folder={folder}
    await ApiClient.delete(
      '/api/mail/permanent/$cleanId',
      queryParams: {'folder': folder},
    );
  }

  // ── Archive ───────────────────────────────────────────────────────────────

  static Future<void> archiveEmail(String uid, String folder) async {
    final cleanId = cleanUid(uid);
    await ApiClient.post(
      '/api/mail/archive/$cleanId',
      queryParams: {'folder': folder},
    );
  }

  static Future<void> unarchiveEmail(String uid) async {
    final cleanId = cleanUid(uid);
    try {
      await ApiClient.post(
        '/api/mail/unarchive/$cleanId',
        queryParams: {'folder': 'Archive'},
      );
      return;
    } catch (e) {
      print('[ARCHIVE ERROR] unarchiveEmail failed for $cleanId: $e');
    }
    try {
      await ApiClient.post(
        '/api/mail/restore/$cleanId',
        queryParams: {'folder': 'Archive'},
      );
    } catch (e) {
      print(
        '[ARCHIVE ERROR] restore fallback for unarchive failed for $cleanId: $e',
      );
    }
  }

  // ── Spam ─────────────────────────────────────────────────────────────────

  static Future<void> markSpam(String uid, String folder) async {
    final cleanId = cleanUid(uid);
    await ApiClient.post(
      '/api/mail/spam/$cleanId',
      queryParams: {'folder': folder},
    );
  }

  static Future<void> restoreFromSpam(String uid) async {
    final cleanId = cleanUid(uid);
    await ApiClient.post('/api/mail/restore-spam/$cleanId');
  }

  // ── Snooze ────────────────────────────────────────────────────────────────

  static String _normalizeSnoozeFolder(String folder) {
    final f = folder.trim();
    if (f.isEmpty) return 'INBOX';
    switch (f.toLowerCase()) {
      case 'inbox':
      case 'all mail':
      case 'all-mail':
      case 'all inboxes':
      case 'unread':
      case 'important':
      case 'starred':
      case 'snoozed':
      case 'labels':
        return 'INBOX';
      case 'drafts':
        return 'Draft';
      default:
        return f;
    }
  }

  /// Snoozes an email using the live backend contract:
  /// `POST /api/mail/snooze/{uid}?wakeUpAt={ISO_UTC}&folder={FOLDER}`
  static Future<void> snoozeEmail(
    String uid,
    DateTime wakeUpAt,
    String folder,
  ) async {
    final cleanId = cleanUid(uid);
    final normalizedFolder = _normalizeSnoozeFolder(folder);
    final utcIso = wakeUpAt.toUtc().toIso8601String();
    print(
      '[SNOOZE REQUEST] POST /api/mail/snooze/$cleanId '
      'wakeUpAt=$utcIso folder=$normalizedFolder (rawFolder="$folder")',
    );
    try {
      final res = await ApiClient.post(
        '/api/mail/snooze/$cleanId',
        queryParams: {'wakeUpAt': utcIso, 'folder': normalizedFolder},
      );
      if (res['success'] == false) {
        final msg = res['message']?.toString() ?? 'Failed to snooze email';
        throw ApiException(statusCode: 400, message: msg);
      }
      print(
        '[SNOOZE SUCCESS] uid=$cleanId wakeUpAt=$utcIso folder=$normalizedFolder',
      );
    } catch (e) {
      print('[SNOOZE ERROR] uid=$cleanId failed: $e');
      rethrow;
    }
  }

  /// Unsnoozes an email using the live backend contract:
  /// `POST /api/mail/snooze/{uid}?wakeUpAt={NOW_UTC}&folder=Snoozed`
  static Future<void> unsnoozeEmail(
    String uid, {
    String folder = 'Snoozed',
  }) async {
    final cleanId = cleanUid(uid);
    final wakeUpAt = DateTime.now().toUtc().toIso8601String();
    print(
      '[UNSNOOZE REQUEST] POST /api/mail/snooze/$cleanId '
      'wakeUpAt=$wakeUpAt folder=Snoozed (rawFolder="$folder")',
    );
    try {
      final res = await ApiClient.post(
        '/api/mail/snooze/$cleanId',
        queryParams: {'wakeUpAt': wakeUpAt, 'folder': 'Snoozed'},
      );
      if (res['success'] == false) {
        final msg = res['message']?.toString() ?? 'Failed to unsnooze email';
        throw ApiException(statusCode: 400, message: msg);
      }
      print(
        '[UNSNOOZE SUCCESS] uid=$cleanId wakeUpAt=$wakeUpAt folder=Snoozed',
      );
    } catch (e) {
      print('[UNSNOOZE ERROR] uid=$cleanId failed: $e');
      rethrow;
    }
  }

  // ── Labels ────────────────────────────────────────────────────────────────

  static Future<void> applyLabel(
    String uid,
    String labelId,
    String folder,
  ) async {
    final cleanId = cleanUid(uid);
    await ApiClient.post(
      '/api/mail/labels/apply/$cleanId',
      queryParams: {'labelId': labelId, 'folder': folder},
    );
  }

  static Future<void> removeLabel(
    String uid,
    String labelId,
    String folder,
  ) async {
    final cleanId = cleanUid(uid);
    await ApiClient.delete(
      '/api/mail/labels/remove/$cleanId',
      queryParams: {'labelId': labelId, 'folder': folder},
    );
  }

  /// Schedules an email using the live backend contract:
  /// `POST /api/mail/schedule?sendAt={ISO_UTC}`
  /// Body: `{ "to": "...", "subject": "...", "body": "...", "isHtml": bool }`
  /// Returns `{ id, scheduledAt }` from `res['data']` when present.
  static Future<({String? id, DateTime? scheduledAt})> scheduleEmail({
    required String to,
    required String subject,
    required String content,
    required DateTime scheduledAt,
    bool isHtml = true,
    String? cc,
    String? bcc,
    List<AttachmentModel> attachments = const [],
  }) async {
    final sendAt = scheduledAt.toUtc().toIso8601String();
    final body = <String, dynamic>{
      'to': to.trim(),
      if (cc != null && cc.trim().isNotEmpty) 'cc': cc.trim(),
      if (bcc != null && bcc.trim().isNotEmpty) 'bcc': bcc.trim(),
      'subject': subject,
      'body': content,
      'isHtml': isHtml,
      if (attachments.isNotEmpty)
        'attachments': attachments.map((a) => a.toJson()).toList(),
    };

    print(
      '[SCHEDULE REQUEST] POST /api/mail/schedule?sendAt=$sendAt '
      'to="${body['to']}" subject="$subject" isHtml=$isHtml',
    );
    try {
      final res = await ApiClient.post(
        '/api/mail/schedule',
        queryParams: {'sendAt': sendAt},
        body: body,
      );
      if (res['success'] == false) {
        final msg = res['message']?.toString() ?? 'Failed to schedule email';
        throw ApiException(statusCode: 400, message: msg);
      }
      final data = res['data'];
      String? createdId;
      DateTime? confirmedAt;
      if (data is Map) {
        final rawId = data['id'] ?? data['uid'];
        if (rawId != null && rawId.toString().trim().isNotEmpty) {
          createdId = rawId.toString().trim();
        }
        final rawAt = data['scheduledAt'] ?? data['sendAt'];
        if (rawAt != null) {
          confirmedAt = DateTime.tryParse(rawAt.toString())?.toLocal();
        }
      }
      print(
        '[SCHEDULE SUCCESS] id=${createdId ?? "unknown"} '
        'scheduledAt=${confirmedAt?.toUtc().toIso8601String() ?? sendAt}',
      );
      return (id: createdId, scheduledAt: confirmedAt);
    } catch (e) {
      print('[SCHEDULE ERROR] sendAt=$sendAt failed: $e');
      rethrow;
    }
  }

  /// Cancels a scheduled email (DELETE /api/mail/scheduled/{id}).
  static Future<void> cancelScheduledEmail(String uid) async {
    final cleanId = cleanUid(uid);
    await ApiClient.delete('/api/mail/scheduled/$cleanId');
  }

  /// Permanently deletes all emails in Trash (DELETE /api/mail/empty-trash).
  static Future<void> emptyTrash() async {
    await ApiClient.delete('/api/mail/empty-trash');
  }

  /// Fetches mail analytics metrics from GET /api/mail/analytics?timezone={timezone}
  static Future<Map<String, dynamic>?> fetchAnalytics() async {
    try {
      final tz = Uri.encodeComponent(
        DateTime.now().timeZoneName.isNotEmpty
            ? DateTime.now().timeZoneName
            : 'UTC',
      );
      final res = await ApiClient.get(
        '/api/mail/analytics',
        queryParams: {'timezone': tz},
      );
      final data = res['data'] as Map<String, dynamic>? ?? res;
      return data;
    } catch (e) {
      print('[ANALYTICS API WARNING] GET /api/mail/analytics failed: $e');
      return null;
    }
  }
}
