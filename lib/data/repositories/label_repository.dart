import '../../core/network/api_client.dart';
import '../../core/network/session_coordinator.dart';
import '../../core/network/token_service.dart';
import '../../models/label_model.dart';
import '../../models/email_model.dart';

/// Handles all label- and category-related API calls.
class LabelRepository {
  static Future<List<LabelModel>> fetchLabels({
    String? expectedEmail,
    int? switchEpoch,
  }) async {
    try {
      final coordinator = AccountSessionManager.instance;
      final int epoch =
          switchEpoch ?? coordinator.requestSession?.epoch ?? coordinator.epoch;
      final activeEmail = (await TokenService.getUserEmail() ?? '')
          .trim()
          .toLowerCase();
      final email = (expectedEmail != null && expectedEmail.trim().isNotEmpty)
          ? expectedEmail.trim().toLowerCase()
          : activeEmail;
      if (email.isNotEmpty && activeEmail.isNotEmpty && activeEmail != email) {
        return [];
      }
      if (email.isNotEmpty) {
        final boundToken = await TokenService.getAccessTokenForAccount(email);
        if (boundToken == null || boundToken.isEmpty) {
          return [];
        }
      }
      final query = email.isNotEmpty
          ? '?userEmail=${Uri.encodeComponent(email)}'
          : '';
      final res = await ApiClient.get(
        '/api/mail/labels$query',
        accountEmail: email.isNotEmpty ? email : null,
        switchEpoch: epoch,
      );
      if (!coordinator.isCurrent(epoch, email.isNotEmpty ? email : null)) {
        return [];
      }
      final raw = res['data'] ?? res['labels'] ?? res;
      if (raw is List) {
        return raw
            .whereType<Map<String, dynamic>>()
            .map((j) => LabelModel.fromJson(j))
            .toList();
      }
      return [];
    } catch (_) {
      return [];
    }
  }

  static Future<LabelModel?> createLabel(String name, String colorHex) async {
    try {
      final email = await TokenService.getUserEmail();
      final query = email != null && email.isNotEmpty ? '?userEmail=${Uri.encodeComponent(email)}' : '';
      final res = await ApiClient.post(
        '/api/mail/labels$query',
        body: {
          'name': name,
          'color': colorHex,
          'colorHex': colorHex,
          'color_hex': colorHex,
        },
      );
      final data = res['data'] as Map<String, dynamic>? ?? res;
      if (data.isEmpty) return null;
      return LabelModel.fromJson(data);
    } catch (_) {
      return null;
    }
  }

  static Future<void> deleteLabel(String id) async {
    try {
      final email = await TokenService.getUserEmail();
      final query = email != null && email.isNotEmpty ? '?userEmail=${Uri.encodeComponent(email)}' : '';
      await ApiClient.delete('/api/mail/labels/$id$query');
    } catch (_) {}
  }

  static Future<LabelModel?> updateLabel(
    String id,
    String name,
    String colorHex,
  ) async {
    try {
      final email = await TokenService.getUserEmail();
      final query = email != null && email.isNotEmpty ? '?userEmail=${Uri.encodeComponent(email)}' : '';
      final res = await ApiClient.put(
        '/api/mail/labels/$id$query',
        body: {
          'name': name,
          'color': colorHex,
          'colorHex': colorHex,
          'color_hex': colorHex,
        },
      );
      final data = res['data'] as Map<String, dynamic>? ?? res;
      if (data.isEmpty) return null;
      return LabelModel.fromJson(data);
    } catch (_) {
      return null;
    }
  }

  static Future<bool> applyLabel(
    String uid,
    String labelId, {
    String folder = 'Inbox',
  }) async {
    try {
      final email = await TokenService.getUserEmail();
      final userQuery = email != null && email.isNotEmpty ? '&userEmail=${Uri.encodeComponent(email)}' : '';
      final queryFolder = Uri.encodeComponent(folder);
      final queryLabel = Uri.encodeComponent(labelId);
      await ApiClient.post(
        '/api/mail/labels/apply/$uid?labelId=$queryLabel&folder=$queryFolder$userQuery',
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> removeLabel(
    String uid,
    String labelId, {
    String folder = 'Inbox',
  }) async {
    try {
      final email = await TokenService.getUserEmail();
      final userQuery = email != null && email.isNotEmpty ? '&userEmail=${Uri.encodeComponent(email)}' : '';
      final queryFolder = Uri.encodeComponent(folder);
      final queryLabel = Uri.encodeComponent(labelId);
      await ApiClient.delete(
        '/api/mail/labels/remove/$uid?labelId=$queryLabel&folder=$queryFolder$userQuery',
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<List<EmailModel>?> fetchCategory(String category) async {
    final categoryName = EmailModel.categoryName(category);
    if (categoryName == null) return null;
    try {
      final res = await ApiClient.get('/api/mail/category/$category');
      dynamic raw = res;
      while (raw is Map) {
        raw =
            raw['emails'] ??
            raw['messages'] ??
            raw['items'] ??
            raw['content'] ??
            raw['data'];
      }
      if (raw is List) {
        return raw
            .whereType<Map<String, dynamic>>()
            .map((j) => EmailModel.fromJson(j))
            .map(
              (email) => email.copyWith(
                memberOfFolders: {...email.memberOfFolders, categoryName},
              ),
            )
            .toList();
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  static const Map<String, String> _apiToUiSystemLabel = {
    'INBOX': 'Inbox',
    'STARRED': 'Starred',
    'SNOOZED': 'Snoozed',
    'IMPORTANT': 'Important',
    'SENT': 'Sent',
    'SCHEDULED': 'Scheduled',
    'DRAFTS': 'Drafts',
    'ALL_MAIL': 'All Mail',
    'SPAM': 'Spam',
    'TRASH': 'Trash',
  };

  static const Map<String, String> _uiToApiSystemLabel = {
    'Inbox': 'INBOX',
    'Starred': 'STARRED',
    'Snoozed': 'SNOOZED',
    'Important': 'IMPORTANT',
    'Sent': 'SENT',
    'Scheduled': 'SCHEDULED',
    'Drafts': 'DRAFTS',
    'Draft': 'DRAFTS',
    'All Mail': 'ALL_MAIL',
    'Spam': 'SPAM',
    'Trash': 'TRASH',
  };

  /// Fetches system label visibility from GET /api/labels/system-settings
  static Future<Map<String, bool>> fetchSystemLabelSettings() async {
    try {
      final res = await ApiClient.get('/api/labels/system-settings');
      final data = res['data'] as Map<String, dynamic>? ?? res;
      final settings = data['settings'];
      if (settings is! List) return {};

      final Map<String, bool> result = {};
      for (final item in settings) {
        if (item is! Map) continue;
        final rawName = item['labelName']?.toString().toUpperCase().trim();
        if (rawName == null || rawName.isEmpty) continue;
        final uiName = _apiToUiSystemLabel[rawName];
        if (uiName != null) {
          final visible = item['showInLabelList'] == true;
          result[uiName] = visible;
          if (uiName == 'Drafts') {
            result['Draft'] = visible;
          }
          if (uiName == 'Spam') {
            result['Bulk Mail'] = visible;
          }
        }
      }
      return result;
    } catch (_) {
      return {};
    }
  }

  /// Persists system label visibility to /api/labels/system-settings
  static Future<bool> saveSystemLabelSettings(
    Map<String, bool> uiVisibility,
  ) async {
    final List<Map<String, dynamic>> settingsPayload = [];
    final Set<String> seenApiNames = {};

    for (final entry in _uiToApiSystemLabel.entries) {
      final apiName = entry.value;
      if (seenApiNames.contains(apiName)) continue;
      if (uiVisibility.containsKey(entry.key)) {
        seenApiNames.add(apiName);
        settingsPayload.add({
          'labelName': apiName,
          'showInLabelList': uiVisibility[entry.key] ?? true,
        });
      }
    }

    final body = {'settings': settingsPayload};
    try {
      await ApiClient.put('/api/labels/system-settings', body: body);
      return true;
    } catch (_) {
      try {
        await ApiClient.patch('/api/labels/system-settings', body: body);
        return true;
      } catch (_) {
        try {
          await ApiClient.post('/api/labels/system-settings', body: body);
          return true;
        } catch (_) {
          return false;
        }
      }
    }
  }
}
