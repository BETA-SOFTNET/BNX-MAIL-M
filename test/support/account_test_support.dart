import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_bnx_mail/core/network/account_vault.dart';
import 'package:flutter_bnx_mail/core/network/session_coordinator.dart';
import 'package:flutter_bnx_mail/core/network/token_service.dart';

void installAccountStorage() => FlutterSecureStorage.setMockInitialValues({});

Future<void> seedAccount(
  String email,
  String accessToken, {
  String? refreshToken,
  String? name,
  AccountVault? vault,
}) async {
  await (vault ?? TokenService.vault).saveAccount(
    AccountRecord({
      'email': email,
      'name': name ?? email.split('@').first,
      'accessToken': accessToken,
      'refreshToken': refreshToken ?? '',
    }),
  );
}

Future<void> activateAccount(
  String email,
  String accessToken, {
  String? refreshToken,
}) async {
  await seedAccount(email, accessToken, refreshToken: refreshToken);
  await AccountSessionManager.instance.switchAccount(email);
}
