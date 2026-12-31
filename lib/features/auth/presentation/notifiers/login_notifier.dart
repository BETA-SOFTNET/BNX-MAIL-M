import 'package:flutter/material.dart';

import '../../../../core/network/api_exception.dart';
import '../../../../data/repositories/auth_repository.dart';
import '../../../../models/user_model.dart';

class LoginState {
  final bool isLoading;
  final bool isSendingOtp;
  final String? emailError;
  final String? passwordError;
  final String? generalError;
  final String? successMessage;
  final bool staySignedIn;
  final UserModel? user;

  /// 2FA Login Challenge state (only set when the signing-in account has 2FA enabled).
  final bool requires2FA;
  final String? tempToken;
  final String? pendingEmail;
  final bool useRecoveryMode;
  final bool recoveryOtpSent;

  LoginState({
    this.isLoading = false,
    this.isSendingOtp = false,
    this.emailError,
    this.passwordError,
    this.generalError,
    this.successMessage,
    this.staySignedIn = true,
    this.user,
    this.requires2FA = false,
    this.tempToken,
    this.pendingEmail,
    this.useRecoveryMode = false,
    this.recoveryOtpSent = false,
  });

  LoginState copyWith({
    bool? isLoading,
    bool? isSendingOtp,
    String? emailError,
    String? passwordError,
    String? generalError,
    String? successMessage,
    bool? staySignedIn,
    UserModel? user,
    bool clearUser = false,
    bool? requires2FA,
    String? tempToken,
    String? pendingEmail,
    bool clear2FA = false,
    bool? useRecoveryMode,
    bool? recoveryOtpSent,
  }) {
    return LoginState(
      isLoading: isLoading ?? this.isLoading,
      isSendingOtp: isSendingOtp ?? this.isSendingOtp,
      emailError: emailError,
      passwordError: passwordError,
      generalError: generalError,
      successMessage: successMessage,
      staySignedIn: staySignedIn ?? this.staySignedIn,
      user: clearUser ? null : (user ?? this.user),
      requires2FA: clear2FA ? false : (requires2FA ?? this.requires2FA),
      tempToken: clear2FA ? null : (tempToken ?? this.tempToken),
      pendingEmail: clear2FA ? null : (pendingEmail ?? this.pendingEmail),
      useRecoveryMode: clear2FA
          ? false
          : (useRecoveryMode ?? this.useRecoveryMode),
      recoveryOtpSent: clear2FA
          ? false
          : (recoveryOtpSent ?? this.recoveryOtpSent),
    );
  }
}

class LoginNotifier extends ValueNotifier<LoginState> {
  LoginNotifier() : super(LoginState());

  UserModel? get authenticatedUser => value.user;

  void toggleStaySignedIn(bool? value) {
    this.value = this.value.copyWith(staySignedIn: value ?? false);
  }

  /// Signs in with email/password.
  /// Returns `true` when authentication is completely finished (non-2FA account).
  /// Returns `false` if validation failed, API errored, OR if the account
  /// requires 2FA (check `value.requires2FA` in that case).
  Future<bool> signIn(String email, String password) async {
    value = value.copyWith(
      isLoading: true,
      generalError: null,
      successMessage: null,
      clearUser: true,
      clear2FA: true,
    );

    String? emailErr;
    String? passErr;
    bool hasError = false;

    if (email.isEmpty) {
      emailErr = 'Email Address is required';
      hasError = true;
    } else if (!RegExp(r'^[\w-\.]+@([\w-]+\.)+[\w-]{2,4}$').hasMatch(email)) {
      emailErr = 'Please enter a valid email address';
      hasError = true;
    }

    if (password.isEmpty) {
      passErr = 'Password is required';
      hasError = true;
    }

    if (hasError) {
      value = value.copyWith(
        isLoading: false,
        emailError: emailErr,
        passwordError: passErr,
      );
      return false;
    }

    try {
      final result = await AuthRepository.loginWithResult(email, password);
      if (result.requires2FA) {
        value = value.copyWith(
          isLoading: false,
          requires2FA: true,
          tempToken: result.tempToken,
          pendingEmail: result.email ?? email,
          useRecoveryMode: false,
          recoveryOtpSent: false,
        );
        return false;
      }
      value = value.copyWith(
        isLoading: false,
        user: result.user,
        clear2FA: true,
      );
      return true;
    } on ApiException catch (e) {
      value = value.copyWith(isLoading: false, generalError: e.message);
      return false;
    } catch (e, stack) {
      print('[LOGIN ERROR] Unexpected error during login: $e\n$stack');
      value = value.copyWith(
        isLoading: false,
        generalError: 'Failed to sign in. Please try again.',
      );
      return false;
    }
  }

  /// Verifies the 6-digit authenticator code, backup recovery code, or emailed
  /// recovery OTP:
  /// - When in email recovery OTP mode (`useRecoveryMode && recoveryOtpSent`),
  ///   calls `POST /api/auth/login/2fa/verify-otp` with `{tempToken, otp}`.
  /// - Otherwise calls `POST /api/auth/login/2fa` with `{tempToken, code}`.
  Future<bool> verifyTwoFactorCode(String rawCode) async {
    final tempToken = value.tempToken ?? '';
    final code = rawCode.trim();
    if (tempToken.isEmpty) {
      value = value.copyWith(
        generalError: '2FA session expired. Please sign in again.',
      );
      return false;
    }
    if (code.isEmpty) {
      value = value.copyWith(
        generalError: value.useRecoveryMode
            ? 'Please enter the recovery code'
            : 'Please enter the 6-digit verification code',
        successMessage: value.successMessage,
      );
      return false;
    }

    final preservedSuccess = value.recoveryOtpSent
        ? value.successMessage
        : null;
    final useVerifyOtpApi = value.useRecoveryMode && value.recoveryOtpSent;

    value = value.copyWith(
      isLoading: true,
      generalError: null,
      successMessage: preservedSuccess,
    );

    try {
      final user = useVerifyOtpApi
          ? await AuthRepository.verifyLogin2faOtp(
              tempToken: tempToken,
              otp: code,
              fallbackEmail: value.pendingEmail ?? '',
            )
          : await AuthRepository.verifyLogin2fa(
              tempToken: tempToken,
              code: code,
              fallbackEmail: value.pendingEmail ?? '',
            );
      value = value.copyWith(
        isLoading: false,
        user: user,
        clear2FA: true,
      );
      return true;
    } on ApiException catch (e) {
      value = value.copyWith(
        isLoading: false,
        generalError: e.message,
        successMessage: preservedSuccess,
      );
      return false;
    } catch (e, stack) {
      print('[LOGIN 2FA ERROR] Unexpected error verifying 2FA: $e\n$stack');
      value = value.copyWith(
        isLoading: false,
        generalError: 'Failed to verify code. Please try again.',
        successMessage: preservedSuccess,
      );
      return false;
    }
  }

  /// Requests a recovery OTP sent to the user's email via
  /// `POST /api/auth/login/2fa/send-otp`.
  Future<bool> sendRecoveryOtp() async {
    final tempToken = value.tempToken ?? '';
    if (tempToken.isEmpty) {
      value = value.copyWith(
        generalError: '2FA session expired. Please sign in again.',
      );
      return false;
    }
    if (value.isSendingOtp) return false;

    value = value.copyWith(
      isSendingOtp: true,
      generalError: null,
      successMessage: null,
    );

    try {
      final msg = await AuthRepository.sendLogin2faOtp(tempToken: tempToken);
      value = value.copyWith(
        isSendingOtp: false,
        useRecoveryMode: true,
        recoveryOtpSent: true,
        successMessage: msg,
        generalError: null,
      );
      return true;
    } on ApiException catch (e) {
      value = value.copyWith(
        isSendingOtp: false,
        generalError: e.message,
        successMessage: null,
      );
      return false;
    } catch (e, stack) {
      print('[LOGIN 2FA OTP ERROR] Unexpected error sending OTP: $e\n$stack');
      value = value.copyWith(
        isSendingOtp: false,
        generalError: 'Failed to send recovery code. Please try again.',
        successMessage: null,
      );
      return false;
    }
  }

  void switchToRecoveryMode() {
    value = value.copyWith(
      useRecoveryMode: true,
      generalError: null,
      successMessage: value.recoveryOtpSent
          ? 'Recovery code sent to your email'
          : null,
    );
  }

  void switchToAuthenticatorMode() {
    value = value.copyWith(
      useRecoveryMode: false,
      generalError: null,
      successMessage: null,
    );
  }

  void cancelTwoFactor() {
    value = value.copyWith(
      isLoading: false,
      isSendingOtp: false,
      generalError: null,
      successMessage: null,
      clear2FA: true,
      clearUser: true,
    );
  }
}
