import '../../core/network/api_client.dart';
import '../../core/network/api_exception.dart';
import '../../core/network/token_service.dart';
import '../../models/email_model.dart';
import '../../models/attachment_model.dart';

/// Maps sidebar folder names to API endpoint paths.
const Map<String, String> _folderPaths = {
  'Inbox': '/api/mail/inbox',
  'Sent': '/api/mail/sent',
  'Draft': '/api/mail/drafts',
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

  /// Fetches emails for a given [folder]. Defaults to 1000 items to ensure all emails are fetched.
  static Future<List<EmailModel>> fetchFolder(
    String folder, {
    int limit = 1000,
  }) async {
    if (nonMailFolders.contains(folder)) {
      return [];
    }
    final accountEmail = await TokenService.getUserEmail() ?? '';
    final key = '$accountEmail:$folder-$limit';
    if (_inFlightFetches.containsKey(key)) {
      print('[STAGE 1: DEDUP] Reusing in-flight request for $key');
      return _inFlightFetches[key]!;
    }
    final future = _fetchFolderInternal(
      folder,
      limit: limit,
      accountEmail: accountEmail,
    );
    _inFlightFetches[key] = future;
    try {
      return await future;
    } finally {
      _inFlightFetches.remove(key);
    }
  }

  static Future<List<EmailModel>> _fetchFolderInternal(
    String folder, {
    int limit = 1000,
    required String accountEmail,
  }) async {
    final path = _folderPaths[folder] ?? '/api/mail/inbox';
    dynamic res;

    final candidates = <Map<String, dynamic>>[
      {
        'path': path,
        'queryParams': {'limit': '$limit'},
      },
      {'path': path, 'queryParams': null},
    ];

    if (folder == 'Draft') {
      candidates.add({
        'path': '/api/mail/draft',
        'queryParams': {'limit': '$limit'},
      });
      candidates.add({'path': '/api/mail/draft', 'queryParams': null});
    } else if (folder == 'Scheduled') {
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
        res = await ApiClient.get(candPath, queryParams: candParams);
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

    if (res == null) {
      return [];
    }

    int? reportedTotal;
    if (res is Map) {
      final dataObj = res['data'];
      if (dataObj is Map && dataObj['totalCount'] != null) {
        final tc = int.tryParse(dataObj['totalCount'].toString());
        if (tc != null) {
          serverFolderCounts[folder] = tc;
          reportedTotal = tc;
        }
      } else if (res['totalCount'] != null) {
        final tc = int.tryParse(res['totalCount'].toString());
        if (tc != null) {
          serverFolderCounts[folder] = tc;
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
    if (reportedTotal != null &&
        reportedTotal > rawList.length &&
        limit < reportedTotal) {
      print(
        '[PAGINATION EXPANSION] Folder "$folder" reported $reportedTotal total emails but only returned ${rawList.length}. Re-fetching with expanded limit: $reportedTotal',
      );
      try {
        final expandedRes = await ApiClient.get(
          path,
          queryParams: {'limit': '$reportedTotal'},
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
      '[STAGE 1: BACKEND API] Endpoint "$path" for folder "$folder" returned $rawCount raw items (total: ${reportedTotal ?? rawCount}).',
    );

    final parsedEmails = <EmailModel>[];
    for (final item in rawList) {
      if (item is Map) {
        try {
          final jsonMap = Map<String, dynamic>.from(item);
          final email = EmailModel.fromJson(jsonMap, folder: folder);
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

    print(
      '[STAGE 3: REPOSITORY RESULT] Folder "$folder" parsed ${parsedEmails.length} items (after excluding Casbox).',
    );
    return parsedEmails;
  }

  /// Fetches emails for a given [folder] using an explicit [accessToken] for All Inboxes workflow.
  static Future<List<EmailModel>> fetchFolderWithToken(
    String accessToken,
    String folder, {
    int limit = 1000,
    String? ownerEmail,
  }) async {
    if (nonMailFolders.contains(folder)) {
      return [];
    }
    final path = _folderPaths[folder] ?? '/api/mail/inbox';
    dynamic res;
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
        print(
          '[ALL INBOXES FETCH WARNING] Candidate "${candidate['path']}" failed: $e',
        );
      }
    }

    if (res == null) return [];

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
        // If the email is specifically not found on the server, do NOT perform a redundant retry without folder
        if (e.isNotFound) {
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
      // 1. Create draft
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
          (res['uid'] ?? res['id'] ?? res['data']?['id'] ?? res['data']?['uid'])
              ?.toString();
      if (draftId == null) {
        throw const ApiException(
          statusCode: 500,
          message: 'Could not create draft for attachment upload',
        );
      }

      // 2. Upload each local file
      for (final file in attachments) {
        if (file.filePath != null) {
          await ApiClient.uploadAttachment(draftId, file.filePath!);
        }
      }

      // 3. Send the draft
      await ApiClient.post('/api/mail/drafts/$draftId/send');
    } else {
      // Direct send
      final body = <String, dynamic>{
        'to': to,
        'subject': subject,
        'content': content,
        'body': content,
        'isHtml': isHtml,
        'attachments': attachments.map((a) => a.toJson()).toList(),
      };
      if (cc != null && cc.isNotEmpty) body['cc'] = cc;
      if (bcc != null && bcc.isNotEmpty) body['bcc'] = bcc;

      await ApiClient.post('/api/mail/send', body: body);
    }
  }

  // ── Save Draft ────────────────────────────────────────────────────────────

  static Future<void> saveDraft({
    required String to,
    required String subject,
    required String content,
    String? cc,
    String? bcc,
  }) async {
    final body = <String, dynamic>{
      'to': to,
      'subject': subject,
      'content': content,
      'body': content, // Send both body and content
    };
    if (cc != null && cc.isNotEmpty) body['cc'] = cc;
    if (bcc != null && bcc.isNotEmpty) body['bcc'] = bcc;

    await ApiClient.post('/api/mail/drafts', body: body);
  }

  static Future<void> sendDraft(String draftId) async {
    final cleanId = cleanUid(draftId);
    await ApiClient.post('/api/mail/drafts/$cleanId/send');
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
    try {
      await ApiClient.post(
        '/api/mail/mark-read/$cleanId',
        queryParams: {'folder': folder},
        tempToken: tempToken,
      );
    } catch (e) {
      print(
        '[MARK READ WARNING] mark-read failed for $cleanId: $e, trying /read fallback',
      );
      try {
        await ApiClient.post('/api/mail/read/$cleanId', tempToken: tempToken);
      } catch (e2) {
        print('[MARK READ WARNING] Failed to mark email $cleanId as read: $e2');
      }
    }
  }

  static Future<void> markUnread(
    String uid,
    String folder, {
    String? tempToken,
  }) async {
    final cleanId = cleanUid(uid);
    try {
      await ApiClient.post(
        '/api/mail/mark-unread/$cleanId',
        queryParams: {'folder': folder},
        tempToken: tempToken,
      );
    } catch (e) {
      print(
        '[MARK UNREAD WARNING] mark-unread failed for $cleanId: $e, trying /unread fallback',
      );
      try {
        await ApiClient.post('/api/mail/unread/$cleanId', tempToken: tempToken);
      } catch (e2) {
        print(
          '[MARK UNREAD WARNING] Failed to mark email $cleanId as unread: $e2',
        );
      }
    }
  }

  // ── Star / Unstar ─────────────────────────────────────────────────────────

  /// API 3.5: Star / Unstar Email
  /// Star Email: POST /api/mail/star/{uid}?folder={folder}
  /// Unstar Email: POST /api/mail/unstar/{uid}?folder={folder}
  static Future<void> toggleStar(
    String uid,
    String folder, [
    bool? isStarred,
  ]) async {
    final cleanId = cleanUid(uid);
    if (isStarred == false) {
      try {
        await ApiClient.post(
          '/api/mail/unstar/$cleanId',
          queryParams: {'folder': folder},
        );
        print(
          '[MAIL REPO] Unstarred email $cleanId via POST /api/mail/unstar/$cleanId?folder=$folder',
        );
        return;
      } catch (e) {
        print(
          '[UNSTAR FALLBACK] POST /api/mail/unstar/$cleanId failed: $e, trying query param endpoint...',
        );
        try {
          await ApiClient.post(
            '/api/mail/unstar',
            queryParams: {'uid': cleanId, 'folder': folder},
          );
          return;
        } catch (_) {}
      }
    }

    try {
      await ApiClient.post(
        '/api/mail/star/$cleanId',
        queryParams: {'folder': folder},
      );
      print(
        '[MAIL REPO] Starred email $cleanId via POST /api/mail/star/$cleanId?folder=$folder',
      );
    } catch (e) {
      print(
        '[STAR FALLBACK] POST /api/mail/star/$cleanId failed: $e, trying query param endpoint...',
      );
      await ApiClient.post(
        '/api/mail/star',
        queryParams: {'uid': cleanId, 'folder': folder},
      );
    }
  }

  // ── Trash / Restore ───────────────────────────────────────────────────────

  static Future<void> trashEmail(String uid, String folder) async {
    final cleanId = cleanUid(uid);
    if (folder == 'Draft' || folder.toLowerCase() == 'draft') {
      print('[TRASH DRAFT] Executing draft deletion for ID: $cleanId');
      try {
        await ApiClient.delete('/api/mail/drafts/$cleanId');
      } catch (e) {
        print(
          '[TRASH DRAFT WARNING] DELETE /api/mail/drafts/$cleanId failed: $e',
        );
      }
      try {
        await ApiClient.post(
          '/api/mail/trash/$cleanId',
          queryParams: {'folder': 'Draft'},
        );
      } catch (_) {}
    } else {
      await ApiClient.post(
        '/api/mail/trash/$cleanId',
        queryParams: {'folder': folder},
      );
    }
  }

  static Future<void> restoreFromTrash(String uid) async {
    final cleanId = cleanUid(uid);
    try {
      await ApiClient.post(
        '/api/mail/restore/$cleanId',
        queryParams: {'folder': 'Trash'},
      );
      return;
    } catch (e) {
      print('[RESTORE TRASH WARNING] restore/$cleanId failed: $e');
    }
    try {
      await ApiClient.post(
        '/api/mail/unarchive/$cleanId',
        queryParams: {'folder': 'Trash'},
      );
    } catch (e) {
      print(
        '[RESTORE TRASH WARNING] unarchive fallback failed for $cleanId: $e',
      );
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

    if (folder == 'Draft' || folder.toLowerCase() == 'draft') {
      try {
        await ApiClient.delete('/api/mail/drafts/$cleanId');
        print(
          '[PERMANENT DELETE SUCCESS] Draft deleted: DELETE /api/mail/drafts/$cleanId',
        );
        return;
      } catch (e) {
        print(
          '[PERMANENT DELETE DRAFT FAILED] DELETE /api/mail/drafts/$cleanId failed: $e',
        );
      }
    }

    // Attempt 1: DELETE with ?folder=Trash (or specified folder)
    try {
      await ApiClient.delete(
        '/api/mail/permanent/$cleanId',
        queryParams: {'folder': folder},
      );
      print(
        '[PERMANENT DELETE SUCCESS] Candidate 1: DELETE /api/mail/permanent/$cleanId?folder=$folder',
      );
      return;
    } catch (e1) {
      print('[PERMANENT DELETE CANDIDATE 1 FAILED] $e1');
    }

    // Attempt 2: DELETE with ?folder=Trash explicitly
    if (folder != 'Trash') {
      try {
        await ApiClient.delete(
          '/api/mail/permanent/$cleanId',
          queryParams: {'folder': 'Trash'},
        );
        print(
          '[PERMANENT DELETE SUCCESS] Candidate 2: DELETE /api/mail/permanent/$cleanId?folder=Trash',
        );
        return;
      } catch (e2) {
        print('[PERMANENT DELETE CANDIDATE 2 FAILED] $e2');
      }
    }

    // Attempt 3: DELETE /api/mail/permanent/{cleanId} without params
    try {
      await ApiClient.delete('/api/mail/permanent/$cleanId');
      print(
        '[PERMANENT DELETE SUCCESS] Candidate 3: DELETE /api/mail/permanent/$cleanId',
      );
      return;
    } catch (e3) {
      print('[PERMANENT DELETE CANDIDATE 3 FAILED] $e3');
    }

    // Attempt 4: POST /api/mail/permanent/{cleanId}
    try {
      await ApiClient.post(
        '/api/mail/permanent/$cleanId',
        queryParams: {'folder': folder},
      );
      print(
        '[PERMANENT DELETE SUCCESS] Candidate 4: POST /api/mail/permanent/$cleanId?folder=$folder',
      );
      return;
    } catch (e4) {
      print('[PERMANENT DELETE CANDIDATE 4 FAILED] $e4');
    }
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
        return 'INBOX';
      case 'drafts':
        return 'Draft';
      default:
        return f;
    }
  }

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
      'snoozeUntil=$utcIso folder=$normalizedFolder (rawFolder="$folder")',
    );
    try {
      await ApiClient.post(
        '/api/mail/snooze/$cleanId',
        queryParams: {'snoozeUntil': utcIso, 'folder': normalizedFolder},
        body: {'snoozeUntil': utcIso},
      );
      print(
        '[SNOOZE SUCCESS] uid=$cleanId snoozeUntil=$utcIso folder=$normalizedFolder',
      );
    } catch (e1) {
      print(
        '[SNOOZE PRIMARY FAILED] uid=$cleanId error=$e1 — trying wakeUpAt payload',
      );
      try {
        await ApiClient.post(
          '/api/mail/snooze/$cleanId',
          queryParams: {'wakeUpAt': utcIso, 'folder': normalizedFolder},
        );
        print(
          '[SNOOZE FALLBACK SUCCESS] uid=$cleanId wakeUpAt=$utcIso folder=$normalizedFolder',
        );
      } catch (e2) {
        print('[SNOOZE ERROR] uid=$cleanId all attempts failed: $e2');
        rethrow;
      }
    }
  }

  static Future<void> unsnoozeEmail(
    String uid, {
    String folder = 'INBOX',
  }) async {
    final cleanId = cleanUid(uid);
    final normalizedFolder = _normalizeSnoozeFolder(folder);
    print(
      '[UNSNOOZE REQUEST] POST /api/mail/unsnooze/$cleanId folder=$normalizedFolder',
    );
    try {
      await ApiClient.post(
        '/api/mail/unsnooze/$cleanId',
        queryParams: {'folder': normalizedFolder},
      );
      print(
        '[UNSNOOZE SUCCESS] POST /api/mail/unsnooze/$cleanId?folder=$normalizedFolder',
      );
    } catch (e1) {
      print(
        '[UNSNOOZE CANDIDATE 1 FAILED] uid=$cleanId error=$e1 — trying bare /api/mail/unsnooze/$cleanId',
      );
      try {
        await ApiClient.post('/api/mail/unsnooze/$cleanId');
        print('[UNSNOOZE SUCCESS] POST /api/mail/unsnooze/$cleanId');
      } catch (e2) {
        print(
          '[UNSNOOZE CANDIDATE 2 FAILED] uid=$cleanId error=$e2 — trying past wakeUpAt fallback',
        );
        final pastUtcIso = DateTime.now()
            .toUtc()
            .subtract(const Duration(minutes: 1))
            .toIso8601String();
        try {
          await ApiClient.post(
            '/api/mail/snooze/$cleanId',
            queryParams: {'wakeUpAt': pastUtcIso, 'folder': normalizedFolder},
          );
          print(
            '[UNSNOOZE FALLBACK SUCCESS] Past wakeUpAt=$pastUtcIso accepted for uid=$cleanId',
          );
        } catch (e3) {
          print('[UNSNOOZE ERROR] uid=$cleanId all attempts failed: $e3');
          rethrow;
        }
      }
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

  static Future<void> scheduleEmail({
    required String to,
    required String subject,
    required String content,
    required DateTime scheduledAt,
    String? cc,
    String? bcc,
    List<AttachmentModel> attachments = const [],
  }) async {
    final body = <String, dynamic>{
      'to': to,
      'subject': subject,
      'content': content,
      'body': content,
      'sendAt': scheduledAt.toIso8601String(),
      'scheduledAt': scheduledAt.toIso8601String(),
      'attachments': attachments.map((a) => a.toJson()).toList(),
    };
    if (cc != null && cc.isNotEmpty) body['cc'] = cc;
    if (bcc != null && bcc.isNotEmpty) body['bcc'] = bcc;

    try {
      await ApiClient.post(
        '/api/mail/schedule',
        queryParams: {'sendAt': scheduledAt.toIso8601String()},
        body: body,
      );
    } catch (e) {
      try {
        await ApiClient.post(
          '/api/mail/scheduled',
          queryParams: {'sendAt': scheduledAt.toIso8601String()},
          body: body,
        );
      } catch (_) {}
    }
  }

  /// Cancels a scheduled email (DELETE /api/mail/scheduled/{id}).
  static Future<void> cancelScheduledEmail(String uid) async {
    final cleanId = cleanUid(uid);
    try {
      await ApiClient.delete('/api/mail/scheduled/$cleanId');
      return;
    } catch (e) {
      print(
        '[SCHEDULED CANCEL WARNING] DELETE /api/mail/scheduled/$cleanId failed: $e',
      );
    }
    // Fallbacks for backend variants
    try {
      await ApiClient.delete('/api/mail/schedule/$cleanId');
      return;
    } catch (_) {}
    try {
      await ApiClient.post('/api/mail/scheduled/$cleanId/cancel');
    } catch (e) {
      print(
        '[SCHEDULED CANCEL WARNING] cancel fallbacks failed for $cleanId: $e',
      );
      rethrow;
    }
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
