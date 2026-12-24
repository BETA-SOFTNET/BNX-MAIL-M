# Bit Tool Calculator Module (Standalone / Offline)

Complete standalone UI and state-management package for the Bit Tool Calculator, extracted with **zero backend API dependencies** so you can drop it into any Flutter project.

## Included Features & Files
- **UI Screen (`lib/calculator_screen.dart`)**: Full responsive desktop & mobile Calculator UI (Standard, Scientific, GST, Discount, Currency Converter, Price Compare, Programmer, Date Calculator, BMI Calculator, Unit Converter, Calculation Logs, and Cross-App History view).
- **Drop-in Wrapper (`lib/bit_tool_calculator_module.dart`)**: `BitToolCalculatorModule` sets up `CalculatorProvider` and `CurrencyConverterProvider` automatically.
- **Offline Providers (`lib/providers/`)**:
  - `CalculatorProvider`: Complete tape, expression evaluation, GST/Discount presets, multi-side price comparison, and in-memory session logs (no API calls).
  - `CurrencyConverterProvider`: Built-in reference exchange rates for offline currency conversion.
- **Models & Widgets (`lib/models/`, `lib/widgets/`)**: All supporting pads, dialogs, converters, and models.

## Usage in Another Flutter Project

1. Copy the `bit_tool_calculator_module` folder into your project (or add it as a path dependency in your app's `pubspec.yaml`):

```yaml
dependencies:
  bit_tool_calculator_module:
    path: ./bit_tool_calculator_module
```

2. Render `BitToolCalculatorModule()` anywhere in your widget tree:

```dart
import 'package:bit_tool_calculator_module/bit_tool_calculator_module.dart';

Scaffold(
  body: BitToolCalculatorModule(),
)
```
