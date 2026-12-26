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

  testWidgets('Desktop section transitions slide horizontally in direction', (
    tester,
  ) async {
    await showSection(tester, 0);
    await showSection(tester, 1);
    expect(sectionOffset(tester), const Offset(0.25, 0));
    await tester.pump(BNXDurations.medium);
    expect(sectionOffset(tester), Offset.zero);

    await showSection(tester, 0);
    expect(sectionOffset(tester), const Offset(-0.25, 0));
    await tester.pump(BNXDurations.medium);
    expect(sectionOffset(tester), Offset.zero);
  });

  testWidgets(
    'Mobile section transitions slide smoothly between sections',
    (tester) async {
      final editor = find.byType(EditableText);
      final frame = find.byType(RawImage);
      await showSection(tester, 0, mobile: true);
      final editorState = tester.state(editor);
      final bounds = tester.getRect(editor);

      // Forward: 0 -> 1 slides incoming from right (+1) and outgoing to left (-1).
      await showSection(tester, 1, mobile: true);
      expect(frame, findsOneWidget);
      final slides = find.descendant(
        of: find.byType(BNXMobileSectionTransition),
        matching: find.byType(SlideTransition),
      );
      expect(slides, findsNWidgets(2));
      expect(tester.widget<SlideTransition>(slides.at(0)).position.value, const Offset(1, 0));
      expect(tester.widget<SlideTransition>(slides.at(1)).position.value, Offset.zero);
      expect(tester.state(editor), same(editorState));

      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 140));
      expect(
        tester.widget<SlideTransition>(slides.at(0)).position.value.dx,
        inExclusiveRange(0, 1),
      );
      expect(
        tester.widget<SlideTransition>(slides.at(1)).position.value.dx,
        inExclusiveRange(-1, 0),
      );

      await tester.pumpAndSettle();
      expect(frame, findsNothing);
      expect(tester.getRect(editor), bounds);

      // Backward: 1 -> 0 slides incoming from left (-1) and outgoing to right (+1).
      await showSection(tester, 0, mobile: true);
      expect(frame, findsOneWidget);
      expect(tester.widget<SlideTransition>(slides.at(0)).position.value, const Offset(-1, 0));
      expect(tester.widget<SlideTransition>(slides.at(1)).position.value, Offset.zero);

      await tester.pumpAndSettle();
      expect(frame, findsNothing);
      expect(tester.getRect(editor), bounds);
    },
  );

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
