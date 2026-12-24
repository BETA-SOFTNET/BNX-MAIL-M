# Manage Account — API Reference

All endpoints are called via `ApiClient` (`03_shared_core/lib/core/network/api_client.dart`) using the active JWT from `TokenService`, orchestrated by `UserRepository`, `AuthRepository`, `StorageRepository`, `AccountsNotifier`, and `ManageAccountScreen`.

## User Profile & Settings
- `GET /api/users/me` — Fetch current authenticated user profile
- `GET /api/users/settings` — Fetch user preferences & settings
- `PATCH /api/users/profile` (fallback `PATCH /api/users/settings`) — Update profile fields
- `PATCH /api/users/settings` (fallback `PUT /api/users/settings`) — Save settings
- `GET /api/users/recovery` / `PATCH /api/users/recovery` — Recovery email & phone
- `DELETE /api/users/profile-picture` — Remove profile picture
- `GET /api/users/profile-picture/{username}` — Profile avatar URL

## Connected Mailboxes & Sub-IDs
- `GET /api/emails/list` — List connected mail accounts / sub-IDs
- `POST /api/emails/create` — Create new mailbox / alias / sub-ID
- `POST /api/emails/{emailId}/set-primary` — Switch primary mailbox
- `GET /api/verification/initiate/{emailId}` — Initiate email verification

## Signatures & Security
- `GET /api/signatures` — List email signatures
- `POST /api/signatures` — Create signature
- `PATCH /api/signatures/{id}` — Update signature
- `DELETE /api/signatures/{id}` — Delete signature
- `PATCH /api/signatures/{id}/default` — Set default signature
- `POST /api/auth/change-password` (fallback `/api/user/change-password`) — Change password

## Business Onboarding & Status
- `GET /api/business/status?username={username}` — Check business onboarding status
- `POST /api/business/onboarding` / `POST /api/business/onboard` — Submit business onboarding

## Storage Quota
- Handled via `StorageRepository` (`lib/data/repositories/storage_repository.dart`) and displayed inside `ManageAccountScreen`.
