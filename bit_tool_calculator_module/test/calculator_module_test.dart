import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bit_tool_calculator_module/bit_tool_calculator_module.dart';

void main() {
  testWidgets('BitToolCalculatorModule renders and performs basic calculation offline', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: BitToolCalculatorModule(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('BETA CALC'), findsOneWidget);
    expect(find.text('TAPE RUNNING TOTAL'), findsOneWidget);

    await tester.tap(find.text('7'));
    await tester.pump();
    await tester.tap(find.text('5'));
    await tester.pump();

    expect(find.text('75'), findsWidgets);

    await tester.tap(find.text('Compare'));
    await tester.pumpAndSettle();
    expect(find.text('BETA CALC'), findsNothing);
  });
}
