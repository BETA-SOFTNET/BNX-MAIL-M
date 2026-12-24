import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'calculator_screen.dart';
import 'providers/calculator_provider.dart';
import 'providers/currency_converter_provider.dart';

export 'calculator_screen.dart';
export 'models/calculator_models.dart';
export 'models/cross_app_history_models.dart';
export 'models/currency_models.dart';
export 'providers/calculator_provider.dart';
export 'providers/currency_converter_provider.dart';

/// Drop-in standalone Calculator widget with its own local providers
/// (no backend API connection required).
class BitToolCalculatorModule extends StatelessWidget {
  final ValueNotifier<int>? mobileTabNotifier;
  final Future<String?> Function()? tokenProvider;
  final CalculatorProvider? calculatorProvider;
  final CurrencyConverterProvider? currencyProvider;

  const BitToolCalculatorModule({
    super.key,
    this.mobileTabNotifier,
    this.tokenProvider,
    this.calculatorProvider,
    this.currencyProvider,
  });

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        if (calculatorProvider != null)
          ChangeNotifierProvider<CalculatorProvider>.value(
            value: calculatorProvider!,
          )
        else
          ChangeNotifierProvider<CalculatorProvider>(
            create: (_) => CalculatorProvider(null, tokenProvider),
          ),
        if (currencyProvider != null)
          ChangeNotifierProvider<CurrencyConverterProvider>.value(
            value: currencyProvider!,
          )
        else
          ChangeNotifierProvider<CurrencyConverterProvider>(
            create: (_) => CurrencyConverterProvider(),
          ),
      ],
      child: CalculatorScreen(mobileTabNotifier: mobileTabNotifier),
    );
  }
}
