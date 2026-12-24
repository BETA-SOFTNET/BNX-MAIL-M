# Bit Tool Left Sidebar — API & Module Reference

## Packages Included
- `packages/bit_tool_api_module/` — Standalone Dart/Flutter API client & facade (`BitToolApiModule`) for Bit Tool services.
- `packages/bit_tool_calculator_module/` — Standalone calculator engine & UI module.

## Provider Wiring (`bit_tool_provider.dart`)
- `bitToolApiModuleProvider` watches `activeAccountProvider` and injects `TokenService.getAccessToken()` so every Bit Tool API call uses the active user's JWT.
- Switching accounts via `AccountsNotifier` invalidates Bit Tool providers so cached data is never leaked across accounts.

## Left Sidebar & Utility Panels
- `SidebarUtilityRail` (`lib/features/navigation/widgets/sidebar_utility_rail.dart`):
  - Pinned utility strip in the left sidebar (`Calculator`, `Calendar`, `Contacts`, `Notes`, `Weather`).
  - Expandable quick-edit pin selector & Bit Tool logo (`assets/bit_tool_logo.png`).
- `MacOSRightUtilityRail` (`lib/features/navigation/widgets/macos_right_utility_rail.dart`):
  - Full utility panels integrated with Bit Tool APIs:
    1. **Calculator** (`BitToolCalculatorModule` + `BetaCalculator`)
    2. **Calendar** (Bit Tool Calendar API)
    3. **Contacts** (Bit Tool Contacts API)
    4. **Quick Notes** (Bit Tool Notes API)
    5. **Weather** (Bit Tool Weather & Open-Meteo API)
