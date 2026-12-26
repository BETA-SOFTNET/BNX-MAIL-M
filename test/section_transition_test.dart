import 'package:flutter/material.dart';
import 'package:flutter_bnx_mail/core/widgets/bnx_animations.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> showSection(
    WidgetTester tester,
    int sectionIndex, {
    bool mobile = false,
    bool reduceMotion = false,
  }) {
    const content = ColoredBox(color: Colors.blue, child: TextField());
    return tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(disableAnimations: reduceMotion),
          child: child!,
        ),
        home: Scaffold(
          body: mobile
              ? BNXMobileSectionTransition(
                  sectionIndex: sectionIndex,
                  child: content,
                )
              : BNXSectionTransition(
                  sectionIndex: sectionIndex,
                  child: content,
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

  testWidgets('Desktop section transitions retain their vertical offset', (
    tester,
  ) async {
    await showSection(tester, 0);
    await showSection(tester, 1);
    expect(sectionOffset(tester), const Offset(0, 0.015));
    await tester.pump(BNXDurations.normal);
    expect(sectionOffset(tester), Offset.zero);
  });

  testWidgets('Mobile fade leaves the live layout and hit targets in place', (
    tester,
  ) async {
    final editor = find.byType(EditableText);
    final frame = find.byType(RawImage);
    await showSection(tester, 0, mobile: true);
    final editorState = tester.state(editor);
    final bounds = tester.getRect(editor);

    for (final section in [1, 2, 0]) {
      await showSection(tester, section, mobile: true);
      expect(frame, findsOneWidget);
      expect(tester.widget<RawImage>(frame).opacity!.value, 1);
      expect(
        find.descendant(
          of: find.byType(BNXMobileSectionTransition),
          matching: find.byType(SlideTransition),
        ),
        findsNothing,
      );
      expect(tester.state(editor), same(editorState));
      expect(tester.getRect(editor), bounds);
      expect(editor.hitTestable(), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 50));
      expect(
        tester.widget<RawImage>(frame).opacity!.value,
        inExclusiveRange(0, 1),
      );
      expect(tester.getRect(editor), bounds);
    }

    await tester.pump(BNXDurations.normal);
    expect(frame, findsNothing);
  });

  testWidgets('Section changes skip animation when motion is reduced', (
    tester,
  ) async {
    await showSection(tester, 0, mobile: true);
    await showSection(tester, 1, mobile: true);
    expect(find.byType(RawImage), findsOneWidget);
    await showSection(tester, 1, mobile: true, reduceMotion: true);
    expect(find.byType(RawImage), findsNothing);
    await showSection(tester, 2, mobile: true, reduceMotion: true);
    expect(find.byType(RawImage), findsNothing);
  });
}
