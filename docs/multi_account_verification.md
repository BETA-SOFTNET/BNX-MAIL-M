# BNX Mail multi-account implementation and verification

## A. Root causes

| File and symbol | Previous behavior | Corrected behavior |
|---|---|---|
| `lib/core/network/token_service.dart`, `TokenService.saveTokens`, `setActiveCredentialsAtomic` | Login, refresh and switching wrote a shared bearer slot, and the desktop fallback copied credentials to disk as plaintext. | `AccountVault` serializes secure credential writes and migrates the known legacy keys. The active session resolves credentials by owner. |
| `lib/core/network/session_coordinator.dart:123`, `AccountSessionManager.switchAccount` | The older coordinator published the target identity before it completed credential validation. A second activation path existed in single-account sign-out. | The generation advances before storage work. The previous session is cancelled and the validated account is published through a single method. A failed target can recover with a fresh previous-account session. |
| `lib/data/account_provider.dart:106`, `AccountsNotifier.signOutSingleAccount` | Removing an inactive account could use the active account’s credentials for logout. | Revocation uses the removed account record. A fallback activation goes through the same manager. |
| `lib/data/account_hydration_coordinator.dart:16`, `AccountHydrationCoordinator.hydrate` | Login, splash, constructor fetches and the shell each scheduled startup work. | Each activation has one coalesced hydration operation. Provider constructors whose fetches duplicated hydration have been simplified. |
| `lib/core/network/dio_client.dart:49`, `DioClient.attachSessionInterceptor` | Temporary-token paths bypassed normal ownership checks, and a late request could refresh or log out the wrong account. | Requests carry the captured account session, epoch and request ID. Active responses, retries and error paths check ownership. Token refresh is serialized independently per account. |
| `lib/data/email_provider.dart`, `EmailNotifier.loadFolder` and `forceRefreshFolder` | Cancellation could fall through to a fallback endpoint and be treated as an empty mailbox. | Cancellation propagates from the repository and preserves committed rows. A superseded request does not clear the newer request’s loading state. |
| `lib/features/inbox/presentation/email_list_screen.dart`, `_EmailListScreenState.build` | The list applied a second deduplication by bare message ID and mixed server counts with UI row counts. | The selector uses owner and canonical message identity. The same output supplies page rows, ranges and row counts. The previous production 33/31/30 sample was unavailable for replay. A controlled fixture verifies the same counts with a duplicate message identity. |
| `lib/data/all_inboxes_provider.dart:75`, `AllInboxesNotifier.loadAllInboxes` | Aggregation used raw credential overrides and could drop a failed owner’s previous rows. | Aggregation uses explicit account scopes, composite identities and an independent generation. Partial failures retain successful and previously valid rows. |
| `lib/core/network/api_client.dart`, `ApiClient._send` | Plain delivery responses could reach JSON decoding, and delivery coalescing lacked request-body identity. | Casbox delivery uses plain response parsing and body-aware in-flight coalescing. |

## B. Deletion manifest

The full audit of symbols, callers, replacements and preserved workflows is in [the deletion manifest](multi_account_deletion_manifest.md). The runtime forwarding alias, mutable active-token slot, alternate sign-out switch path, login and splash hydration fan-out, and unowned legacy label/Casbox aliases were removed.

## C. Modified files

| Area | Change | Verification |
|---|---|---|
| `lib/core/network` | Secure migration, activation, request ownership, response handling, refresh and folder disk-cache scoping | Session and hydration suites |
| `lib/data` and repositories | Scoped Riverpod state, account-specific settings, profile and quota reads, mailbox cancellation, Casbox/chat ownership and All Inboxes aggregation | Account, Casbox and mailbox fixtures |
| `lib/main.dart`, `lib/core/router`, dashboard, login and account menus | Activation routing and a session-keyed shell. Add Account returns to its origin after saving the new account. | Manager and account popup tests |
| Email list, reader, composer and selection UI | Shared pagination, owner-specific actions, scoped scroll storage and draft buffers | Selector, aggregate requests and interrupted upload tests |
| `bit_tool_module/lib` | Host-provided session validity and credential restrictions for configured API origins | Static analysis and Android compile |

<details>
<summary>Modified file index</summary>

| Directory | Files |
|---|---|
| `bit_tool_module/lib/src/api/client` | `api_client.dart` |
| `bit_tool_module/lib/src/api/facade` | `bit_tool_api_facade.dart` |
| `bit_tool_module/lib/src/providers` | `bit_tool_providers.dart` |
| `integration_test` | `mobile_mailbox_test.dart` |
| `lib/core/network` | `api_client.dart`, `dio_client.dart`, `local_cache_service.dart`, `session_coordinator.dart`, `token_refresh_service.dart`, `token_service.dart` |
| `lib/core/notifications` | `notification_router.dart`, `notification_service.dart` |
| `lib/core/router` | `router.dart` |
| `lib/core/widgets` | `account_switcher.dart`, `avatar_widget.dart`, `compose_dialog.dart`, `email_body.dart`, `email_tile.dart`, `top_search_bar.dart` |
| `lib/data` | `account_provider.dart`, `all_inboxes_provider.dart`, `app_state_provider.dart`, `colab_provider.dart`, `connection_provider.dart`, `email_provider.dart`, `notification_provider.dart`, `settings_provider.dart`, `storage_provider.dart`, `subscription_provider.dart`, `vault_provider.dart` |
| `lib/data/repositories` | `auth_repository.dart`, `casbox_repository.dart`, `group_repository.dart`, `label_repository.dart`, `mail_repository.dart`, `settings_repository.dart`, `user_repository.dart` |
| `lib/features/ai/data` | `analytics_provider.dart` |
| `lib/features/auth/presentation/notifiers` | `auth_notifier.dart` |
| `lib/features/auth/presentation/pages` | `business_onboarding_screen.dart`, `login_screen.dart`, `register_account_type_screen.dart` |
| `lib/features/dashboard/presentation` | `colab_screen.dart`, `dashboard_shell.dart`, `splash_screen.dart` |
| `lib/features/inbox/presentation` | `email_list_screen.dart`, `snooze_scheduler_dialog.dart` |
| `lib/features/profile/presentation` | `profile_screen.dart` |
| `lib/features/settings/presentation` | `settings_screen.dart` |
| `lib` | `main.dart` |
| `test` | `casbox_all_apis_test.dart`, `colab_chat_image_preview_test.dart`, `manage_labels_screen_and_sidebar_test.dart`, `multi_account_popup_switch_test.dart`, `multi_account_switch_stress_test.dart`, `session_coordinator_test.dart`, `sync_issues_test.dart` |

</details>

## D. New files

| File | Responsibility | Integration |
|---|---|---|
| `lib/core/network/account_vault.dart` | Secure records, legacy migration and guarded token rotation | Auth repository, session manager and request refresh |
| `lib/core/network/request_coordinator.dart` | Canonical request keys and in-flight coalescing | Shared API transport |
| `lib/data/account_hydration_coordinator.dart` | One startup pass for each published session | Riverpod account activation listener |
| `lib/data/account_scoped_selector.dart` | Composite deduplication and page math | Existing mailbox list |
| `test/account_hydration_test.dart`, `test/support/account_test_support.dart` | Executable hydration, paging and cancellation coverage with fake storage/transport | Flutter test suite |

## E. API ownership verification

| Endpoints | Account and token source | Ownership and deduplication | Verification |
|---|---|---|---|
| `/api/auth/login` | Login response identity. No active bearer in the request. | Storage-only save | Successful and failed add-account tests |
| `/api/auth/refresh` | Original owner’s vault record | Separate in-flight refresh per account, guarded rotation on persistence | Independent refresh and removal test |
| `/api/chat/user/{email}`, `/api/mail/labels` | Captured owner, normalized email, owner’s bearer | Epoch and session guard, canonical GET key | Encoded owner and token assertions |
| `/api/mail/inbox`, `/api/mail/important` | Active owner or explicit aggregation scope | Owner and epoch; matching GETs coalesce | Shared-query, delayed response and cancelled refresh tests |
| `/api/casbox/delivered` | Captured owner’s session | Owner, epoch and operation body | Concurrent plain HTTP 200 fixture |
| `/api/mail/star`, `/api/mail/archive`, `/api/mail/trash`, `/api/mail/send` | Aggregated message owner | Explicit owner-bound context | Account B actions while Account A remains selected |

## F. Feature isolation

| Features | Isolation mechanism | Verification |
|---|---|---|
| Email, unread counts, labels, pagination and All Inboxes | Account/session-scoped state, composite message identity and selected-row keys | Controlled mailbox and aggregation tests |
| Profile, settings, signatures, wallpaper, language, text and composing settings, templates, storage quota | Scoped provider instances and owner-bound API transport | Hydration fixture and static inspection. Cross-account parity on-device remains unverified. |
| Contacts, blocked contacts, aliases, connections, Casbox and chat | Scoped providers, account-specific repository inputs, guarded polling and disposal | Chat/labels transport tests and Casbox fixture suite. End-to-end coverage varies by endpoint. |
| Notifications | Account-aware event routing validates the destination before navigation | Static inspection. Terminated-app device routing remains unverified. |
| Unsent drafts | Scoped compose buffers and cancellation at the network boundary | Interrupted multipart request tested. Restoring the complete editor state after switching remains unverified on-device. |

## G. Tests

The focused suite covers adding and failing to add an account, latest-wins switching, 50 activations, stale 401/403, missing target recovery, restart, owner-bound chat/labels, duplicate and distinct queries, plaintext delivery success, Important refresh cancellation, page ranges, All Inboxes duplicates and partial failures, owner actions, refresh isolation and removal, and interrupted multipart writes.

| Test group | Expected result | Actual result | Status |
|---|---|---|---|
| Focused account, hydration, request, Casbox and Colab suite | All cases pass with fake storage and controlled transport | 44 passed | PASS |
| Account picker | Saved accounts appear and selecting a row invokes activation | 2 passed, including the storage-backed registry test | PASS |
| BitTool module | Existing provider and utility UI fixtures compile and pass | 7 passed | PASS |
| Legacy migration | Normalize duplicate records, preserve primary and last active, remove superseded keys and repeat safely | Passed separately alongside the four activation stress cases | PASS |
| WebSocket event replay | Old account events cannot update the new account | The app has no live WebSocket implementation to exercise | NOT RUN |
| Complete rendered state comparison across all provider features and platforms | On-device workflows pass across multiple saved accounts | Device verification did not run | NOT RUN |

## H. Analysis and builds

| Command | Result |
|---|---|
| `flutter pub get` | Passed |
| `dart format` | Ran against changed Dart files. Formatting-only changes outside edited code were reduced during review. |
| `flutter analyze --no-pub` | Passed with no issues |
| `flutter test --no-pub --reporter expanded --timeout 30s` | 225 passed and 27 failed. Every failing test name also failed on the clean baseline. |
| `flutter build apk --debug --no-pub` | Passed. Output at `build/app/outputs/flutter-apk/app-debug.apk`. |
| `flutter test integration_test/mobile_mailbox_test.dart -d macos` | Blocked before launch by the Swift package manifest error. |

The clean baseline had 217 passing tests and 28 failures. Its failures included registration, recipient details, signatures, Casbox retry and mobile route fixtures. macOS device integration stopped in Xcode while resolving the GoogleAppMeasurement Swift Package Manager manifest. A mobile device was unavailable in `adb devices`.

## I. Remaining risks

- Legacy credential migration needs a device check against an existing installation and its platform secure store.
- The active Flutter project uses HTTP polling for Casbox and chat. No application WebSocket implementation was found, so there is no socket-event integration test.
- The production Important Mail payload and a live test-account backend were unavailable. Endpoint compatibility was tested with controlled adapters. Production write operations were not used for testing.

## J. Acceptance checklist

- [x] One activation path and one coalesced startup hydration per tested activation.
- [x] Storage-only vault and owner-specific refresh and revocation inputs.
- [x] Add Account preserves the active session in controlled tests.
- [x] Rapid switching rejects stale responses and cancels superseded sessions.
- [x] All Inboxes preserves equal IDs across owners and owner-specific writes.
- [x] Important refresh cancellation preserves valid rows and pagination uses a shared selector.
- [x] Casbox delivery accepts the documented plain-success response.
- [ ] Complete on-device verification of existing account workflows and every provider listed in the brief.
- [ ] Production acceptance with a passing full suite and device integration.

<details>
<summary>Tests that failed in both the final and baseline runs</summary>

- auth_registration_responsive_test.dart: Registration page navigation and searchable country picker work cleanly without overflow
- casbox_archive_backend_sync_test.dart: Casbox Seamless Backend Archive & Unarchive API Integration Tests Each archive or unarchive triggers seamless backend API call & retrieves latest data via fetchMessages
- casbox_archive_toggle_test.dart: Casbox offers retry after a failed first load
- compose_recipient_suggestions_test.dart: ComposeDialog recipient autocomplete UI desktop Compose shows inline TEMPLATES, SIGNATURES, and Enter link popovers cleanly
- desktop_resize_overflow_test.dart: Desktop Window Resize, Icon Sidebar & Zero-Overflow Tests Manage Labels, Help, Settings, Analytics, Storage, Manage Account render without overflow across widths 360px - 1200px
- desktop_resize_overflow_test.dart: Desktop Window Resize, Icon Sidebar & Zero-Overflow Tests Sidebar sections follow exact order (Snoozed below Trash, Important under Less)
- email_recipient_details_test.dart: An open Sent details panel displays CC and BCC after hydration
- email_recipient_details_test.dart: Mail send serializes To, CC and BCC as separate address lists
- email_recipient_details_test.dart: Missing optional recipient details leave Sent mail visible
- endpoint_fixes_regression_test.dart: end-to-end: fetch Unread -> open mail -> POST /api/mail/read/{uid} -> refresh Unread removes it
- mobile_inbox_date_refresh_templates_test.dart: Mobile Inbox 1-Month Date Filter Tests (Android & iOS alone) On Android, inbox displays only emails from past calendar month (e.g. 15th sep - 15th oct)
- mobile_mailbox_regression_test.dart: android: Casbox request lifecycle and signed template send
- mobile_mailbox_regression_test.dart: android: mailbox categories, Sent and Important
- mobile_mailbox_regression_test.dart: android: mobile section fade and rapid navigation
- mobile_mailbox_regression_test.dart: iOS: Casbox request lifecycle and signed template send
- mobile_mailbox_regression_test.dart: iOS: mailbox categories, Sent and Important
- mobile_mailbox_regression_test.dart: iOS: mobile section fade and rapid navigation
- mobile_overflow_test.dart: Casbox conversation view and pending request banner render on 360px and 390px without overflow
- mobile_overflow_test.dart: ProfileScreen renders on 360px mobile viewport without overflow errors
- registration_password_test.dart: business-password validates both password fields live
- registration_password_test.dart: child-password validates both password fields live
- registration_password_test.dart: password validates both password fields live
- settings_signatures_workflow_test.dart: Settings Email Signatures Workflow & Mobile UI Tests Adding a second signature creates Signature 2 and preserves both signatures
- settings_signatures_workflow_test.dart: Settings Email Signatures Workflow & Mobile UI Tests Clicking + Add Signature creates exactly one signature chip without duplicates
- settings_signatures_workflow_test.dart: Settings Email Signatures Workflow & Mobile UI Tests Signature Editor renders on 360px mobile viewport without overflow
- settings_tabs_and_compose_overflow_test.dart: Compose Dialog Mobile Overflow Tests ComposeDialog renders on narrow 320px screen without overflow in Mail and Casbox modes
- snoozed_unsnooze_flow_test.dart: MailRepository snoozeEmail & unsnoozeEmail send expected endpoints, query params, and logs

</details>
