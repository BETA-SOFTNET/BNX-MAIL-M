# Bit Tool (Left Sidebar) & Manage Account — Complete Export Bundle

This standalone folder contains the complete, unmodified source files, local packages, assets, APIs, state providers, models, and UI designs for:
1. **Bit Tool (Left Sidebar Utility Rail & Desktop Utility Panels)** (`01_bit_tool_left_sidebar/`)
2. **Manage Account (Profile, Sub-IDs, Account Switching, Security, Storage)** (`02_manage_account/`)
3. **Shared Core Dependencies (Network, Token/Account Vault, Theme, Widgets)** (`03_shared_core/`)

> **Note:** Nothing in `cliks_business/` was modified for this export.

---

## Folder Structure & Integration Order

### Step 1: Add Local Packages & Assets (`pubspec.yaml`)
Copy `01_bit_tool_left_sidebar/packages/bit_tool_api_module` and `01_bit_tool_left_sidebar/packages/bit_tool_calculator_module` into your target project root, and `assets/bit_tool_logo.png` into `assets/`:

```yaml
dependencies:
  flutter_riverpod: ^2.6.1
  lucide_icons_flutter: ^3.1.20
  flutter_animate: ^4.5.0
  file_picker: ^11.0.3
  http: ^1.6.0
  bit_tool_api_module:
    path: bit_tool_api_module
  bit_tool_calculator_module:
    path: bit_tool_calculator_module

flutter:
  assets:
    - assets/bit_tool_logo.png
```

### Step 2: Copy Shared Core (`03_shared_core/`)
Copy `03_shared_core/lib/core/` into your target project's `lib/core/`:
- `core/network/api_client.dart` — HTTP client with auth headers & token refresh
- `core/network/api_exception.dart` — Typed API exception
- `core/network/token_service.dart` — Secure access/refresh token storage
- `core/network/account_vault.dart` — Multi-account local credential vault
- `core/network/cliks_auth_service.dart` — Auth & session service
- `core/theme/app_colors.dart` — Theme & platform helpers
- `core/widgets/avatar_widget.dart` — User avatar widget
- `core/navigation/navigation_provider.dart` — Route/navigation state

### Step 3: Wire Bit Tool Left Sidebar (`01_bit_tool_left_sidebar/`)
Copy `01_bit_tool_left_sidebar/lib/` into your target project's `lib/`:
1. `features/navigation/providers/bit_tool_provider.dart` — Riverpod providers wrapping `BitToolApiModule` with active session token & account switching.
2. `features/navigation/widgets/sidebar_utility_rail.dart` — `SidebarUtilityRail` widget mounted in the left sidebar (`sidebar.dart` line 116).
3. `features/navigation/widgets/macos_right_utility_rail.dart` — `MacOSRightUtilityRail` widget for desktop/macOS right-side utility panels (Calculator, Calendar, Contacts, Quick Notes, Weather).
4. `widgets/calculator/beta_calculator.dart` — Embedded calculator widget.

### Step 4: Wire Manage Account (`02_manage_account/`)
Copy `02_manage_account/lib/` into your target project's `lib/`:
1. **Models**: `models/account_model.dart`, `models/two_factor_model.dart`, `models/user_model.dart`, `models/user_settings_model.dart`
2. **Repositories**: `data/repositories/user_repository.dart`, `data/repositories/auth_repository.dart`, `data/repositories/storage_repository.dart`
3. **Providers**: `data/account_provider.dart`, `data/settings_provider.dart`
4. **UI Screens & Cards**:
   - `features/profile/presentation/manage_account_screen.dart` (`ManageAccountScreen(initialTab: 0..4)`)
   - `features/profile/presentation/profile_screen.dart`
   - `features/profile/pages/profile_page.dart`
   - `features/navigation/widgets/macos_account_menu_card.dart`
   - `features/navigation/widgets/macos_showroom_menu_card.dart`

---

## API References
- Bit Tool APIs: [01_bit_tool_left_sidebar/API_REFERENCE.md](01_bit_tool_left_sidebar/API_REFERENCE.md)
- Manage Account & Sub-IDs APIs: [02_manage_account/API_REFERENCE.md](02_manage_account/API_REFERENCE.md)
