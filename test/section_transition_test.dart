import 'package:flutter/material.dart';
import 'package:flutter_bnx_mail/core/widgets/bnx_animations.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> showSection(
    WidgetTester tester,
    int sectionIndex, {
    required TargetPlatform platform,
    bool reduceMotion = false,
  }) {
    return tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: platform),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(disableAnimations: reduceMotion),
          child: child!,
        ),
        home: Scaffold(
          body: BNXSectionTransition(
            sectionIndex: sectionIndex,
            child: const TextField(),
          ),
        ),
      ),
    );
  }

  Offset sectionOffset(WidgetTester tester) {
    final transition = find.descendant(
      of: find.byType(BNXSectionTransition),
      matching: find.byType(SlideTransition),
    );
    return tester.widget<SlideTransition>(transition.first).position.value;
  }

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets(
      '$platform slides forward and back without remounting content',
      (tester) async {
        await showSection(tester, 0, platform: platform);
        expect(sectionOffset(tester), Offset.zero);
        final editor = tester.state<EditableTextState>(
          find.byType(EditableText),
        );

        await showSection(tester, 1, platform: platform);
        final start = sectionOffset(tester);
        expect(start.dx, greaterThan(0));
        expect(start.dy, 0);
        expect(tester.state(find.byType(EditableText)), same(editor));
        await tester.pump(const Duration(milliseconds: 100));
        expect(
          sectionOffset(tester).dx,
          inExclusiveRange(start.dx * 0.75, start.dx),
        );

        await showSection(tester, 2, platform: platform);
        expect(sectionOffset(tester).dx, greaterThan(0));
        await showSection(tester, 0, platform: platform);
        final reverseStart = sectionOffset(tester).dx;
        expect(reverseStart, lessThan(0));
        await tester.pump(const Duration(milliseconds: 350));
        expect(sectionOffset(tester).dx, inExclusiveRange(reverseStart, 0));
        await tester.pump(const Duration(milliseconds: 150));
        expect(sectionOffset(tester), Offset.zero);
      },
    );
  }

  testWidgets('Section changes skip animation when motion is reduced', (
    tester,
  ) async {
    await showSection(tester, 0, platform: TargetPlatform.iOS);
    await showSection(tester, 1, platform: TargetPlatform.iOS);
    expect(sectionOffset(tester).dx, greaterThan(0));
    await showSection(
      tester,
      2,
      platform: TargetPlatform.iOS,
      reduceMotion: true,
    );
    expect(sectionOffset(tester), Offset.zero);
  });
}
