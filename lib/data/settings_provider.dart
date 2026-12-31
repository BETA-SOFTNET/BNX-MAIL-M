import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/network/api_exception.dart';
import '../core/network/session_coordinator.dart';
import '../core/network/token_service.dart';
import '../core/widgets/wallpaper_image.dart';
import '../models/signature_model.dart';
import '../models/two_factor_model.dart';
import '../models/user_settings_model.dart';
import 'account_provider.dart';
import 'repositories/settings_repository.dart';

/// Immutable state containing all settings, signatures, and customization values.
///
/// [accountEmail] identifies which account this state belongs to.
/// All backend-derived fields are nullable — a null value means "not yet loaded"
/// and must never be shown as if it were real user data.
class SettingsState {
  /// The account email this state belongs to. Null = not yet loaded.
  final String? accountEmail;

  final UserSettings? settings;
  final List<SignatureModel> signatures;

  // Nullable: null means not yet loaded from backend.
  final String? currentLanguage;
  final bool? spellingCheckEnabled;
  final bool? grammarCheckEnabled;
  final bool? autoCorrectEnabled;
  final bool? smartComposeEnabled;
  final String? fontFamily;
  final String? textStyleFontSize;
  final String? textColor;
  final String? wallpaper;

  final bool isLoading;
  final bool isSaving;
  final String? error;
  final TwoFactorSetupData? setup2faData;

  const SettingsState({
    this.accountEmail,
    this.settings,
    this.signatures = const [],
    this.currentLanguage,
    this.spellingCheckEnabled,
    this.grammarCheckEnabled,
    this.autoCorrectEnabled,
    this.smartComposeEnabled,
    this.fontFamily,
    this.textStyleFontSize,
    this.textColor,
    this.wallpaper,
    this.isLoading = false,
    this.isSaving = false,
    this.error,
    this.setup2faData,
  });

  /// Returns true when data has been successfully loaded from the backend.
  bool get isLoaded => settings != null && !isLoading;

  SettingsState copyWith({
    String? accountEmail,
    UserSettings? settings,
    List<SignatureModel>? signatures,
    String? currentLanguage,
    bool? spellingCheckEnabled,
    bool? grammarCheckEnabled,
    bool? autoCorrectEnabled,
    bool? smartComposeEnabled,
    String? fontFamily,
    String? textStyleFontSize,
    String? textColor,
    String? wallpaper,
    bool? isLoading,
    bool? isSaving,
    String? error,
    TwoFactorSetupData? setup2faData,
    bool clearError = false,
    bool clearSettings = false,
    bool clearSetup2fa = false,
  }) {
    return SettingsState(
      accountEmail: accountEmail ?? this.accountEmail,
      settings: clearSettings ? null : (settings ?? this.settings),
      signatures: signatures ?? this.signatures,
      currentLanguage: currentLanguage ?? this.currentLanguage,
      spellingCheckEnabled: spellingCheckEnabled ?? this.spellingCheckEnabled,
      grammarCheckEnabled: grammarCheckEnabled ?? this.grammarCheckEnabled,
      autoCorrectEnabled: autoCorrectEnabled ?? this.autoCorrectEnabled,
      smartComposeEnabled: smartComposeEnabled ?? this.smartComposeEnabled,
      fontFamily: fontFamily ?? this.fontFamily,
      textStyleFontSize: textStyleFontSize ?? this.textStyleFontSize,
      textColor: textColor ?? this.textColor,
      wallpaper: wallpaper ?? this.wallpaper,
      isLoading: isLoading ?? this.isLoading,
      isSaving: isSaving ?? this.isSaving,
      error: clearError ? null : (error ?? this.error),
      setup2faData: clearSetup2fa ? null : (setup2faData ?? this.setup2faData),
    );
  }
}

/// Notifier handling all Settings Riverpod state and API dispatching.
class SettingsNotifier extends StateNotifier<SettingsState>
    with SessionGuardMixin<SettingsState> {
  final Ref _ref;

  /// Race-condition guard: tracks which account is currently being loaded.
  String? _loadingAccountId;
  int _textStyleMutationSeq = 0;

  SettingsNotifier(this._ref) : super(const SettingsState());

  String get _activeAccountEmail =>
      _ref.read(activeAccountProvider).email.trim().toLowerCase();

  Future<void> _saveCachedSettings(
    String accountEmail,
    Map<String, dynamic> patch,
  ) async {
    if (accountEmail.isEmpty) return;
    try {
      await TokenService.saveUserSettings(accountEmail, patch);
    } catch (_) {}
  }

  /// Loads full settings for the active account.
  /// Safe to call multiple times; guards against duplicate and stale responses.
  Future<void> loadAllSettings({
    bool force = false,
    String? expectedEmail,
  }) async {
    // Cold-start guard: do not fetch protected settings before login resolves.
    if (!await TokenService.hasActiveSession()) return;
    final activeEmail = (await TokenService.getUserEmail() ?? '')
        .trim()
        .toLowerCase();
    final accountEmail =
        (expectedEmail != null && expectedEmail.trim().isNotEmpty)
        ? AccountSessionManager.normalizeKey(expectedEmail)
        : (_activeAccountEmail.isNotEmpty ? _activeAccountEmail : activeEmail);
    if (accountEmail.isEmpty) return;
    if (activeEmail.isNotEmpty && activeEmail != accountEmail) {
      if (kDebugMode) debugPrint('[SETTINGS]');
      return;
    }

    final session = captureSession(accountEmail);
    final int textStyleSeqAtStart = _textStyleMutationSeq;
    bool isStillCurrent() =>
        isSessionCurrent(session) && _loadingAccountId == accountEmail;

    // Guard: skip duplicate load for same account unless forced
    if (!force && state.isLoading && _loadingAccountId == accountEmail) {
      if (kDebugMode) debugPrint('[SETTINGS]');
      return;
    }

    // Guard: skip if already loaded for same account with no error
    if (!force &&
        state.accountEmail == accountEmail &&
        state.isLoaded &&
        state.error == null) {
      if (kDebugMode) debugPrint('[SETTINGS]');
      return;
    }

    final bool accountChanged =
        state.accountEmail != null && state.accountEmail != accountEmail;
    if (accountChanged) {
      if (kDebugMode) debugPrint('[SETTINGS]');
      print('[SETTINGS] Clearing previous account settings');
    }

    _loadingAccountId = accountEmail;
    if (kDebugMode) debugPrint('[SETTINGS]');

    // Hydrate immediately from per-account local cache (and keep current
    // same-account values while loading so UI/wallpaper doesn't flicker/wipe).
    Map<String, dynamic>? cached;
    try {
      cached = await TokenService.getUserSettings(accountEmail);
    } catch (_) {}
    if (!isStillCurrent()) return;

    final String cachedWall = WallpaperImage.sanitizeSource(cached?['wallpaper']);
    final bool localOnlyWall = cached?['wallpaperIsLocalOnly'] == true;
    final UserSettings? cachedSettings = cached != null
        ? UserSettings.fromJson(cached)
        : null;

    if (accountChanged || state.accountEmail != accountEmail) {
      state = SettingsState(
        accountEmail: accountEmail,
        settings: cachedSettings,
        currentLanguage: cached?['language']?.toString(),
        spellingCheckEnabled: cached?['spellingCheckEnabled'] as bool?,
        grammarCheckEnabled: cached?['grammarCheckEnabled'] as bool?,
        autoCorrectEnabled: cached?['autoCorrectEnabled'] as bool?,
        smartComposeEnabled: cached?['smartComposeEnabled'] as bool?,
        fontFamily: cached?['fontFamily']?.toString(),
        textStyleFontSize: cached?['textStyleFontSize']?.toString(),
        textColor: cached?['textColor']?.toString(),
        wallpaper: cachedWall,
        isLoading: true,
      );
    } else {
      state = state.copyWith(
        accountEmail: accountEmail,
        settings: state.settings ?? cachedSettings,
        wallpaper: (state.wallpaper != null &&
                WallpaperImage.isValidSource(state.wallpaper))
            ? state.wallpaper
            : cachedWall,
        isLoading: true,
        clearError: true,
      );
    }

    try {
      // Fetch all settings endpoints in parallel for fast background & login load
      UserSettings? fullSettings;
      String? fetchedLang;
      Map<String, bool>? composing;
      Map<String, String>? textStyle;
      String? wp;
      List<SignatureModel>? fetchedSigs;

      await Future.wait([
        () async {
          try {
            fullSettings = await SettingsRepository.getSettings(
              expectedEmail: accountEmail,
              switchEpoch: session.epoch,
            );
          } catch (e) {
            if (kDebugMode) debugPrint('[SETTINGS]');
          }
        }(),
        () async {
          try {
            fetchedLang = await SettingsRepository.getLanguage();
          } catch (_) {}
        }(),
        () async {
          try {
            composing = await SettingsRepository.getComposing();
          } catch (_) {}
        }(),
        () async {
          try {
            textStyle = await SettingsRepository.getTextStyle();
          } catch (_) {}
        }(),
        () async {
          try {
            wp = await SettingsRepository.getWallpaper();
          } catch (_) {}
        }(),
        () async {
          try {
            fetchedSigs = await SettingsRepository.getSignatures();
          } catch (_) {}
        }(),
      ]);

      // Race-condition guard after parallel await
      if (!isStillCurrent()) {
        if (kDebugMode) debugPrint('[SETTINGS]');
        return;
      }

      final String? lang =
          fetchedLang ?? fullSettings?.language ?? state.currentLanguage;
      final bool? spell =
          composing?['spellingCheckEnabled'] ??
          fullSettings?.spellingCheckEnabled ??
          state.spellingCheckEnabled;
      final bool? grammar =
          composing?['grammarCheckEnabled'] ??
          fullSettings?.grammarCheckEnabled ??
          state.grammarCheckEnabled;
      final bool? autoCorr =
          composing?['autoCorrectEnabled'] ??
          fullSettings?.autoCorrectEnabled ??
          state.autoCorrectEnabled;
      final bool? smartComp =
          composing?['smartComposeEnabled'] ??
          fullSettings?.smartComposeEnabled ??
          state.smartComposeEnabled;
      final bool textStyleMutatedDuringLoad =
          _textStyleMutationSeq != textStyleSeqAtStart;
      final String? font = textStyleMutatedDuringLoad
          ? state.fontFamily
          : (textStyle?['fontFamily'] ??
                fullSettings?.fontFamily ??
                state.fontFamily);
      final String? size = textStyleMutatedDuringLoad
          ? state.textStyleFontSize
          : (textStyle?['fontSize'] ??
                fullSettings?.textStyleFontSize ??
                state.textStyleFontSize);
      final String? color = textStyleMutatedDuringLoad
          ? state.textColor
          : (textStyle?['textColor'] ??
                fullSettings?.textColor ??
                state.textColor);

      final bool backendWallpaperResponded =
          wp != null || fullSettings?.wallpaper != null;
      final String backendWall = wp != null
          ? WallpaperImage.sanitizeSource(wp)
          : WallpaperImage.sanitizeSource(fullSettings?.wallpaper);

      // Resolve effective wallpaper for this account:
      // - If user uploaded/saved a local-only wallpaper (e.g. data URI not stored
      //   by backend), keep it unless backend explicitly returned a valid remote one
      //   after localOnly was cleared.
      // - If backend responded cleanly and localOnlyWall is false, prefer backend.
      // - Otherwise fall back to per-account cached or current wallpaper.
      final String effectiveWall;
      if (localOnlyWall && WallpaperImage.isValidSource(cachedWall)) {
        effectiveWall = cachedWall;
      } else if (backendWallpaperResponded) {
        effectiveWall = backendWall;
      } else if (WallpaperImage.isValidSource(cachedWall)) {
        effectiveWall = cachedWall;
      } else {
        effectiveWall = WallpaperImage.sanitizeSource(state.wallpaper);
      }

      // 6. Signatures from parallel fetch
      final List<SignatureModel> sigs = fetchedSigs ?? state.signatures;

      final mergedSettings = (fullSettings ?? cachedSettings)?.copyWith(
        wallpaper: effectiveWall,
        language: lang,
        spellingCheckEnabled: spell,
        grammarCheckEnabled: grammar,
        autoCorrectEnabled: autoCorr,
        smartComposeEnabled: smartComp,
        fontFamily: font,
        textStyleFontSize: size,
        textColor: color,
      );

      // Persist per-account snapshot for instant restore on next login/switch
      await _saveCachedSettings(accountEmail, {
        if (mergedSettings != null) ...mergedSettings.toJson(),
        'language': ?lang,
        'spellingCheckEnabled': ?spell,
        'grammarCheckEnabled': ?grammar,
        'autoCorrectEnabled': ?autoCorr,
        'smartComposeEnabled': ?smartComp,
        'fontFamily': ?font,
        'textStyleFontSize': ?size,
        'textColor': ?color,
        'wallpaper': effectiveWall,
        'wallpaperIsLocalOnly': localOnlyWall && effectiveWall == cachedWall,
      });

      if (!isStillCurrent()) return;

      // Final state update
      if (kDebugMode) debugPrint('[SETTINGS]');
      print('[SETTINGS] Provider state updated');

      state = SettingsState(
        accountEmail: accountEmail,
        settings: mergedSettings,
        signatures: sigs,
        currentLanguage: lang,
        spellingCheckEnabled: spell,
        grammarCheckEnabled: grammar,
        autoCorrectEnabled: autoCorr,
        smartComposeEnabled: smartComp,
        fontFamily: font,
        textStyleFontSize: size,
        textColor: color,
        wallpaper: effectiveWall,
        isLoading: false,
        error: null,
      );
    } on ApiException catch (e) {
      if (isStillCurrent() && !e.isStale) {
        state = state.copyWith(
          accountEmail: accountEmail,
          isLoading: false,
          error: e.suppressToast ? null : e.message,
        );
      }
    } catch (e) {
      if (isStillCurrent()) {
        state = state.copyWith(
          accountEmail: accountEmail,
          isLoading: false,
          error: e.toString(),
        );
      }
    }
  }

  /// Partial update to general settings: PATCH /api/users/settings.
  Future<({bool success, String? message})> updateGeneralSettings(
    Map<String, dynamic> partialUpdates,
  ) async {
    print('[SETTINGS] PATCH payload fields = ${partialUpdates.keys.toList()}');
    final accountEmail = _activeAccountEmail;
    final sanitizedUpdates = Map<String, dynamic>.from(partialUpdates);
    if (sanitizedUpdates.containsKey('wallpaper')) {
      sanitizedUpdates['wallpaper'] = WallpaperImage.sanitizeSource(
        sanitizedUpdates['wallpaper'],
      );
    }
    await _saveCachedSettings(accountEmail, sanitizedUpdates);

    // Avoid sending multi-hundred-KB data URIs in PATCH /api/users/settings
    final apiPayload = Map<String, dynamic>.from(sanitizedUpdates);
    if (apiPayload['wallpaper'] is String &&
        (apiPayload['wallpaper'] as String).startsWith('data:image/')) {
      apiPayload.remove('wallpaper');
    }

    try {
      final updated = apiPayload.isNotEmpty
          ? await SettingsRepository.updateSettings(apiPayload)
          : (state.settings ?? const UserSettings());
      var effectiveUpdated = sanitizedUpdates.containsKey('wallpaper')
          ? updated.copyWith(wallpaper: sanitizedUpdates['wallpaper'] as String)
          : updated;
      if (sanitizedUpdates.containsKey('defaultReplyBehavior')) {
        effectiveUpdated = effectiveUpdated.copyWith(
          defaultReplyBehavior: UserSettings.normalizeReplyBehavior(
            sanitizedUpdates['defaultReplyBehavior'],
          ),
        );
      }
      print('[SETTINGS] Update success');
      state = state.copyWith(
        accountEmail: accountEmail.isNotEmpty ? accountEmail : state.accountEmail,
        settings: effectiveUpdated,
        wallpaper: sanitizedUpdates.containsKey('wallpaper')
            ? sanitizedUpdates['wallpaper'] as String
            : state.wallpaper,
        clearError: true,
      );
      await _saveCachedSettings(accountEmail, effectiveUpdated.toJson());
      print('[SETTINGS] Provider state synchronized');
      return (success: true, message: null);
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    } catch (e) {
      return (success: false, message: e.toString());
    }
  }

  /// Update language: PUT /api/settings/language
  Future<({bool success, String? message})> updateLanguage(
    String languageCode,
  ) async {
    final accountEmail = _activeAccountEmail;
    try {
      await SettingsRepository.updateLanguage(languageCode);
      state = state.copyWith(
        currentLanguage: languageCode,
        settings: state.settings?.copyWith(language: languageCode),
        clearError: true,
      );
      await _saveCachedSettings(accountEmail, {'language': languageCode});
      return (success: true, message: null);
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    } catch (e) {
      return (success: false, message: e.toString());
    }
  }

  /// Update composing & AI suggestions: PUT /api/settings/composing
  Future<({bool success, String? message})> updateComposing({
    required bool spellingCheckEnabled,
    required bool grammarCheckEnabled,
    required bool autoCorrectEnabled,
    required bool smartComposeEnabled,
  }) async {
    final accountEmail = _activeAccountEmail;
    try {
      await SettingsRepository.updateComposing(
        spellingCheckEnabled: spellingCheckEnabled,
        grammarCheckEnabled: grammarCheckEnabled,
        autoCorrectEnabled: autoCorrectEnabled,
        smartComposeEnabled: smartComposeEnabled,
      );
      state = state.copyWith(
        spellingCheckEnabled: spellingCheckEnabled,
        grammarCheckEnabled: grammarCheckEnabled,
        autoCorrectEnabled: autoCorrectEnabled,
        smartComposeEnabled: smartComposeEnabled,
        settings: state.settings?.copyWith(
          spellingCheckEnabled: spellingCheckEnabled,
          grammarCheckEnabled: grammarCheckEnabled,
          autoCorrectEnabled: autoCorrectEnabled,
          smartComposeEnabled: smartComposeEnabled,
        ),
        clearError: true,
      );
      await _saveCachedSettings(accountEmail, {
        'spellingCheckEnabled': spellingCheckEnabled,
        'grammarCheckEnabled': grammarCheckEnabled,
        'autoCorrectEnabled': autoCorrectEnabled,
        'smartComposeEnabled': smartComposeEnabled,
      });
      return (success: true, message: null);
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    } catch (e) {
      return (success: false, message: e.toString());
    }
  }

  /// Update typography & text style: PUT /api/settings/text-style
  Future<({bool success, String? message})> updateTextStyle({
    required String fontFamily,
    required String fontSize,
    String textColor = '#000000',
  }) async {
    final accountEmail = _activeAccountEmail;
    final normalizedColor = textColor.trim().toLowerCase();
    final previousState = state;
    final mutationSeq = ++_textStyleMutationSeq;
    state = state.copyWith(
      fontFamily: fontFamily,
      textStyleFontSize: fontSize,
      textColor: normalizedColor,
      settings: state.settings?.copyWith(
        fontFamily: fontFamily,
        textStyleFontSize: fontSize,
        textColor: normalizedColor,
      ),
      clearError: true,
    );
    try {
      final saved = await SettingsRepository.updateTextStyle(
        fontFamily: fontFamily,
        fontSize: fontSize,
        textColor: normalizedColor,
      );
      if (mutationSeq != _textStyleMutationSeq) {
        return (success: true, message: saved['message']);
      }
      final savedFont = saved['fontFamily'] ?? fontFamily;
      final savedSize = saved['fontSize'] ?? fontSize;
      final savedColor = saved['textColor'] ?? normalizedColor;
      state = state.copyWith(
        fontFamily: savedFont,
        textStyleFontSize: savedSize,
        textColor: savedColor,
        settings: state.settings?.copyWith(
          fontFamily: savedFont,
          textStyleFontSize: savedSize,
          textColor: savedColor,
        ),
        clearError: true,
      );
      await _saveCachedSettings(accountEmail, {
        'fontFamily': savedFont,
        'textStyleFontSize': savedSize,
        'textColor': savedColor,
      });
      return (success: true, message: saved['message']);
    } on ApiException catch (e) {
      if (mutationSeq == _textStyleMutationSeq) {
        state = previousState;
      }
      return (success: false, message: e.message);
    } catch (e) {
      if (mutationSeq == _textStyleMutationSeq) {
        state = previousState;
      }
      return (success: false, message: e.toString());
    }
  }

  /// Update wallpaper: PUT /api/settings/wallpaper + per-account persistence.
  Future<({bool success, String? message})> updateWallpaper(
    String wallpaper,
  ) async {
    final accountEmail = _activeAccountEmail;
    final clean = WallpaperImage.sanitizeSource(wallpaper);
    if (clean.isEmpty) {
      return (success: false, message: 'Invalid wallpaper image or URL.');
    }

    state = state.copyWith(
      accountEmail: accountEmail.isNotEmpty ? accountEmail : state.accountEmail,
      wallpaper: clean,
      settings: (state.settings ?? const UserSettings()).copyWith(
        wallpaper: clean,
      ),
      clearError: true,
    );
    await _saveCachedSettings(accountEmail, {
      'wallpaper': clean,
      'wallpaperIsLocalOnly': true,
    });

    try {
      await SettingsRepository.updateWallpaper(clean);
      await _saveCachedSettings(accountEmail, {
        'wallpaper': clean,
        'wallpaperIsLocalOnly': false,
      });
      return (success: true, message: null);
    } on ApiException catch (e) {
      // Custom uploaded images (`data:image/...`) may exceed API body size
      // limits; they remain persisted per account locally.
      if (clean.startsWith('data:image/')) {
        return (success: true, message: null);
      }
      return (success: false, message: e.message);
    } catch (e) {
      if (clean.startsWith('data:image/')) {
        return (success: true, message: null);
      }
      return (success: false, message: e.toString());
    }
  }

  /// Reset wallpaper: POST/PUT /api/settings/wallpaper/reset + clear cache.
  Future<({bool success, String? message})> resetWallpaper() async {
    final accountEmail = _activeAccountEmail;
    state = state.copyWith(
      accountEmail: accountEmail.isNotEmpty ? accountEmail : state.accountEmail,
      wallpaper: '',
      settings: (state.settings ?? const UserSettings()).copyWith(
        wallpaper: '',
      ),
      clearError: true,
    );
    await _saveCachedSettings(accountEmail, {
      'wallpaper': '',
      'wallpaperIsLocalOnly': false,
    });
    try {
      await SettingsRepository.resetWallpaper();
      return (success: true, message: null);
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    } catch (e) {
      return (success: false, message: e.toString());
    }
  }

  /// Create signature: POST /api/signatures
  Future<({bool success, SignatureModel? signature, String? message})>
      createSignature({
    required String name,
    required String content,
    bool isDefault = false,
  }) async {
    try {
      final newSig = await SettingsRepository.createSignature(
        name: name,
        content: content,
        isDefault: isDefault,
      );
      final sigs = await SettingsRepository.getSignatures();
      state = state.copyWith(signatures: sigs, clearError: true);
      return (success: true, signature: newSig, message: null);
    } on ApiException catch (e) {
      return (success: false, signature: null, message: e.message);
    } catch (e) {
      return (success: false, signature: null, message: e.toString());
    }
  }

  /// Update signature: PUT /api/signatures/{id}
  Future<({bool success, String? message})> updateSignature({
    required String id,
    required String name,
    required String content,
    bool isDefault = false,
  }) async {
    try {
      await SettingsRepository.updateSignature(
        id: id,
        name: name,
        content: content,
        isDefault: isDefault,
      );
      final sigs = await SettingsRepository.getSignatures();
      state = state.copyWith(signatures: sigs, clearError: true);
      return (success: true, message: null);
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    } catch (e) {
      return (success: false, message: e.toString());
    }
  }

  /// Delete signature: DELETE /api/signatures/{id}
  Future<({bool success, String? message})> deleteSignature(String id) async {
    try {
      await SettingsRepository.deleteSignature(id);
      final updated = state.signatures.where((s) => s.id != id).toList();
      state = state.copyWith(signatures: updated, clearError: true);
      return (success: true, message: null);
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    } catch (e) {
      return (success: false, message: e.toString());
    }
  }

  /// Set default signature: PATCH /api/signatures/{id}/default
  Future<({bool success, String? message})> setDefaultSignature(
    String id,
  ) async {
    try {
      await SettingsRepository.setDefaultSignature(id);
      final updated = state.signatures.map((s) {
        return s.copyWith(isDefault: s.id == id);
      }).toList();
      state = state.copyWith(signatures: updated, clearError: true);
      return (success: true, message: null);
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    } catch (e) {
      return (success: false, message: e.toString());
    }
  }

  /// Setup 2FA: POST /api/users/2fa/setup
  Future<({bool success, TwoFactorSetupData? data, String? message})>
      setup2FA() async {
    try {
      final setupData = await SettingsRepository.setup2FA();
      state = state.copyWith(setup2faData: setupData, clearError: true);
      return (success: true, data: setupData, message: null);
    } on ApiException catch (e) {
      return (success: false, data: null, message: e.message);
    } catch (e) {
      return (success: false, data: null, message: e.toString());
    }
  }

  /// Verify 2FA code: POST /api/users/2fa/verify
  Future<({bool success, String? message})> verify2FA(String code) async {
    try {
      final verified = await SettingsRepository.verify2FA(code);
      if (verified) {
        final updated = state.settings?.copyWith(twoFactorEnabled: true);
        if (updated != null) {
          state = state.copyWith(settings: updated, clearError: true);
        }
        return (success: true, message: null);
      } else {
        return (success: false, message: 'Invalid 2FA verification code');
      }
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    } catch (e) {
      return (success: false, message: e.toString());
    }
  }

  /// Disable 2FA: POST /api/users/2fa/disable
  Future<({bool success, String? message})> disable2FA() async {
    try {
      final disabled = await SettingsRepository.disable2FA();
      if (disabled) {
        final updated = state.settings?.copyWith(twoFactorEnabled: false);
        if (updated != null) {
          state = state.copyWith(settings: updated, clearError: true);
        }
        return (success: true, message: null);
      } else {
        return (success: false, message: 'Failed to disable 2FA');
      }
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    } catch (e) {
      return (success: false, message: e.toString());
    }
  }

  /// Clears state when switching accounts or signing out.
  void clear() {
    _loadingAccountId = null;
    state = const SettingsState();
  }
}

/// Dedicated provider for Settings state management.
///
/// The provider factory does NOT trigger a network load synchronously
/// (which would cause "Tried to modify provider while widget tree was building").
/// Loading is triggered from the screen via addPostFrameCallback or ref.listen.
final settingsProvider = StateNotifierProvider<SettingsNotifier, SettingsState>(
  (ref) {
    ref.watch(accountSessionProvider);
    return SettingsNotifier(ref);
  },
);
