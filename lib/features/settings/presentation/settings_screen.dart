import 'dart:async';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart' show CupertinoSwitch;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/network/token_service.dart';
import '../../../core/theme/theme.dart';
import '../../../core/widgets/compose_dialog.dart';
import '../../../core/widgets/create_label_dialog.dart';
import '../../../core/widgets/wallpaper_image.dart';
import '../../../data/app_state_provider.dart';
import '../../../data/account_provider.dart';
import '../../../data/repositories/label_repository.dart';
import '../../../data/repositories/user_repository.dart';
import '../../../data/settings_provider.dart';
import '../../../data/storage_provider.dart';
import '../../../models/label_model.dart';
import '../../../models/two_factor_model.dart';
import '../../../models/user_settings_model.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  int _selectedTabIndex = 0;
  bool _isLoading = false;

  bool get _isMobileLayout {
    final isDesktopOS =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.macOS ||
            defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.linux);
    if (isDesktopOS) return false;
    return !kIsWeb || MediaQuery.of(context).size.width < 850;
  }

  // ── General & Composing State ─────────────────────────────────────────────
  bool _enableSpellingCheck = true;
  bool _enableGrammarCheck = true;
  bool _enableAutoCorrect = true;
  bool _enableWritingSuggestions = true;
  bool _desktopNotifications = true;
  bool _conversationView = true;
  String _undoSendDelay = 'Disabled (Send instantly)';
  String _fontFamily = 'Arial';
  String _fontSize = 'Normal';
  String _textColor = '#000000';
  final List<Map<String, dynamic>> _signatureItems = [];
  int _selectedSignatureIndex = 0;
  final TextEditingController _signatureNameController =
      TextEditingController();
  final RichTextEditingController _signatureContentController =
      RichTextEditingController();
  final FocusNode _signatureContentFocusNode = FocusNode();

  // ── Notifications & Quiet State ───────────────────────────────────────────
  bool _inboxMailAlerts = true;
  bool _sentConfirmationAlerts = false;
  bool _starredEmailsAlerts = true;
  bool _snoozedReminders = true;

  // ── Security & Recovery State ──────────────────────────────────────────────
  final TextEditingController _jobTitleController = TextEditingController();
  final TextEditingController _locationController = TextEditingController();
  final TextEditingController _phoneContactController = TextEditingController();
  bool _enable2FA = false;

  final TextEditingController _currentPasswordController =
      TextEditingController();
  final TextEditingController _newPasswordController = TextEditingController();

  final TextEditingController _recoveryEmailController =
      TextEditingController();
  final TextEditingController _backupPhoneController = TextEditingController();

  // ── Labels & Sidebar State ─────────────────────────────────────────────────
  static const List<String> _standardSystemFolders = [
    'Inbox',
    'Starred',
    'Sent',
    'Draft',
    'Trash',
    'Snoozed',
    'All Inbox',
    'Scheduled',
    'Important',
    'Spam',
    'All Mail',
    'Archive',
    'Unread',
    'Templates',
    'Subscriptions',
    'Manage Labels',
    'Analytics',
    'Mail Backup',
  ];

  final Map<String, bool> _sidebarLabels = {
    'Inbox': true,
    'Starred': true,
    'Sent': true,
    'Draft': true,
    'Trash': true,
    'Snoozed': true,
    'All Inboxes': true,
    'Scheduled': true,
    'Important': true,
    'Spam': true,
    'All Mail': true,
    'Archive': true,
    'Unread': true,
    'Templates': true,
    'Subscriptions': true,
    'Manage Labels': true,
    'Analytics': true,
    'Mail Backup': true,
  };

  final Map<String, bool> _categoriesListVis = {
    'Purchases': true,
    'Social': true,
    'Updates': true,
    'Promotions': true,
    'Job': true,
    'Important': true,
  };

  final Map<String, bool> _categoriesMessageVis = {
    'Purchases': true,
    'Social': true,
    'Updates': true,
    'Promotions': true,
    'Job': true,
    'Important': true,
  };

  final Map<String, bool> _customLabelsMessageVis = {};
  bool _isSavingLabels = false;

  // ── Appearance & Layout State ─────────────────────────────────────────────
  String _density = 'Default';
  int _emailsPerPage = 20;
  String _accentColor = '#4F46E5';
  Color get _activeAccentColor => BNXTheme.parseAccentColor(_accentColor);
  double _fontSizeScale = 1.0;
  String _visualTheme = 'Classic';
  String _selectedWallpaperUrl = '';
  final TextEditingController _customWallpaperController =
      TextEditingController();
  String _readingPaneMode = 'No Split (Full List)';

  // ── Show More Toggles for Subsections (Default initial view: 4 items) ─────
  bool _showAllSessions = false;
  bool _showAllActivityLogs = false;
  bool _showAllExtraAccounts = false;
  bool _inviteLinkCopied = false;
  Timer? _inviteCopiedTimer;
  String _shortcutSearchQuery = '';
  final TextEditingController _shortcutSearchController =
      TextEditingController();

  // ── Active Sessions List (Loaded dynamically from GET /api/auth/sessions) ───
  List<Map<String, String>> _activeDeviceSessions = [];

  // ── Recent Activity Logs (Loaded dynamically from GET /api/users/activity-logs) ─
  List<Map<String, String>> _recentActivityLogs = [];

  // ── Signature Content & HTML Cleanup Helpers ──────────────────────────────
  String _cleanHtmlForEditor(String html) {
    if (html.isEmpty) return '';
    var text = html
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'</p>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'<[^>]*>'), '')
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'");
    return text.trim();
  }

  String _signatureHtmlForSave() {
    if (_signatureContentController.text.isEmpty) {
      return '<p></p>';
    }
    return _signatureContentController.toHtml();
  }

  Future<void> _onAddSignature() async {
    // Save current active draft text before creating new
    if (_selectedSignatureIndex >= 0 &&
        _selectedSignatureIndex < _signatureItems.length) {
      _signatureItems[_selectedSignatureIndex]['content'] =
          _signatureContentController.text.isEmpty
          ? ''
          : _signatureContentController.toHtml();
      if (_signatureNameController.text.trim().isNotEmpty) {
        _signatureItems[_selectedSignatureIndex]['name'] =
            _signatureNameController.text.trim();
      }
    }

    // If an empty unsaved draft already exists, switch to it rather than creating multiple empty tabs
    final existingEmptyDraftIdx = _signatureItems.indexWhere(
      (s) =>
          (s['id'] == null || s['id'].toString().isEmpty) &&
          (s['content'] == null || s['content'].toString().trim().isEmpty) &&
          _signatureContentController.text.trim().isEmpty,
    );
    if (existingEmptyDraftIdx != -1) {
      setState(() {
        _selectedSignatureIndex = existingEmptyDraftIdx;
        final cur = _signatureItems[existingEmptyDraftIdx];
        _signatureNameController.text =
            cur['name']?.toString() ?? 'New Signature';
        _signatureContentController.loadFromHtml(
          cur['content']?.toString() ?? '',
        );
      });
      return;
    }

    final newIndexNum = _signatureItems.length + 1;
    final newName = 'Signature $newIndexNum';
    setState(() {
      _signatureItems.add({
        'id': '',
        'name': newName,
        'content': '',
        'isDefault': _signatureItems.isEmpty,
      });
      _selectedSignatureIndex = _signatureItems.length - 1;
      _signatureNameController.text = newName;
      _signatureContentController.loadFromHtml('');
    });
  }

  Future<void> _saveCurrentSignatureInternal({bool silent = false}) async {
    if (_selectedSignatureIndex < 0 ||
        _selectedSignatureIndex >= _signatureItems.length) {
      return;
    }
    final sig = _signatureItems[_selectedSignatureIndex];
    final id = sig['id']?.toString() ?? '';
    final name = _signatureNameController.text.trim().isNotEmpty
        ? _signatureNameController.text.trim()
        : (sig['name']?.toString() ?? 'Signature');
    final content = _signatureHtmlForSave();
    final isDefault = sig['isDefault'] == true;

    if (id.isNotEmpty) {
      final res = await ref
          .read(settingsProvider.notifier)
          .updateSignature(
            id: id,
            name: name,
            content: content,
            isDefault: isDefault,
          );
      if (res.success) {
        if (!mounted) return;
        setState(() {
          sig['name'] = name;
          sig['content'] = content;
        });
        if (!silent) {
          _showSnackBar('Signature "$name" saved successfully!');
        }
      } else {
        if (!mounted) return;
        if (!silent) {
          _showSnackBar(
            res.message ?? 'Failed to update signature',
            isError: true,
          );
        }
      }
    } else {
      final res = await ref
          .read(settingsProvider.notifier)
          .createSignature(name: name, content: content, isDefault: isDefault);
      if (res.success && res.signature != null) {
        if (!mounted) return;
        setState(() {
          sig['id'] = res.signature!.id;
          sig['name'] = res.signature!.name;
          sig['content'] = res.signature!.content;
          sig['isDefault'] = res.signature!.isDefault;
        });
        if (!silent) {
          _showSnackBar('Signature "$name" created successfully!');
        }
      } else {
        if (!mounted) return;
        if (!silent) {
          _showSnackBar(
            res.message ?? 'Failed to create signature',
            isError: true,
          );
        }
      }
    }
  }

  Future<void> _onToggleDefaultCurrentSignature() async {
    if (_selectedSignatureIndex < 0 ||
        _selectedSignatureIndex >= _signatureItems.length) {
      return;
    }
    final sig = _signatureItems[_selectedSignatureIndex];
    final id = sig['id']?.toString() ?? '';
    if (id.isNotEmpty) {
      final res = await ref
          .read(settingsProvider.notifier)
          .setDefaultSignature(id);
      if (res.success) {
        if (!mounted) return;
        setState(() {
          for (var s in _signatureItems) {
            s['isDefault'] = (s['id'] == id);
          }
        });
        _showSnackBar('Default signature updated');
      } else {
        if (!mounted) return;
        _showSnackBar(
          res.message ?? 'Failed to set default signature',
          isError: true,
        );
      }
    } else {
      setState(() {
        for (int i = 0; i < _signatureItems.length; i++) {
          _signatureItems[i]['isDefault'] = (i == _selectedSignatureIndex);
        }
      });
    }
  }

  Future<void> _onDeleteCurrentSignature() async {
    if (_selectedSignatureIndex < 0 ||
        _selectedSignatureIndex >= _signatureItems.length) {
      return;
    }
    final sig = _signatureItems[_selectedSignatureIndex];
    final id = sig['id']?.toString() ?? '';
    if (id.isNotEmpty) {
      final res = await ref.read(settingsProvider.notifier).deleteSignature(id);
      if (!res.success) {
        if (!mounted) return;
        _showSnackBar(
          res.message ?? 'Failed to delete signature',
          isError: true,
        );
        return;
      }
    }
    if (!mounted) return;
    setState(() {
      if (id.isNotEmpty) {
        _signatureItems.removeWhere((s) => s['id']?.toString() == id);
      } else if (_selectedSignatureIndex < _signatureItems.length) {
        _signatureItems.removeAt(_selectedSignatureIndex);
      }

      if (_signatureItems.isEmpty) {
        _selectedSignatureIndex = 0;
        _signatureNameController.clear();
        _signatureContentController.clear();
      } else {
        if (_selectedSignatureIndex >= _signatureItems.length) {
          _selectedSignatureIndex = _signatureItems.length - 1;
        }
        if (_selectedSignatureIndex < 0) {
          _selectedSignatureIndex = 0;
        }
        final nextSig = _signatureItems[_selectedSignatureIndex];
        _signatureNameController.text =
            nextSig['name']?.toString() ?? 'Signature';
        _signatureContentController.loadFromHtml(
          nextSig['content']?.toString() ?? '',
        );
      }
    });
    _showSnackBar('Signature deleted');
  }

  // ── Accounts & Mailboxes State ─────────────────────────────────────────────
  bool _enablePasswordRecovery = true;
  bool _isRecoveryEmailVerified = false;
  bool _isRecoveryPhoneVerified = false;
  String _accountRole = '';
  bool _isSendingRecoveryEmailOtp = false;
  bool _isSendingRecoveryPhoneOtp = false;
  final TextEditingController _recoveryEmailAddressController =
      TextEditingController();
  final TextEditingController _recoveryPhoneNumberController =
      TextEditingController();
  bool _sendSecurityAlertsOnLogin = true;
  bool _requireReauthForSensitive = true;
  bool _logLoginHistory = false;
  String _sessionTimeout = '30 minutes';
  final List<Map<String, String>> _extraLinkedAccounts = [];

  @override
  void initState() {
    super.initState();
    _syncFromSettingsState(ref.read(settingsProvider));
    // Schedule settings load after the widget tree has fully built.
    // This prevents the "Tried to modify a provider while the widget tree
    // was building" exception that occurs when providers are mutated
    // synchronously during initState/build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      _loadBackendData();
    });
  }

  int _parseUndoDelay(String delayStr) {
    final match = RegExp(r'\d+').firstMatch(delayStr);
    if (match != null) {
      return int.tryParse(match.group(0)!) ?? 0;
    }
    return 0;
  }

  String _formatUndoDelay(int? delay) {
    if (delay == null || delay <= 0) return 'Disabled (Send instantly)';
    if (delay == 5) return '5 seconds';
    if (delay == 10) return '10 seconds';
    if (delay == 20) return '20 seconds';
    if (delay == 30) return '30 seconds';
    return '$delay seconds';
  }

  String _formatDensity(String? d) {
    if (d == null) return 'Default';
    final lower = d.toLowerCase();
    if (lower == 'spacious') return 'Spacious';
    if (lower == 'compact') return 'Compact';
    if (lower == 'comfortable' || lower == 'default') return 'Default';
    return 'Default';
  }

  String _toBackendDensity(String d) {
    return d.toUpperCase();
  }

  String _formatReadingPane(String? mode) {
    if (mode == null) return 'No Split (Full List)';
    final lower = mode.toLowerCase();
    if (lower.contains('right')) return 'Right Split (Vertical)';
    if (lower.contains('bottom')) return 'Bottom Split (Horizontal)';
    return 'No Split (Full List)';
  }

  String _toBackendReadingPane(String mode) {
    final lower = mode.toLowerCase();
    if (lower.contains('right')) return 'right';
    if (lower.contains('bottom')) return 'bottom';
    return 'no_split';
  }

  void _syncFromSettingsState(SettingsState state) {
    // Only sync when state has actually loaded data for the current account.
    // Null values from the backend remain null — never substitute hardcoded defaults.
    final s = state.settings;
    if (s != null) {
      _inboxMailAlerts = s.inboxNotifications;
      _sentConfirmationAlerts = s.sentNotifications;
      _starredEmailsAlerts = s.starredNotifications;
      _snoozedReminders = s.snoozedNotifications;

      _undoSendDelay = _formatUndoDelay(s.undoSendDelay);
      _density = _formatDensity(s.density);
      if (s.emailsPerPage != null && s.emailsPerPage! > 0) {
        _emailsPerPage = s.emailsPerPage!;
      }
      if (s.fontSize != null && s.fontSize!.isNotEmpty) {
        final parsedScale = double.tryParse(s.fontSize!);
        if (parsedScale != null && parsedScale >= 0.7 && parsedScale <= 1.6) {
          _fontSizeScale = parsedScale;
        }
      }
      if (s.accentColor != null && s.accentColor!.isNotEmpty) {
        _accentColor = s.accentColor!;
      }
      if (s.visualTheme != null && s.visualTheme!.isNotEmpty) {
        _visualTheme = s.visualTheme!;
      } else if (s.themeMode != null && s.themeMode!.isNotEmpty) {
        final upper = s.themeMode!.trim().toUpperCase();
        if (upper == 'DARK') {
          _visualTheme = 'Dark';
        } else if (upper == 'LIGHT' || upper == 'CLASSIC') {
          _visualTheme = 'Classic';
        } else {
          final raw = s.themeMode!.trim();
          _visualTheme = raw[0].toUpperCase() + raw.substring(1).toLowerCase();
        }
      }
      _readingPaneMode = _formatReadingPane(s.readingPaneMode);
      _enable2FA = s.twoFactorEnabled;

      // Sync profile fields only if backend provides non-null values
      if (s.jobTitle != null && s.jobTitle!.isNotEmpty) {
        _jobTitleController.text = s.jobTitle!;
      }
      if (s.location != null && s.location!.isNotEmpty) {
        _locationController.text = s.location!;
      }
      if (s.phoneNumber != null && s.phoneNumber!.isNotEmpty) {
        _phoneContactController.text = s.phoneNumber!;
      }
    }

    // Nullable fields: use backend value if present, otherwise keep current widget value
    if (state.spellingCheckEnabled != null) {
      _enableSpellingCheck = state.spellingCheckEnabled!;
    }
    if (state.grammarCheckEnabled != null) {
      _enableGrammarCheck = state.grammarCheckEnabled!;
    }
    if (state.autoCorrectEnabled != null) {
      _enableAutoCorrect = state.autoCorrectEnabled!;
    }
    if (state.smartComposeEnabled != null) {
      _enableWritingSuggestions = state.smartComposeEnabled!;
    }
    if (state.fontFamily != null && state.fontFamily!.trim().isNotEmpty) {
      const supportedFonts = [
        'Arial',
        'Georgia',
        'Tahoma',
        'Times New Roman',
        'Trebuchet MS',
        'Verdana',
        'Roboto',
        'Courier New',
      ];
      final rawFont = state.fontFamily!.trim();
      _fontFamily = supportedFonts.firstWhere(
        (f) => f.toLowerCase() == rawFont.toLowerCase(),
        orElse: () => rawFont,
      );
    }
    if (state.textStyleFontSize != null &&
        state.textStyleFontSize!.trim().isNotEmpty) {
      const supportedSizes = ['Small', 'Normal', 'Large', 'Huge'];
      final rawSize = state.textStyleFontSize!.trim();
      _fontSize = supportedSizes.firstWhere(
        (s) => s.toLowerCase() == rawSize.toLowerCase(),
        orElse: () => rawSize,
      );
    }
    if (state.textColor != null && state.textColor!.trim().isNotEmpty) {
      _textColor =
          UserSettings.normalizeHexColor(state.textColor) ?? '#000000';
    }
    if (state.wallpaper != null) {
      final sanitizedWall = WallpaperImage.sanitizeSource(state.wallpaper);
      _selectedWallpaperUrl = sanitizedWall;
      if (sanitizedWall.isNotEmpty &&
          !sanitizedWall.startsWith('data:image/')) {
        _customWallpaperController.text = sanitizedWall;
      } else {
        _customWallpaperController.clear();
      }
    }

    if (state.signatures.isNotEmpty) {
      String? previouslySelectedId;
      bool wasDraftSelected = false;
      Map<String, dynamic>? activeDraft;

      if (_selectedSignatureIndex >= 0 &&
          _selectedSignatureIndex < _signatureItems.length) {
        final currentItem = _signatureItems[_selectedSignatureIndex];
        final id = currentItem['id']?.toString() ?? '';
        if (id.isNotEmpty) {
          previouslySelectedId = id;
        } else {
          wasDraftSelected = true;
          activeDraft = Map<String, dynamic>.from(currentItem);
          activeDraft['name'] = _signatureNameController.text.trim();
          activeDraft['content'] = _signatureContentController.text.isEmpty
              ? ''
              : _signatureContentController.toHtml();
        }
      } else {
        final draftIdx = _signatureItems.indexWhere(
          (s) => s['id'] == null || s['id'].toString().isEmpty,
        );
        if (draftIdx != -1) {
          activeDraft = Map<String, dynamic>.from(_signatureItems[draftIdx]);
        }
      }

      final List<Map<String, dynamic>> newItems = [];
      final Set<String> seenIds = {};
      bool foundDefault = false;

      for (final sig in state.signatures) {
        if (sig.id.isNotEmpty && seenIds.contains(sig.id)) {
          continue; // Prevent duplicate IDs from ever appearing
        }
        if (sig.id.isNotEmpty) {
          seenIds.add(sig.id);
        }
        final isDef = sig.isDefault && !foundDefault;
        if (isDef) foundDefault = true;
        newItems.add({
          'id': sig.id,
          'name': sig.name,
          'content': sig.content,
          'isDefault': isDef,
        });
      }

      // Preserve active unsaved draft if not yet persisted to backend
      if (activeDraft != null &&
          (activeDraft['id'] == null || activeDraft['id'].toString().isEmpty)) {
        final draftName = activeDraft['name']?.toString() ?? '';
        final draftContent = activeDraft['content']?.toString() ?? '';
        final matchedInServer = state.signatures.any(
          (s) =>
              s.name == draftName ||
              _cleanHtmlForEditor(s.content) ==
                  _cleanHtmlForEditor(draftContent),
        );
        if (!matchedInServer) {
          newItems.add(activeDraft);
        }
      }

      _signatureItems.clear();
      _signatureItems.addAll(newItems);

      // Restore selected index
      int newIndex = 0;
      if (wasDraftSelected && activeDraft != null) {
        final draftIdx = _signatureItems.indexWhere(
          (s) => s['id'] == null || s['id'].toString().isEmpty,
        );
        if (draftIdx != -1) {
          newIndex = draftIdx;
        } else {
          final draftName = activeDraft['name']?.toString() ?? '';
          final matchingIdx = _signatureItems.indexWhere(
            (s) => s['name'] == draftName,
          );
          newIndex = matchingIdx != -1
              ? matchingIdx
              : _signatureItems.length - 1;
        }
      } else if (previouslySelectedId != null) {
        final found = _signatureItems.indexWhere(
          (s) => s['id']?.toString() == previouslySelectedId,
        );
        if (found != -1) {
          newIndex = found;
        }
      }

      if (newIndex >= _signatureItems.length) {
        newIndex = _signatureItems.length - 1;
      }
      if (newIndex < 0) {
        newIndex = 0;
      }
      _selectedSignatureIndex = newIndex;

      if (_signatureItems.isNotEmpty) {
        final cur = _signatureItems[_selectedSignatureIndex];
        final expectedName = cur['name']?.toString() ?? 'New Signature';
        final rawHtml = cur['content']?.toString() ?? '';
        final expectedContent = _cleanHtmlForEditor(rawHtml);
        if (_signatureNameController.text != expectedName) {
          _signatureNameController.text = expectedName;
        }
        if (!_signatureContentFocusNode.hasFocus &&
            _signatureContentController.text != expectedContent) {
          _signatureContentController.loadFromHtml(rawHtml);
        }
      }
    } else {
      // Backend confirmed empty signature list for this account
      final draftIdx = _signatureItems.indexWhere(
        (s) => s['id'] == null || s['id'].toString().isEmpty,
      );
      if (draftIdx != -1) {
        final draft = _signatureItems[draftIdx];
        _signatureItems.clear();
        _signatureItems.add(draft);
        _selectedSignatureIndex = 0;
      } else {
        _signatureItems.clear();
        _selectedSignatureIndex = 0;
        _signatureNameController.clear();
        _signatureContentController.clear();
      }
    }
  }

  void _resetFieldsForNewAccount() {
    setState(() {
      _jobTitleController.clear();
      _locationController.clear();
      _phoneContactController.clear();
      _backupPhoneController.clear();
      _recoveryEmailController.clear();
      _recoveryPhoneNumberController.clear();
      _recoveryEmailAddressController.clear();
      _isRecoveryEmailVerified = false;
      _isRecoveryPhoneVerified = false;
      _accountRole = '';
      _customWallpaperController.clear();
      _signatureNameController.clear();
      _signatureContentController.clear();
      _selectedWallpaperUrl = '';
      _signatureItems.clear();
      _selectedSignatureIndex = 0;
      _activeDeviceSessions.clear();
      _recentActivityLogs.clear();
      _sidebarLabels.clear();
      _sidebarLabels.addAll({
        'Inbox': true,
        'Starred': true,
        'Sent': true,
        'Draft': true,
        'Trash': true,
        'Snoozed': true,
        'All Inboxes': true,
        'Scheduled': true,
        'Important': true,
        'Spam': true,
        'All Mail': true,
        'Archive': true,
        'Unread': true,
        'Templates': true,
        'Subscriptions': true,
        'Manage Labels': true,
        'Analytics': true,
        'Mail Backup': true,
      });
      _density = 'Default';
      _emailsPerPage = 20;
      _accentColor = '#4F46E5';
      _visualTheme = 'Classic';
      _readingPaneMode = 'No Split (Full List)';
      _undoSendDelay = 'Disabled (Send instantly)';
      _fontFamily = 'Arial';
      _fontSize = 'Normal';
      _textColor = '#000000';
      _enableSpellingCheck = true;
      _enableGrammarCheck = true;
      _enableAutoCorrect = true;
      _enableWritingSuggestions = true;
      _enable2FA = false;
    });
  }

  Future<void> _loadBackendData() async {
    if (!mounted) return;
    final currentSettings = ref.read(settingsProvider);
    final bool hasPreloaded =
        currentSettings.isLoaded || currentSettings.settings != null;
    if (!hasPreloaded) {
      setState(() => _isLoading = true);
    }
    try {
      // 1. Trigger settings load in the provider (instant if preloaded,
      //    refreshes silently in background).
      await ref.read(settingsProvider.notifier).loadAllSettings(force: true);

      // 2. Sync the now-loaded state into local widget fields
      if (mounted) {
        final s = ref.read(settingsProvider);
        setState(() => _syncFromSettingsState(s));
      }

      // 3. Fetch user profile from API
      final user = await UserRepository.getProfile();
      if (mounted && user != null) {
        setState(() {
          if (user.role != null && user.role!.trim().isNotEmpty) {
            _accountRole = user.role!.trim();
          }
          if (user.recoveryEmail != null && user.recoveryEmail!.isNotEmpty) {
            _recoveryEmailController.text = user.recoveryEmail!;
            _recoveryEmailAddressController.text = user.recoveryEmail!;
          }
          if (user.jobTitle != null && user.jobTitle!.isNotEmpty) {
            _jobTitleController.text = user.jobTitle!;
          }
          if (user.location != null && user.location!.isNotEmpty) {
            _locationController.text = user.location!;
          }
          if (user.phone != null && user.phone!.isNotEmpty) {
            _phoneContactController.text = user.phone!;
          }
          if (user.backupPhone != null && user.backupPhone!.isNotEmpty) {
            _backupPhoneController.text = user.backupPhone!;
            _recoveryPhoneNumberController.text = user.backupPhone!;
          }
        });
      }

      // 4. Fetch recovery details from GET /api/users/recovery
      final recovery = await UserRepository.getRecovery();
      if (mounted && recovery != null) {
        final recEmail = recovery['recoveryEmail']?.toString().trim() ?? '';
        final recPhone = recovery['phoneNumber']?.toString().trim() ?? '';
        setState(() {
          _recoveryEmailController.text = recEmail;
          _recoveryEmailAddressController.text = recEmail;
          _backupPhoneController.text = recPhone;
          _recoveryPhoneNumberController.text = recPhone;
          _isRecoveryEmailVerified =
              recovery['isRecoveryEmailVerified'] == true;
          _isRecoveryPhoneVerified =
              recovery['isRecoveryPhoneVerified'] == true;
        });
      }

      // 5. Fetch active sessions from GET /api/auth/sessions
      final sessions = await UserRepository.getSessions();
      if (mounted) {
        setState(() => _activeDeviceSessions = sessions);
      }

      // 6. Fetch recent activity logs from GET /api/users/activity-logs
      final logs = await UserRepository.getActivityLogs();
      if (mounted) {
        setState(() => _recentActivityLogs = logs);
      }

      // 7. Refresh live storage quota
      ref.read(storageQuotaProvider.notifier).refresh();

      // 8. Load user settings & sidebar visibility
      final email = ref.read(activeAccountProvider).email;
      final defaultMap = <String, bool>{
        'Inbox': true,
        'Starred': true,
        'Sent': true,
        'Draft': true,
        'Trash': true,
        'Snoozed': true,
        'All Inboxes': true,
        'Scheduled': true,
        'Important': true,
        'Spam': true,
        'All Mail': true,
        'Archive': true,
        'Unread': true,
        'Templates': true,
        'Subscriptions': true,
        'Manage Labels': true,
        'Analytics': true,
        'Mail Backup': true,
      };
      if (email.isNotEmpty) {
        final savedSettings = await TokenService.getUserSettings(email);
        if (savedSettings != null) {
          if (savedSettings['sidebarLabels'] is Map) {
            final loaded = Map<String, bool>.from(
              (savedSettings['sidebarLabels'] as Map).map(
                (k, v) => MapEntry(k.toString(), v == true),
              ),
            );
            defaultMap.addAll(loaded);
          }
          if (savedSettings['categoriesListVis'] is Map && mounted) {
            final m = savedSettings['categoriesListVis'] as Map;
            setState(() {
              for (final e in m.entries) {
                _categoriesListVis[e.key.toString()] = e.value == true;
              }
            });
          }
          if (savedSettings['categoriesMessageVis'] is Map && mounted) {
            final m = savedSettings['categoriesMessageVis'] as Map;
            setState(() {
              for (final e in m.entries) {
                _categoriesMessageVis[e.key.toString()] = e.value == true;
              }
            });
          }
          if (savedSettings['customLabelsMessageVis'] is Map && mounted) {
            final m = savedSettings['customLabelsMessageVis'] as Map;
            setState(() {
              for (final e in m.entries) {
                _customLabelsMessageVis[e.key.toString()] = e.value == true;
              }
            });
          }
        }
      }
      final apiSystemSettings =
          await LabelRepository.fetchSystemLabelSettings();
      if (apiSystemSettings.isNotEmpty) {
        defaultMap.addAll(apiSystemSettings);
      }
      if (mounted) {
        setState(() {
          _sidebarLabels.clear();
          _sidebarLabels.addAll(defaultMap);
          if (apiSystemSettings.containsKey('Important')) {
            _categoriesListVis['Important'] = apiSystemSettings['Important']!;
          }
        });
        ref.read(appUiProvider.notifier).resetSidebarLabels(defaultMap);
      }
    } catch (e) {
      print('[SETTINGS] _loadBackendData error: $e');
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  @override
  void dispose() {
    _inviteCopiedTimer?.cancel();
    _jobTitleController.dispose();
    _locationController.dispose();
    _phoneContactController.dispose();
    _currentPasswordController.dispose();
    _newPasswordController.dispose();
    _shortcutSearchController.dispose();
    _recoveryEmailController.dispose();
    _backupPhoneController.dispose();
    _recoveryEmailAddressController.dispose();
    _recoveryPhoneNumberController.dispose();
    _signatureNameController.dispose();
    _signatureContentController.dispose();
    _signatureContentFocusNode.dispose();
    _customWallpaperController.dispose();
    super.dispose();
  }

  void _showSnackBar(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            Icon(
              isError
                  ? Icons.error_outline_rounded
                  : Icons.check_circle_rounded,
              color: Colors.white,
              size: 20,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                message,
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
            ),
          ],
        ),
        backgroundColor: isError
            ? Colors.red.shade600
            : const Color(0xFF195BAC),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        margin: const EdgeInsets.all(16),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Listen to settings state changes (e.g. after API success) and sync to UI.
    // ref.listen in build() is the correct Riverpod pattern for ConsumerStatefulWidget.
    ref.listen<SettingsState>(settingsProvider, (previous, next) {
      if (!mounted) return;
      // Only sync if we received new loaded data (prevents double-sync during loading)
      if (next.isLoaded && previous?.accountEmail != next.accountEmail) {
        // Account changed — full resync
        setState(() => _syncFromSettingsState(next));
      } else if (next.isLoaded && !(previous?.isLoaded ?? false)) {
        // Transition from loading → loaded
        setState(() => _syncFromSettingsState(next));
      } else if (next.isLoaded) {
        // Incremental update (e.g. after PATCH)
        setState(() => _syncFromSettingsState(next));
      }
    });

    // Listen to active account changes and reload settings for the new account.
    ref.listen(activeAccountProvider, (previous, next) {
      final prevEmail = previous?.email.trim().toLowerCase() ?? '';
      final nextEmail = next.email.trim().toLowerCase();
      if (prevEmail != nextEmail && nextEmail.isNotEmpty) {
        print(
          '[SETTINGS] Screen detected account change: $prevEmail → $nextEmail',
        );
        // Settings provider is already invalidated by AccountsNotifier.switchAccount.
        // Trigger a fresh load for the new account after the current frame.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _resetFieldsForNewAccount();
          _loadBackendData();
        });
      }
    });

    final uiState = ref.watch(appUiProvider);
    final isDark = uiState.isDarkMode;
    final activeAccount = ref.watch(activeAccountProvider);
    // Use the actual authenticated account email — no hardcoded fallback
    final userEmail = activeAccount.email.isNotEmpty ? activeAccount.email : '';

    final categories = [
      {'title': 'Accounts & Mailboxes', 'icon': Icons.email_outlined},
      {'title': 'General & Composing', 'icon': Icons.settings_outlined},
      {'title': 'Notifications & Quiet', 'icon': Icons.notifications_outlined},
      {'title': 'Appearance & Layout', 'icon': Icons.palette_outlined},
      {'title': 'Security & Recovery', 'icon': Icons.shield_outlined},
      {'title': 'Labels & Sidebar', 'icon': Icons.label_outlined},
      {'title': 'Active Sessions & Logs', 'icon': Icons.devices_outlined},
      {'title': 'Invite Friends', 'icon': Icons.person_add_outlined},
      {'title': 'Keyboard Shortcuts', 'icon': Icons.keyboard_outlined},
    ];

    final safeTabIndex = _selectedTabIndex.clamp(0, categories.length - 1);
    final bool isDesktopLayout =
        (!kIsWeb &&
            (defaultTargetPlatform == TargetPlatform.macOS ||
                defaultTargetPlatform == TargetPlatform.windows ||
                defaultTargetPlatform == TargetPlatform.linux)) ||
        (kIsWeb && MediaQuery.of(context).size.width >= 850);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        ref.read(appUiProvider.notifier).selectFolder('Inbox');
        context.go('/home');
      },
      child: Scaffold(
        backgroundColor:
            WallpaperImage.isValidSource(
              ref.watch(settingsProvider.select((s) => s.wallpaper)),
            )
            ? (isDark
                  ? const Color(0xFF0F172A).withValues(alpha: 0.92)
                  : Colors.white.withValues(alpha: 0.94))
            : (isDark ? const Color(0xFF0F172A) : Colors.white),
        body: SafeArea(
          child: isDesktopLayout
              ? Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14.0,
                    vertical: 10.0,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // ── Left Vertical Settings Navigation (Desktop) ──────
                      SizedBox(
                        width: 210,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                              ),
                              child: Row(
                                children: [
                                  if (defaultTargetPlatform !=
                                      TargetPlatform.macOS) ...[
                                    InkWell(
                                      onTap: () => context.go('/profile'),
                                      borderRadius: BorderRadius.circular(8),
                                      child: Padding(
                                        padding: const EdgeInsets.all(6.0),
                                        child: Icon(
                                          Icons.arrow_back,
                                          color: isDark
                                              ? Colors.white
                                              : const Color(0xFF4F46E5),
                                          size: 18,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                  ],
                                  Expanded(
                                    child: Text(
                                      'Settings',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 19,
                                        fontWeight: FontWeight.w800,
                                        color: isDark
                                            ? Colors.white
                                            : const Color(0xFF0F172A),
                                        letterSpacing: -0.3,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 10),
                            Expanded(
                              child: ListView.separated(
                                itemCount: categories.length,
                                separatorBuilder: (_, _) =>
                                    const SizedBox(height: 2),
                                itemBuilder: (ctx, index) {
                                  final cat = categories[index];
                                  final isSelected = safeTabIndex == index;
                                  return Material(
                                    color: Colors.transparent,
                                    child: InkWell(
                                      onTap: () => setState(
                                        () => _selectedTabIndex = index,
                                      ),
                                      borderRadius: BorderRadius.circular(10),
                                      child: AnimatedContainer(
                                        duration: const Duration(
                                          milliseconds: 160,
                                        ),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 7,
                                        ),
                                        decoration: BoxDecoration(
                                          color: isSelected
                                              ? (isDark
                                                    ? const Color(0xFF1E293B)
                                                    : const Color(0xFFF1F5F9))
                                              : Colors.transparent,
                                          borderRadius: BorderRadius.circular(
                                            10,
                                          ),
                                        ),
                                        child: Row(
                                          children: [
                                            Icon(
                                              cat['icon'] as IconData,
                                              size: 15,
                                              color: isSelected
                                                  ? _activeAccentColor
                                                  : (isDark
                                                        ? Colors.white70
                                                        : const Color(
                                                            0xFF334155,
                                                          )),
                                            ),
                                            const SizedBox(width: 8),
                                            Expanded(
                                              child: Text(
                                                cat['title'] as String,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: isSelected
                                                      ? FontWeight.w600
                                                      : FontWeight.w500,
                                                  color: isSelected
                                                      ? _activeAccentColor
                                                      : (isDark
                                                            ? Colors.white
                                                            : const Color(
                                                                0xFF1E293B,
                                                              )),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 16),

                      // ── Right Content Area (Desktop) ─────────────────────
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(20),
                          child: _isLoading
                              ? const Center(
                                  child: CircularProgressIndicator(
                                    color: Color(0xFF195BAC),
                                  ),
                                )
                              : SingleChildScrollView(
                                  physics: const BouncingScrollPhysics(),
                                  padding: const EdgeInsets.only(bottom: 24.0),
                                  child: _buildTabContent(
                                    safeTabIndex,
                                    isDark,
                                    userEmail,
                                  ),
                                ),
                        ),
                      ),
                    ],
                  ),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // ── Top Header Bar: Back + Title (left) & All-Sections Dropdown (right) ──
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12.0,
                        vertical: 8.0,
                      ),
                      decoration: BoxDecoration(
                        border: Border(
                          bottom: BorderSide(
                            color: isDark
                                ? Colors.white10
                                : const Color(0xFFE2E8F0),
                            width: 1,
                          ),
                        ),
                      ),
                      child: Row(
                        children: [
                          if (defaultTargetPlatform !=
                              TargetPlatform.macOS) ...[
                            InkWell(
                              onTap: () {
                                context.go('/profile');
                              },
                              borderRadius: BorderRadius.circular(8),
                              child: Padding(
                                padding: const EdgeInsets.all(6.0),
                                child: Icon(
                                  Icons.arrow_back,
                                  color: isDark
                                      ? Colors.white
                                      : const Color(0xFF195BAC),
                                  size: 20,
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                          ],
                          Text(
                            'Settings',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 18.5,
                              fontWeight: FontWeight.w800,
                              color: isDark ? Colors.white : Colors.black87,
                              letterSpacing: -0.3,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Align(
                              alignment: Alignment.centerRight,
                              child: PopupMenuButton<int>(
                                tooltip: 'Select settings section',
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                constraints: const BoxConstraints(
                                  minWidth: 210,
                                  maxWidth: 270,
                                ),
                                color: isDark
                                    ? const Color(0xFF1E293B)
                                    : Colors.white,
                                elevation: 8,
                                offset: const Offset(0, 42),
                                onSelected: (catIndex) {
                                  setState(() => _selectedTabIndex = catIndex);
                                },
                                itemBuilder: (ctx) {
                                  return [
                                    for (int i = 0; i < categories.length; i++)
                                      PopupMenuItem<int>(
                                        value: i,
                                        height: 42,
                                        child: Row(
                                          children: [
                                            Icon(
                                              categories[i]['icon'] as IconData,
                                              size: 17,
                                              color: safeTabIndex == i
                                                  ? _activeAccentColor
                                                  : (isDark
                                                        ? Colors.white70
                                                        : const Color(
                                                            0xFF475569,
                                                          )),
                                            ),
                                            const SizedBox(width: 10),
                                            Expanded(
                                              child: Text(
                                                categories[i]['title']
                                                    as String,
                                                overflow: TextOverflow.ellipsis,
                                                maxLines: 1,
                                                style: TextStyle(
                                                  fontSize: 13,
                                                  fontWeight: safeTabIndex == i
                                                      ? FontWeight.w700
                                                      : FontWeight.w500,
                                                  color: safeTabIndex == i
                                                      ? _activeAccentColor
                                                      : (isDark
                                                            ? Colors.white
                                                            : const Color(
                                                                0xFF1E293B,
                                                              )),
                                                ),
                                              ),
                                            ),
                                            if (safeTabIndex == i) ...[
                                              const SizedBox(width: 6),
                                              Icon(
                                                Icons.check_rounded,
                                                size: 16,
                                                color: _activeAccentColor,
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                  ];
                                },
                                child: ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxWidth:
                                        MediaQuery.of(context).size.width *
                                        0.55,
                                  ),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 7,
                                    ),
                                    decoration: BoxDecoration(
                                      color: isDark
                                          ? const Color(0xFF1E293B)
                                          : const Color(0xFFF8FAFC),
                                      borderRadius: BorderRadius.circular(20),
                                      border: Border.all(
                                        color: _activeAccentColor.withValues(
                                          alpha: 0.4,
                                        ),
                                        width: 1.1,
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          categories[safeTabIndex]['icon']
                                              as IconData,
                                          size: 15,
                                          color: _activeAccentColor,
                                        ),
                                        const SizedBox(width: 6),
                                        Flexible(
                                          child: Text(
                                            categories[safeTabIndex]['title']
                                                as String,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w700,
                                              color: isDark
                                                  ? Colors.white
                                                  : const Color(0xFF0F172A),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 2),
                                        Icon(
                                          Icons.keyboard_arrow_down_rounded,
                                          size: 18,
                                          color: _activeAccentColor,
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
                    ),

                    // ── Full-Page Content Area ────────────────────────────────
                    Expanded(
                      child: _isLoading
                          ? const Center(
                              child: CircularProgressIndicator(
                                color: Color(0xFF195BAC),
                              ),
                            )
                          : SingleChildScrollView(
                              physics: const BouncingScrollPhysics(),
                              padding: const EdgeInsets.fromLTRB(
                                12.0,
                                12.0,
                                12.0,
                                28.0,
                              ),
                              child: _buildTabContent(
                                safeTabIndex,
                                isDark,
                                userEmail,
                              ),
                            ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }

  // ── Tab Dispatcher ────────────────────────────────────────────────────────
  Widget _buildTabContent(int index, bool isDark, String userEmail) {
    switch (index) {
      case 0:
        return _buildAccountsTab(isDark, userEmail);
      case 1:
        return _buildGeneralComposingTab(isDark);
      case 2:
        return _buildNotificationsTab(isDark);
      case 3:
        return _buildAppearanceTab(isDark);
      case 4:
        return _buildSecurityTab(isDark);
      case 5:
        return _buildLabelsSidebarTab(isDark);
      case 6:
        return _buildActiveSessionsTab(isDark);
      case 7:
        return _buildInviteFriendsTab(isDark, userEmail);
      case 8:
        return _buildKeyboardShortcutsTab(isDark);
      default:
        return _buildAccountsTab(isDark, userEmail);
    }
  }

  // ── 1. Accounts & Mailboxes Tab ───────────────────────────────────────────
  Widget _buildAccountsTab(bool isDark, String userEmail) {
    final activeAccount = ref.watch(activeAccountProvider);
    final displayEmail = (activeAccount.email.isNotEmpty)
        ? activeAccount.email
        : (userEmail.isNotEmpty ? userEmail : 'ravinew2004@bnxmail.com');

    final username = activeAccount.name.isNotEmpty
        ? activeAccount.name
        : (displayEmail.contains('@')
              ? displayEmail.split('@').first
              : 'ravinew2004');
    final initialLetter = displayEmail.isNotEmpty
        ? displayEmail[0].toUpperCase()
        : 'R';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // ── Card 1: Email Accounts & Switching ─────────────────────────────
        _buildAccountsSectionCard(
          isDark: isDark,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Email Accounts & Switching',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                ),
              ),
              const SizedBox(height: 4),
              LayoutBuilder(
                builder: (context, constraints) {
                  final isNarrow = constraints.maxWidth < 600;
                  final subtitle = Text(
                    'Manage and switch between linked email accounts in your current session.',
                    style: TextStyle(
                      fontSize: 12,
                      color: isDark ? Colors.white60 : const Color(0xFF64748B),
                    ),
                  );
                  final addBtn = ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF195BAC),
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(18),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 7,
                      ),
                      minimumSize: const Size(0, 32),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () =>
                        _showAddOtherEmailAccountDialog(context, isDark),
                    child: const Text(
                      '+ Add Other Account',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  );

                  if (isNarrow) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [subtitle, const SizedBox(height: 8), addBtn],
                    );
                  }
                  return Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(child: subtitle),
                      const SizedBox(width: 12),
                      addBtn,
                    ],
                  );
                },
              ),
              const SizedBox(height: 12),

              // Active Account Card
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF0F172A)
                      : const Color(0xFFEFF5FA),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
                    width: 1,
                  ),
                ),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 17,
                      backgroundColor: const Color(0xFFDBEAFE),
                      child: Text(
                        initialLetter,
                        style: const TextStyle(
                          color: Color(0xFF195BAC),
                          fontWeight: FontWeight.w800,
                          fontSize: 13.5,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            displayEmail,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: isDark
                                  ? Colors.white
                                  : const Color(0xFF0F172A),
                            ),
                            overflow: TextOverflow.ellipsis,
                            maxLines: 1,
                          ),
                          const SizedBox(height: 3),
                          Text(
                            'Bnx Mail Account',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: isDark
                                  ? Colors.white54
                                  : const Color(0xFF94A3B8),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFDCFCE7),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: const Text(
                        'Active',
                        style: TextStyle(
                          color: Color(0xFF15803D),
                          fontWeight: FontWeight.bold,
                          fontSize: 12.5,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // Linked Accounts if any were added
              if (_extraLinkedAccounts.isNotEmpty) ...[
                const SizedBox(height: 12),
                ...() {
                  final displayedExtra = _showAllExtraAccounts
                      ? _extraLinkedAccounts
                      : _extraLinkedAccounts.take(3).toList();
                  return [
                    ...displayedExtra.map((extra) {
                      final email = extra['email'] ?? '';
                      final name = extra['name'] ?? 'Other Account';
                      final initial = email.isNotEmpty
                          ? email[0].toUpperCase()
                          : 'O';
                      return Container(
                        width: double.infinity,
                        margin: const EdgeInsets.only(top: 8),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 14,
                        ),
                        decoration: BoxDecoration(
                          color: isDark
                              ? const Color(0xFF0F172A)
                              : const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: isDark
                                ? Colors.white12
                                : const Color(0xFFE2E8F0),
                            width: 1,
                          ),
                        ),
                        child: Row(
                          children: [
                            CircleAvatar(
                              radius: 20,
                              backgroundColor: const Color(0xFFE2E8F0),
                              child: Text(
                                initial,
                                style: const TextStyle(
                                  color: Color(0xFF475569),
                                  fontWeight: FontWeight.bold,
                                  fontSize: 14,
                                ),
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    email,
                                    style: TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w600,
                                      color: isDark
                                          ? Colors.white
                                          : const Color(0xFF0F172A),
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  if (name.isNotEmpty) ...[
                                    const SizedBox(height: 2),
                                    Text(
                                      name,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: isDark
                                            ? Colors.white54
                                            : const Color(0xFF94A3B8),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            IconButton(
                              icon: const Icon(
                                Icons.delete_outline,
                                size: 20,
                                color: Colors.grey,
                              ),
                              onPressed: () {
                                setState(() {
                                  _extraLinkedAccounts.remove(extra);
                                });
                              },
                            ),
                          ],
                        ),
                      );
                    }),
                    if (_extraLinkedAccounts.length > 3)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Center(
                          child: TextButton.icon(
                            onPressed: () => setState(
                              () => _showAllExtraAccounts =
                                  !_showAllExtraAccounts,
                            ),
                            icon: Icon(
                              _showAllExtraAccounts
                                  ? Icons.keyboard_arrow_up_rounded
                                  : Icons.keyboard_arrow_down_rounded,
                              size: 18,
                              color: const Color(0xFF155EEF),
                            ),
                            label: Text(
                              _showAllExtraAccounts
                                  ? 'Show less'
                                  : 'Show more (${_extraLinkedAccounts.length - 3} more accounts)',
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF155EEF),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ];
                }(),
              ],
            ],
          ),
        ),

        const SizedBox(height: 4),

        // ── Card 2: Account Information ────────────────────────────────────
        _buildAccountsSectionCard(
          isDark: isDark,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Account Information',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                ),
              ),
              const SizedBox(height: 10),
              LayoutBuilder(
                builder: (context, constraints) {
                  final tile1 = _buildAccountInfoTile(
                    label: 'FULL NAME / USERNAME',
                    value: username,
                    isDark: isDark,
                  );
                  final tile2 = _buildAccountInfoTile(
                    label: 'PRIMARY EMAIL',
                    value: displayEmail,
                    isDark: isDark,
                  );
                  final tile3 = _buildAccountInfoTile(
                    label: 'ACCOUNT ROLE',
                    value: _accountRole.isNotEmpty
                        ? _accountRole
                        : (activeAccount.designation.isNotEmpty
                              ? activeAccount.designation
                              : 'PUBLIC_USER'),
                    isDark: isDark,
                  );
                  final tile4 = _buildAccountInfoTile(
                    label: 'ACCOUNT STATUS',
                    value: 'Active & Verified ✓',
                    valueColor: const Color(0xFF16A34A),
                    isDark: isDark,
                  );

                  if (constraints.maxWidth >= 720) {
                    return Row(
                      children: [
                        Expanded(child: tile1),
                        const SizedBox(width: 12),
                        Expanded(child: tile2),
                        const SizedBox(width: 12),
                        Expanded(child: tile3),
                        const SizedBox(width: 12),
                        Expanded(child: tile4),
                      ],
                    );
                  } else if (constraints.maxWidth >= 440) {
                    return Column(
                      children: [
                        Row(
                          children: [
                            Expanded(child: tile1),
                            const SizedBox(width: 12),
                            Expanded(child: tile2),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(child: tile3),
                            const SizedBox(width: 12),
                            Expanded(child: tile4),
                          ],
                        ),
                      ],
                    );
                  } else {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        tile1,
                        const SizedBox(height: 10),
                        tile2,
                        const SizedBox(height: 10),
                        tile3,
                        const SizedBox(height: 10),
                        tile4,
                      ],
                    );
                  }
                },
              ),
            ],
          ),
        ),

        // ── Card 3: Password Recovery & Backup Contacts ─────────────────────
        _buildAccountsSectionCard(
          isDark: isDark,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Password Recovery & Backup Contacts',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                ),
              ),
              const SizedBox(height: 18),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      'Enable Password Recovery via Backup Email & Phone',
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        color: isDark ? Colors.white : const Color(0xFF1E293B),
                      ),
                    ),
                  ),
                  Switch.adaptive(
                    value: _enablePasswordRecovery,
                    activeTrackColor: const Color(0xFF195BAC),
                    activeThumbColor: Colors.white,
                    onChanged: (v) {
                      setState(() => _enablePasswordRecovery = v);
                    },
                  ),
                ],
              ),
              Divider(
                color: isDark ? Colors.white10 : const Color(0xFFF1F5F9),
                height: 32,
              ),

              // Recovery Inputs
              LayoutBuilder(
                builder: (context, constraints) {
                  Widget buildRecoveryFieldHeader({
                    required String label,
                    required bool isVerified,
                    required String verifiedLabel,
                    required bool isSending,
                    required VoidCallback onVerifyTap,
                  }) {
                    if (_isMobileLayout) {
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(
                            child: Text(
                              label,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: isDark
                                    ? Colors.white70
                                    : const Color(0xFF1E293B),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          _buildVerificationBadge(
                            isVerified,
                            verifiedLabel: verifiedLabel,
                          ),
                          if (!isVerified) ...[
                            const SizedBox(width: 6),
                            _buildVerifyContactButton(
                              isLoading: isSending,
                              onTap: onVerifyTap,
                            ),
                          ],
                        ],
                      );
                    }
                    return Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          label,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: isDark
                                ? Colors.white70
                                : const Color(0xFF1E293B),
                          ),
                        ),
                        _buildVerificationBadge(
                          isVerified,
                          verifiedLabel: verifiedLabel,
                        ),
                        if (!isVerified)
                          _buildVerifyContactButton(
                            isLoading: isSending,
                            onTap: onVerifyTap,
                          ),
                      ],
                    );
                  }

                  final emailInput = Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      buildRecoveryFieldHeader(
                        label: 'Recovery Email Address',
                        isVerified: _isRecoveryEmailVerified,
                        verifiedLabel: 'Recovery Email Verified ✓',
                        isSending: _isSendingRecoveryEmailOtp,
                        onVerifyTap: () => _startRecoveryVerification(
                          type: 'email',
                          controller: _recoveryEmailAddressController,
                          isDark: isDark,
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _recoveryEmailAddressController,
                        keyboardType: TextInputType.emailAddress,
                        style: TextStyle(
                          fontSize: 14.5,
                          color: isDark
                              ? Colors.white
                              : const Color(0xFF0F172A),
                        ),
                        decoration: InputDecoration(
                          hintText: 'name@bnxmail.com',
                          hintStyle: TextStyle(
                            color: isDark
                                ? Colors.white38
                                : const Color(0xFF94A3B8),
                          ),
                          filled: true,
                          fillColor: isDark
                              ? const Color(0xFF0F172A)
                              : const Color(0xFFF8FAFC),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 14,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide(
                              color: isDark
                                  ? Colors.white12
                                  : const Color(0xFFE2E8F0),
                            ),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide(
                              color: isDark
                                  ? Colors.white12
                                  : const Color(0xFFE2E8F0),
                            ),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: const BorderSide(
                              color: Color(0xFF195BAC),
                              width: 1.5,
                            ),
                          ),
                        ),
                      ),
                    ],
                  );

                  final phoneInput = Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      buildRecoveryFieldHeader(
                        label: 'Recovery Phone Number (10 Digits)',
                        isVerified: _isRecoveryPhoneVerified,
                        verifiedLabel: 'Recovery Phone Verified ✓',
                        isSending: _isSendingRecoveryPhoneOtp,
                        onVerifyTap: () => _startRecoveryVerification(
                          type: 'phone',
                          controller: _recoveryPhoneNumberController,
                          isDark: isDark,
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _recoveryPhoneNumberController,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                          LengthLimitingTextInputFormatter(10),
                        ],
                        style: TextStyle(
                          fontSize: 14.5,
                          color: isDark
                              ? Colors.white
                              : const Color(0xFF0F172A),
                        ),
                        decoration: InputDecoration(
                          hintText: '10-digit phone number',
                          hintStyle: TextStyle(
                            color: isDark
                                ? Colors.white38
                                : const Color(0xFF94A3B8),
                          ),
                          filled: true,
                          fillColor: isDark
                              ? const Color(0xFF0F172A)
                              : const Color(0xFFF8FAFC),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 14,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide(
                              color: isDark
                                  ? Colors.white12
                                  : const Color(0xFFE2E8F0),
                            ),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide(
                              color: isDark
                                  ? Colors.white12
                                  : const Color(0xFFE2E8F0),
                            ),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: const BorderSide(
                              color: Color(0xFF195BAC),
                              width: 1.5,
                            ),
                          ),
                        ),
                      ),
                    ],
                  );

                  if (constraints.maxWidth >= 550) {
                    return Row(
                      children: [
                        Expanded(child: emailInput),
                        const SizedBox(width: 16),
                        Expanded(child: phoneInput),
                      ],
                    );
                  } else {
                    return Column(
                      children: [
                        emailInput,
                        const SizedBox(height: 14),
                        phoneInput,
                      ],
                    );
                  }
                },
              ),
              const SizedBox(height: 20),

              // Save Security Preferences Button
              SizedBox(
                width: _isMobileLayout ? double.infinity : null,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF195BAC),
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 22,
                      vertical: 14,
                    ),
                  ),
                  onPressed: () => _saveRecoveryPreferences(
                    _recoveryEmailAddressController.text,
                    _recoveryPhoneNumberController.text,
                  ),
                  child: const Text(
                    'Save Security Preferences',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),

        // ── Card 4: Manage Security Credentials ────────────────────────────
        _buildAccountsSectionCard(
          isDark: isDark,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_isMobileLayout) ...[
                Text(
                  'Security Credentials',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: isDark ? Colors.white : const Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Manage security credentials for your primary mailbox.',
                  style: TextStyle(
                    fontSize: 12,
                    color: isDark ? Colors.white60 : const Color(0xFF64748B),
                  ),
                ),
                const SizedBox(height: 14),
              ] else ...[
                Text(
                  'Manage security credentials for your primary mailbox.',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: isDark ? Colors.white : const Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 18),
              ],
              _buildSecurityToggleRow(
                title: 'Send Security Alerts on New Logins',
                value: _sendSecurityAlertsOnLogin,
                onChanged: (v) =>
                    setState(() => _sendSecurityAlertsOnLogin = v),
                isDark: isDark,
              ),
              _buildSecurityToggleRow(
                title:
                    'Require Password Re-authentication for Sensitive Actions',
                value: _requireReauthForSensitive,
                onChanged: (v) =>
                    setState(() => _requireReauthForSensitive = v),
                isDark: isDark,
              ),
              _buildSecurityToggleRow(
                title: 'Log Login IP & Location History',
                value: _logLoginHistory,
                onChanged: (v) => setState(() => _logLoginHistory = v),
                isDark: isDark,
              ),
              Divider(
                color: isDark ? Colors.white10 : const Color(0xFFF1F5F9),
                height: 32,
              ),
              Text(
                'Auto Sign-Out Idle Session Timeout',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: isDark ? Colors.white70 : const Color(0xFF64748B),
                ),
              ),
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF0F172A)
                      : const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
                    width: 1,
                  ),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value:
                        const [
                          '15 minutes',
                          '30 minutes',
                          '1 hour',
                          '4 hours',
                          '8 hours',
                          'Never',
                        ].contains(_sessionTimeout)
                        ? _sessionTimeout
                        : '30 minutes',
                    isExpanded: true,
                    dropdownColor: isDark
                        ? const Color(0xFF1E293B)
                        : Colors.white,
                    icon: const Icon(
                      Icons.keyboard_arrow_down_rounded,
                      color: Colors.grey,
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: '15 minutes',
                        child: Text('15 minutes'),
                      ),
                      DropdownMenuItem(
                        value: '30 minutes',
                        child: Text('30 minutes'),
                      ),
                      DropdownMenuItem(value: '1 hour', child: Text('1 hour')),
                      DropdownMenuItem(
                        value: '4 hours',
                        child: Text('4 hours'),
                      ),
                      DropdownMenuItem(
                        value: '8 hours',
                        child: Text('8 hours'),
                      ),
                      DropdownMenuItem(value: 'Never', child: Text('Never')),
                    ],
                    onChanged: (v) {
                      if (v != null) {
                        setState(() => _sessionTimeout = v);
                      }
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildAccountsSectionCard({
    required Widget child,
    required bool isDark,
  }) {
    final bool isMobileOS =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS);
    final isMobile = isMobileOS || MediaQuery.of(context).size.width < 600;
    return Container(
      width: double.infinity,
      margin: EdgeInsets.only(bottom: isMobile ? 12 : 12),
      padding: EdgeInsets.all(isMobile ? 14 : 16),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: BorderRadius.circular(isMobile ? 14 : 16),
        border: Border.all(
          color: isDark ? Colors.white10 : const Color(0xFFE5E7EB),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.03),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: child,
    );
  }

  String _formatActivityTimestamp(String timestamp) {
    if (timestamp.isEmpty) return '';
    try {
      final dt = DateTime.tryParse(timestamp);
      if (dt == null) return timestamp;
      final local = dt.toLocal();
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
      final month = months[local.month - 1];
      final day = local.day;
      final year = local.year;
      final hour = local.hour.toString().padLeft(2, '0');
      final minute = local.minute.toString().padLeft(2, '0');
      return '$month $day, $year $hour:$minute';
    } catch (_) {
      return timestamp;
    }
  }

  // ── Account Info Metric Tile Helper ───────────────────────────────────────
  Widget _buildAccountInfoTile({
    required String label,
    required String value,
    Color? valueColor,
    required bool isDark,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F172A) : Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
          width: 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: Color(0xFF64748B),
              letterSpacing: 0.4,
            ),
            overflow: TextOverflow.ellipsis,
            maxLines: 1,
          ),
          const SizedBox(height: 3),
          Text(
            value,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color:
                  valueColor ??
                  (isDark ? Colors.white : const Color(0xFF0F172A)),
            ),
            overflow: TextOverflow.ellipsis,
            maxLines: 1,
          ),
        ],
      ),
    );
  }

  // ── Verification Badge Helper ─────────────────────────────────────────────
  Widget _buildVerificationBadge(
    bool isVerified, {
    String verifiedLabel = 'Verified',
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        color: isVerified ? const Color(0xFFDCFCE7) : const Color(0xFFFEF3C7),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        isVerified ? verifiedLabel : 'Unverified',
        style: TextStyle(
          color: isVerified ? const Color(0xFF15803D) : const Color(0xFFD97706),
          fontWeight: FontWeight.bold,
          fontSize: 11,
        ),
      ),
    );
  }

  Widget _buildVerifyContactButton({
    required bool isLoading,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: isLoading ? null : onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        decoration: BoxDecoration(
          color: const Color(0xFF4F46E5),
          borderRadius: BorderRadius.circular(6),
        ),
        child: isLoading
            ? const SizedBox(
                width: 12,
                height: 12,
                child: CircularProgressIndicator(
                  strokeWidth: 1.8,
                  color: Colors.white,
                ),
              )
            : const Text(
                'Verify',
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                  fontSize: 11,
                ),
              ),
      ),
    );
  }

  String _maskRecoveryContact(String contact, String type) {
    if (type == 'email') {
      final parts = contact.split('@');
      if (parts.length == 2 && parts[0].length >= 2) {
        final local = parts[0];
        final stars = '*' * (local.length - 2).clamp(3, 10);
        return '${local[0]}$stars${local[local.length - 1]}@${parts[1]}';
      }
      return contact;
    }
    if (contact.length >= 4) {
      return '${contact.substring(0, 2)}${'*' * (contact.length - 4)}${contact.substring(contact.length - 2)}';
    }
    return contact;
  }

  Future<void> _startRecoveryVerification({
    required String type,
    required TextEditingController controller,
    required bool isDark,
  }) async {
    final isEmail = type == 'email';
    var contact = controller.text.trim();
    if (isEmail) {
      contact = contact.toLowerCase();
      if (contact.isEmpty ||
          !RegExp(r'^[^@\s]+@bnxmail\.com$').hasMatch(contact)) {
        _showSnackBar('Please enter a valid @bnxmail.com recovery email.');
        return;
      }
    } else {
      contact = contact
          .replaceAll(RegExp(r'^\+91'), '')
          .replaceAll(RegExp(r'\D'), '');
      if (!RegExp(r'^\d{10}$').hasMatch(contact)) {
        _showSnackBar('Please enter a valid 10-digit recovery phone number.');
        return;
      }
    }

    setState(() {
      if (isEmail) {
        _isSendingRecoveryEmailOtp = true;
      } else {
        _isSendingRecoveryPhoneOtp = true;
      }
    });

    try {
      await UserRepository.sendRecoveryOtp(type: type, contact: contact);
      if (!mounted) return;
      final masked = _maskRecoveryContact(contact, type);
      _showSnackBar('Verification code sent to $masked');
      _showRecoveryOtpDialog(
        type: type,
        contact: contact,
        maskedContact: masked,
        isDark: isDark,
      );
    } catch (e) {
      if (mounted) {
        final msg = e
            .toString()
            .replaceFirst(RegExp(r'^ApiException\s*(\(\d+\))?:?\s*'), '')
            .trim();
        _showSnackBar('Failed to send verification code: $msg');
      }
    } finally {
      if (mounted) {
        setState(() {
          if (isEmail) {
            _isSendingRecoveryEmailOtp = false;
          } else {
            _isSendingRecoveryPhoneOtp = false;
          }
        });
      }
    }
  }

  void _showRecoveryOtpDialog({
    required String type,
    required String contact,
    required String maskedContact,
    required bool isDark,
  }) {
    final isEmail = type == 'email';
    final controllers = List.generate(6, (_) => TextEditingController());
    final focusNodes = List.generate(6, (_) => FocusNode());
    bool isVerifying = false;
    bool isResending = false;
    int resendSeconds = 59;
    String? errorMessage;
    Timer? countdownTimer;

    void startTimer(StateSetter setDialogState, bool Function() isDialogOpen) {
      countdownTimer?.cancel();
      resendSeconds = 59;
      countdownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
        if (!isDialogOpen()) {
          t.cancel();
          return;
        }
        if (resendSeconds <= 1) {
          t.cancel();
          setDialogState(() => resendSeconds = 0);
        } else {
          setDialogState(() => resendSeconds--);
        }
      });
    }

    bool dialogOpen = true;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            if (countdownTimer == null) {
              startTimer(setDialogState, () => dialogOpen && ctx.mounted);
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (dialogOpen && focusNodes[0].canRequestFocus) {
                  focusNodes[0].requestFocus();
                }
              });
            }

            Future<void> submitCode() async {
              final code = controllers.map((c) => c.text.trim()).join();
              if (code.length != 6) {
                setDialogState(
                  () => errorMessage = 'Please enter all 6 digits.',
                );
                return;
              }
              setDialogState(() {
                isVerifying = true;
                errorMessage = null;
              });
              try {
                await UserRepository.verifyRecoveryOtp(
                  type: type,
                  contact: contact,
                  otp: code,
                );
                final updated = await UserRepository.getRecovery();
                if (mounted) {
                  setState(() {
                    if (isEmail) {
                      _isRecoveryEmailVerified =
                          updated?['isRecoveryEmailVerified'] as bool? ?? true;
                      _recoveryEmailAddressController.text = contact;
                      _recoveryEmailController.text = contact;
                    } else {
                      _isRecoveryPhoneVerified =
                          updated?['isRecoveryPhoneVerified'] as bool? ?? true;
                      _recoveryPhoneNumberController.text = contact;
                      _backupPhoneController.text = contact;
                    }
                  });
                }
                dialogOpen = false;
                countdownTimer?.cancel();
                if (dialogCtx.mounted) Navigator.of(dialogCtx).pop();
                if (mounted) {
                  _showSnackBar(
                    '${isEmail ? 'Recovery Email' : 'Recovery Phone'} ($maskedContact) Verified Successfully! ✓',
                  );
                }
              } catch (e) {
                setDialogState(() {
                  isVerifying = false;
                  errorMessage = e
                      .toString()
                      .replaceFirst(
                        RegExp(r'^ApiException\s*(\(\d+\))?:?\s*'),
                        '',
                      )
                      .trim();
                });
              }
            }

            return Dialog(
              backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
              insetPadding: const EdgeInsets.symmetric(
                horizontal: 20,
                vertical: 24,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(
                            Icons.lock_outline_rounded,
                            color: Color(0xFF4F46E5),
                            size: 20,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'OTP Verification',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                                color: isDark
                                    ? Colors.white
                                    : const Color(0xFF0F172A),
                              ),
                            ),
                          ),
                          IconButton(
                            icon: Icon(
                              Icons.close_rounded,
                              size: 20,
                              color: isDark
                                  ? Colors.white54
                                  : const Color(0xFF64748B),
                            ),
                            onPressed: () {
                              dialogOpen = false;
                              countdownTimer?.cancel();
                              Navigator.of(dialogCtx).pop();
                            },
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      RichText(
                        text: TextSpan(
                          style: TextStyle(
                            fontSize: 13,
                            color: isDark
                                ? Colors.white70
                                : const Color(0xFF475569),
                          ),
                          children: [
                            const TextSpan(
                              text:
                                  'Enter the 6-digit verification code sent to ',
                            ),
                            TextSpan(
                              text: maskedContact,
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                color: isDark
                                    ? Colors.white
                                    : const Color(0xFF0F172A),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 20),
                      Row(
                        children: List.generate(6, (idx) {
                          return Expanded(
                            child: Padding(
                              padding: EdgeInsets.only(
                                left: idx == 0 ? 0 : 4,
                                right: idx == 5 ? 0 : 4,
                              ),
                              child: SizedBox(
                                height: 50,
                                child: TextField(
                                  controller: controllers[idx],
                                  focusNode: focusNodes[idx],
                                  textAlign: TextAlign.center,
                                  keyboardType: TextInputType.number,
                                  maxLength: 1,
                                  inputFormatters: [
                                    FilteringTextInputFormatter.digitsOnly,
                                  ],
                                  style: TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.bold,
                                    color: isDark
                                        ? Colors.white
                                        : const Color(0xFF0F172A),
                                  ),
                                  decoration: InputDecoration(
                                    counterText: '',
                                    filled: true,
                                    fillColor: isDark
                                        ? const Color(0xFF0F172A)
                                        : const Color(0xFFF1F5F9),
                                    contentPadding: EdgeInsets.zero,
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(12),
                                      borderSide: BorderSide(
                                        color: isDark
                                            ? Colors.white12
                                            : const Color(0xFFE2E8F0),
                                      ),
                                    ),
                                    enabledBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(12),
                                      borderSide: BorderSide(
                                        color: isDark
                                            ? Colors.white12
                                            : const Color(0xFFE2E8F0),
                                      ),
                                    ),
                                    focusedBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(12),
                                      borderSide: const BorderSide(
                                        color: Color(0xFF4F46E5),
                                        width: 1.5,
                                      ),
                                    ),
                                  ),
                                  onChanged: (val) {
                                    if (errorMessage != null) {
                                      setDialogState(() => errorMessage = null);
                                    }
                                    if (val.isNotEmpty && idx < 5) {
                                      focusNodes[idx + 1].requestFocus();
                                    } else if (val.isEmpty && idx > 0) {
                                      focusNodes[idx - 1].requestFocus();
                                    }
                                  },
                                ),
                              ),
                            ),
                          );
                        }),
                      ),
                      if (errorMessage != null && errorMessage!.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        Text(
                          errorMessage!,
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: Color(0xFFDC2626),
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                      const SizedBox(height: 22),
                      SizedBox(
                        width: double.infinity,
                        height: 46,
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF4F46E5),
                            foregroundColor: Colors.white,
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          onPressed: isVerifying ? null : submitCode,
                          child: isVerifying
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Text(
                                  'Verify Code',
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      SizedBox(
                        width: double.infinity,
                        child: Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 12,
                          runSpacing: 8,
                          children: [
                            resendSeconds > 0
                                ? Text(
                                    'Resend code in ${resendSeconds}s',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: isDark
                                          ? Colors.white54
                                          : const Color(0xFF64748B),
                                    ),
                                  )
                                : GestureDetector(
                                    onTap: isResending
                                        ? null
                                        : () async {
                                            setDialogState(
                                              () => isResending = true,
                                            );
                                            try {
                                              await UserRepository.sendRecoveryOtp(
                                                type: type,
                                                contact: contact,
                                              );
                                              if (ctx.mounted) {
                                                startTimer(
                                                  setDialogState,
                                                  () =>
                                                      dialogOpen && ctx.mounted,
                                                );
                                                setDialogState(
                                                  () => isResending = false,
                                                );
                                              }
                                            } catch (_) {
                                              if (ctx.mounted) {
                                                setDialogState(
                                                  () => isResending = false,
                                                );
                                              }
                                            }
                                          },
                                    child: Text(
                                      isResending
                                          ? 'Sending...'
                                          : 'Resend code',
                                      style: const TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                        color: Color(0xFF4F46E5),
                                      ),
                                    ),
                                  ),
                            GestureDetector(
                              onTap: () {
                                dialogOpen = false;
                                countdownTimer?.cancel();
                                Navigator.of(dialogCtx).pop();
                              },
                              child: Text(
                                'Change Contact Details',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w500,
                                  color: isDark
                                      ? Colors.white70
                                      : const Color(0xFF334155),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    ).then((_) {
      dialogOpen = false;
      countdownTimer?.cancel();
      for (final c in controllers) {
        c.dispose();
      }
      for (final f in focusNodes) {
        f.dispose();
      }
    });
  }

  // ── Security Toggle Row Helper ────────────────────────────────────────────
  Widget _buildSecurityToggleRow({
    required String title,
    required bool value,
    required ValueChanged<bool> onChanged,
    required bool isDark,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white : const Color(0xFF1E293B),
              ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            height: 30,
            child: Transform.scale(
              scale: 0.82,
              alignment: Alignment.centerRight,
              child: Switch.adaptive(
                value: value,
                activeTrackColor: const Color(0xFF195BAC),
                activeThumbColor: Colors.white,
                onChanged: onChanged,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── Modal Dialog: Add Other Email Account ─────────────────────────────────
  void _showAddOtherEmailAccountDialog(BuildContext context, bool isDark) {
    final emailCtrl = TextEditingController();
    final nameCtrl = TextEditingController();
    String selectedProtocol = 'IMAP / SMTP';

    showDialog(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return Dialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
              ),
              backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
              insetPadding: const EdgeInsets.symmetric(
                horizontal: 20,
                vertical: 24,
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: Padding(
                  padding: const EdgeInsets.all(24.0),
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Add Other Email Account',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                                color: isDark
                                    ? Colors.white
                                    : const Color(0xFF0F172A),
                              ),
                            ),
                            InkWell(
                              onTap: () => Navigator.pop(dialogCtx),
                              borderRadius: BorderRadius.circular(20),
                              child: const Padding(
                                padding: EdgeInsets.all(4.0),
                                child: Icon(
                                  Icons.close_rounded,
                                  color: Colors.grey,
                                  size: 22,
                                ),
                              ),
                            ),
                          ],
                        ),
                        Divider(
                          height: 24,
                          color: isDark
                              ? Colors.white10
                              : const Color(0xFFF1F5F9),
                        ),
                        Text(
                          'Email Address',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: isDark
                                ? Colors.white70
                                : const Color(0xFF475569),
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: emailCtrl,
                          style: TextStyle(
                            fontSize: 14,
                            color: isDark
                                ? Colors.white
                                : const Color(0xFF0F172A),
                          ),
                          decoration: InputDecoration(
                            hintText: 'user@example.com',
                            hintStyle: const TextStyle(
                              color: Color(0xFF94A3B8),
                              fontSize: 14,
                            ),
                            filled: true,
                            fillColor: isDark
                                ? const Color(0xFF0F172A)
                                : const Color(0xFFF8FAFC),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 14,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: BorderSide(
                                color: isDark
                                    ? Colors.white12
                                    : const Color(0xFFE2E8F0),
                              ),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: BorderSide(
                                color: isDark
                                    ? Colors.white12
                                    : const Color(0xFFE2E8F0),
                              ),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: const BorderSide(
                                color: Color(0xFF195BAC),
                                width: 1.5,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          'Account Display Name',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: isDark
                                ? Colors.white70
                                : const Color(0xFF475569),
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: nameCtrl,
                          style: TextStyle(
                            fontSize: 14,
                            color: isDark
                                ? Colors.white
                                : const Color(0xFF0F172A),
                          ),
                          decoration: InputDecoration(
                            hintText: 'Work / Personal Email',
                            hintStyle: const TextStyle(
                              color: Color(0xFF94A3B8),
                              fontSize: 14,
                            ),
                            filled: true,
                            fillColor: isDark
                                ? const Color(0xFF0F172A)
                                : const Color(0xFFF8FAFC),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 14,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: BorderSide(
                                color: isDark
                                    ? Colors.white12
                                    : const Color(0xFFE2E8F0),
                              ),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: BorderSide(
                                color: isDark
                                    ? Colors.white12
                                    : const Color(0xFFE2E8F0),
                              ),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: const BorderSide(
                                color: Color(0xFF195BAC),
                                width: 1.5,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          'Account Protocol',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: isDark
                                ? Colors.white70
                                : const Color(0xFF475569),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: isDark
                                ? const Color(0xFF0F172A)
                                : const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: isDark
                                  ? Colors.white12
                                  : const Color(0xFFE2E8F0),
                              width: 1,
                            ),
                          ),
                          child: DropdownButtonHideUnderline(
                            child: DropdownButton<String>(
                              value: selectedProtocol,
                              isExpanded: true,
                              dropdownColor: isDark
                                  ? const Color(0xFF1E293B)
                                  : Colors.white,
                              icon: const Icon(
                                Icons.keyboard_arrow_down_rounded,
                                color: Colors.grey,
                              ),
                              items: const [
                                DropdownMenuItem(
                                  value: 'IMAP / SMTP',
                                  child: Text('IMAP / SMTP'),
                                ),
                                DropdownMenuItem(
                                  value: 'POP3 / SMTP',
                                  child: Text('POP3 / SMTP'),
                                ),
                                DropdownMenuItem(
                                  value: 'Microsoft Exchange',
                                  child: Text('Microsoft Exchange'),
                                ),
                              ],
                              onChanged: (v) {
                                if (v != null) {
                                  setDialogState(() => selectedProtocol = v);
                                }
                              },
                            ),
                          ),
                        ),
                        const SizedBox(height: 24),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                side: const BorderSide(
                                  color: Color(0xFFCBD5E1),
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 20,
                                  vertical: 10,
                                ),
                              ),
                              onPressed: () => Navigator.pop(dialogCtx),
                              child: Text(
                                'Cancel',
                                style: TextStyle(
                                  color: isDark
                                      ? Colors.white
                                      : const Color(0xFF0F172A),
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13.5,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF195BAC),
                                foregroundColor: Colors.white,
                                elevation: 0,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 22,
                                  vertical: 10,
                                ),
                              ),
                              onPressed: () {
                                final email = emailCtrl.text.trim();
                                if (email.isNotEmpty) {
                                  setState(() {
                                    _extraLinkedAccounts.add({
                                      'email': email,
                                      'name': nameCtrl.text.trim(),
                                      'protocol': selectedProtocol,
                                    });
                                  });
                                  Navigator.pop(dialogCtx);
                                  _showSnackBar(
                                    'Account $email added successfully',
                                  );
                                } else {
                                  _showSnackBar(
                                    'Please enter an email address',
                                    isError: true,
                                  );
                                }
                              },
                              child: const Text(
                                'Add Account',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _saveRecoveryPreferences(
    String rawEmail,
    String rawPhone,
  ) async {
    final recEmail = rawEmail.trim().toLowerCase();
    final recPhone = rawPhone.trim();
    if (recEmail.isEmpty && recPhone.isEmpty) {
      if (mounted) {
        _showSnackBar(
          'Please enter a recovery email or 10-digit phone number.',
        );
      }
      return;
    }
    if (recEmail.isNotEmpty &&
        !RegExp(r'^[^@\s]+@bnxmail\.com$').hasMatch(recEmail)) {
      if (mounted) {
        _showSnackBar('Recovery email must end with @bnxmail.com.');
      }
      return;
    }
    if (recPhone.isNotEmpty && !RegExp(r'^\d{10}$').hasMatch(recPhone)) {
      if (mounted) {
        _showSnackBar('Recovery phone number must be exactly 10 digits.');
      }
      return;
    }
    try {
      await UserRepository.updateRecovery(recEmail, recPhone);
      _recoveryEmailController.text = recEmail;
      _recoveryEmailAddressController.text = recEmail;
      _backupPhoneController.text = recPhone;
      _recoveryPhoneNumberController.text = recPhone;
      final updated = await UserRepository.getRecovery();
      if (mounted && updated != null) {
        setState(() {
          _isRecoveryEmailVerified = updated['isRecoveryEmailVerified'] == true;
          _isRecoveryPhoneVerified = updated['isRecoveryPhoneVerified'] == true;
        });
      }
      if (mounted) {
        _showSnackBar('Recovery details saved successfully!');
      }
    } catch (_) {
      if (mounted) {
        _showSnackBar('Failed to save recovery details.');
      }
    }
  }

  // ── Modal Dialog: 2FA Setup & Verification ─────────────────────────────
  void _show2FASetupDialog(
    BuildContext context,
    bool isDark,
    TwoFactorSetupData data,
  ) {
    final controllers = List.generate(6, (_) => TextEditingController());
    final focusNodes = List.generate(6, (_) => FocusNode());
    bool isVerifying = false;
    String? errorMessage;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return Dialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
              ),
              backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
              insetPadding: const EdgeInsets.symmetric(
                horizontal: 20,
                vertical: 24,
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: Padding(
                  padding: const EdgeInsets.all(24.0),
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(
                              Icons.security_rounded,
                              color: Color(0xFF155EEF),
                              size: 24,
                            ),
                            const SizedBox(width: 10),
                            Text(
                              'Set Up 2-Factor Auth',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                                color: isDark
                                    ? Colors.white
                                    : const Color(0xFF0F172A),
                              ),
                            ),
                            const Spacer(),
                            InkWell(
                              onTap: () => Navigator.pop(dialogCtx),
                              borderRadius: BorderRadius.circular(20),
                              child: const Padding(
                                padding: EdgeInsets.all(4.0),
                                child: Icon(
                                  Icons.close_rounded,
                                  color: Colors.grey,
                                  size: 22,
                                ),
                              ),
                            ),
                          ],
                        ),
                        Divider(
                          height: 24,
                          color: isDark
                              ? Colors.white10
                              : const Color(0xFFF1F5F9),
                        ),
                        Text(
                          'Add your Bnx Mail account to an authenticator app (such as Google Authenticator, Authy, or 1Password) using the secret key below:',
                          style: TextStyle(
                            fontSize: 13.5,
                            color: isDark
                                ? Colors.white70
                                : const Color(0xFF475569),
                          ),
                        ),
                        const SizedBox(height: 14),

                        // Secret Key Box
                        if (data.secret != null && data.secret!.isNotEmpty) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: isDark
                                  ? const Color(0xFF0F172A)
                                  : const Color(0xFFF1F5F9),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: isDark
                                    ? Colors.white12
                                    : const Color(0xFFCBD5E1),
                              ),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: SelectableText(
                                    data.secret!,
                                    style: const TextStyle(
                                      fontFamily: 'monospace',
                                      fontSize: 14,
                                      fontWeight: FontWeight.bold,
                                      letterSpacing: 1.2,
                                    ),
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(
                                    Icons.copy_rounded,
                                    size: 18,
                                    color: Color(0xFF155EEF),
                                  ),
                                  tooltip: 'Copy Key',
                                  onPressed: () {
                                    Clipboard.setData(
                                      ClipboardData(text: data.secret!),
                                    );
                                    _showSnackBar(
                                      'Secret key copied to clipboard',
                                    );
                                  },
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 18),
                        ],

                        Text(
                          'Enter the 6-digit verification code from your authenticator app:',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: isDark
                                ? Colors.white70
                                : const Color(0xFF1E293B),
                          ),
                        ),
                        const SizedBox(height: 14),

                        // 6-digit OTP Input Boxes
                        Center(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: List.generate(6, (i) {
                                return Container(
                                  width: 48,
                                  height: 56,
                                  margin: EdgeInsets.only(
                                    right: i < 5 ? 10 : 0,
                                  ),
                                  decoration: BoxDecoration(
                                    color: isDark
                                        ? const Color(0xFF0F172A)
                                        : const Color(0xFFF8FAFC),
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                      color: focusNodes[i].hasFocus
                                          ? const Color(0xFF155EEF)
                                          : (isDark
                                                ? Colors.white12
                                                : const Color(0xFFE2E8F0)),
                                      width: focusNodes[i].hasFocus ? 2.0 : 1.2,
                                    ),
                                  ),
                                  child: Center(
                                    child: TextField(
                                      controller: controllers[i],
                                      focusNode: focusNodes[i],
                                      keyboardType: TextInputType.number,
                                      textAlign: TextAlign.center,
                                      maxLength: 1,
                                      style: TextStyle(
                                        fontSize: 22,
                                        fontWeight: FontWeight.bold,
                                        color: isDark
                                            ? Colors.white
                                            : const Color(0xFF0F172A),
                                      ),
                                      inputFormatters: [
                                        FilteringTextInputFormatter.digitsOnly,
                                      ],
                                      decoration: const InputDecoration(
                                        counterText: '',
                                        border: InputBorder.none,
                                        isDense: true,
                                        contentPadding: EdgeInsets.zero,
                                      ),
                                      onChanged: (val) {
                                        if (val.isNotEmpty && i < 5) {
                                          focusNodes[i + 1].requestFocus();
                                        } else if (val.isEmpty && i > 0) {
                                          focusNodes[i - 1].requestFocus();
                                        }
                                        setDialogState(() {
                                          errorMessage = null;
                                        });
                                      },
                                    ),
                                  ),
                                );
                              }),
                            ),
                          ),
                        ),

                        if (errorMessage != null) ...[
                          const SizedBox(height: 12),
                          Text(
                            errorMessage!,
                            style: const TextStyle(
                              color: Colors.red,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],

                        const SizedBox(height: 24),

                        // Verify & Enable Button
                        SizedBox(
                          width: double.infinity,
                          height: 48,
                          child: ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF155EEF),
                              foregroundColor: Colors.white,
                              elevation: 0,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(24),
                              ),
                            ),
                            onPressed: isVerifying
                                ? null
                                : () async {
                                    final code = controllers
                                        .map((c) => c.text)
                                        .join();
                                    if (code.length < 6) {
                                      setDialogState(() {
                                        errorMessage =
                                            'Please enter the full 6-digit code';
                                      });
                                      return;
                                    }
                                    setDialogState(() {
                                      isVerifying = true;
                                      errorMessage = null;
                                    });

                                    final res = await ref
                                        .read(settingsProvider.notifier)
                                        .verify2FA(code);
                                    if (res.success) {
                                      if (dialogCtx.mounted) {
                                        Navigator.pop(dialogCtx);
                                      }
                                      setState(() => _enable2FA = true);
                                      _showSnackBar(
                                        'Two-factor authentication verified and enabled!',
                                      );
                                    } else {
                                      setDialogState(() {
                                        isVerifying = false;
                                        errorMessage =
                                            res.message ??
                                            'Verification failed. Please check the code.';
                                      });
                                    }
                                  },
                            child: isVerifying
                                ? const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Text(
                                    'Verify & Enable',
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    ).then((_) {
      for (final c in controllers) {
        c.dispose();
      }
      for (final f in focusNodes) {
        f.dispose();
      }
    });
  }

  // ── 2. General & Composing Tab ────────────────────────────────────────────
  Widget _buildGeneralComposingTab(bool isDark) {
    final isMobile =
        MediaQuery.of(context).size.width < 600 ||
        defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
    const undoOptions = [
      'Disabled (Send instantly)',
      '5 seconds',
      '10 seconds',
      '20 seconds',
      '30 seconds',
    ];
    final currentUndoValue = undoOptions.firstWhere(
      (opt) => opt.toLowerCase() == _undoSendDelay.toLowerCase(),
      orElse: () => undoOptions.first,
    );

    return _buildAccountsSectionCard(
      isDark: isDark,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Title ──────────────────────────────────────────────────────────
          Text(
            'General & Composing',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: isDark ? Colors.white : const Color(0xFF0F172A),
            ),
          ),
          const SizedBox(height: 10),

          // ── 4 Writing & Spell Check Toggles ────────────────────────────────
          _buildSecurityToggleRow(
            title: 'Enable Spelling Check',
            value: _enableSpellingCheck,
            onChanged: (v) async {
              setState(() => _enableSpellingCheck = v);
              await ref
                  .read(settingsProvider.notifier)
                  .updateComposing(
                    spellingCheckEnabled: v,
                    grammarCheckEnabled: _enableGrammarCheck,
                    autoCorrectEnabled: _enableAutoCorrect,
                    smartComposeEnabled: _enableWritingSuggestions,
                  );
            },
            isDark: isDark,
          ),
          _buildSecurityToggleRow(
            title: 'Enable Grammar Check',
            value: _enableGrammarCheck,
            onChanged: (v) async {
              setState(() => _enableGrammarCheck = v);
              await ref
                  .read(settingsProvider.notifier)
                  .updateComposing(
                    spellingCheckEnabled: _enableSpellingCheck,
                    grammarCheckEnabled: v,
                    autoCorrectEnabled: _enableAutoCorrect,
                    smartComposeEnabled: _enableWritingSuggestions,
                  );
            },
            isDark: isDark,
          ),
          _buildSecurityToggleRow(
            title: 'Enable Auto-correct',
            value: _enableAutoCorrect,
            onChanged: (v) async {
              setState(() => _enableAutoCorrect = v);
              await ref
                  .read(settingsProvider.notifier)
                  .updateComposing(
                    spellingCheckEnabled: _enableSpellingCheck,
                    grammarCheckEnabled: _enableGrammarCheck,
                    autoCorrectEnabled: v,
                    smartComposeEnabled: _enableWritingSuggestions,
                  );
            },
            isDark: isDark,
          ),
          _buildSecurityToggleRow(
            title: 'Enable Writing Suggestions (Smart Compose)',
            value: _enableWritingSuggestions,
            onChanged: (v) async {
              setState(() => _enableWritingSuggestions = v);
              await ref
                  .read(settingsProvider.notifier)
                  .updateComposing(
                    spellingCheckEnabled: _enableSpellingCheck,
                    grammarCheckEnabled: _enableGrammarCheck,
                    autoCorrectEnabled: _enableAutoCorrect,
                    smartComposeEnabled: v,
                  );
            },
            isDark: isDark,
          ),
          Divider(
            color: isDark ? Colors.white10 : const Color(0xFFF1F5F9),
            height: 36,
          ),

          // ── Mail View & Notifications ──────────────────────────────────────
          const Text(
            'MAIL VIEW & NOTIFICATIONS',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: Color(0xFF64748B),
              letterSpacing: 0.5,
            ),
          ),
          const SizedBox(height: 12),
          _buildSecurityToggleRow(
            title: 'Desktop Notifications for New Emails',
            value: _desktopNotifications,
            onChanged: (v) => setState(() => _desktopNotifications = v),
            isDark: isDark,
          ),
          _buildSecurityToggleRow(
            title: 'Conversation View (Group emails by thread)',
            value: _conversationView,
            onChanged: (v) => setState(() => _conversationView = v),
            isDark: isDark,
          ),
          const SizedBox(height: 14),

          // ── Undo Send Delay ────────────────────────────────────────────────
          Text(
            'Undo Send Delay',
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: isDark ? Colors.white70 : const Color(0xFF1E293B),
            ),
          ),
          const SizedBox(height: 8),
          _buildDropdownContainer(
            isDark: isDark,
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: currentUndoValue,
                isExpanded: true,
                dropdownColor: isDark ? const Color(0xFF1E293B) : Colors.white,
                icon: const Icon(
                  Icons.keyboard_arrow_down_rounded,
                  color: Colors.grey,
                ),
                items: undoOptions
                    .map(
                      (opt) => DropdownMenuItem(value: opt, child: Text(opt)),
                    )
                    .toList(),
                onChanged: (v) {
                  if (v != null) {
                    setState(() => _undoSendDelay = v);
                    final seconds = _parseUndoDelay(v);
                    ref.read(settingsProvider.notifier).updateGeneralSettings({
                      'undoSendDelay': seconds,
                    });
                  }
                },
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Grace period to cancel or undo sent emails.',
            style: TextStyle(
              fontSize: 12.5,
              color: isDark ? Colors.white38 : const Color(0xFF94A3B8),
            ),
          ),
          Divider(
            color: isDark ? Colors.white10 : const Color(0xFFF1F5F9),
            height: 36,
          ),

          // ── Default Reply Behaviour ────────────────────────────────────────
          Text(
            'Default Reply Behaviour',
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: isDark ? Colors.white70 : const Color(0xFF1E293B),
            ),
          ),
          const SizedBox(height: 8),
          _buildDropdownContainer(
            isDark: isDark,
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: (ref.watch(settingsProvider).settings?.isReplyAllDefault ??
                        false)
                    ? 'Reply all'
                    : 'Reply',
                isExpanded: true,
                dropdownColor: isDark ? const Color(0xFF1E293B) : Colors.white,
                icon: const Icon(
                  Icons.keyboard_arrow_down_rounded,
                  color: Colors.grey,
                ),
                items: const [
                  DropdownMenuItem(value: 'Reply', child: Text('Reply')),
                  DropdownMenuItem(value: 'Reply all', child: Text('Reply all')),
                ],
                onChanged: (v) {
                  if (v == null) return;
                  final mode = v == 'Reply all' ? 'replyAll' : 'reply';
                  ref.read(settingsProvider.notifier).updateGeneralSettings({
                    'defaultReplyBehavior': mode,
                  });
                },
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Choose whether Reply sends only to the sender or Reply all includes all To and CC recipients.',
            style: TextStyle(
              fontSize: 12.5,
              color: isDark ? Colors.white38 : const Color(0xFF94A3B8),
            ),
          ),
          Divider(
            color: isDark ? Colors.white10 : const Color(0xFFF1F5F9),
            height: 36,
          ),

          // ── Default Text Style ─────────────────────────────────────────────
          const Text(
            'DEFAULT TEXT STYLE',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: Color(0xFF64748B),
              letterSpacing: 0.5,
            ),
          ),
          const SizedBox(height: 14),
          LayoutBuilder(
            builder: (context, constraints) {
              final fontFamilyCol = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Font Family',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: isDark ? Colors.white70 : const Color(0xFF1E293B),
                    ),
                  ),
                  const SizedBox(height: 8),
                  _buildDropdownContainer(
                    isDark: isDark,
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value:
                            const [
                              'Arial',
                              'Georgia',
                              'Tahoma',
                              'Times New Roman',
                              'Trebuchet MS',
                              'Verdana',
                              'Roboto',
                              'Courier New',
                            ].contains(_fontFamily)
                            ? _fontFamily
                            : 'Arial',
                        isExpanded: true,
                        dropdownColor: isDark
                            ? const Color(0xFF1E293B)
                            : Colors.white,
                        icon: const Icon(
                          Icons.keyboard_arrow_down_rounded,
                          color: Colors.grey,
                        ),
                        items: const [
                          DropdownMenuItem(
                            value: 'Arial',
                            child: Text('Arial'),
                          ),
                          DropdownMenuItem(
                            value: 'Georgia',
                            child: Text('Georgia'),
                          ),
                          DropdownMenuItem(
                            value: 'Tahoma',
                            child: Text('Tahoma'),
                          ),
                          DropdownMenuItem(
                            value: 'Times New Roman',
                            child: Text('Times New Roman'),
                          ),
                          DropdownMenuItem(
                            value: 'Trebuchet MS',
                            child: Text('Trebuchet MS'),
                          ),
                          DropdownMenuItem(
                            value: 'Verdana',
                            child: Text('Verdana'),
                          ),
                          DropdownMenuItem(
                            value: 'Roboto',
                            child: Text('Roboto'),
                          ),
                          DropdownMenuItem(
                            value: 'Courier New',
                            child: Text('Courier New'),
                          ),
                        ],
                        onChanged: (v) async {
                          if (v != null) {
                            final prev = _fontFamily;
                            setState(() => _fontFamily = v);
                            final res = await ref
                                .read(settingsProvider.notifier)
                                .updateTextStyle(
                                  fontFamily: v,
                                  fontSize: _fontSize,
                                  textColor: _textColor,
                                );
                            if (!res.success && mounted) {
                              setState(() => _fontFamily = prev);
                              _showSnackBar(
                                res.message ?? 'Could not save font family',
                                isError: true,
                              );
                            }
                          }
                        },
                      ),
                    ),
                  ),
                ],
              );

              final fontSizeCol = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Font Size',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: isDark ? Colors.white70 : const Color(0xFF1E293B),
                    ),
                  ),
                  const SizedBox(height: 8),
                  _buildDropdownContainer(
                    isDark: isDark,
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value:
                            const [
                              'Small',
                              'Normal',
                              'Large',
                              'Huge',
                            ].contains(_fontSize)
                            ? _fontSize
                            : 'Normal',
                        isExpanded: true,
                        dropdownColor: isDark
                            ? const Color(0xFF1E293B)
                            : Colors.white,
                        icon: const Icon(
                          Icons.keyboard_arrow_down_rounded,
                          color: Colors.grey,
                        ),
                        items: const [
                          DropdownMenuItem(
                            value: 'Small',
                            child: Text('Small'),
                          ),
                          DropdownMenuItem(
                            value: 'Normal',
                            child: Text('Normal'),
                          ),
                          DropdownMenuItem(
                            value: 'Large',
                            child: Text('Large'),
                          ),
                          DropdownMenuItem(value: 'Huge', child: Text('Huge')),
                        ],
                        onChanged: (v) async {
                          if (v != null) {
                            final prev = _fontSize;
                            setState(() => _fontSize = v);
                            final res = await ref
                                .read(settingsProvider.notifier)
                                .updateTextStyle(
                                  fontFamily: _fontFamily,
                                  fontSize: v,
                                  textColor: _textColor,
                                );
                            if (!res.success && mounted) {
                              setState(() => _fontSize = prev);
                              _showSnackBar(
                                res.message ?? 'Could not save font size',
                                isError: true,
                              );
                            }
                          }
                        },
                      ),
                    ),
                  ),
                ],
              );

              if (constraints.maxWidth >= 550) {
                return Row(
                  children: [
                    Expanded(child: fontFamilyCol),
                    const SizedBox(width: 16),
                    Expanded(child: fontSizeCol),
                  ],
                );
              } else {
                return Column(
                  children: [
                    fontFamilyCol,
                    const SizedBox(height: 14),
                    fontSizeCol,
                  ],
                );
              }
            },
          ),
          const SizedBox(height: 16),

          // Text Color Edit & Preview Row
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 10,
            children: [
              Text(
                'Text Color:',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: isDark ? Colors.white70 : const Color(0xFF1E293B),
                ),
              ),
              Semantics(
                button: true,
                label: 'Edit text color',
                child: Tooltip(
                  message: 'Change text color',
                  child: InkWell(
                    key: const Key('settings_text_color_swatch'),
                    onTap: () => _openTextColorPickerDialog(isDark),
                    borderRadius: BorderRadius.circular(6),
                    child: Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: UserSettings.parseHexColor(_textColor),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: isDark ? Colors.white38 : Colors.grey.shade400,
                          width: 1.2,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
                  ),
                  color: isDark ? const Color(0xFF0F172A) : Colors.white,
                ),
                child: Text(
                  'Sample Default Text Style Preview',
                  style: TextStyle(
                    fontFamily: UserSettings.resolveComposeFontFamily(
                      _fontFamily,
                    ),
                    fontSize: _fontSize == 'Small'
                        ? 11.5
                        : _fontSize == 'Large'
                        ? 15
                        : _fontSize == 'Huge'
                        ? 17
                        : 13,
                    color: UserSettings.isDefaultBlackHex(_textColor)
                        ? (isDark ? Colors.white : Colors.black87)
                        : UserSettings.parseHexColor(
                            _textColor,
                            fallback: isDark ? Colors.white : Colors.black87,
                          ),
                  ),
                ),
              ),
            ],
          ),
          Divider(
            color: isDark ? Colors.white10 : const Color(0xFFF1F5F9),
            height: 36,
          ),

          // ── Email Signatures ───────────────────────────────────────────────
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              const Text(
                'EMAIL SIGNATURES',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF64748B),
                  letterSpacing: 0.5,
                ),
              ),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  side: const BorderSide(color: Color(0xFF195BAC), width: 1.2),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 6,
                  ),
                ),
                onPressed: _onAddSignature,
                child: const Text(
                  '+ Add Signature',
                  style: TextStyle(
                    color: Color(0xFF195BAC),
                    fontWeight: FontWeight.w600,
                    fontSize: 12.5,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // If no signatures created
          if (_signatureItems.isEmpty) ...[
            Text(
              'No signatures created. Click \'+ Add Signature\' to create one.',
              style: TextStyle(
                fontSize: 13.5,
                fontStyle: FontStyle.italic,
                color: isDark ? Colors.white54 : const Color(0xFF64748B),
              ),
            ),
          ] else ...[
            // Signature Pills
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: List.generate(_signatureItems.length, (index) {
                final isSelected = index == _selectedSignatureIndex;
                final sig = _signatureItems[index];
                return InkWell(
                  onTap: () {
                    setState(() {
                      // Save current edits into currently selected signature before switching
                      if (_selectedSignatureIndex >= 0 &&
                          _selectedSignatureIndex < _signatureItems.length) {
                        _signatureItems[_selectedSignatureIndex]['content'] =
                            _signatureContentController.text.isEmpty
                            ? ''
                            : _signatureContentController.toHtml();
                        if (_signatureNameController.text.trim().isNotEmpty) {
                          _signatureItems[_selectedSignatureIndex]['name'] =
                              _signatureNameController.text.trim();
                        }
                      }
                      _selectedSignatureIndex = index;
                      _signatureNameController.text =
                          sig['name']?.toString() ?? 'New Signature';
                      _signatureContentController.loadFromHtml(
                        sig['content']?.toString() ?? '',
                      );
                    });
                  },
                  borderRadius: BorderRadius.circular(20),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: isSelected
                            ? const Color(0xFF195BAC)
                            : (isDark
                                  ? Colors.white24
                                  : const Color(0xFFE2E8F0)),
                        width: isSelected ? 1.5 : 1.0,
                      ),
                      color: isSelected
                          ? const Color(0xFFEFF6FF)
                          : (isDark ? const Color(0xFF0F172A) : Colors.white),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          sig['name'] ?? 'New Signature',
                          style: TextStyle(
                            color: isSelected
                                ? const Color(0xFF195BAC)
                                : (isDark
                                      ? Colors.white70
                                      : const Color(0xFF0F172A)),
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ),
                        ),
                        if (sig['isDefault'] == true) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFDCFCE7),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Text(
                              'Default',
                              style: TextStyle(
                                color: Color(0xFF15803D),
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                );
              }),
            ),
            const SizedBox(height: 14),

            // Signature Editor Box
            Container(
              width: double.infinity,
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF0F172A) : Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
                  width: 1,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Signature Editor Header
                  Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: isMobile ? 12 : 16,
                      vertical: 10,
                    ),
                    child: isMobile
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const Icon(
                                    Icons.edit_note_rounded,
                                    size: 22,
                                    color: Color(0xFF195BAC),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: TextField(
                                      controller: _signatureNameController,
                                      style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w700,
                                        color: isDark
                                            ? Colors.white
                                            : const Color(0xFF0F172A),
                                      ),
                                      decoration: const InputDecoration(
                                        hintText:
                                            'Signature Name (click to edit)',
                                        isDense: true,
                                        contentPadding: EdgeInsets.symmetric(
                                          vertical: 4,
                                        ),
                                        border: InputBorder.none,
                                      ),
                                      onChanged: (val) {
                                        if (_selectedSignatureIndex >= 0 &&
                                            _selectedSignatureIndex <
                                                _signatureItems.length) {
                                          _signatureItems[_selectedSignatureIndex]['name'] =
                                              val;
                                        }
                                      },
                                    ),
                                  ),
                                  InkWell(
                                    onTap: _onDeleteCurrentSignature,
                                    borderRadius: BorderRadius.circular(20),
                                    child: Padding(
                                      padding: const EdgeInsets.all(4.0),
                                      child: Icon(
                                        Icons.close_rounded,
                                        color: Colors.red.shade400,
                                        size: 20,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  ElevatedButton.icon(
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: const Color(0xFF195BAC),
                                      foregroundColor: Colors.white,
                                      elevation: 0,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 14,
                                        vertical: 6,
                                      ),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                    ),
                                    icon: const Icon(
                                      Icons.check_rounded,
                                      size: 14,
                                    ),
                                    label: const Text(
                                      'Save',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    onPressed: () =>
                                        _saveCurrentSignatureInternal(),
                                  ),
                                  const SizedBox(width: 8),
                                  InkWell(
                                    onTap: _onToggleDefaultCurrentSignature,
                                    borderRadius: BorderRadius.circular(12),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 6,
                                      ),
                                      decoration: BoxDecoration(
                                        color:
                                            (_selectedSignatureIndex >= 0 &&
                                                _selectedSignatureIndex <
                                                    _signatureItems.length &&
                                                _signatureItems[_selectedSignatureIndex]['isDefault'] ==
                                                    true)
                                            ? const Color(0xFFDCFCE7)
                                            : (isDark
                                                  ? Colors.white12
                                                  : const Color(0xFFF1F5F9)),
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Text(
                                        (_selectedSignatureIndex >= 0 &&
                                                _selectedSignatureIndex <
                                                    _signatureItems.length &&
                                                _signatureItems[_selectedSignatureIndex]['isDefault'] ==
                                                    true)
                                            ? 'Default ✓'
                                            : 'Set Default',
                                        style: TextStyle(
                                          color:
                                              (_selectedSignatureIndex >= 0 &&
                                                  _selectedSignatureIndex <
                                                      _signatureItems.length &&
                                                  _signatureItems[_selectedSignatureIndex]['isDefault'] ==
                                                      true)
                                              ? const Color(0xFF15803D)
                                              : (isDark
                                                    ? Colors.white70
                                                    : const Color(0xFF475569)),
                                          fontWeight: FontWeight.bold,
                                          fontSize: 11.5,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          )
                        : Row(
                            children: [
                              // Editable Signature Name
                              Expanded(
                                child: Row(
                                  children: [
                                    const Icon(
                                      Icons.edit_note_rounded,
                                      size: 20,
                                      color: Color(0xFF195BAC),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: TextField(
                                        controller: _signatureNameController,
                                        style: TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w700,
                                          color: isDark
                                              ? Colors.white
                                              : const Color(0xFF0F172A),
                                        ),
                                        decoration: const InputDecoration(
                                          hintText:
                                              'Signature Name (click to edit)',
                                          isDense: true,
                                          contentPadding: EdgeInsets.symmetric(
                                            vertical: 4,
                                          ),
                                          border: InputBorder.none,
                                        ),
                                        onChanged: (val) {
                                          if (_selectedSignatureIndex >= 0 &&
                                              _selectedSignatureIndex <
                                                  _signatureItems.length) {
                                            _signatureItems[_selectedSignatureIndex]['name'] =
                                                val;
                                          }
                                        },
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              Row(
                                children: [
                                  // Save Signature Button
                                  ElevatedButton.icon(
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: const Color(0xFF195BAC),
                                      foregroundColor: Colors.white,
                                      elevation: 0,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 6,
                                      ),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                    ),
                                    icon: const Icon(
                                      Icons.check_rounded,
                                      size: 14,
                                    ),
                                    label: const Text(
                                      'Save',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    onPressed: () =>
                                        _saveCurrentSignatureInternal(),
                                  ),
                                  const SizedBox(width: 8),
                                  InkWell(
                                    onTap: _onToggleDefaultCurrentSignature,
                                    borderRadius: BorderRadius.circular(12),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color:
                                            (_selectedSignatureIndex >= 0 &&
                                                _selectedSignatureIndex <
                                                    _signatureItems.length &&
                                                _signatureItems[_selectedSignatureIndex]['isDefault'] ==
                                                    true)
                                            ? const Color(0xFFDCFCE7)
                                            : (isDark
                                                  ? Colors.white12
                                                  : const Color(0xFFF1F5F9)),
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Text(
                                        (_selectedSignatureIndex >= 0 &&
                                                _selectedSignatureIndex <
                                                    _signatureItems.length &&
                                                _signatureItems[_selectedSignatureIndex]['isDefault'] ==
                                                    true)
                                            ? 'Default ✓'
                                            : 'Set Default',
                                        style: TextStyle(
                                          color:
                                              (_selectedSignatureIndex >= 0 &&
                                                  _selectedSignatureIndex <
                                                      _signatureItems.length &&
                                                  _signatureItems[_selectedSignatureIndex]['isDefault'] ==
                                                      true)
                                              ? const Color(0xFF15803D)
                                              : (isDark
                                                    ? Colors.white70
                                                    : const Color(0xFF475569)),
                                          fontWeight: FontWeight.bold,
                                          fontSize: 11.5,
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  InkWell(
                                    onTap: _onDeleteCurrentSignature,
                                    borderRadius: BorderRadius.circular(20),
                                    child: Padding(
                                      padding: const EdgeInsets.all(4.0),
                                      child: Icon(
                                        Icons.close_rounded,
                                        color: Colors.red.shade400,
                                        size: 20,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                  ),
                  Divider(
                    height: 1,
                    color: isDark ? Colors.white10 : const Color(0xFFF1F5F9),
                  ),

                  // Signature Text Input Area
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: TextField(
                      controller: _signatureContentController,
                      focusNode: _signatureContentFocusNode,
                      maxLines: 5,
                      style: TextStyle(
                        fontSize: 14,
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                      ),
                      onChanged: (text) {
                        if (_selectedSignatureIndex >= 0 &&
                            _selectedSignatureIndex < _signatureItems.length) {
                          _signatureItems[_selectedSignatureIndex]['content'] =
                              text.isEmpty
                              ? ''
                              : _signatureContentController.toHtml();
                        }
                      },
                      decoration: const InputDecoration(
                        hintText: 'Design your signature...',
                        hintStyle: TextStyle(
                          fontStyle: FontStyle.italic,
                          color: Color(0xFF94A3B8),
                          fontSize: 14,
                        ),
                        border: InputBorder.none,
                        contentPadding: EdgeInsets.symmetric(vertical: 16),
                      ),
                    ),
                  ),
                  Divider(
                    height: 1,
                    color: isDark ? Colors.white10 : const Color(0xFFF1F5F9),
                  ),

                  // Signature Editor Toolbar (placed below input so mobile selection menu never covers it)
                  ComposeRichTextToolbar(
                    controller: _signatureContentController,
                    focusNode: _signatureContentFocusNode,
                    isDark: isDark,
                    roundedTop: false,
                    roundedBottom: true,
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          Text(
            'The default signature will be automatically inserted into new compose frames.',
            style: TextStyle(
              fontSize: 12.5,
              color: isDark ? Colors.white38 : const Color(0xFF94A3B8),
            ),
          ),
          const SizedBox(height: 24),

          // ── Save Preferences Button ────────────────────────────────────────
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF195BAC),
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
            ),
            onPressed: () async {
              final seconds = _parseUndoDelay(_undoSendDelay);
              final generalRes = await ref
                  .read(settingsProvider.notifier)
                  .updateGeneralSettings({'undoSendDelay': seconds});

              if (_selectedSignatureIndex >= 0 &&
                  _selectedSignatureIndex < _signatureItems.length) {
                await _saveCurrentSignatureInternal(silent: true);
              }

              final textStyleRes = await ref
                  .read(settingsProvider.notifier)
                  .updateTextStyle(
                    fontFamily: _fontFamily,
                    fontSize: _fontSize,
                    textColor: _textColor,
                  );

              final composingRes = await ref
                  .read(settingsProvider.notifier)
                  .updateComposing(
                    spellingCheckEnabled: _enableSpellingCheck,
                    grammarCheckEnabled: _enableGrammarCheck,
                    autoCorrectEnabled: _enableAutoCorrect,
                    smartComposeEnabled: _enableWritingSuggestions,
                  );

              if (!mounted) return;
              final failedMsg = !textStyleRes.success
                  ? textStyleRes.message
                  : (!composingRes.success
                        ? composingRes.message
                        : (!generalRes.success ? generalRes.message : null));
              if (failedMsg != null) {
                _showSnackBar(failedMsg, isError: true);
              } else {
                _showSnackBar(
                  textStyleRes.message ?? 'Preferences saved successfully!',
                );
              }
            },
            child: const Text(
              'Save Preferences',
              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openTextColorPickerDialog(bool isDark) async {
    const presetColors = <String>[
      '#000000',
      '#334155',
      '#64748B',
      '#EF4444',
      '#DC2626',
      '#F97316',
      '#D97706',
      '#16A34A',
      '#0D9488',
      '#2563EB',
      '#195BAC',
      '#4F46E5',
      '#7C3AED',
      '#DB2777',
      '#78350F',
      '#FFFFFF',
    ];
    final previousHex = _textColor;
    String selectedHex = UserSettings.normalizeHexColor(_textColor) ?? '#000000';
    final hexController = TextEditingController(text: selectedHex);
    String? hexError;

    final pickedHex = await showDialog<String>(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final previewColor = UserSettings.parseHexColor(
            selectedHex,
            fallback: isDark ? Colors.white : Colors.black87,
          );
          return AlertDialog(
            backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            title: Text(
              'Choose Text Color',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: isDark ? Colors.white : const Color(0xFF0F172A),
              ),
            ),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 320),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        for (final hex in presetColors)
                          InkWell(
                            key: Key('text_color_option_$hex'),
                            borderRadius: BorderRadius.circular(8),
                            onTap: () {
                              setDialogState(() {
                                selectedHex = hex;
                                hexController.text = hex;
                                hexError = null;
                              });
                            },
                            child: Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                color: UserSettings.parseHexColor(hex),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: selectedHex.toUpperCase() == hex
                                      ? const Color(0xFF195BAC)
                                      : (isDark
                                            ? Colors.white24
                                            : Colors.grey.shade400),
                                  width: selectedHex.toUpperCase() == hex
                                      ? 2.5
                                      : 1,
                                ),
                              ),
                              child: selectedHex.toUpperCase() == hex
                                  ? Icon(
                                      Icons.check_rounded,
                                      size: 18,
                                      color:
                                          hex == '#FFFFFF' ||
                                              UserSettings.parseHexColor(
                                                    hex,
                                                  ).computeLuminance() >
                                                  0.6
                                          ? Colors.black87
                                          : Colors.white,
                                    )
                                  : null,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Custom Hex Color',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: isDark
                            ? Colors.white70
                            : const Color(0xFF475569),
                      ),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      controller: hexController,
                      style: TextStyle(
                        fontSize: 13.5,
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                      ),
                      decoration: InputDecoration(
                        hintText: '#EF4444',
                        errorText: hexError,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        prefixIcon: Padding(
                          padding: const EdgeInsets.all(10),
                          child: Container(
                            width: 18,
                            height: 18,
                            decoration: BoxDecoration(
                              color: previewColor,
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(
                                color: isDark
                                    ? Colors.white24
                                    : Colors.grey.shade400,
                              ),
                            ),
                          ),
                        ),
                      ),
                      onChanged: (val) {
                        final norm = UserSettings.normalizeHexColor(val);
                        setDialogState(() {
                          if (norm != null) {
                            selectedHex = norm;
                            hexError = null;
                          } else {
                            hexError = 'Enter a valid hex color (e.g. #EF4444)';
                          }
                        });
                      },
                    ),
                    const SizedBox(height: 14),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: isDark
                              ? Colors.white12
                              : const Color(0xFFE2E8F0),
                        ),
                        color: isDark ? const Color(0xFF0F172A) : Colors.white,
                      ),
                      child: Text(
                        'Sample Default Text Style Preview',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontFamily: UserSettings.resolveComposeFontFamily(
                            _fontFamily,
                          ),
                          fontSize: UserSettings.composeFontSizeValue(
                            _fontSize,
                          ),
                          color: previewColor,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogCtx).pop(),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF195BAC),
                  foregroundColor: Colors.white,
                ),
                onPressed: hexError != null
                    ? null
                    : () => Navigator.of(dialogCtx).pop(selectedHex),
                child: const Text('Apply'),
              ),
            ],
          );
        },
      ),
    );
    hexController.dispose();

    if (pickedHex == null || !mounted) return;
    setState(() => _textColor = pickedHex);
    final res = await ref
        .read(settingsProvider.notifier)
        .updateTextStyle(
          fontFamily: _fontFamily,
          fontSize: _fontSize,
          textColor: pickedHex,
        );
    if (!res.success && mounted) {
      setState(() => _textColor = previousHex);
      _showSnackBar(res.message ?? 'Could not save text color', isError: true);
    } else if (mounted && res.message != null && res.message!.isNotEmpty) {
      _showSnackBar(res.message!);
    }
  }

  // ── General Dropdown Container Helper ─────────────────────────────────────
  Widget _buildDropdownContainer({
    required Widget child,
    required bool isDark,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
          width: 1,
        ),
      ),
      child: child,
    );
  }

  // ── 3. Notifications & Quiet Tab ──────────────────────────────────────────
  Widget _buildNotificationsTab(bool isDark) {
    return _buildAccountsSectionCard(
      isDark: isDark,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Title ──────────────────────────────────────────────────────────
          Text(
            'Notification Preferences & Quiet Hours',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: isDark ? Colors.white : const Color(0xFF1E293B),
              letterSpacing: -0.3,
            ),
          ),
          const SizedBox(height: 10),
          Divider(
            height: 1,
            thickness: 1,
            color: isDark ? Colors.white10 : const Color(0xFFF1F5F9),
          ),
          const SizedBox(height: 14),

          // ── 1. Folders & Subscriptions ─────────────────────────────────────
          const Text(
            'FOLDERS & SUBSCRIPTIONS',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: Color(0xFF64748B),
              letterSpacing: 0.6,
            ),
          ),
          const SizedBox(height: 12),
          _buildNotificationToggleRow(
            title: 'Inbox Mail Alerts',
            value: _inboxMailAlerts,
            onChanged: (val) => setState(() => _inboxMailAlerts = val),
            isDark: isDark,
          ),
          _buildNotificationToggleRow(
            title: 'Sent Confirmation Alerts',
            value: _sentConfirmationAlerts,
            onChanged: (val) => setState(() => _sentConfirmationAlerts = val),
            isDark: isDark,
          ),
          _buildNotificationToggleRow(
            title: 'Starred Email Alerts',
            value: _starredEmailsAlerts,
            onChanged: (val) => setState(() => _starredEmailsAlerts = val),
            isDark: isDark,
          ),
          _buildNotificationToggleRow(
            title: 'Snoozed Email Alerts',
            value: _snoozedReminders,
            onChanged: (val) => setState(() => _snoozedReminders = val),
            isDark: isDark,
          ),
          const SizedBox(height: 24),

          // ── Save Notification Settings Button ──────────────────────────────
          SizedBox(
            width: _isMobileLayout ? double.infinity : null,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF4F46E5),
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 22,
                  vertical: 14,
                ),
              ),
              onPressed: () async {
                final res = await ref
                    .read(settingsProvider.notifier)
                    .updateGeneralSettings({
                      'inboxNotifications': _inboxMailAlerts,
                      'inboxMailAlerts': _inboxMailAlerts,
                      'sentNotifications': _sentConfirmationAlerts,
                      'sentConfirmationAlerts': _sentConfirmationAlerts,
                      'starredNotifications': _starredEmailsAlerts,
                      'starredEmailsAlerts': _starredEmailsAlerts,
                      'snoozedNotifications': _snoozedReminders,
                      'snoozedReminders': _snoozedReminders,
                    });
                if (res.success) {
                  _showSnackBar('Notification settings saved successfully!');
                } else {
                  _showSnackBar(
                    res.message ?? 'Failed to save notification settings',
                  );
                }
              },
              child: const Text(
                'Save Notification Settings',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── Notification Toggle Row Helper ─────────────────────────────────────────
  Widget _buildNotificationToggleRow({
    required String title,
    required bool value,
    required ValueChanged<bool> onChanged,
    required bool isDark,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white : const Color(0xFF1E293B),
                letterSpacing: -0.1,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Transform.scale(
            scale: 0.82,
            alignment: Alignment.centerRight,
            child: CupertinoSwitch(
              value: value,
              activeTrackColor: const Color(0xFF155EEF),
              inactiveTrackColor: isDark
                  ? const Color(0xFF334155)
                  : const Color(0xFFCBD5E1),
              thumbColor: Colors.white,
              onChanged: onChanged,
            ),
          ),
        ],
      ),
    );
  }

  // ── 4. Appearance & Layout Tab ────────────────────────────────────────────
  Widget _buildAppearanceTab(bool isDark) {
    const readingPaneOptions = [
      'No Split (Full List)',
      'Right Split (Vertical)',
      'Bottom Split (Horizontal)',
    ];
    final currentReadingPaneValue = readingPaneOptions.firstWhere(
      (opt) =>
          opt.toLowerCase() == _readingPaneMode.toLowerCase() ||
          (_readingPaneMode.toLowerCase().contains('right') &&
              opt.contains('Right')) ||
          (_readingPaneMode.toLowerCase().contains('bottom') &&
              opt.contains('Bottom')) ||
          (_readingPaneMode.toLowerCase().contains('no') && opt.contains('No')),
      orElse: () => readingPaneOptions.first,
    );

    return _buildAccountsSectionCard(
      isDark: isDark,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Title ──────────────────────────────────────────────────────────
          Text(
            'Appearance & Interface Customization',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: isDark ? Colors.white : const Color(0xFF1E293B),
              letterSpacing: -0.3,
            ),
          ),
          const SizedBox(height: 16),
          Divider(
            height: 1,
            thickness: 1,
            color: isDark ? Colors.white10 : const Color(0xFFF1F5F9),
          ),
          const SizedBox(height: 24),

          // ── 1. Density ─────────────────────────────────────────────────────
          Text(
            'Density',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: isDark ? Colors.white70 : const Color(0xFF1E293B),
            ),
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              final densityOptions = ['Default', 'Spacious', 'Compact'];
              final isSmall = constraints.maxWidth < 450;
              return Row(
                children: densityOptions.map((d) {
                  final isSelected = _density.toLowerCase() == d.toLowerCase();
                  return Expanded(
                    child: Padding(
                      padding: EdgeInsets.only(
                        right: d != densityOptions.last
                            ? (isSmall ? 8.0 : 12.0)
                            : 0.0,
                      ),
                      child: _buildPillButton(
                        label: d,
                        isSelected: isSelected,
                        isDark: isDark,
                        padding: isSmall
                            ? const EdgeInsets.symmetric(horizontal: 4)
                            : const EdgeInsets.symmetric(horizontal: 16),
                        onTap: () => setState(() => _density = d),
                      ),
                    ),
                  );
                }).toList(),
              );
            },
          ),
          const SizedBox(height: 24),

          // ── 2. Emails per page ─────────────────────────────────────────────
          Text(
            'Emails per page',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: isDark ? Colors.white70 : const Color(0xFF1E293B),
            ),
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              final pageOptions = [10, 20, 50, 100];
              if (constraints.maxWidth >= 450) {
                return Row(
                  children: pageOptions.map((count) {
                    final isSelected = _emailsPerPage == count;
                    return Expanded(
                      child: Padding(
                        padding: EdgeInsets.only(
                          right: count != pageOptions.last ? 12.0 : 0.0,
                        ),
                        child: _buildPillButton(
                          label: '$count',
                          isSelected: isSelected,
                          isDark: isDark,
                          onTap: () => setState(() => _emailsPerPage = count),
                        ),
                      ),
                    );
                  }).toList(),
                );
              } else {
                return Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: pageOptions.map((count) {
                    final isSelected = _emailsPerPage == count;
                    return SizedBox(
                      width: (constraints.maxWidth - 24) / 4,
                      child: _buildPillButton(
                        label: '$count',
                        isSelected: isSelected,
                        isDark: isDark,
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        onTap: () => setState(() => _emailsPerPage = count),
                      ),
                    );
                  }).toList(),
                );
              }
            },
          ),
          const SizedBox(height: 24),

          // ── 3. Accent Color ────────────────────────────────────────────────
          Text(
            'Accent Color',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: isDark ? Colors.white70 : const Color(0xFF1E293B),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children:
                [
                  '#4F46E5', // Indigo
                  '#2563EB', // Blue
                  '#EF4444', // Red
                  '#10B981', // Green
                  '#F59E0B', // Amber
                  '#8B5CF6', // Purple
                  '#EC4899', // Pink
                ].map((hex) {
                  final isSelected =
                      _accentColor.toLowerCase() == hex.toLowerCase();
                  final color = Color(int.parse(hex.replaceFirst('#', '0xFF')));
                  return GestureDetector(
                    onTap: () => setState(() => _accentColor = hex),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      width: isSelected ? 36 : 28,
                      height: isSelected ? 36 : 28,
                      decoration: BoxDecoration(
                        color: color,
                        borderRadius: isSelected
                            ? BorderRadius.circular(8)
                            : BorderRadius.circular(14),
                        boxShadow: isSelected
                            ? [
                                BoxShadow(
                                  color: color.withValues(alpha: 0.4),
                                  blurRadius: 8,
                                  offset: const Offset(0, 3),
                                ),
                              ]
                            : null,
                        border: isSelected
                            ? Border.all(color: Colors.white, width: 2)
                            : null,
                      ),
                    ),
                  );
                }).toList(),
          ),
          const SizedBox(height: 24),

          // ── 4. Font Size Scale ─────────────────────────────────────────────
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Font Size Scale',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.white70 : const Color(0xFF1E293B),
                ),
              ),
              Text(
                '${_fontSizeScale.toStringAsFixed(_fontSizeScale == _fontSizeScale.roundToDouble() ? 0 : 1)}x',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: isDark ? Colors.white38 : const Color(0xFF64748B),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 4,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
              activeTrackColor: _activeAccentColor,
              inactiveTrackColor: isDark
                  ? Colors.white12
                  : const Color(0xFFE2E8F0),
              thumbColor: _activeAccentColor,
            ),
            child: Slider(
              value: _fontSizeScale,
              min: 0.8,
              max: 1.4,
              divisions: 6,
              onChanged: (v) => setState(() => _fontSizeScale = v),
            ),
          ),
          const SizedBox(height: 14),
          Divider(
            height: 1,
            thickness: 1,
            color: isDark ? Colors.white10 : const Color(0xFFF1F5F9),
          ),
          const SizedBox(height: 24),

          // ── 5. Visual Theme Palette ────────────────────────────────────────
          Text(
            'Visual Theme Palette',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: isDark ? Colors.white70 : const Color(0xFF1E293B),
            ),
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              final themes = [
                {'name': 'Classic', 'isDefault': true},
                {'name': 'Dark', 'isDefault': false},
                {'name': 'Nature', 'isDefault': false},
                {'name': 'Ocean', 'isDefault': false},
                {'name': 'Sunset', 'isDefault': false},
                {'name': 'Minimal', 'isDefault': false},
              ];
              final cols = constraints.maxWidth >= 520 ? 3 : 2;
              const spacing = 10.0;
              final itemWidth =
                  (constraints.maxWidth - spacing * (cols - 1)) / cols;
              return Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: themes.map((theme) {
                  final name = theme['name'] as String;
                  final isDefault = theme['isDefault'] as bool;
                  final isSelected =
                      _visualTheme.toLowerCase() == name.toLowerCase();
                  return SizedBox(
                    width: itemWidth,
                    child: _buildPillButton(
                      label: name,
                      isSelected: isSelected,
                      isDark: isDark,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      trailing: isDefault
                          ? Container(
                              margin: const EdgeInsets.only(left: 6),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? _activeAccentColor.withValues(alpha: 0.14)
                                    : (isDark
                                          ? const Color(0xFF1E293B)
                                          : const Color(0xFFF1F5F9)),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                'DEFAULT',
                                style: TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w800,
                                  color: isSelected
                                      ? _activeAccentColor
                                      : const Color(0xFF64748B),
                                  letterSpacing: 0.4,
                                ),
                              ),
                            )
                          : null,
                      onTap: () => setState(() => _visualTheme = name),
                    ),
                  );
                }).toList(),
              );
            },
          ),
          const SizedBox(height: 14),
          Divider(
            height: 1,
            thickness: 1,
            color: isDark ? Colors.white10 : const Color(0xFFF1F5F9),
          ),
          const SizedBox(height: 24),

          // ── 6. Background Wallpaper ────────────────────────────────────────
          Text(
            'Background Wallpaper',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: isDark ? Colors.white70 : const Color(0xFF1E293B),
            ),
          ),
          const SizedBox(height: 14),

          // Panoramic Banner if wallpaper is selected
          if (_selectedWallpaperUrl.isNotEmpty) ...[
            Container(
              height: 140,
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 16),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.08),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: WallpaperImage(
                  source: _selectedWallpaperUrl,
                  fit: BoxFit.cover,
                  width: double.infinity,
                  height: double.infinity,
                  fallback: Container(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          const Color(0xFF155EEF).withValues(alpha: 0.2),
                          const Color(0xFFEC4899).withValues(alpha: 0.2),
                        ],
                      ),
                    ),
                    alignment: Alignment.center,
                    child: const Icon(
                      Icons.image,
                      size: 40,
                      color: Colors.grey,
                    ),
                  ),
                ),
              ),
            ),
          ],

          // Wallpaper Thumbnails
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children:
                  [
                    {
                      'name': 'Ocean Sunset',
                      'url':
                          'https://images.unsplash.com/photo-1507525428034-b723cf961d3e?auto=format&fit=crop&w=1200&q=80',
                    },
                    {
                      'name': 'Cherry Blossom',
                      'url':
                          'https://images.unsplash.com/photo-1522383225653-ed111181a951?auto=format&fit=crop&w=1200&q=80',
                    },
                    {
                      'name': 'Desert Dunes',
                      'url':
                          'https://images.unsplash.com/photo-1509316975850-ff9c5deb0cd9?auto=format&fit=crop&w=1200&q=80',
                    },
                    {
                      'name': 'Autumn Leaves',
                      'url':
                          'https://images.unsplash.com/photo-1507003211169-0a1dd7228f2d?auto=format&fit=crop&w=1200&q=80',
                    },
                  ].map((wp) {
                    final name = wp['name']!;
                    final url = wp['url']!;
                    final isSelected = _selectedWallpaperUrl == url;
                    return GestureDetector(
                      onTap: () {
                        setState(() {
                          _selectedWallpaperUrl = url;
                          _customWallpaperController.text = url;
                        });
                        ref
                            .read(settingsProvider.notifier)
                            .updateWallpaper(url);
                      },
                      child: Container(
                        margin: const EdgeInsets.only(right: 14),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(18),
                          border: isSelected
                              ? Border.all(
                                  color: const Color(0xFF155EEF),
                                  width: 2.5,
                                )
                              : Border.all(
                                  color: isDark
                                      ? Colors.white12
                                      : const Color(0xFFE2E8F0),
                                  width: 1,
                                ),
                        ),
                        padding: isSelected
                            ? const EdgeInsets.all(2.5)
                            : EdgeInsets.zero,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(14),
                          child: SizedBox(
                            width: 130,
                            height: 75,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                Image.network(
                                  url,
                                  fit: BoxFit.cover,
                                  errorBuilder: (context, error, stackTrace) =>
                                      Container(
                                        color: isDark
                                            ? Colors.grey.shade800
                                            : Colors.grey.shade300,
                                        child: const Icon(
                                          Icons.wallpaper,
                                          size: 24,
                                          color: Colors.grey,
                                        ),
                                      ),
                                ),
                                Container(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: [
                                        Colors.transparent,
                                        Colors.black.withValues(alpha: 0.75),
                                      ],
                                    ),
                                  ),
                                ),
                                Align(
                                  alignment: Alignment.bottomCenter,
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 4,
                                      vertical: 6,
                                    ),
                                    child: Text(
                                      name,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w700,
                                      ),
                                      textAlign: TextAlign.center,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  }).toList(),
            ),
          ),
          const SizedBox(height: 16),

          // Custom image URL input row
          Row(
            children: [
              Expanded(
                child: Container(
                  height: 48,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(
                    color: isDark
                        ? const Color(0xFF0F172A)
                        : const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
                      width: 1,
                    ),
                  ),
                  alignment: Alignment.center,
                  child: TextField(
                    controller: _customWallpaperController,
                    style: TextStyle(
                      fontSize: 13.5,
                      color: isDark ? Colors.white : const Color(0xFF1E293B),
                    ),
                    decoration: const InputDecoration(
                      hintText: 'Paste custom image URL...',
                      hintStyle: TextStyle(
                        fontSize: 13,
                        color: Color(0xFF94A3B8),
                      ),
                      border: InputBorder.none,
                      isDense: true,
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF155EEF),
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 14,
                  ),
                ),
                onPressed: () {
                  final raw = _customWallpaperController.text.trim();
                  final sanitized = WallpaperImage.sanitizeSource(raw);
                  if (sanitized.isEmpty) {
                    _showSnackBar('Please enter a valid image URL.');
                    return;
                  }
                  setState(() {
                    _selectedWallpaperUrl = sanitized;
                    _customWallpaperController.text = sanitized;
                  });
                  ref
                      .read(settingsProvider.notifier)
                      .updateWallpaper(sanitized);
                },
                child: const Text(
                  'Apply',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Upload from device & Reset to Default buttons
          Wrap(
            spacing: 12,
            runSpacing: 10,
            children: [
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: isDark
                      ? Colors.white70
                      : const Color(0xFF1E293B),
                  side: BorderSide(
                    color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 12,
                  ),
                ),
                icon: const Icon(Icons.upload_rounded, size: 18),
                label: const Text(
                  'Upload from device',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
                onPressed: () async {
                  try {
                    final result = await FilePicker.platform.pickFiles(
                      type: FileType.image,
                      withData: true,
                    );
                    if (result == null || result.files.isEmpty) return;
                    final file = result.files.first;
                    final bytes = file.bytes;
                    if (bytes == null || bytes.isEmpty) {
                      _showSnackBar('Could not read selected image.');
                      return;
                    }
                    final dataUri = WallpaperImage.encodeBytesToDataUri(
                      bytes,
                      fileName: file.name,
                    );
                    if (!mounted) return;
                    setState(() {
                      _selectedWallpaperUrl = dataUri;
                      _customWallpaperController.clear();
                    });
                    await ref
                        .read(settingsProvider.notifier)
                        .updateWallpaper(dataUri);
                    if (mounted) {
                      _showSnackBar('Custom wallpaper applied and saved.');
                    }
                  } catch (e) {
                    if (mounted) {
                      _showSnackBar('Failed to load image: $e');
                    }
                  }
                },
              ),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: isDark
                      ? Colors.white70
                      : const Color(0xFF1E293B),
                  side: BorderSide(
                    color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 12,
                  ),
                ),
                icon: const Icon(Icons.restart_alt_rounded, size: 18),
                label: const Text(
                  'Reset to Default',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
                onPressed: () {
                  setState(() {
                    _selectedWallpaperUrl = '';
                    _customWallpaperController.clear();
                  });
                  ref.read(settingsProvider.notifier).resetWallpaper();
                },
              ),
            ],
          ),
          const SizedBox(height: 14),
          Divider(
            height: 1,
            thickness: 1,
            color: isDark ? Colors.white10 : const Color(0xFFF1F5F9),
          ),
          const SizedBox(height: 24),

          // ── 7. Reading Pane View ───────────────────────────────────────────
          Text(
            'Reading Pane View',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: isDark ? Colors.white70 : const Color(0xFF1E293B),
            ),
          ),
          const SizedBox(height: 12),
          _buildDropdownContainer(
            isDark: isDark,
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: currentReadingPaneValue,
                isExpanded: true,
                dropdownColor: isDark ? const Color(0xFF1E293B) : Colors.white,
                icon: const Icon(
                  Icons.keyboard_arrow_down_rounded,
                  color: Colors.grey,
                ),
                items: readingPaneOptions.map((opt) {
                  final isSelected = opt == currentReadingPaneValue;
                  return DropdownMenuItem(
                    value: opt,
                    child: Row(
                      children: [
                        if (isSelected) ...[
                          const Icon(
                            Icons.check,
                            size: 16,
                            color: Color(0xFF155EEF),
                          ),
                          const SizedBox(width: 8),
                        ],
                        Flexible(
                          child: Text(
                            opt,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: isSelected
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                              color: isDark
                                  ? Colors.white
                                  : const Color(0xFF1E293B),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                }).toList(),
                onChanged: (v) {
                  if (v != null) {
                    setState(() => _readingPaneMode = v);
                  }
                },
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Choose how emails open in your mailbox.',
            style: TextStyle(
              fontSize: 12.5,
              color: isDark ? Colors.white38 : const Color(0xFF94A3B8),
            ),
          ),
          const SizedBox(height: 28),

          // ── Save Layout Settings Button ────────────────────────────────────
          SizedBox(
            width: _isMobileLayout ? double.infinity : null,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: _activeAccentColor,
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 22,
                  vertical: 14,
                ),
              ),
              onPressed: () async {
                final res = await ref
                    .read(settingsProvider.notifier)
                    .updateGeneralSettings({
                      'density': _toBackendDensity(_density),
                      'emailsPerPage': _emailsPerPage,
                      'accentColor': _accentColor,
                      'fontSize': _fontSizeScale,
                      'visualTheme': _visualTheme,
                      'themeMode': _visualTheme,
                      'readingPaneMode': _toBackendReadingPane(
                        _readingPaneMode,
                      ),
                      'wallpaper': _selectedWallpaperUrl.isEmpty
                          ? 'default'
                          : _selectedWallpaperUrl,
                    });
                final isDarkMode = _visualTheme.toUpperCase() == 'DARK';
                if (isDarkMode && !isDark) {
                  ref.read(appUiProvider.notifier).toggleDarkMode();
                } else if (!isDarkMode && isDark) {
                  ref.read(appUiProvider.notifier).toggleDarkMode();
                }
                if (mounted) {
                  _showSnackBar(
                    res.success
                        ? 'Layout settings saved successfully! ✓'
                        : (res.message ?? 'Failed to save layout settings'),
                  );
                }
              },
              child: const Text(
                'Save Layout Settings',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInviteFriendsTab(bool isDark, String userEmail) {
    const playStoreUrl =
        'https://play.google.com/store/apps/details?id=com.bnxmail';
    const playStoreMarketUrl = 'market://details?id=com.bnxmail';

    Future<void> copyInviteLink() async {
      _inviteCopiedTimer?.cancel();
      if (mounted) {
        setState(() => _inviteLinkCopied = true);
      }
      _inviteCopiedTimer = Timer(const Duration(seconds: 3), () {
        if (mounted) {
          setState(() => _inviteLinkCopied = false);
        }
      });
      await Clipboard.setData(const ClipboardData(text: playStoreUrl));
      if (!mounted) return;
      _showSnackBar('Invitation link copied successfully!');
    }

    Future<void> openPlayStore() async {
      final marketUri = Uri.parse(playStoreMarketUrl);
      final webUri = Uri.parse(playStoreUrl);
      try {
        if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
          final launchedMarket = await launchUrl(
            marketUri,
            mode: LaunchMode.externalApplication,
          );
          if (launchedMarket) return;
        }
        final launchedWeb = await launchUrl(
          webUri,
          mode: LaunchMode.externalApplication,
        );
        if (!launchedWeb && mounted) {
          _showSnackBar('Could not open Play Store.', isError: true);
        }
      } catch (_) {
        try {
          await launchUrl(webUri, mode: LaunchMode.externalApplication);
        } catch (_) {
          if (mounted) {
            _showSnackBar('Could not open Play Store.', isError: true);
          }
        }
      }
    }

    Future<void> shareInviteLink() async {
      try {
        await SharePlus.instance.share(
          ShareParams(
            text:
                'Join me on BNXmail! Download the app on Google Play: $playStoreUrl',
            subject: 'Join BNXmail',
          ),
        );
      } catch (_) {
        await copyInviteLink();
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // ── Hero Card: Invite Friends ──────────────────────────────────────
        _buildAccountsSectionCard(
          isDark: isDark,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final isNarrow = constraints.maxWidth < 520;
              final textColumn = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: _activeAccentColor,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.person_add_alt_1_rounded,
                          color: Colors.white,
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Invite Friends',
                              style: TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                                color: isDark
                                    ? Colors.white
                                    : const Color(0xFF0F172A),
                                letterSpacing: -0.3,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Invite your friends to join B2Auth and explore BNXmail.',
                              style: TextStyle(
                                fontSize: 13.5,
                                color: isDark
                                    ? Colors.white70
                                    : const Color(0xFF475569),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Share the invitation link with your friends and let them experience a secure, modern and simple email platform.',
                    style: TextStyle(
                      fontSize: 13.5,
                      height: 1.5,
                      color: isDark ? Colors.white60 : const Color(0xFF64748B),
                    ),
                  ),
                ],
              );

              final illustration = Container(
                width: isNarrow ? double.infinity : 190,
                height: 118,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: isDark
                        ? [const Color(0xFF1E293B), const Color(0xFF0F172A)]
                        : [const Color(0xFFEFF6FF), const Color(0xFFF5F3FF)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Icon(
                      Icons.group_rounded,
                      size: 64,
                      color: _activeAccentColor.withValues(alpha: 0.25),
                    ),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF1E293B) : Colors.white,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.06),
                            blurRadius: 10,
                          ),
                        ],
                      ),
                      child: Icon(
                        Icons.mark_email_read_rounded,
                        size: 28,
                        color: _activeAccentColor,
                      ),
                    ),
                  ],
                ),
              );

              if (isNarrow) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    textColumn,
                    const SizedBox(height: 16),
                    illustration,
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(child: textColumn),
                  const SizedBox(width: 20),
                  illustration,
                ],
              );
            },
          ),
        ),
        const SizedBox(height: 18),

        // ── Card 2: Your Invitation Link ───────────────────────────────────
        _buildAccountsSectionCard(
          isDark: isDark,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: _activeAccentColor.withValues(alpha: 0.1),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.link_rounded,
                      size: 18,
                      color: _activeAccentColor,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Your Invitation Link',
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                            color: isDark
                                ? Colors.white
                                : const Color(0xFF0F172A),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Copy this link and share it with your friends.',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: isDark
                                ? Colors.white60
                                : const Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              LayoutBuilder(
                builder: (context, constraints) {
                  final isNarrow = constraints.maxWidth < 500;
                  final linkBox = Container(
                    height: 46,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0xFF0F172A)
                          : const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: isDark
                            ? Colors.white12
                            : const Color(0xFFE2E8F0),
                      ),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: InkWell(
                            onTap: openPlayStore,
                            borderRadius: BorderRadius.circular(8),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              child: Text(
                                playStoreUrl,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  color: _activeAccentColor,
                                  decoration: TextDecoration.underline,
                                  decorationColor: _activeAccentColor,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        InkWell(
                          onTap: copyInviteLink,
                          borderRadius: BorderRadius.circular(6),
                          child: Padding(
                            padding: const EdgeInsets.all(4),
                            child: Icon(
                              _inviteLinkCopied
                                  ? Icons.check_rounded
                                  : Icons.copy_rounded,
                              size: 17,
                              color: _inviteLinkCopied
                                  ? const Color(0xFF15803D)
                                  : (isDark
                                        ? Colors.white54
                                        : const Color(0xFF64748B)),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );

                  final copyBtn = ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _inviteLinkCopied
                          ? const Color(0xFF15803D)
                          : _activeAccentColor,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 13,
                      ),
                    ),
                    onPressed: copyInviteLink,
                    icon: Icon(
                      _inviteLinkCopied
                          ? Icons.check_rounded
                          : Icons.copy_rounded,
                      size: 16,
                    ),
                    label: Text(
                      _inviteLinkCopied ? 'Copied' : 'Copy Link',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  );

                  final shareBtn = ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF7C3AED),
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 13,
                      ),
                    ),
                    onPressed: shareInviteLink,
                    icon: const Icon(Icons.share_outlined, size: 16),
                    label: const Text(
                      'Share',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  );

                  if (isNarrow) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        linkBox,
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(child: copyBtn),
                            const SizedBox(width: 10),
                            Expanded(child: shareBtn),
                          ],
                        ),
                      ],
                    );
                  }
                  return Row(
                    children: [
                      Expanded(child: linkBox),
                      const SizedBox(width: 10),
                      copyBtn,
                      const SizedBox(width: 10),
                      shareBtn,
                    ],
                  );
                },
              ),
              if (_inviteLinkCopied) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: isDark
                        ? const Color(0xFF064E3B).withValues(alpha: 0.4)
                        : const Color(0xFFECFDF5),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: isDark
                          ? const Color(0xFF10B981).withValues(alpha: 0.4)
                          : const Color(0xFFA7F3D0),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.check_circle_rounded,
                        size: 18,
                        color: Color(0xFF15803D),
                      ),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Text(
                          'Invitation link copied successfully!',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF15803D),
                          ),
                        ),
                      ),
                      InkWell(
                        onTap: () {
                          _inviteCopiedTimer?.cancel();
                          setState(() => _inviteLinkCopied = false);
                        },
                        child: const Icon(
                          Icons.close_rounded,
                          size: 17,
                          color: Color(0xFF15803D),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 20),

        // ── Why Invite Friends? ────────────────────────────────────────────
        Text(
          'Why Invite Friends?',
          style: TextStyle(
            fontSize: 16.5,
            fontWeight: FontWeight.w800,
            color: isDark ? Colors.white : const Color(0xFF0F172A),
          ),
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) {
            final features = [
              (
                icon: Icons.shield_outlined,
                color: const Color(0xFF2563EB),
                title: 'Secure & Private',
                desc: 'A safer and more private email experience.',
              ),
              (
                icon: Icons.group_outlined,
                color: const Color(0xFF4F46E5),
                title: 'Connect Easily',
                desc: 'Help your friends join BNXmail quickly.',
              ),
              (
                icon: Icons.bolt_rounded,
                color: const Color(0xFF10B981),
                title: 'Simple & Modern',
                desc: 'A clean and powerful mail platform.',
              ),
              (
                icon: Icons.card_giftcard_rounded,
                color: const Color(0xFF7C3AED),
                title: 'Be a Part',
                desc: 'Grow a trusted and secure community.',
              ),
            ];
            final cols = constraints.maxWidth >= 720
                ? 4
                : (constraints.maxWidth >= 460 ? 2 : 1);
            const spacing = 12.0;
            final itemWidth =
                (constraints.maxWidth - spacing * (cols - 1)) / cols;

            return Wrap(
              spacing: spacing,
              runSpacing: spacing,
              children: features.map((f) {
                return SizedBox(
                  width: itemWidth,
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF1E293B) : Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: isDark
                            ? Colors.white12
                            : const Color(0xFFE2E8F0),
                      ),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: f.color.withValues(alpha: 0.12),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(f.icon, size: 17, color: f.color),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                f.title,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: isDark
                                      ? Colors.white
                                      : const Color(0xFF0F172A),
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                f.desc,
                                style: TextStyle(
                                  fontSize: 12,
                                  height: 1.35,
                                  color: isDark
                                      ? Colors.white60
                                      : const Color(0xFF64748B),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
            );
          },
        ),
      ],
    );
  }

  Widget _buildKeyboardShortcutsTab(bool isDark) {
    final query = _shortcutSearchQuery.trim().toLowerCase();

    final sections = [
      (
        title: 'Mail Navigation',
        subtitle: 'Jump between folders',
        icon: Icons.tab_rounded,
        color: const Color(0xFF2563EB),
        items: [
          ('Go to Inbox', 'Open your Inbox folder', ['Ctrl + G', 'then', 'I']),
          ('Go to Sent', 'Open sent messages', ['Ctrl + G', 'then', 'S']),
          ('Go to Drafts', 'Open saved drafts', ['Ctrl + G', 'then', 'D']),
          ('Go to Starred', 'Open starred messages', ['Ctrl + G', 'then', 'T']),
          (
            'Go to Trash',
            'Open deleted messages',
            ['Ctrl + G', 'then', 'T', 'then', 'R'],
          ),
        ],
      ),
      (
        title: 'Email Actions',
        subtitle: 'Create, reply & manage mail',
        icon: Icons.bolt_rounded,
        color: const Color(0xFF4F46E5),
        items: [
          ('Compose a new email', 'Open message composer', ['Alt + Shift + C']),
          ('Reply to an email', 'Reply to active message', ['Alt + Shift + R']),
          ('Forward an email', 'Forward active message', ['Alt + Shift + F']),
          ('Search emails', 'Focus search input field', ['Ctrl + /']),
          (
            'Archive selected email',
            'Move active message to archive',
            ['Ctrl + E'],
          ),
          ('Delete selected email', 'Move message to trash', ['Ctrl + Delete']),
        ],
      ),
      (
        title: 'General',
        subtitle: 'Global controls & dialogs',
        icon: Icons.tune_rounded,
        color: const Color(0xFF7C3AED),
        items: [
          (
            'Close the current popup',
            'Dismiss compose, modal, or active email',
            ['Esc'],
          ),
          ('Open Keyboard Shortcuts help', 'Show this help panel', ['?']),
        ],
      ),
    ];

    Widget buildKeyChip(String text) {
      if (text == 'then') {
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            'then',
            style: TextStyle(
              fontSize: 11.5,
              color: isDark ? Colors.white54 : const Color(0xFF64748B),
            ),
          ),
        );
      }
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF0F172A) : Colors.white,
          borderRadius: BorderRadius.circular(7),
          border: Border.all(
            color: isDark ? Colors.white24 : const Color(0xFFCBD5E1),
          ),
        ),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            fontFamily: 'monospace',
            color: isDark ? Colors.white : const Color(0xFF0F172A),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // ── Search Shortcuts Bar ───────────────────────────────────────────
        Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF1E293B) : Colors.white,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
              color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
            ),
          ),
          child: Row(
            children: [
              const Icon(
                Icons.search_rounded,
                size: 18,
                color: Color(0xFF94A3B8),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _shortcutSearchController,
                  onChanged: (v) => setState(() => _shortcutSearchQuery = v),
                  style: TextStyle(
                    fontSize: 13.5,
                    color: isDark ? Colors.white : const Color(0xFF0F172A),
                  ),
                  decoration: const InputDecoration(
                    hintText:
                        'Search shortcuts (e.g. compose, reply, inbox, delete)...',
                    hintStyle: TextStyle(
                      fontSize: 13,
                      color: Color(0xFF94A3B8),
                    ),
                    border: InputBorder.none,
                    isDense: true,
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
              ),
              if (_shortcutSearchQuery.isNotEmpty)
                GestureDetector(
                  onTap: () {
                    _shortcutSearchController.clear();
                    setState(() => _shortcutSearchQuery = '');
                  },
                  child: const Icon(
                    Icons.close_rounded,
                    size: 16,
                    color: Color(0xFF94A3B8),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 18),

        // ── 3 Shortcut Category Columns ────────────────────────────────────
        LayoutBuilder(
          builder: (context, constraints) {
            final cols = constraints.maxWidth >= 760
                ? 3
                : (constraints.maxWidth >= 500 ? 2 : 1);
            const spacing = 14.0;
            final itemWidth =
                (constraints.maxWidth - spacing * (cols - 1)) / cols;

            final cards = <Widget>[];
            for (final sec in sections) {
              final filteredItems = sec.items.where((it) {
                if (query.isEmpty) return true;
                return it.$1.toLowerCase().contains(query) ||
                    it.$2.toLowerCase().contains(query) ||
                    it.$3.join(' ').toLowerCase().contains(query);
              }).toList();
              if (filteredItems.isEmpty) continue;

              cards.add(
                SizedBox(
                  width: itemWidth,
                  child: Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF1E293B) : Colors.white,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: isDark
                            ? Colors.white12
                            : const Color(0xFFE2E8F0),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                color: sec.color.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Icon(sec.icon, size: 18, color: sec.color),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    sec.title,
                                    style: TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w800,
                                      color: isDark
                                          ? Colors.white
                                          : const Color(0xFF0F172A),
                                    ),
                                  ),
                                  Text(
                                    sec.subtitle,
                                    style: TextStyle(
                                      fontSize: 11.5,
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
                        const SizedBox(height: 14),
                        ...filteredItems.map((it) {
                          return Container(
                            width: double.infinity,
                            margin: const EdgeInsets.only(bottom: 10),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: isDark
                                  ? const Color(0xFF0F172A)
                                  : const Color(0xFFF8FAFC),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: isDark
                                    ? Colors.white10
                                    : const Color(0xFFE2E8F0),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  it.$1,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: isDark
                                        ? Colors.white
                                        : const Color(0xFF0F172A),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  it.$2,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: isDark
                                        ? Colors.white54
                                        : const Color(0xFF64748B),
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Wrap(
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  runSpacing: 6,
                                  children: it.$3.map(buildKeyChip).toList(),
                                ),
                              ],
                            ),
                          );
                        }),
                      ],
                    ),
                  ),
                ),
              );
            }

            if (cards.isEmpty) {
              return Container(
                width: double.infinity,
                padding: const EdgeInsets.all(28),
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF1E293B) : Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
                  ),
                ),
                child: Center(
                  child: Text(
                    'No shortcuts match "$_shortcutSearchQuery"',
                    style: TextStyle(
                      fontSize: 13.5,
                      color: isDark ? Colors.white60 : const Color(0xFF64748B),
                    ),
                  ),
                ),
              );
            }

            return Wrap(
              spacing: spacing,
              runSpacing: spacing,
              crossAxisAlignment: WrapCrossAlignment.start,
              children: cards,
            );
          },
        ),
        const SizedBox(height: 18),

        // ── Tips Banner ────────────────────────────────────────────────────
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF1E293B) : const Color(0xFFEFF6FF),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isDark ? Colors.white12 : const Color(0xFFDBEAFE),
            ),
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final isNarrow = constraints.maxWidth < 560;
              final tipsHeader = Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: const Color(0xFFF59E0B).withValues(alpha: 0.16),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.lightbulb_outline_rounded,
                      size: 16,
                      color: Color(0xFFD97706),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Tips',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                      color: isDark ? Colors.white : const Color(0xFF1E3A8A),
                    ),
                  ),
                ],
              );

              final tipsList = [
                'Use Ctrl (Windows/Linux) or Cmd (Mac) for shortcuts.',
                'Some actions work only when a message is selected or open.',
                'Shortcuts are disabled while typing in input fields.',
                'Press ? anytime to view this help.',
              ];

              Widget tipRow(String text) => Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      margin: const EdgeInsets.only(top: 6),
                      width: 5,
                      height: 5,
                      decoration: const BoxDecoration(
                        color: Color(0xFF2563EB),
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        text,
                        style: TextStyle(
                          fontSize: 12,
                          color: isDark
                              ? Colors.white70
                              : const Color(0xFF334155),
                        ),
                      ),
                    ),
                  ],
                ),
              );

              if (isNarrow) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    tipsHeader,
                    const SizedBox(height: 10),
                    ...tipsList.map(tipRow),
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  tipsHeader,
                  const SizedBox(width: 24),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [tipRow(tipsList[0]), tipRow(tipsList[1])],
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [tipRow(tipsList[2]), tipRow(tipsList[3])],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  // ── Pill Button Helper ─────────────────────────────────────────────────────
  Widget _buildPillButton({
    required String label,
    required bool isSelected,
    required bool isDark,
    required VoidCallback onTap,
    Widget? trailing,
    EdgeInsetsGeometry? padding,
  }) {
    final accent = _activeAccentColor;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        height: 46,
        padding: padding ?? const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: isSelected
              ? accent.withValues(alpha: isDark ? 0.18 : 0.08)
              : (isDark ? const Color(0xFF0F172A) : Colors.white),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isSelected
                ? accent
                : (isDark ? Colors.white12 : const Color(0xFFE2E8F0)),
            width: isSelected ? 1.8 : 1.2,
          ),
        ),
        alignment: Alignment.center,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                label,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                  color: isSelected
                      ? accent
                      : (isDark ? Colors.white70 : const Color(0xFF1E293B)),
                ),
              ),
              ?trailing,
            ],
          ),
        ),
      ),
    );
  }

  // ── 5. Security & Recovery Tab ────────────────────────────────────────────
  Widget _buildSecurityTab(bool isDark) {
    return _buildAccountsSectionCard(
      isDark: isDark,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Title ──────────────────────────────────────────────────────────
          Text(
            'Security & Recovery',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: isDark ? Colors.white : const Color(0xFF1E293B),
              letterSpacing: -0.3,
            ),
          ),
          const SizedBox(height: 16),
          Divider(
            height: 1,
            thickness: 1,
            color: isDark ? Colors.white10 : const Color(0xFFF1F5F9),
          ),
          const SizedBox(height: 24),

          // ── 1. Profile Information ─────────────────────────────────────────
          _buildSubHeader('PROFILE INFORMATION', isDark),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth >= 650) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: _buildModernLabeledInput(
                        label: 'Job Title',
                        hint: 'e.g. Lead Software Architect',
                        controller: _jobTitleController,
                        isDark: isDark,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: _buildModernLabeledInput(
                        label: 'Location',
                        hint: 'e.g. San Francisco, CA',
                        controller: _locationController,
                        isDark: isDark,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: _buildModernLabeledInput(
                        label: 'Phone Contact',
                        hint: 'Enter phone number',
                        controller: _phoneContactController,
                        isDark: isDark,
                      ),
                    ),
                  ],
                );
              } else {
                return Column(
                  children: [
                    _buildModernLabeledInput(
                      label: 'Job Title',
                      hint: 'e.g. Lead Software Architect',
                      controller: _jobTitleController,
                      isDark: isDark,
                    ),
                    const SizedBox(height: 14),
                    _buildModernLabeledInput(
                      label: 'Location',
                      hint: 'e.g. San Francisco, CA',
                      controller: _locationController,
                      isDark: isDark,
                    ),
                    const SizedBox(height: 14),
                    _buildModernLabeledInput(
                      label: 'Phone Contact',
                      hint: 'Enter phone number',
                      controller: _phoneContactController,
                      isDark: isDark,
                    ),
                  ],
                );
              }
            },
          ),
          const SizedBox(height: 18),
          SizedBox(
            width: _isMobileLayout ? double.infinity : null,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: _activeAccentColor,
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 22,
                  vertical: 13,
                ),
              ),
              onPressed: () async {
                try {
                  await UserRepository.updateProfile({
                    'jobTitle': _jobTitleController.text,
                    'location': _locationController.text,
                    'phone': _phoneContactController.text,
                  });
                } catch (_) {}

                final res = await ref
                    .read(settingsProvider.notifier)
                    .updateGeneralSettings({
                      'jobTitle': _jobTitleController.text,
                      'location': _locationController.text,
                      'phoneNumber': _phoneContactController.text,
                    });

                if (res.success) {
                  _showSnackBar('Profile information saved successfully!');
                } else {
                  _showSnackBar(
                    res.message ?? 'Failed to save profile information',
                  );
                }
              },
              child: const Text(
                'Save Profile Information',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
              ),
            ),
          ),
          const SizedBox(height: 24),
          Divider(
            height: 1,
            thickness: 1,
            color: isDark ? Colors.white10 : const Color(0xFFF1F5F9),
          ),
          const SizedBox(height: 24),

          // ── 2. Two-Factor Authentication (2FA) ─────────────────────────────
          _buildSubHeader('TWO-FACTOR AUTHENTICATION (2FA)', isDark),
          const SizedBox(height: 14),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF0F172A) : Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
              ),
            ),
            child: LayoutBuilder(
              builder: (context, cardConstraints) {
                final isNarrow = cardConstraints.maxWidth < 460;
                final enableBtn = ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _enable2FA
                        ? const Color(0xFF15803D)
                        : _activeAccentColor,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(20),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 12,
                    ),
                  ),
                  icon: Icon(
                    _enable2FA
                        ? Icons.verified_user_rounded
                        : Icons.shield_outlined,
                    size: 16,
                  ),
                  label: Text(
                    _enable2FA ? '2FA Enabled' : 'Enable 2FA',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onPressed: () async {
                    if (_enable2FA) {
                      _showSnackBar(
                        'Disabling Two-Factor Authentication is currently not supported by the backend.',
                      );
                      return;
                    }
                    _showSnackBar('Initializing 2FA setup...');
                    final rootCtx = this.context;
                    final res = await ref
                        .read(settingsProvider.notifier)
                        .setup2FA();
                    if (res.success && res.data != null) {
                      if (mounted && rootCtx.mounted) {
                        _show2FASetupDialog(rootCtx, isDark, res.data!);
                      }
                    } else {
                      _showSnackBar(
                        res.message ??
                            'Failed to initialize 2FA. Please try again.',
                      );
                    }
                  },
                );

                final infoRow = Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: isDark
                            ? const Color(0xFF1E293B)
                            : const Color(0xFFF1F5F9),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.shield_rounded,
                        size: 20,
                        color: _enable2FA
                            ? const Color(0xFF15803D)
                            : const Color(0xFF64748B),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                'Two-Factor Authentication (2FA)',
                                style: TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w700,
                                  color: isDark
                                      ? Colors.white
                                      : const Color(0xFF0F172A),
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: _enable2FA
                                      ? const Color(0xFFDCFCE7)
                                      : (isDark
                                            ? const Color(0xFF1E293B)
                                            : const Color(0xFFF1F5F9)),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  _enable2FA ? 'ON' : 'OFF',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: _enable2FA
                                        ? const Color(0xFF15803D)
                                        : const Color(0xFF64748B),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Require a 6-digit code from your authenticator app (Google Authenticator, Microsoft, etc.) on every login.',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: isDark
                                  ? Colors.white60
                                  : const Color(0xFF64748B),
                              height: 1.4,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                );

                if (isNarrow) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [infoRow, const SizedBox(height: 14), enableBtn],
                  );
                }
                return Row(
                  children: [
                    Expanded(child: infoRow),
                    const SizedBox(width: 14),
                    enableBtn,
                  ],
                );
              },
            ),
          ),
          const SizedBox(height: 24),
          Divider(
            height: 1,
            thickness: 1,
            color: isDark ? Colors.white10 : const Color(0xFFF1F5F9),
          ),
          const SizedBox(height: 24),

          // ── 3. Change Password ─────────────────────────────────────────────
          _buildSubHeader('CHANGE PASSWORD', isDark),
          const SizedBox(height: 16),
          ListenableBuilder(
            listenable: Listenable.merge([
              _currentPasswordController,
              _newPasswordController,
            ]),
            builder: (context, _) {
              final pw = _newPasswordController.text;
              final oldPw = _currentPasswordController.text;
              final isSameAsOld =
                  pw.isNotEmpty && oldPw.isNotEmpty && pw == oldPw;
              final rules = [
                ('Minimum 8 characters', pw.length >= 8),
                (
                  'At least one uppercase letter (A-Z)',
                  RegExp(r'[A-Z]').hasMatch(pw),
                ),
                (
                  'At least one lowercase letter (a-z)',
                  RegExp(r'[a-z]').hasMatch(pw),
                ),
                ('At least one number (0-9)', RegExp(r'[0-9]').hasMatch(pw)),
                (
                  'At least one special character (!@#\$%^&*)',
                  RegExp(
                    r'[!@#\$%^&*(),.?":{}|<>_\-+=/\\\[\];~`]',
                  ).hasMatch(pw),
                ),
              ];
              final metCount = rules.where((r) => r.$2).length;
              final strengthLabel = metCount <= 2
                  ? 'Weak'
                  : (metCount <= 4 ? 'Good' : 'Strong');
              final strengthColor = metCount <= 2
                  ? const Color(0xFFEF4444)
                  : (metCount <= 4
                        ? const Color(0xFFF59E0B)
                        : const Color(0xFF16A34A));

              final checklist = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (isSameAsOld) ...[
                    const Row(
                      children: [
                        Icon(
                          Icons.error_outline_rounded,
                          size: 14,
                          color: Color(0xFFEF4444),
                        ),
                        SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'New password must be different from your current password.',
                            style: TextStyle(
                              fontSize: 12,
                              color: Color(0xFFEF4444),
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                  ],
                  if (pw.isNotEmpty) ...[
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Password strength',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: isDark
                                ? Colors.white60
                                : const Color(0xFF64748B),
                          ),
                        ),
                        Text(
                          strengthLabel,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: strengthColor,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: metCount / 5,
                        minHeight: 4,
                        backgroundColor: isDark
                            ? Colors.white12
                            : const Color(0xFFE2E8F0),
                        valueColor: AlwaysStoppedAnimation<Color>(
                          strengthColor,
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                  ...rules.map((r) {
                    final ok = r.$2;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 5),
                      child: Row(
                        children: [
                          Icon(
                            ok
                                ? Icons.check_circle_rounded
                                : Icons.radio_button_unchecked_rounded,
                            size: 14,
                            color: ok
                                ? const Color(0xFF15803D)
                                : (isDark
                                      ? Colors.white38
                                      : const Color(0xFF94A3B8)),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              r.$1,
                              style: TextStyle(
                                fontSize: 12,
                                color: ok
                                    ? const Color(0xFF15803D)
                                    : (isDark
                                          ? Colors.white60
                                          : const Color(0xFF64748B)),
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
                ],
              );

              return LayoutBuilder(
                builder: (context, constraints) {
                  if (constraints.maxWidth >= 550) {
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: _buildModernInput(
                            hint: 'Current Password',
                            controller: _currentPasswordController,
                            isDark: isDark,
                            isPassword: true,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _buildModernInput(
                                hint: 'New Password',
                                controller: _newPasswordController,
                                isDark: isDark,
                                isPassword: true,
                                hasError: isSameAsOld,
                              ),
                              const SizedBox(height: 10),
                              checklist,
                            ],
                          ),
                        ),
                      ],
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildModernInput(
                        hint: 'Current Password',
                        controller: _currentPasswordController,
                        isDark: isDark,
                        isPassword: true,
                      ),
                      const SizedBox(height: 12),
                      _buildModernInput(
                        hint: 'New Password',
                        controller: _newPasswordController,
                        isDark: isDark,
                        isPassword: true,
                        hasError: isSameAsOld,
                      ),
                      const SizedBox(height: 10),
                      checklist,
                    ],
                  );
                },
              );
            },
          ),
          const SizedBox(height: 18),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFEF4444),
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
            ),
            onPressed: () async {
              final oldPass = _currentPasswordController.text;
              final newPass = _newPasswordController.text;
              if (oldPass.isEmpty || newPass.isEmpty) {
                _showSnackBar(
                  'Please fill both password fields.',
                  isError: true,
                );
                return;
              }
              if (oldPass == newPass) {
                _showSnackBar(
                  'New password must be different from your current password.',
                  isError: true,
                );
                return;
              }
              final meetsAll =
                  newPass.length >= 8 &&
                  RegExp(r'[A-Z]').hasMatch(newPass) &&
                  RegExp(r'[a-z]').hasMatch(newPass) &&
                  RegExp(r'[0-9]').hasMatch(newPass) &&
                  RegExp(
                    r'[!@#\$%^&*(),.?":{}|<>_\-+=/\\\[\];~`]',
                  ).hasMatch(newPass);
              if (!meetsAll) {
                _showSnackBar(
                  'New password must meet all security requirements.',
                  isError: true,
                );
                return;
              }
              try {
                await UserRepository.changePassword(oldPass, newPass);
                _currentPasswordController.clear();
                _newPasswordController.clear();
                _showSnackBar('Password changed successfully! ✓');
              } catch (e) {
                final msg = e
                    .toString()
                    .replaceFirst(
                      RegExp(r'^ApiException\s*(\(\d+\))?:?\s*'),
                      '',
                    )
                    .trim();
                _showSnackBar(
                  msg.isNotEmpty ? msg : 'Failed to update password.',
                  isError: true,
                );
              }
            },
            child: const Text(
              'Update Password',
              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(height: 24),
          Divider(
            height: 1,
            thickness: 1,
            color: isDark ? Colors.white10 : const Color(0xFFF1F5F9),
          ),
          const SizedBox(height: 24),

          // ── 4. Password Recovery & Backup Contacts ─────────────────────────
          _buildSubHeader('PASSWORD RECOVERY & BACKUP CONTACTS', isDark),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth >= 550) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: _buildModernLabeledInput(
                        label: 'Recovery Email Address',
                        hint: 'backup@bnxmail.com',
                        controller: _recoveryEmailController,
                        isDark: isDark,
                        keyboardType: TextInputType.emailAddress,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: _buildModernLabeledInput(
                        label: 'Recovery Phone Number (10 Digits)',
                        hint: '10-digit phone number',
                        controller: _backupPhoneController,
                        isDark: isDark,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                          LengthLimitingTextInputFormatter(10),
                        ],
                      ),
                    ),
                  ],
                );
              } else {
                return Column(
                  children: [
                    _buildModernLabeledInput(
                      label: 'Recovery Email Address',
                      hint: 'backup@bnxmail.com',
                      controller: _recoveryEmailController,
                      isDark: isDark,
                      keyboardType: TextInputType.emailAddress,
                    ),
                    const SizedBox(height: 14),
                    _buildModernLabeledInput(
                      label: 'Recovery Phone Number (10 Digits)',
                      hint: '10-digit phone number',
                      controller: _backupPhoneController,
                      isDark: isDark,
                      keyboardType: TextInputType.number,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(10),
                      ],
                    ),
                  ],
                );
              }
            },
          ),
          const SizedBox(height: 18),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF155EEF),
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
            ),
            onPressed: () => _saveRecoveryPreferences(
              _recoveryEmailController.text,
              _backupPhoneController.text,
            ),
            child: const Text(
              'Save Security Preferences',
              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  // ── 6. Labels & Sidebar Tab ───────────────────────────────────────────────
  IconData _getFolderIcon(String label) {
    switch (label) {
      case 'Inbox':
        return Icons.mail_outline_rounded;
      case 'Starred':
        return Icons.star_border_rounded;
      case 'Sent':
        return Icons.send_outlined;
      case 'Draft':
        return Icons.description_outlined;
      case 'Trash':
        return Icons.delete_outline_rounded;
      case 'Snoozed':
        return Icons.access_time_rounded;
      case 'All Inbox':
        return Icons.layers_outlined;
      case 'Scheduled':
        return Icons.event_note_outlined;
      case 'Important':
        return Icons.bookmark_border_rounded;
      case 'Spam':
        return Icons.error_outline_rounded;
      case 'All Mail':
        return Icons.all_inbox_outlined;
      case 'Archive':
        return Icons.archive_outlined;
      case 'Unread':
        return Icons.mark_email_unread_outlined;
      case 'Templates':
        return Icons.article_outlined;
      case 'Subscriptions':
        return Icons.subscriptions_outlined;
      case 'Manage Labels':
        return Icons.label_outline_rounded;
      case 'Analytics':
        return Icons.bar_chart_rounded;
      case 'Mail Backup':
        return Icons.storage_rounded;
      default:
        return Icons.label_rounded;
    }
  }

  String _sidebarStorageKey(String label) =>
      label == 'All Inbox' ? 'All Inboxes' : label;

  Future<void> _persistSidebarAndSystemLabels() async {
    final email = ref.read(activeAccountProvider).email;
    final updatedMap = Map<String, bool>.from(
      ref.read(appUiProvider).sidebarLabelVisibility,
    );
    if (email.isNotEmpty) {
      await TokenService.saveUserSettings(email, {
        'sidebarLabels': updatedMap,
        'categoriesListVis': _categoriesListVis,
        'categoriesMessageVis': _categoriesMessageVis,
        'customLabelsMessageVis': _customLabelsMessageVis,
      });
    }
    await LabelRepository.saveSystemLabelSettings({
      'Inbox': updatedMap['Inbox'] ?? true,
      'Starred': updatedMap['Starred'] ?? true,
      'Snoozed': updatedMap['Snoozed'] ?? true,
      'Important': updatedMap['Important'] ?? true,
      'Sent': updatedMap['Sent'] ?? true,
      'Scheduled': updatedMap['Scheduled'] ?? true,
      'Drafts': updatedMap['Draft'] ?? updatedMap['Drafts'] ?? true,
      'All Mail': updatedMap['All Mail'] ?? true,
      'Spam': updatedMap['Spam'] ?? true,
      'Trash': updatedMap['Trash'] ?? true,
    });
    try {
      await UserRepository.updateSettings({'sidebarLabels': updatedMap});
    } catch (_) {}
  }

  Future<void> _saveAllLabelPreferences() async {
    if (_isSavingLabels) return;
    setState(() => _isSavingLabels = true);
    try {
      await _persistSidebarAndSystemLabels();
      if (mounted) {
        _showSnackBar('Label preferences saved successfully');
      }
    } catch (_) {
      if (mounted) {
        _showSnackBar('Failed to save label preferences');
      }
    } finally {
      if (mounted) setState(() => _isSavingLabels = false);
    }
  }

  Widget _buildLabelShowCheckbox({
    required bool value,
    required bool isDark,
    required ValueChanged<bool> onChanged,
  }) {
    return InkWell(
      onTap: () => onChanged(!value),
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 18,
              height: 18,
              child: Checkbox(
                value: value,
                onChanged: (v) => onChanged(v ?? false),
                activeColor: const Color(0xFF155EEF),
                checkColor: Colors.white,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(4),
                ),
                side: BorderSide(
                  color: isDark ? Colors.white38 : const Color(0xFFCBD5E1),
                  width: 1.4,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              'Show',
              style: TextStyle(
                fontSize: 13,
                color: isDark ? Colors.white70 : const Color(0xFF475569),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _confirmDeleteCustomLabel(BuildContext context, LabelModel lbl) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Delete label',
          style: TextStyle(
            color: isDark ? Colors.white : Colors.black87,
            fontWeight: FontWeight.bold,
          ),
        ),
        content: Text(
          'Are you sure you want to remove label "${lbl.name}"? This action cannot be undone.',
          style: TextStyle(
            color: isDark ? Colors.white70 : Colors.black54,
            fontSize: 14,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () async {
              Navigator.of(ctx).pop();
              await ref.read(customLabelsProvider.notifier).deleteLabel(lbl.id);
              setState(() {
                _sidebarLabels.remove(lbl.name);
                _customLabelsMessageVis.remove(lbl.name);
              });
              final updatedMap = Map<String, bool>.from(
                ref.read(appUiProvider).sidebarLabelVisibility,
              )..remove(lbl.name);
              ref.read(appUiProvider.notifier).resetSidebarLabels(updatedMap);
              await _persistSidebarAndSystemLabels();
              if (mounted) {
                _showSnackBar('Label "${lbl.name}" deleted');
              }
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFEF4444),
              foregroundColor: Colors.white,
            ),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
  }

  // ── 6. Labels & Sidebar Tab ───────────────────────────────────────────────
  Widget _buildLabelsSidebarTab(bool isDark) {
    final customLabels = ref.watch(customLabelsProvider);
    final uiState = ref.watch(appUiProvider);
    final vis = uiState.sidebarLabelVisibility;

    final sidebarItems = <({String label, Color? iconColor, bool isCustom})>[
      for (final f in _standardSystemFolders)
        (label: f, iconColor: null, isCustom: false),
      for (final lbl in customLabels)
        (label: lbl.name, iconColor: lbl.color, isCustom: true),
    ];

    const categoryItems = <({String name, IconData icon})>[
      (name: 'Purchases', icon: Icons.shopping_bag_outlined),
      (name: 'Social', icon: Icons.people_outline_rounded),
      (name: 'Updates', icon: Icons.info_outline_rounded),
      (name: 'Promotions', icon: Icons.campaign_outlined),
      (name: 'Job', icon: Icons.work_outline_rounded),
      (name: 'Important', icon: Icons.label_important_outline_rounded),
    ];

    final headerBg = isDark
        ? const Color(0xFF0F172A).withValues(alpha: 0.55)
        : const Color(0xFFF1F5FF);
    final rowBorderColor = isDark
        ? Colors.white10
        : const Color(0xFFF1F5F9);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // ── Card 1: Sidebar ────────────────────────────────────────────────
        _buildAccountsSectionCard(
          isDark: isDark,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: _activeAccentColor.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      Icons.view_sidebar_outlined,
                      size: 18,
                      color: _activeAccentColor,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Sidebar',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: isDark
                                ? Colors.white
                                : const Color(0xFF1E293B),
                            letterSpacing: -0.3,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Toggle which standard system folders and custom labels appear in the primary sidebar.',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: isDark
                                ? Colors.white60
                                : const Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),

              LayoutBuilder(
                builder: (context, constraints) {
                  int crossAxisCount;
                  if (constraints.maxWidth >= 680) {
                    crossAxisCount = 3;
                  } else if (constraints.maxWidth >= 420) {
                    crossAxisCount = 2;
                  } else {
                    crossAxisCount = 1;
                  }

                  const spacing = 12.0;
                  final totalSpacing = spacing * (crossAxisCount - 1);
                  final itemWidth =
                      (constraints.maxWidth - totalSpacing) / crossAxisCount;

                  return Wrap(
                    spacing: spacing,
                    runSpacing: spacing,
                    children: sidebarItems.map((item) {
                      final storageKey = _sidebarStorageKey(item.label);
                      final isChecked =
                          vis[storageKey] ?? _sidebarLabels[storageKey] ?? true;
                      return SizedBox(
                        width: itemWidth,
                        child: Container(
                          height: 48,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: isDark
                                ? const Color(0xFF0F172A)
                                : Colors.white,
                            borderRadius: BorderRadius.circular(24),
                            border: Border.all(
                              color: isDark
                                  ? Colors.white12
                                  : const Color(0xFFE2E8F0),
                              width: 1.1,
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                _getFolderIcon(item.label),
                                size: 17,
                                color: item.iconColor ??
                                    (isDark
                                        ? Colors.white70
                                        : const Color(0xFF475569)),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  item.label,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w500,
                                    color: isDark
                                        ? Colors.white
                                        : const Color(0xFF1E293B),
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              Transform.scale(
                                scale: 0.85,
                                child: Switch(
                                  value: isChecked,
                                  onChanged: (val) async {
                                    setState(
                                      () => _sidebarLabels[storageKey] = val,
                                    );
                                    ref
                                        .read(appUiProvider.notifier)
                                        .setSidebarLabel(storageKey, val);
                                    if (item.label == 'Draft') {
                                      ref
                                          .read(appUiProvider.notifier)
                                          .setSidebarLabel('Drafts', val);
                                    }
                                    if (item.label == 'Important') {
                                      setState(
                                        () => _categoriesListVis['Important'] =
                                            val,
                                      );
                                    }
                                    await _persistSidebarAndSystemLabels();
                                  },
                                  activeThumbColor: const Color(0xFF155EEF),
                                  activeTrackColor: const Color(
                                    0xFF155EEF,
                                  ).withValues(alpha: 0.35),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }).toList(),
                  );
                },
              ),
            ],
          ),
        ),

        const SizedBox(height: 20),

        // ── Card 2: Categories ─────────────────────────────────────────────
        _buildAccountsSectionCard(
          isDark: isDark,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Categories',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: isDark ? Colors.white : const Color(0xFF1E293B),
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 16),
              LayoutBuilder(
                builder: (context, constraints) {
                  final table = Column(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: headerBg,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              flex: 5,
                              child: Text(
                                'Category',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: isDark
                                      ? Colors.white70
                                      : const Color(0xFF1E293B),
                                ),
                              ),
                            ),
                            Expanded(
                              flex: 5,
                              child: Text(
                                'Show in label list',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: isDark
                                      ? Colors.white70
                                      : const Color(0xFF1E293B),
                                ),
                              ),
                            ),
                            Expanded(
                              flex: 5,
                              child: Text(
                                'Show in message list',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: isDark
                                      ? Colors.white70
                                      : const Color(0xFF1E293B),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      ...categoryItems.map((cat) {
                        final listShown = _categoriesListVis[cat.name] ?? true;
                        final msgShown =
                            _categoriesMessageVis[cat.name] ?? true;
                        return Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            border: Border(
                              bottom: BorderSide(color: rowBorderColor),
                            ),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                flex: 5,
                                child: Row(
                                  children: [
                                    Icon(
                                      cat.icon,
                                      size: 17,
                                      color: isDark
                                          ? Colors.white60
                                          : const Color(0xFF64748B),
                                    ),
                                    const SizedBox(width: 10),
                                    Flexible(
                                      child: Text(
                                        cat.name,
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
                                  ],
                                ),
                              ),
                              Expanded(
                                flex: 5,
                                child: _buildLabelShowCheckbox(
                                  value: listShown,
                                  isDark: isDark,
                                  onChanged: (val) {
                                    setState(
                                      () => _categoriesListVis[cat.name] = val,
                                    );
                                    if (cat.name == 'Important') {
                                      setState(
                                        () =>
                                            _sidebarLabels['Important'] = val,
                                      );
                                      ref
                                          .read(appUiProvider.notifier)
                                          .setSidebarLabel('Important', val);
                                    }
                                  },
                                ),
                              ),
                              Expanded(
                                flex: 5,
                                child: _buildLabelShowCheckbox(
                                  value: msgShown,
                                  isDark: isDark,
                                  onChanged: (val) {
                                    setState(
                                      () =>
                                          _categoriesMessageVis[cat.name] = val,
                                    );
                                  },
                                ),
                              ),
                            ],
                          ),
                        );
                      }),
                    ],
                  );
                  if (constraints.maxWidth < 520) {
                    return SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      physics: const BouncingScrollPhysics(),
                      child: SizedBox(width: 520, child: table),
                    );
                  }
                  return table;
                },
              ),
            ],
          ),
        ),

        const SizedBox(height: 20),

        // ── Card 3: Labels ─────────────────────────────────────────────────
        _buildAccountsSectionCard(
          isDark: isDark,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 10,
                  children: [
                    Text(
                      'Labels',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: isDark
                            ? Colors.white
                            : const Color(0xFF1E293B),
                        letterSpacing: -0.3,
                      ),
                    ),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF155EEF),
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(20),
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                      ),
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text(
                        'Create new label',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      onPressed: () => CreateLabelDialog.show(context),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              LayoutBuilder(
                builder: (context, constraints) {
                  final table = Column(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: headerBg,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              flex: 4,
                              child: Text(
                                'Label',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: isDark
                                      ? Colors.white70
                                      : const Color(0xFF1E293B),
                                ),
                              ),
                            ),
                            Expanded(
                              flex: 4,
                              child: Text(
                                'Show in label list',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: isDark
                                      ? Colors.white70
                                      : const Color(0xFF1E293B),
                                ),
                              ),
                            ),
                            Expanded(
                              flex: 4,
                              child: Text(
                                'Show in message list',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: isDark
                                      ? Colors.white70
                                      : const Color(0xFF1E293B),
                                ),
                              ),
                            ),
                            Expanded(
                              flex: 3,
                              child: Align(
                                alignment: Alignment.centerRight,
                                child: Text(
                                  'Actions',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: isDark
                                        ? Colors.white70
                                        : const Color(0xFF1E293B),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (customLabels.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 28),
                          child: Center(
                            child: Text(
                              'No custom labels yet. Click "+ Create new label" to add one.',
                              style: TextStyle(
                                fontSize: 13,
                                color: isDark
                                    ? Colors.white54
                                    : const Color(0xFF64748B),
                              ),
                            ),
                          ),
                        )
                      else
                        ...customLabels.map((lbl) {
                          final isVisible =
                              vis[lbl.name] ?? _sidebarLabels[lbl.name] ?? true;
                          final isMsgShown =
                              _customLabelsMessageVis[lbl.name] ?? true;
                          return Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              border: Border(
                                bottom: BorderSide(color: rowBorderColor),
                              ),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  flex: 4,
                                  child: Row(
                                    children: [
                                      Container(
                                        width: 14,
                                        height: 14,
                                        decoration: BoxDecoration(
                                          color: lbl.color,
                                          borderRadius:
                                              BorderRadius.circular(3),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Flexible(
                                        child: Text(
                                          lbl.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w600,
                                            color: isDark
                                                ? Colors.white
                                                : const Color(0xFF1E293B),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Expanded(
                                  flex: 4,
                                  child: _buildLabelShowCheckbox(
                                    value: isVisible,
                                    isDark: isDark,
                                    onChanged: (val) {
                                      setState(
                                        () => _sidebarLabels[lbl.name] = val,
                                      );
                                      ref
                                          .read(appUiProvider.notifier)
                                          .setSidebarLabel(lbl.name, val);
                                    },
                                  ),
                                ),
                                Expanded(
                                  flex: 4,
                                  child: _buildLabelShowCheckbox(
                                    value: isMsgShown,
                                    isDark: isDark,
                                    onChanged: (val) {
                                      setState(
                                        () => _customLabelsMessageVis[lbl.name] =
                                            val,
                                      );
                                    },
                                  ),
                                ),
                                Expanded(
                                  flex: 3,
                                  child: Align(
                                    alignment: Alignment.centerRight,
                                    child: Wrap(
                                      alignment: WrapAlignment.end,
                                      spacing: 12,
                                      children: [
                                        InkWell(
                                          onTap: () => CreateLabelDialog.show(
                                            context,
                                            labelToEdit: lbl,
                                          ),
                                          borderRadius:
                                              BorderRadius.circular(6),
                                          child: const Padding(
                                            padding: EdgeInsets.symmetric(
                                              horizontal: 4,
                                              vertical: 4,
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Icon(
                                                  Icons.edit_outlined,
                                                  size: 14,
                                                  color: Color(0xFF2563EB),
                                                ),
                                                SizedBox(width: 4),
                                                Text(
                                                  'Edit',
                                                  style: TextStyle(
                                                    fontSize: 13,
                                                    fontWeight: FontWeight.w600,
                                                    color: Color(0xFF2563EB),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                        InkWell(
                                          onTap: () =>
                                              _confirmDeleteCustomLabel(
                                                context,
                                                lbl,
                                              ),
                                          borderRadius:
                                              BorderRadius.circular(6),
                                          child: const Padding(
                                            padding: EdgeInsets.symmetric(
                                              horizontal: 4,
                                              vertical: 4,
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Icon(
                                                  Icons.delete_outline_rounded,
                                                  size: 14,
                                                  color: Color(0xFFEF4444),
                                                ),
                                                SizedBox(width: 4),
                                                Text(
                                                  'Remove',
                                                  style: TextStyle(
                                                    fontSize: 13,
                                                    fontWeight: FontWeight.w600,
                                                    color: Color(0xFFEF4444),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        }),
                    ],
                  );
                  if (constraints.maxWidth < 580) {
                    return SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      physics: const BouncingScrollPhysics(),
                      child: SizedBox(width: 580, child: table),
                    );
                  }
                  return table;
                },
              ),
            ],
          ),
        ),

        const SizedBox(height: 16),
        Align(
          alignment: Alignment.centerRight,
          child: ElevatedButton.icon(
            onPressed: _isSavingLabels ? null : _saveAllLabelPreferences,
            icon: _isSavingLabels
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.check_rounded, size: 16),
            label: const Text(
              'Save',
              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF155EEF),
              foregroundColor: Colors.white,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
              ),
            ),
          ),
        ),
      ],
    );
  }

  // ── 7. Active Sessions & Logs Tab ──────────────────────────────────────────
  Widget _buildActiveSessionsTab(bool isDark) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // ── Card 1: Active Login Sessions ──────────────────────────────────
        _buildAccountsSectionCard(
          isDark: isDark,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ── Title & Actions ────────────────────────────────────────────
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      'Active Login Sessions',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: isDark ? Colors.white : const Color(0xFF1E293B),
                        letterSpacing: -0.3,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.refresh_rounded, size: 20),
                    tooltip: 'Refresh Sessions',
                    color: const Color(0xFF155EEF),
                    onPressed: () async {
                      _showSnackBar('Refreshing active sessions...');
                      await _loadBackendData();
                    },
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Divider(
                height: 1,
                thickness: 1,
                color: isDark ? Colors.white10 : const Color(0xFFF1F5F9),
              ),
              const SizedBox(height: 14),
              LayoutBuilder(
                builder: (context, constraints) {
                  final isMobile =
                      constraints.maxWidth < 550 ||
                      defaultTargetPlatform == TargetPlatform.android ||
                      defaultTargetPlatform == TargetPlatform.iOS;
                  final descText = Text(
                    'Review and manage currently authenticated sessions and devices.',
                    style: TextStyle(
                      fontSize: 13.5,
                      color: isDark ? Colors.white60 : const Color(0xFF64748B),
                    ),
                  );

                  Widget? signOutBtn;
                  if (_activeDeviceSessions.any(
                    (s) => s['currentSession'] != 'true',
                  )) {
                    signOutBtn = TextButton.icon(
                      style: TextButton.styleFrom(
                        foregroundColor: const Color(0xFFEF4444),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                      ),
                      icon: const Icon(Icons.logout_rounded, size: 16),
                      label: const Text(
                        'Sign Out All Other Sessions',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      onPressed: () async {
                        final toRevoke = _activeDeviceSessions
                            .where((s) => s['currentSession'] != 'true')
                            .toList();
                        setState(() {
                          _activeDeviceSessions.removeWhere(
                            (s) => s['currentSession'] != 'true',
                          );
                        });
                        for (final s in toRevoke) {
                          final sid = s['id'] ?? '';
                          if (sid.isNotEmpty) {
                            await UserRepository.revokeSession(sid);
                          }
                        }
                        _showSnackBar('Signed out of all other sessions.');
                      },
                    );
                  }

                  if (isMobile) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        descText,
                        if (signOutBtn != null) ...[
                          const SizedBox(height: 8),
                          signOutBtn,
                        ],
                      ],
                    );
                  }

                  return Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(child: descText),
                      ?signOutBtn,
                    ],
                  );
                },
              ),
              const SizedBox(height: 22),

              // ── Sessions Cards List ────────────────────────────────────────
              if (_activeDeviceSessions.isEmpty)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(28),
                  decoration: BoxDecoration(
                    color: isDark
                        ? const Color(0xFF0F172A)
                        : const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
                    ),
                  ),
                  child: Column(
                    children: [
                      const Icon(
                        Icons.devices_rounded,
                        size: 40,
                        color: Color(0xFF155EEF),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'No Other Active Sessions',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: isDark
                              ? Colors.white
                              : const Color(0xFF1E293B),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Your account is currently active only on this device.',
                        style: TextStyle(
                          fontSize: 13,
                          color: isDark
                              ? Colors.white54
                              : const Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                )
              else
                ...() {
                  final displayedSessions = _showAllSessions
                      ? _activeDeviceSessions
                      : _activeDeviceSessions.take(4).toList();
                  return [
                    ...displayedSessions.map((sess) {
                      final isCurrent = sess['currentSession'] == 'true';
                      final title = sess['title'] ?? 'Unknown Device';
                      final ua = sess['userAgent'] ?? '';
                      final titleLower = title.toLowerCase();
                      final uaLower = ua.toLowerCase();

                      IconData deviceIcon = Icons.laptop_chromebook_rounded;
                      if (titleLower.contains('mobile') ||
                          titleLower.contains('phone') ||
                          titleLower.contains('android') ||
                          titleLower.contains('ios') ||
                          uaLower.contains('mobile') ||
                          uaLower.contains('android') ||
                          uaLower.contains('iphone')) {
                        deviceIcon = Icons.smartphone_rounded;
                      } else if (titleLower.contains('desktop app') ||
                          uaLower.contains('dart')) {
                        deviceIcon = Icons.desktop_windows_rounded;
                      } else if (titleLower.contains('tablet') ||
                          uaLower.contains('ipad')) {
                        deviceIcon = Icons.tablet_mac_rounded;
                      }

                      return Container(
                        width: double.infinity,
                        margin: const EdgeInsets.only(bottom: 14),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 16,
                        ),
                        decoration: BoxDecoration(
                          color: isDark
                              ? const Color(0xFF0F172A)
                              : Colors.white,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: isCurrent
                                ? const Color(0xFF10B981).withValues(alpha: 0.5)
                                : (isDark
                                      ? Colors.white12
                                      : const Color(0xFFE2E8F0)),
                            width: isCurrent ? 1.5 : 1.2,
                          ),
                        ),
                        child: LayoutBuilder(
                          builder: (context, cardConstraints) {
                            final isMobile =
                                cardConstraints.maxWidth < 480 ||
                                defaultTargetPlatform ==
                                    TargetPlatform.android ||
                                defaultTargetPlatform == TargetPlatform.iOS;

                            final iconWidget = Container(
                              width: 46,
                              height: 46,
                              decoration: BoxDecoration(
                                color: isCurrent
                                    ? const Color(
                                        0xFF10B981,
                                      ).withValues(alpha: 0.12)
                                    : (isDark
                                          ? const Color(0xFF1E293B)
                                          : const Color(0xFFF1F5F9)),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              alignment: Alignment.center,
                              child: Icon(
                                deviceIcon,
                                size: 22,
                                color: isCurrent
                                    ? const Color(0xFF10B981)
                                    : const Color(0xFF155EEF),
                              ),
                            );

                            final infoWidget = Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Wrap(
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  spacing: 8,
                                  runSpacing: 4,
                                  children: [
                                    Text(
                                      title,
                                      style: TextStyle(
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w700,
                                        color: isDark
                                            ? Colors.white
                                            : const Color(0xFF1E293B),
                                      ),
                                    ),
                                    if (isCurrent)
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: const Color(
                                            0xFF10B981,
                                          ).withValues(alpha: 0.15),
                                          borderRadius: BorderRadius.circular(
                                            10,
                                          ),
                                        ),
                                        child: const Text(
                                          'This Device',
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                            color: Color(0xFF10B981),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  sess['ip'] ?? 'Web Browser',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w500,
                                    color: isDark
                                        ? Colors.white70
                                        : const Color(0xFF64748B),
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  sess['lastActive'] ?? '',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: isDark
                                        ? Colors.white38
                                        : const Color(0xFF94A3B8),
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            );

                            final actionWidget = OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                side: const BorderSide(
                                  color: Color(0xFFEF4444),
                                  width: 1.2,
                                ),
                                foregroundColor: const Color(0xFFEF4444),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 18,
                                  vertical: 9,
                                ),
                              ),
                              onPressed: () async {
                                final sid = sess['id'] ?? '';
                                if (isCurrent) {
                                  final accounts = ref.read(
                                    accountsProvider.notifier,
                                  );
                                  final target = ref
                                      .read(activeAccountProvider)
                                      .email;
                                  if (sid.isNotEmpty) {
                                    try {
                                      await UserRepository.revokeSession(sid);
                                    } catch (_) {}
                                  }
                                  if (!mounted) return;
                                  await accounts.signOutSingleAccount(
                                    targetEmail: target,
                                    ref: ref,
                                    context: this.context,
                                  );
                                  return;
                                }

                                setState(
                                  () => _activeDeviceSessions.remove(sess),
                                );
                                if (sid.isNotEmpty) {
                                  try {
                                    await UserRepository.revokeSession(sid);
                                  } catch (_) {}
                                }
                                _showSnackBar('Signed out from session.');
                              },
                              child: const Text(
                                'Sign Out',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            );

                            if (isMobile) {
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      iconWidget,
                                      const SizedBox(width: 14),
                                      Expanded(child: infoWidget),
                                    ],
                                  ),
                                  const SizedBox(height: 12),
                                  Align(
                                    alignment: Alignment.centerLeft,
                                    child: actionWidget,
                                  ),
                                ],
                              );
                            }

                            return Row(
                              children: [
                                iconWidget,
                                const SizedBox(width: 16),
                                Expanded(child: infoWidget),
                                const SizedBox(width: 12),
                                actionWidget,
                              ],
                            );
                          },
                        ),
                      );
                    }),
                    if (_activeDeviceSessions.length > 4)
                      Padding(
                        padding: const EdgeInsets.only(top: 4, bottom: 8),
                        child: Center(
                          child: TextButton.icon(
                            onPressed: () => setState(
                              () => _showAllSessions = !_showAllSessions,
                            ),
                            icon: Icon(
                              _showAllSessions
                                  ? Icons.keyboard_arrow_up_rounded
                                  : Icons.keyboard_arrow_down_rounded,
                              size: 18,
                              color: const Color(0xFF155EEF),
                            ),
                            label: Text(
                              _showAllSessions
                                  ? 'Show less'
                                  : 'Show more (${_activeDeviceSessions.length - 4} more sessions)',
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF155EEF),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ];
                }(),
            ],
          ),
        ),

        // ── Card 2: Recent Activity Logs ───────────────────────────────────
        _buildAccountsSectionCard(
          isDark: isDark,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ── Title & Actions ────────────────────────────────────────────
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      'Recent Activity Logs',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: isDark ? Colors.white : const Color(0xFF1E293B),
                        letterSpacing: -0.3,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.refresh_rounded, size: 20),
                    tooltip: 'Refresh Activity Logs',
                    color: const Color(0xFF155EEF),
                    onPressed: () async {
                      _showSnackBar('Refreshing activity logs...');
                      await _loadBackendData();
                    },
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Divider(
                height: 1,
                thickness: 1,
                color: isDark ? Colors.white10 : const Color(0xFFF1F5F9),
              ),
              const SizedBox(height: 14),
              Text(
                'Security audit trail of recent login events and account operations.',
                style: TextStyle(
                  fontSize: 13.5,
                  color: isDark ? Colors.white60 : const Color(0xFF64748B),
                ),
              ),
              const SizedBox(height: 22),

              // ── Activity Logs List ─────────────────────────────────────────
              if (_recentActivityLogs.isEmpty)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(28),
                  decoration: BoxDecoration(
                    color: isDark
                        ? const Color(0xFF0F172A)
                        : const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
                    ),
                  ),
                  child: Column(
                    children: [
                      const Icon(
                        Icons.history_rounded,
                        size: 40,
                        color: Color(0xFF155EEF),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'No Recent Activity',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: isDark
                              ? Colors.white
                              : const Color(0xFF1E293B),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'No login events or security actions recorded yet.',
                        style: TextStyle(
                          fontSize: 13,
                          color: isDark
                              ? Colors.white54
                              : const Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                )
              else
                ...() {
                  final displayedLogs = _showAllActivityLogs
                      ? _recentActivityLogs
                      : _recentActivityLogs.take(4).toList();
                  return [
                    ...displayedLogs.map((log) {
                      final activityName = log['activity'] ?? 'Account Event';
                      final ip = log['ip'] ?? '';
                      final details = log['details'] ?? '';
                      final timestamp = log['timestamp'] ?? '';

                      IconData activityIcon = Icons.shield_outlined;
                      Color activityColor = const Color(0xFF155EEF);

                      final actLower = activityName.toLowerCase();
                      if (actLower.contains('login') ||
                          actLower.contains('sign in')) {
                        activityIcon = Icons.login_rounded;
                        activityColor = const Color(0xFF10B981);
                      } else if (actLower.contains('logout') ||
                          actLower.contains('sign out') ||
                          actLower.contains('revoke')) {
                        activityIcon = Icons.logout_rounded;
                        activityColor = const Color(0xFFEF4444);
                      } else if (actLower.contains('password')) {
                        activityIcon = Icons.lock_reset_rounded;
                        activityColor = const Color(0xFFF59E0B);
                      } else if (actLower.contains('settings') ||
                          actLower.contains('update') ||
                          actLower.contains('profile')) {
                        activityIcon = Icons.tune_rounded;
                        activityColor = const Color(0xFF8B5CF6);
                      }

                      return Container(
                        width: double.infinity,
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 14,
                        ),
                        decoration: BoxDecoration(
                          color: isDark
                              ? const Color(0xFF0F172A)
                              : Colors.white,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: isDark
                                ? Colors.white12
                                : const Color(0xFFE2E8F0),
                            width: 1.1,
                          ),
                        ),
                        child: LayoutBuilder(
                          builder: (context, itemConstraints) {
                            final isMobile =
                                itemConstraints.maxWidth < 500 ||
                                defaultTargetPlatform ==
                                    TargetPlatform.android ||
                                defaultTargetPlatform == TargetPlatform.iOS;
                            final displayTime = _formatActivityTimestamp(
                              timestamp,
                            );

                            final iconWidget = Container(
                              width: 38,
                              height: 38,
                              decoration: BoxDecoration(
                                color: activityColor.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              alignment: Alignment.center,
                              child: Icon(
                                activityIcon,
                                size: 19,
                                color: activityColor,
                              ),
                            );

                            if (isMobile) {
                              return Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  iconWidget,
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          activityName,
                                          style: TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w700,
                                            color: isDark
                                                ? Colors.white
                                                : const Color(0xFF1E293B),
                                          ),
                                        ),
                                        if (ip.isNotEmpty ||
                                            details.isNotEmpty) ...[
                                          const SizedBox(height: 3),
                                          Text(
                                            [
                                              if (ip.isNotEmpty) ip,
                                              if (details.isNotEmpty) details,
                                            ].join(' • '),
                                            style: TextStyle(
                                              fontSize: 12.5,
                                              color: isDark
                                                  ? Colors.white60
                                                  : const Color(0xFF64748B),
                                            ),
                                          ),
                                        ],
                                        if (displayTime.isNotEmpty) ...[
                                          const SizedBox(height: 4),
                                          Text(
                                            displayTime,
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w400,
                                              color: isDark
                                                  ? Colors.white38
                                                  : const Color(0xFF94A3B8),
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                ],
                              );
                            }

                            return Row(
                              children: [
                                iconWidget,
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        activityName,
                                        style: TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w700,
                                          color: isDark
                                              ? Colors.white
                                              : const Color(0xFF1E293B),
                                        ),
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        [
                                          if (ip.isNotEmpty) ip,
                                          if (details.isNotEmpty) details,
                                        ].join(' • '),
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          color: isDark
                                              ? Colors.white60
                                              : const Color(0xFF64748B),
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ],
                                  ),
                                ),
                                if (displayTime.isNotEmpty) ...[
                                  const SizedBox(width: 12),
                                  Text(
                                    displayTime,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w400,
                                      color: isDark
                                          ? Colors.white38
                                          : const Color(0xFF94A3B8),
                                    ),
                                  ),
                                ],
                              ],
                            );
                          },
                        ),
                      );
                    }),
                    if (_recentActivityLogs.length > 4)
                      Padding(
                        padding: const EdgeInsets.only(top: 4, bottom: 8),
                        child: Center(
                          child: TextButton.icon(
                            onPressed: () => setState(
                              () =>
                                  _showAllActivityLogs = !_showAllActivityLogs,
                            ),
                            icon: Icon(
                              _showAllActivityLogs
                                  ? Icons.keyboard_arrow_up_rounded
                                  : Icons.keyboard_arrow_down_rounded,
                              size: 18,
                              color: const Color(0xFF155EEF),
                            ),
                            label: Text(
                              _showAllActivityLogs
                                  ? 'Show less'
                                  : 'Show more (${_recentActivityLogs.length - 4} more logs)',
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF155EEF),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ];
                }(),
            ],
          ),
        ),
      ],
    );
  }

  // ── Shared UI Components ──────────────────────────────────────────────────
  Widget _buildSubHeader(String text, bool isDark) {
    return Text(
      text,
      style: TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w700,
        color: isDark ? Colors.white54 : const Color(0xFF64748B),
        letterSpacing: 0.8,
      ),
    );
  }

  Widget _buildModernLabeledInput({
    required String label,
    required String hint,
    required TextEditingController controller,
    required bool isDark,
    bool isPassword = false,
    TextInputType? keyboardType,
    List<TextInputFormatter>? inputFormatters,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
            color: isDark ? Colors.white70 : const Color(0xFF1E293B),
          ),
        ),
        const SizedBox(height: 8),
        _buildModernInput(
          hint: hint,
          controller: controller,
          isDark: isDark,
          isPassword: isPassword,
          keyboardType: keyboardType,
          inputFormatters: inputFormatters,
        ),
      ],
    );
  }

  Widget _buildModernInput({
    required String hint,
    required TextEditingController controller,
    required bool isDark,
    bool isPassword = false,
    bool hasError = false,
    TextInputType? keyboardType,
    List<TextInputFormatter>? inputFormatters,
  }) {
    bool obscure = isPassword;
    return StatefulBuilder(
      builder: (context, setFieldState) {
        return Container(
          height: 48,
          padding: EdgeInsets.only(left: 14, right: isPassword ? 4 : 14),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: hasError
                  ? const Color(0xFFEF4444)
                  : (isDark ? Colors.white12 : const Color(0xFFE2E8F0)),
              width: hasError ? 1.4 : 1,
            ),
          ),
          alignment: Alignment.center,
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: controller,
                  obscureText: obscure,
                  keyboardType: keyboardType,
                  inputFormatters: inputFormatters,
                  style: TextStyle(
                    fontSize: 13.5,
                    color: isDark ? Colors.white : const Color(0xFF1E293B),
                  ),
                  decoration: InputDecoration(
                    hintText: hint,
                    hintStyle: const TextStyle(
                      fontSize: 13,
                      color: Color(0xFF94A3B8),
                    ),
                    border: InputBorder.none,
                    isDense: true,
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
              ),
              if (isPassword)
                IconButton(
                  icon: Icon(
                    obscure
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    size: 18,
                    color: isDark ? Colors.white54 : const Color(0xFF64748B),
                  ),
                  onPressed: () => setFieldState(() => obscure = !obscure),
                  splashRadius: 18,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 34,
                    minHeight: 34,
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
