import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_bnx_mail/core/theme/theme.dart';
import 'package:flutter_bnx_mail/core/widgets/compose_dialog.dart';
import 'package:flutter_bnx_mail/data/app_state_provider.dart';

void main() {
  Future<RichTextEditingController> pumpCompose(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final uiNotifier = AppUiNotifier()..setComposeStatus(ComposeStatus.normal);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appUiProvider.overrideWith((_) => uiNotifier)],
        child: MaterialApp(
          theme: BNXTheme.lightTheme.copyWith(platform: TargetPlatform.macOS),
          home: const Scaffold(body: ComposeDialog()),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    final bodyField = find.widgetWithText(
      TextField,
      'Type your message here...',
    );
    final tf = tester.widget<TextField>(bodyField);
    return tf.controller! as RichTextEditingController;
  }

  testWidgets(
    'RichTextEditingController applies bold fontFamily+weight cleanly under BNXTheme',
    (WidgetTester tester) async {
      final ctrl = RichTextEditingController(text: 'hello world');
      ctrl.addFormat(0, 5, 'bold');

      late TextSpan builtSpan;
      await tester.pumpWidget(
        MaterialApp(
          theme: BNXTheme.lightTheme,
          home: Scaffold(
            body: Builder(
              builder: (context) {
                final themeStyle =
                    Theme.of(context).textTheme.bodyLarge ?? const TextStyle();
                builtSpan = ctrl.buildTextSpan(
                  context: context,
                  style: themeStyle.copyWith(fontSize: 14.0),
                  withComposing: false,
                );
                return RichText(text: builtSpan);
              },
            ),
          ),
        ),
      );

      final children = builtSpan.children!.cast<TextSpan>();
      expect(children.length, 2);

      final boldSpan = children[0];
      final normalSpan = children[1];

      expect(boldSpan.text, 'hello');
      expect(boldSpan.style?.fontWeight, FontWeight.w700);
      expect(normalSpan.style?.fontWeight, FontWeight.w400);
      expect(
        boldSpan.style?.fontFamily,
        isNot(equals(normalSpan.style?.fontFamily)),
        reason:
            'Bold segment must use a distinct bold fontFamily, not Inter_regular',
      );
      expect(ctrl.toHtml(), contains('<b>hello</b>'));
    },
  );

  testWidgets(
    'Quote button wraps selection in "" without keeping text highlighted, unwraps on toggle, and inserts "" when collapsed',
    (WidgetTester tester) async {
      final ctrl = await pumpCompose(tester);
      final bodyField = find.widgetWithText(
        TextField,
        'Type your message here...',
      );

      // 1. Collapsed empty cursor -> inserts "" with cursor between them
      await tester.tap(find.byIcon(Icons.format_quote_rounded));
      await tester.pump();
      expect(ctrl.text, '""');
      expect(ctrl.selection, const TextSelection.collapsed(offset: 1));

      // 2. Selected text -> wraps in "" and collapses selection (not highlighted)
      await tester.enterText(bodyField, 'Hello world');
      await tester.pump();
      ctrl.selection = const TextSelection(baseOffset: 0, extentOffset: 11);
      await tester.pump();

      await tester.tap(find.byIcon(Icons.format_quote_rounded));
      await tester.pump();

      expect(ctrl.text, '"Hello world"');
      expect(ctrl.selection.isCollapsed, isTrue);
      expect(ctrl.selection.baseOffset, '"Hello world"'.length);
      expect(ctrl.formats.where((f) => f.type == 'quote'), isEmpty);

      // 3. Re-selecting wrapped text and pressing Quote unwraps cleanly back to original
      ctrl.selection = TextSelection(
        baseOffset: 0,
        extentOffset: ctrl.text.length,
      );
      await tester.pump();

      await tester.tap(find.byIcon(Icons.format_quote_rounded));
      await tester.pump();

      expect(ctrl.text, 'Hello world');
      expect(ctrl.selection.isCollapsed, isTrue);
    },
  );
}
