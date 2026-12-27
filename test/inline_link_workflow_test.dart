import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_bnx_mail/core/widgets/compose_dialog.dart';

void main() {
  group('Inline hyperlink workflow (RichTextEditingController)', () {
    test('setLink attaches URL to selected text without changing plain text', () {
      final ctrl = RichTextEditingController(text: 'Visit my portfolio today');
      ctrl.setLink(9, 18, 'ravi-portfolio-1410.netlify.app');

      // Underlying text must NOT print the URL separately
      expect(ctrl.text, 'Visit my portfolio today');
      expect(
        ctrl.linkUrlAt(9, 18),
        'https://ravi-portfolio-1410.netlify.app',
      );
      expect(ctrl.linkUrlAt(0, 5), isNull);

      final html = ctrl.toHtml();
      expect(
        html,
        contains(
          '<a href="https://ravi-portfolio-1410.netlify.app" target="_blank" rel="noopener noreferrer" style="color:#2563EB;text-decoration:underline;">portfolio</a>',
        ),
      );
    });

    test('loadFromHtml and loadFromTextOrHtml round-trip anchor links', () {
      final source = RichTextEditingController(text: 'Click here now');
      source.setLink(6, 10, 'https://example.com');
      final html = source.toHtml();

      final loadedHtml = RichTextEditingController()..loadFromHtml(html);
      expect(loadedHtml.text, 'Click here now');
      expect(loadedHtml.linkUrlAt(6, 10), 'https://example.com');

      final loadedTextOrHtml = RichTextEditingController()
        ..loadFromTextOrHtml(html);
      expect(loadedTextOrHtml.text, 'Click here now');
      expect(loadedTextOrHtml.linkUrlAt(6, 10), 'https://example.com');
    });

    test('clearing URL removes hyperlink while preserving selected text', () {
      final ctrl = RichTextEditingController(text: 'Hello world');
      ctrl.setLink(6, 11, 'https://example.com');
      expect(ctrl.linkUrlAt(6, 11), 'https://example.com');

      ctrl.setLink(6, 11, '');
      expect(ctrl.text, 'Hello world');
      expect(ctrl.linkUrlAt(6, 11), isNull);
    });

    test('adjacent links with different URLs do not merge', () {
      final ctrl = RichTextEditingController(text: 'ab');
      ctrl.setLink(0, 1, 'https://one.example');
      ctrl.setLink(1, 2, 'https://two.example');

      expect(ctrl.linkUrlAt(0, 1), 'https://one.example');
      expect(ctrl.linkUrlAt(1, 2), 'https://two.example');
    });
  });
}
