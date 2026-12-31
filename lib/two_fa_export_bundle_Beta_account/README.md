# Beta / B2Auth 2-Step Verification (2FA) Export Bundle

Self-contained drop-in Flutter module for **Account & Security → 2-Step Verification** (`Set up` / `Manage`, Enable 2FA with QR/secret + 6-digit TOTP verification, and Disable 2FA with password or 6-digit TOTP/recovery code).

---

## 1. Folder Structure

```text
two_fa_export_bundle/
├── README.md                              # This integration manual
├── network/
│   └── two_fa_api_client.dart             # HTTP client (GET/POST/DELETE + optional 401 refresh hook)
├── services/
│   └── security_api_service.dart          # All 2FA & Cloud Authenticator API methods
└── widgets/
    ├── two_factor_section_card.dart       # Drop-in "2-Step Verification" row (On/Off + Set up/Manage)
    ├── enable_2fa_dialog.dart             # Enable 2FA modal (QR/Secret + 6-digit TOTP verify)
    └── disable_2fa_dialog.dart            # Disable 2FA modal (Password or 6-digit code)
```

---

## 2. Prerequisites (`pubspec.yaml`)

Add `http` to your target Flutter project's `pubspec.yaml` (no Provider/Riverpod/SharedPreferences required):

```yaml
dependencies:
  flutter:
    sdk: flutter
  http: ^1.2.0
```

Then copy the `two_fa_export_bundle/` folder into your project's `lib/` directory (e.g. `lib/two_fa_export_bundle/`) and run:

```sh
flutter pub get
```

---

## 3. API Endpoints Reference

Base URL: `https://api.bnxmail.com/api` (configurable via `SecurityApiService(baseUrl: ...)`).  
All requests require `Authorization: Bearer <accessToken>` and `Content-Type: application/json`.

| Action | Method & Endpoint | Request Body | Expected Response |
| :--- | :--- | :--- | :--- |
| Check 2FA Status | `GET /users/me` | — | `{ "success": true, "data": { "twoFactorEnabled": true/false } }` |
| Initialize 2FA Setup | `POST /users/2fa/setup` | — | `{ "success": true, "data": { "secret": "...", "qrCode": "data:image/png;base64,..." } }` |
| Verify & Enable 2FA | `POST /users/2fa/verify` | `{ "code": "123456" }` | `{ "success": true, "message": "..." }` |
| Disable 2FA | `POST /users/2fa/disable` | `{ "password": "..." }` **or** `{ "code": "123456" }` | `{ "success": true, "message": "..." }` |
| List Authenticator Accounts | `GET /users/2fa/accounts` | — | `{ "success": true, "data": [ { "id": 30, "accountName": "..." } ] }` |
| Add Authenticator Account | `POST /users/2fa/accounts` | `{ "name": "...", "secret": "..." }` | `{ "success": true, "data": { ... } }` |
| Delete Authenticator Account | `DELETE /users/2fa/accounts/{id}` | — | `{ "success": true, "message": "Account deleted successfully" }` |

---

## 4. Quick Integration (Drop-in Card)

Place `TwoFactorSectionCard` directly inside your **Account & Security** screen:

```dart
import 'package:your_app/two_fa_export_bundle/widgets/two_factor_section_card.dart';

TwoFactorSectionCard(
  accessToken: currentUserAccessToken,
  accountEmail: currentUserEmail,
  initialTwoFactorEnabled: false, // Synced automatically from GET /users/me
  accentColor: const Color(0xFF2F02BF),
  onStatusChanged: (bool isEnabled) {
    // Optional: update your app's user/settings state
  },
)
```

---

## 5. Direct Dialog Integration (Custom Button)

If you already have your own **Set up** / **Manage** button UI, call `Enable2FaDialog.show` and `Disable2FaDialog.show` directly:

```dart
import 'package:your_app/two_fa_export_bundle/services/security_api_service.dart';
import 'package:your_app/two_fa_export_bundle/widgets/enable_2fa_dialog.dart';
import 'package:your_app/two_fa_export_bundle/widgets/disable_2fa_dialog.dart';

final securityApiService = SecurityApiService();

// When 2FA is OFF -> Set up:
Enable2FaDialog.show(
  context,
  securityApiService: securityApiService,
  accessToken: accessToken,
  accountEmail: accountEmail,
  requireApiSuccess: true,
  onEnabled: () {
    // Re-fetch user profile / update local 2FA state to true
  },
  onFeedback: (message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  },
);

// When 2FA is ON -> Manage / Disable:
Disable2FaDialog.show(
  context,
  securityApiService: securityApiService,
  accessToken: accessToken,
  onDisabled: (message) {
    // Re-fetch user profile / update local 2FA state to false
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  },
);
```

---

## 6. Optional: Automatic 401 Token Refresh Hook

If your app rotates short-lived access tokens, wire `TwoFaApiClient.onTokenRefresh` once at app startup:

```dart
import 'package:your_app/two_fa_export_bundle/network/two_fa_api_client.dart';

TwoFaApiClient.onTokenRefresh = () async {
  // Refresh your session and return the new access token (or null if expired)
  return await yourAuthService.refreshAccessToken();
};
```
