import '../network/api_exception.dart';
import '../network/session_coordinator.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../data/account_provider.dart';
import '../../data/app_state_provider.dart';
import '../../data/colab_provider.dart';
import '../../data/email_provider.dart';
import '../../data/settings_provider.dart';
import '../../data/repositories/settings_repository.dart';
import '../../data/repositories/template_repository.dart';
import '../../features/inbox/presentation/templates_view.dart';
import '../../models/attachment_model.dart';
import '../../models/signature_model.dart';
import '../../models/user_settings_model.dart';
import '../theme/colors.dart';
import '../utils/recipient_suggestions.dart';
import 'package:file_picker/file_picker.dart';
import 'send_undo_snackbar.dart';
import 'trash_action_dialogs.dart';

/// Stores one formatting range (e.g. characters 5-12 are bold or a hyperlink).
class FmtRange {
  int start;
  int end;
  final String type; // 'bold' | 'italic' | 'underline' | 'strike' | 'link' | ...
  final String? url;
  FmtRange(this.start, this.end, this.type, {this.url});
}

/// A TextEditingController that keeps text CLEAN (no tags) and stores
/// formatting as separate [FmtRange]s.  [buildTextSpan] renders the
/// styled segments; the underlying [text] never contains `**` etc.
class RichTextEditingController extends TextEditingController {
  RichTextEditingController({super.text});

  final List<FmtRange> formats = [];
  final Set<String> activeTypingFormats = <String>{};
  String activeTextSize = 'Normal'; // 'Small' | 'Normal' | 'Big'

  // ── intercept text mutations to adjust range offsets ──────────
  @override
  set value(TextEditingValue newValue) {
    final oldText = text;
    final newText = newValue.text;
    if (oldText != newText) {
      int p = 0;
      final mn = oldText.length < newText.length
          ? oldText.length
          : newText.length;
      while (p < mn && oldText[p] == newText[p]) {
        p++;
      }
      int s = 0;
      while (s < mn - p &&
          oldText[oldText.length - 1 - s] == newText[newText.length - 1 - s]) {
        s++;
      }
      final delStart = p;
      final insLen = newText.length - s - p;

      if (formats.isNotEmpty) {
        _adjustRanges(oldText, newText);
      }
      if (insLen > 0) {
        for (final type in activeTypingFormats) {
          formats.add(FmtRange(delStart, delStart + insLen, type));
        }
        if (activeTextSize == 'Small') {
          formats.add(FmtRange(delStart, delStart + insLen, 'size_small'));
        } else if (activeTextSize == 'Big') {
          formats.add(FmtRange(delStart, delStart + insLen, 'size_big'));
        }
      }
      _normalizeFormats();
    }
    super.value = newValue;
  }

  void _normalizeFormats() {
    if (formats.length <= 1) return;
    final keys = formats.map((f) => (f.type, f.url)).toSet();
    final merged = <FmtRange>[];
    for (final k in keys) {
      final list =
          formats
              .where((f) => f.type == k.$1 && f.url == k.$2 && f.start < f.end)
              .toList()
            ..sort((a, b) => a.start.compareTo(b.start));
      for (final r in list) {
        if (merged.isEmpty ||
            merged.last.type != k.$1 ||
            merged.last.url != k.$2 ||
            merged.last.end < r.start) {
          merged.add(FmtRange(r.start, r.end, k.$1, url: k.$2));
        } else {
          if (r.end > merged.last.end) {
            merged.last.end = r.end;
          }
        }
      }
    }
    formats
      ..clear()
      ..addAll(merged);
  }

  void _adjustRanges(String oldT, String newT) {
    // common prefix
    int p = 0;
    final mn = oldT.length < newT.length ? oldT.length : newT.length;
    while (p < mn && oldT[p] == newT[p]) {
      p++;
    }
    // common suffix
    int s = 0;
    while (s < mn - p &&
        oldT[oldT.length - 1 - s] == newT[newT.length - 1 - s]) {
      s++;
    }
    final delStart = p;
    final delEnd = oldT.length - s;
    final insLen = newT.length - s - p;
    final delLen = delEnd - delStart;

    formats.removeWhere((f) {
      // entirely within deletion → remove
      if (f.start >= delStart && f.end <= delEnd) return true;

      if (f.end <= delStart) {
        // before change → no shift
      } else if (f.start >= delEnd) {
        // after change → shift
        f.start += insLen - delLen;
        f.end += insLen - delLen;
      } else if (f.start < delStart && f.end > delEnd) {
        // spans change → shrink/grow
        f.end += insLen - delLen;
      } else if (f.start < delStart) {
        // overlaps start of deletion
        f.end = delStart;
      } else {
        // overlaps end of deletion
        final surviving = f.end - delEnd;
        f.start = delStart + insLen;
        f.end = f.start + surviving;
      }
      return f.start >= f.end;
    });
  }

  // ── public API for adding / removing / querying formats ──────
  void addFormat(int start, int end, String type) {
    formats.add(FmtRange(start, end, type));
    _normalizeFormats();
    notifyListeners();
  }

  void removeFormat(int start, int end, String type) {
    final toRemove = <FmtRange>[];
    final toAdd = <FmtRange>[];
    for (final f in formats) {
      if (f.type != type) continue;
      if (f.end <= start || f.start >= end) continue; // no overlap
      if (f.start >= start && f.end <= end) {
        toRemove.add(f);
      } else if (f.start < start && f.end > end) {
        toRemove.add(f);
        toAdd.add(FmtRange(f.start, start, type, url: f.url));
        toAdd.add(FmtRange(end, f.end, type, url: f.url));
      } else if (f.start < start) {
        f.end = start;
      } else {
        f.start = end;
      }
    }
    formats.removeWhere(toRemove.contains);
    formats.addAll(toAdd);
    _normalizeFormats();
    notifyListeners();
  }

  bool isRangeFormatted(int start, int end, String type) {
    for (final f in formats) {
      if (f.type == type && f.start <= start && f.end >= end) return true;
    }
    return false;
  }

  /// Normalizes a user-entered hyperlink URL by adding `https://` when no
  /// URI scheme is present. Returns an empty string if [rawUrl] is blank.
  static String normalizeLinkUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return '';
    final lower = trimmed.toLowerCase();
    if (lower.startsWith('http://') ||
        lower.startsWith('https://') ||
        lower.startsWith('mailto:') ||
        lower.startsWith('tel:')) {
      return trimmed;
    }
    return 'https://$trimmed';
  }

  /// Returns the link range and URL covering or overlapping `[start, end]`,
  /// or `null` if no link is present.
  ({int start, int end, String url})? linkAt(int start, int end) {
    if (start < 0 || end < 0) return null;
    for (final f in formats) {
      if (f.type != 'link' || f.url == null || f.url!.isEmpty) continue;
      if (start == end) {
        if (f.start <= start && start < f.end) {
          return (start: f.start, end: f.end, url: f.url!);
        }
      } else if (f.start < end && f.end > start) {
        return (start: f.start, end: f.end, url: f.url!);
      }
    }
    return null;
  }

  /// Returns the URL of the link covering or overlapping `[start, end]`, or
  /// `null` if no link is present.
  String? linkUrlAt(int start, int end) => linkAt(start, end)?.url;

  /// Applies or updates a hyperlink on `[start, end]` without altering the
  /// underlying display text. Pass an empty/null [rawUrl] to remove the link.
  void setLink(int start, int end, String? rawUrl) {
    if (start >= end) return;
    final clampedStart = start.clamp(0, text.length);
    final clampedEnd = end.clamp(clampedStart, text.length);
    if (clampedStart >= clampedEnd) return;

    removeFormat(clampedStart, clampedEnd, 'link');
    final normalized = normalizeLinkUrl(rawUrl ?? '');
    if (normalized.isNotEmpty) {
      formats.add(FmtRange(clampedStart, clampedEnd, 'link', url: normalized));
      _normalizeFormats();
      notifyListeners();
    }
  }

  FmtRange? quoteRangeAt(int pos) {
    if (text.isEmpty) return null;
    for (final f in formats) {
      if (f.type == 'quote' && f.start <= pos && pos <= f.end) {
        return f;
      }
    }
    return null;
  }

  bool isPosInQuote(int pos) => quoteRangeAt(pos) != null;

  void loadFromTextOrHtml(String input) {
    if (!input.contains('<')) {
      formats.clear();
      activeTypingFormats.clear();
      text = input;
      return;
    }
    final plain = StringBuffer();
    final parsedFormats = <FmtRange>[];
    final openStarts = <String, List<({int offset, String? url})>>{};
    int i = 0;

    void openTag(String type, int offset, {String? url}) {
      openStarts.putIfAbsent(type, () => []).add((offset: offset, url: url));
    }

    void closeTag(String type, int offset) {
      final list = openStarts[type];
      if (list != null && list.isNotEmpty) {
        final opened = list.removeLast();
        if (offset > opened.offset) {
          parsedFormats.add(FmtRange(opened.offset, offset, type, url: opened.url));
        }
      }
    }

    String? extractHref(String tag) {
      final match = RegExp(
        r'''href\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))''',
        caseSensitive: false,
      ).firstMatch(tag);
      final raw = match?.group(1) ?? match?.group(2) ?? match?.group(3);
      if (raw == null || raw.trim().isEmpty) return null;
      return raw
          .trim()
          .replaceAll('&amp;', '&')
          .replaceAll('&quot;', '"')
          .replaceAll('&#39;', "'");
    }

    while (i < input.length) {
      if (input[i] == '<') {
        final gt = input.indexOf('>', i);
        if (gt != -1) {
          final rawTag = input.substring(i + 1, gt).trim();
          final lower = rawTag.toLowerCase();
          if (lower.startsWith('br')) {
            plain.write('\n');
          } else if (lower == '/p' || lower == '/blockquote') {
            if (lower == '/blockquote') {
              closeTag('quote', plain.length);
            }
            if (gt + 1 < input.length && !plain.toString().endsWith('\n')) {
              plain.write('\n');
            }
          } else if (lower.startsWith('blockquote')) {
            openTag('quote', plain.length);
          } else if (lower == 'b' || lower == 'strong') {
            openTag('bold', plain.length);
          } else if (lower == '/b' || lower == '/strong') {
            closeTag('bold', plain.length);
          } else if (lower == 'i' || lower == 'em') {
            openTag('italic', plain.length);
          } else if (lower == '/i' || lower == '/em') {
            closeTag('italic', plain.length);
          } else if (lower == 'u') {
            openTag('underline', plain.length);
          } else if (lower == '/u') {
            closeTag('underline', plain.length);
          } else if (lower == 's' || lower == 'strike' || lower == 'del') {
            openTag('strike', plain.length);
          } else if (lower == '/s' || lower == '/strike' || lower == '/del') {
            closeTag('strike', plain.length);
          } else if (lower.startsWith('span')) {
            if (lower.contains('12px')) {
              openTag('size_small', plain.length);
            } else if (lower.contains('18px')) {
              openTag('size_big', plain.length);
            }
          } else if (lower == '/span') {
            closeTag('size_small', plain.length);
            closeTag('size_big', plain.length);
          } else if (lower == 'a' || lower.startsWith('a ')) {
            final href = extractHref(rawTag);
            if (href != null) {
              openTag('link', plain.length, url: href);
            }
          } else if (lower == '/a') {
            closeTag('link', plain.length);
          }
          i = gt + 1;
          continue;
        }
      }
      if (input[i] == '&') {
        if (input.startsWith('&amp;', i)) {
          plain.write('&');
          i += 5;
          continue;
        } else if (input.startsWith('&lt;', i)) {
          plain.write('<');
          i += 4;
          continue;
        } else if (input.startsWith('&gt;', i)) {
          plain.write('>');
          i += 4;
          continue;
        } else if (input.startsWith('&quot;', i)) {
          plain.write('"');
          i += 6;
          continue;
        } else if (input.startsWith('&nbsp;', i)) {
          plain.write(' ');
          i += 6;
          continue;
        }
      }
      plain.write(input[i]);
      i++;
    }

    final cleanText = plain.toString().replaceFirst(RegExp(r'\n+$'), '');
    formats
      ..clear()
      ..addAll(parsedFormats);
    _normalizeFormats();
    activeTypingFormats.clear();
    super.value = TextEditingValue(
      text: cleanText,
      selection: TextSelection.collapsed(offset: cleanText.length),
    );
  }

  void clearAllFormats() {
    formats.clear();
    activeTypingFormats.clear();
    activeTextSize = 'Normal';
    notifyListeners();
  }

  // ── visual rendering ────────────────────────────────────────
  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final base = style ?? const TextStyle();
    if (text.isEmpty || formats.isEmpty) {
      return TextSpan(text: text, style: base);
    }

    // collect boundary positions
    final bSet = <int>{0, text.length};
    for (final f in formats) {
      bSet.add(f.start.clamp(0, text.length));
      bSet.add(f.end.clamp(0, text.length));
    }
    final bounds = bSet.toList()..sort();

    final spans = <TextSpan>[];
    for (int i = 0; i < bounds.length - 1; i++) {
      final segS = bounds[i];
      final segE = bounds[i + 1];
      if (segS >= segE) continue;

      bool b = false,
          it = false,
          u = false,
          st = false,
          isSmall = false,
          isBig = false;
      String? linkUrl;
      for (final f in formats) {
        if (f.start <= segS && f.end >= segE) {
          switch (f.type) {
            case 'bold':
              b = true;
            case 'italic':
              it = true;
            case 'underline':
              u = true;
            case 'strike':
              st = true;
            case 'size_small':
              isSmall = true;
            case 'size_big':
              isBig = true;
            case 'link':
              if (f.url != null && f.url!.isNotEmpty) {
                linkUrl = f.url;
              }
          }
        }
      }

      final isDarkMode = Theme.of(context).brightness == Brightness.dark;
      final hasCustomFont =
          base.fontFamily != null &&
          !base.fontFamily!.toLowerCase().startsWith('inter');
      TextStyle seg = hasCustomFont
          ? base.copyWith(
              fontWeight: b ? FontWeight.w700 : FontWeight.w400,
              fontStyle: it ? FontStyle.italic : FontStyle.normal,
              color: linkUrl != null
                  ? (isDarkMode
                        ? const Color(0xFF60A5FA)
                        : const Color(0xFF2563EB))
                  : base.color,
            )
          : GoogleFonts.inter(
              textStyle: base,
              fontWeight: b ? FontWeight.w700 : FontWeight.w400,
              fontStyle: it ? FontStyle.italic : FontStyle.normal,
              color: linkUrl != null
                  ? (isDarkMode
                        ? const Color(0xFF60A5FA)
                        : const Color(0xFF2563EB))
                  : base.color,
            );
      if (isSmall) {
        seg = seg.copyWith(fontSize: 12.0);
      } else if (isBig) {
        seg = seg.copyWith(fontSize: 18.0);
      }
      final decs = <TextDecoration>[];
      if (u || linkUrl != null) decs.add(TextDecoration.underline);
      if (st) decs.add(TextDecoration.lineThrough);
      if (decs.isNotEmpty) {
        seg = seg.copyWith(
          decoration: TextDecoration.combine(decs),
          decorationColor: linkUrl != null
              ? (isDarkMode ? const Color(0xFF60A5FA) : const Color(0xFF2563EB))
              : null,
        );
      }

      spans.add(TextSpan(text: text.substring(segS, segE), style: seg));
    }
    return TextSpan(style: base, children: spans);
  }

  // ── convert text + format ranges to HTML for sending ──────
  String toHtml() {
    String esc(String s) => s
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('\n', '<br>');

    if (text.isEmpty) return '';
    if (formats.isEmpty) return '<p>${esc(text)}</p>';

    final bSet = <int>{0, text.length};
    for (final f in formats) {
      bSet.add(f.start.clamp(0, text.length));
      bSet.add(f.end.clamp(0, text.length));
    }
    final bounds = bSet.toList()..sort();

    final buf = StringBuffer();
    bool inParagraph = false;
    bool inQuote = false;

    void closeBlock() {
      if (inQuote) {
        if (inParagraph) {
          buf.write('</p>');
          inParagraph = false;
        }
        buf.write('</blockquote>');
        inQuote = false;
      } else if (inParagraph) {
        buf.write('</p>');
        inParagraph = false;
      }
    }

    for (int i = 0; i < bounds.length - 1; i++) {
      final segS = bounds[i];
      final segE = bounds[i + 1];
      if (segS >= segE) continue;

      bool b = false,
          it = false,
          u = false,
          st = false,
          qt = false,
          isSmall = false,
          isBig = false;
      String? linkUrl;
      for (final f in formats) {
        if (f.start <= segS && f.end >= segE) {
          switch (f.type) {
            case 'bold':
              b = true;
            case 'italic':
              it = true;
            case 'underline':
              u = true;
            case 'strike':
              st = true;
            case 'quote':
              qt = true;
            case 'size_small':
              isSmall = true;
            case 'size_big':
              isBig = true;
            case 'link':
              if (f.url != null && f.url!.isNotEmpty) {
                linkUrl = f.url;
              }
          }
        }
      }

      if (qt != inQuote) {
        closeBlock();
        if (qt) {
          buf.write(
            '<blockquote style="border-left:3px solid #cbd5e1;padding-left:12px;color:#475569;margin:8px 0;"><p>',
          );
          inQuote = true;
          inParagraph = true;
        } else {
          buf.write('<p>');
          inParagraph = true;
        }
      } else if (!inParagraph) {
        buf.write('<p>');
        inParagraph = true;
      }

      String seg = esc(text.substring(segS, segE));
      if (b) seg = '<b>$seg</b>';
      if (it) seg = '<i>$seg</i>';
      if (u) seg = '<u>$seg</u>';
      if (st) seg = '<s>$seg</s>';
      if (isSmall) {
        seg = '<span style="font-size:12px;">$seg</span>';
      } else if (isBig) {
        seg = '<span style="font-size:18px;">$seg</span>';
      }
      if (linkUrl != null) {
        final safeHref = linkUrl
            .replaceAll('&', '&amp;')
            .replaceAll('"', '&quot;')
            .replaceAll('<', '&lt;')
            .replaceAll('>', '&gt;');
        seg =
            '<a href="$safeHref" target="_blank" rel="noopener noreferrer" style="color:#2563EB;text-decoration:underline;">$seg</a>';
      }
      buf.write(seg);
    }
    closeBlock();
    return buf.toString();
  }

  /// Parses simple HTML (such as output from [toHtml]) back into plain [text]
  /// and [FmtRange] formatting spans without exposing raw HTML tags.
  void loadFromHtml(String html) {
    formats.clear();
    activeTypingFormats.clear();
    activeTextSize = 'Normal';

    if (html.isEmpty) {
      value = TextEditingValue.empty;
      return;
    }

    if (!html.contains('<')) {
      value = TextEditingValue(
        text: html,
        selection: TextSelection.collapsed(offset: html.length),
      );
      return;
    }

    final buf = StringBuffer();
    final activeCounts = <String, int>{};
    final activeLinkUrls = <String>[];
    final tagStack = <String?>[];

    void pushFmt(String? type, {String? linkUrl}) {
      tagStack.add(type);
      if (type != null) {
        activeCounts[type] = (activeCounts[type] ?? 0) + 1;
        if (type == 'link' && linkUrl != null) {
          activeLinkUrls.add(linkUrl);
        }
      }
    }

    void popFmt(String? type) {
      if (type == null) {
        if (tagStack.isNotEmpty) {
          final popped = tagStack.removeLast();
          if (popped != null) {
            final c = (activeCounts[popped] ?? 1) - 1;
            if (c <= 0) {
              activeCounts.remove(popped);
            } else {
              activeCounts[popped] = c;
            }
            if (popped == 'link' && activeLinkUrls.isNotEmpty) {
              activeLinkUrls.removeLast();
            }
          }
        }
        return;
      }
      final c = (activeCounts[type] ?? 0) - 1;
      if (c <= 0) {
        activeCounts.remove(type);
      } else {
        activeCounts[type] = c;
      }
      if (type == 'link' && activeLinkUrls.isNotEmpty) {
        activeLinkUrls.removeLast();
      }
      final idx = tagStack.lastIndexOf(type);
      if (idx != -1) {
        tagStack.removeAt(idx);
      }
    }

    String? extractHref(String tag) {
      final match = RegExp(
        r'''href\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))''',
        caseSensitive: false,
      ).firstMatch(tag);
      final raw = match?.group(1) ?? match?.group(2) ?? match?.group(3);
      if (raw == null || raw.trim().isEmpty) return null;
      return raw
          .trim()
          .replaceAll('&amp;', '&')
          .replaceAll('&quot;', '"')
          .replaceAll('&#39;', "'");
    }

    void appendText(String raw) {
      if (raw.isEmpty) return;
      final decoded = raw
          .replaceAll('&nbsp;', ' ')
          .replaceAll('&amp;', '&')
          .replaceAll('&lt;', '<')
          .replaceAll('&gt;', '>')
          .replaceAll('&quot;', '"')
          .replaceAll('&#39;', "'");
      if (decoded.isEmpty) return;
      final start = buf.length;
      buf.write(decoded);
      final end = buf.length;
      for (final entry in activeCounts.entries) {
        if (entry.value > 0) {
          formats.add(
            FmtRange(
              start,
              end,
              entry.key,
              url: entry.key == 'link' && activeLinkUrls.isNotEmpty
                  ? activeLinkUrls.last
                  : null,
            ),
          );
        }
      }
    }

    void appendNewline() {
      final s = buf.toString();
      if (s.isNotEmpty && !s.endsWith('\n')) {
        buf.write('\n');
      }
    }

    final tagRegex = RegExp(r'<[^>]+>');
    int cursor = 0;
    for (final match in tagRegex.allMatches(html)) {
      if (match.start > cursor) {
        appendText(html.substring(cursor, match.start));
      }
      cursor = match.end;
      final tag = match.group(0)!;
      final lower = tag.toLowerCase();

      if (lower.startsWith('<br')) {
        buf.write('\n');
      } else if (lower.startsWith('</p') ||
          lower.startsWith('</div') ||
          lower.startsWith('</li') ||
          lower.startsWith('</blockquote')) {
        if (lower.startsWith('</blockquote')) {
          popFmt('quote');
        }
        appendNewline();
      } else if (lower.startsWith('<li')) {
        appendNewline();
        appendText('• ');
      } else if (lower == '<b>' ||
          lower.startsWith('<b ') ||
          lower == '<strong>' ||
          lower.startsWith('<strong ')) {
        pushFmt('bold');
      } else if (lower == '</b>' || lower == '</strong>') {
        popFmt('bold');
      } else if (lower == '<i>' ||
          lower.startsWith('<i ') ||
          lower == '<em>' ||
          lower.startsWith('<em ')) {
        pushFmt('italic');
      } else if (lower == '</i>' || lower == '</em>') {
        popFmt('italic');
      } else if (lower == '<u>' || lower.startsWith('<u ')) {
        pushFmt('underline');
      } else if (lower == '</u>') {
        popFmt('underline');
      } else if (lower == '<s>' ||
          lower.startsWith('<s ') ||
          lower == '<del>' ||
          lower.startsWith('<del ') ||
          lower == '<strike>' ||
          lower.startsWith('<strike ')) {
        pushFmt('strike');
      } else if (lower == '</s>' || lower == '</del>' || lower == '</strike>') {
        popFmt('strike');
      } else if (lower.startsWith('<blockquote')) {
        pushFmt('quote');
      } else if (lower.startsWith('<span')) {
        if (lower.contains('12px')) {
          pushFmt('size_small');
        } else if (lower.contains('18px')) {
          pushFmt('size_big');
        } else {
          pushFmt(null);
        }
      } else if (lower == '</span>') {
        popFmt(null);
      } else if (lower == '<a' || lower.startsWith('<a ')) {
        final href = extractHref(tag);
        if (href != null) {
          pushFmt('link', linkUrl: href);
        }
      } else if (lower == '</a>') {
        popFmt('link');
      }
    }
    if (cursor < html.length) {
      appendText(html.substring(cursor));
    }

    var plain = buf.toString();
    while (plain.endsWith('\n')) {
      plain = plain.substring(0, plain.length - 1);
    }
    formats.removeWhere((f) {
      f.start = f.start.clamp(0, plain.length);
      f.end = f.end.clamp(0, plain.length);
      return f.start >= f.end;
    });
    _normalizeFormats();

    super.value = TextEditingValue(
      text: plain,
      selection: TextSelection.collapsed(offset: plain.length),
    );
  }
}

class _Fmt {
  String style = 'Normal';
}

class ComposeDialog extends ConsumerStatefulWidget {
  const ComposeDialog({
    super.key,
    this.initiallyCasbox = false,
    this.fullScreen = false,
  });

  final bool initiallyCasbox;
  final bool fullScreen;
  @override
  ConsumerState<ComposeDialog> createState() => _ComposeDialogState();
}

typedef _ComposeBuffer = ({
  int tab,
  String to,
  String cc,
  String bcc,
  String subject,
  String body,
  String casboxTo,
  String casboxSubject,
  String casboxBody,
  List<AttachmentModel> attachments,
  List<AttachmentModel> casboxAttachments,
});

final _composeBuffers = Provider((ref) => <(String, int), _ComposeBuffer>{});

class _ComposeDialogState extends ConsumerState<ComposeDialog>
    with SingleTickerProviderStateMixin {
  late TabController _tab;

  final _toCtrl = TextEditingController();
  final _subCtrl = TextEditingController();
  final _bodyCtrl = RichTextEditingController();
  final _ccCtrl = TextEditingController();
  final _bccCtrl = TextEditingController();
  final _cbToCtrl = TextEditingController();
  final _cbSubCtrl = TextEditingController();
  final _cbBodyCtrl = RichTextEditingController();

  final _bodyFocus = FocusNode();
  final _cbBodyFocus = FocusNode();
  final _bodyScrollCtrl = ScrollController();
  final _cbBodyScrollCtrl = ScrollController();

  final _toFocus = FocusNode();
  final _ccFocus = FocusNode();
  final _bccFocus = FocusNode();
  final _cbToFocus = FocusNode();

  final _toLayerLink = LayerLink();
  final _ccLayerLink = LayerLink();
  final _bccLayerLink = LayerLink();
  final _cbToLayerLink = LayerLink();

  final List<String> _toChips = [];
  final List<String> _ccChips = [];
  final List<String> _bccChips = [];
  final List<String> _cbToChips = [];

  static const Object _recipientTapGroupId = 'compose_recipient_autocomplete';
  static const Object _toolPopoverTapGroupId = 'compose_tool_popover';
  String? _activeRecipientField;
  String? _activeToolPopover; // 'templates', 'signatures', 'link'
  int _highlightedSuggestionIndex = 0;

  final _linkUrlCtrl = TextEditingController();
  final _linkFocus = FocusNode();
  TextSelection? _savedLinkSelection;
  TextSelection? _suppressedLinkSelection;
  List<BNXTemplate> _customTemplates = [];
  bool _loadingTemplates = false;
  bool _loadingSignatures = false;

  bool _showCcBcc = false;
  final List<AttachmentModel> _emailFiles = [];
  final List<AttachmentModel> _casboxFiles = [];
  final _fmt = _Fmt();
  (String text, String html)? _emailSignature;
  (String text, String html)? _casboxSignature;
  List<SignatureModel> _fetchedSignatures = [];
  String? _signatureAccount;
  bool _sendingCasbox = false;

  (String, String)? get _activeSignature =>
      _tab.index == 1 ? _casboxSignature : _emailSignature;
  String? get _sig => _activeSignature?.$1;

  void _setSignature((String, String)? signature) {
    if (_tab.index == 1) {
      _casboxSignature = signature;
    } else {
      _emailSignature = signature;
    }
  }
  String? _sendError;

  /// Remembers the last non-collapsed selection so toolbar taps
  /// (which steal focus and collapse the selection) can still
  /// operate on the previously-highlighted text.
  TextSelection? _savedSelection;
  String _lastExternalBody = '';
  String _lastLoadedDraftId = '';
  bool _lastQuoteActive = false;

  void _trackSelection() {
    final ctrl = _activeBodyCtrl as RichTextEditingController;
    if (ctrl.selection.isValid && !ctrl.selection.isCollapsed) {
      _savedSelection = ctrl.selection;
    } else if (_activeBodyFocusNode.hasFocus &&
        ctrl.selection.isValid &&
        ctrl.selection.isCollapsed) {
      _savedSelection = null;
    }
    final nowQuote = _isFormatActive('quote');
    if (nowQuote != _lastQuoteActive && mounted) {
      _lastQuoteActive = nowQuote;
      setState(() {});
    }
  }

  String _cleanHtml(String html) {
    if (html.isEmpty) return '';
    String text = html
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'</p>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'<[^>]*>'), '')
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'");
    return text.trim();
  }

  Future<void> _loadDefaultSignature({bool userTriggered = false}) async {
    try {
      List<SignatureModel> sigs = ref.read(settingsProvider).signatures;
      if (sigs.isEmpty) {
        try {
          sigs = await SettingsRepository.getSignatures();
          if (sigs.isNotEmpty && mounted) {
            ref.read(settingsProvider.notifier).loadAllSettings();
          }
        } catch (_) {}
      }
      if (sigs.isNotEmpty && mounted) {
        final defaultSig = sigs.firstWhere(
          (s) => s.isDefault,
          orElse: () => sigs.first,
        );
        String cleaned = _cleanHtml(defaultSig.content);
        if (cleaned.isEmpty &&
            defaultSig.name.isNotEmpty &&
            !defaultSig.name.startsWith('Signature')) {
          cleaned = defaultSig.name;
        }
        if (cleaned.isNotEmpty && mounted) {
          setState(() {
            _emailSignature = (cleaned, defaultSig.content);
          });
          if (userTriggered) {
            _snack('Default signature added');
          }
          return;
        }
      }
      if (userTriggered && mounted) {
        if (_sig != null && _sig!.trim().isNotEmpty) {
          _snack('Default signature is already shown');
        } else {
          _snack('No signature found in Settings');
        }
      }
    } catch (_) {
      if (userTriggered && mounted) {
        _snack('Unable to load signature from Settings');
      }
    }
  }

  String _combinedRecipients(List<String> chips, TextEditingController ctrl) {
    final items = <String>[...chips];
    final trailing = ctrl.text.trim();
    if (trailing.isNotEmpty) {
      for (final part in trailing.split(RegExp(r'[,;]+'))) {
        final p = part.trim();
        if (p.isNotEmpty &&
            !items.any((e) => e.toLowerCase() == p.toLowerCase())) {
          items.add(p);
        }
      }
    }
    return items.join(', ');
  }

  String get _toValue => _combinedRecipients(_toChips, _toCtrl);
  String get _ccValue => _combinedRecipients(_ccChips, _ccCtrl);
  String get _bccValue => _combinedRecipients(_bccChips, _bccCtrl);
  String get _cbToValue => _combinedRecipients(_cbToChips, _cbToCtrl);

  void _hydrateRecipientField(
    String raw,
    List<String> chips,
    TextEditingController ctrl,
  ) {
    if (_combinedRecipients(chips, ctrl) == raw) return;
    chips.clear();
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      ctrl.clear();
      return;
    }
    final parts = trimmed
        .split(RegExp(r'[,;]+'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    if (parts.length == 1 && !parts.first.contains('@')) {
      ctrl.text = parts.first;
      return;
    }
    final angleRegex = RegExp(r'<([^<>]+)>');
    for (final part in parts) {
      final match = angleRegex.firstMatch(part);
      final addr = (match?.group(1) ?? part).trim();
      if (addr.isNotEmpty &&
          !chips.any((c) => c.toLowerCase() == addr.toLowerCase())) {
        chips.add(addr);
      }
    }
    ctrl.clear();
  }

  void _syncToDraft() {
    if (_tab.index == 1) return;
    ref.read(appUiProvider.notifier).updateComposeDraft(to: _toValue);
  }

  void _addChip(
    String rawAddress,
    List<String> chips, {
    bool isToField = false,
  }) {
    final addr = rawAddress.trim();
    if (addr.isEmpty) return;
    if (!chips.any((c) => c.toLowerCase() == addr.toLowerCase())) {
      setState(() => chips.add(addr));
      if (isToField) _syncToDraft();
    }
  }

  void _removeChip(String email, List<String> chips, {bool isToField = false}) {
    setState(() => chips.remove(email));
    if (isToField) _syncToDraft();
  }

  void _commitTrailingRecipient(
    List<String> chips,
    TextEditingController ctrl, {
    bool isToField = false,
  }) {
    final raw = ctrl.text.trim();
    if (raw.isEmpty) return;
    for (final part in raw.split(RegExp(r'[,;]+'))) {
      final cleaned = part.trim();
      if (cleaned.isNotEmpty) {
        _addChip(cleaned, chips, isToField: isToField);
      }
    }
    setState(() {
      ctrl.clear();
      _highlightedSuggestionIndex = 0;
    });
    if (isToField) _syncToDraft();
  }

  void _selectSuggestion(
    RecipientSuggestion suggestion,
    List<String> chips,
    TextEditingController ctrl,
    FocusNode focusNode, {
    bool isToField = false,
  }) {
    _addChip(suggestion.email, chips, isToField: isToField);
    setState(() {
      ctrl.clear();
      _highlightedSuggestionIndex = 0;
    });
    if (isToField) _syncToDraft();
    focusNode.requestFocus();
  }

  void _handleRecipientFocusChange(String fieldKey, FocusNode node) {
    if (node.hasFocus) {
      if (mounted && _activeRecipientField != fieldKey) {
        setState(() {
          _activeRecipientField = fieldKey;
          _highlightedSuggestionIndex = 0;
        });
      }
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final anyHasFocus =
            _toFocus.hasFocus ||
            _ccFocus.hasFocus ||
            _bccFocus.hasFocus ||
            _cbToFocus.hasFocus;
        if (!anyHasFocus && _activeRecipientField != null) {
          setState(() => _activeRecipientField = null);
        }
      });
    }
  }

  AccountSession? _composeSession;
  Map<(String, int), _ComposeBuffer>? _accountDrafts;
  bool get _isComposeOwnerCurrent =>
      _composeSession == null ||
      AccountSessionManager.instance.owns(_composeSession!);

  @override
  void initState() {
    super.initState();
    _composeSession = AccountSessionManager.instance.activeSession;
    _accountDrafts = ref.read(_composeBuffers);
    _tab = TabController(
      length: 2,
      initialIndex: widget.initiallyCasbox ||
              ref.read(appUiProvider).activeFolder == 'Casbox'
          ? 1
          : 0,
      vsync: this,
    );
    _tab.addListener(() {
      if (mounted &&
          (_activeRecipientField != null || _activeToolPopover != null)) {
        setState(() {
          _activeRecipientField = null;
          _activeToolPopover = null;
        });
      }
    });
    _toFocus.addListener(() => _handleRecipientFocusChange('to', _toFocus));
    _ccFocus.addListener(() => _handleRecipientFocusChange('cc', _ccFocus));
    _bccFocus.addListener(() => _handleRecipientFocusChange('bcc', _bccFocus));
    _cbToFocus.addListener(
      () => _handleRecipientFocusChange('cb_to', _cbToFocus),
    );
    _bodyCtrl.addListener(_trackSelection);
    _cbBodyCtrl.addListener(_trackSelection);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final s = ref.read(appUiProvider);
      final owner = _composeSession;
      final saved = owner == null
          ? null
          : _accountDrafts?.remove((owner.email, owner.credentialVersion));
      if (saved != null) {
        _tab.index = saved.tab;
        _hydrateRecipientField(saved.to, _toChips, _toCtrl);
        _hydrateRecipientField(saved.cc, _ccChips, _ccCtrl);
        _hydrateRecipientField(saved.bcc, _bccChips, _bccCtrl);
        _hydrateRecipientField(saved.casboxTo, _cbToChips, _cbToCtrl);
        _subCtrl.text = saved.subject;
        _bodyCtrl.loadFromTextOrHtml(saved.body);
        _cbSubCtrl.text = saved.casboxSubject;
        _cbBodyCtrl.loadFromTextOrHtml(saved.casboxBody);
        _emailFiles.addAll(saved.attachments);
        _casboxFiles.addAll(saved.casboxAttachments);
        _showCcBcc = saved.cc.isNotEmpty || saved.bcc.isNotEmpty;
        _lastExternalBody = s.composeBody;
        _lastLoadedDraftId = s.composeDraftId;
        _loadDefaultSignature();
        setState(() {});
        return;
      }
      if (_tab.index == 1) {
        _hydrateRecipientField(s.composeTo, _cbToChips, _cbToCtrl);
        _cbSubCtrl.text = s.composeSubject;
        _cbBodyCtrl.loadFromTextOrHtml(s.composeBody);
      } else {
        _hydrateRecipientField(s.composeTo, _toChips, _toCtrl);
        if (s.composeCc.isNotEmpty) {
          _hydrateRecipientField(s.composeCc, _ccChips, _ccCtrl);
          _showCcBcc = true;
        }
        if (s.composeBcc.isNotEmpty) {
          _hydrateRecipientField(s.composeBcc, _bccChips, _bccCtrl);
          _showCcBcc = true;
        }
        _subCtrl.text = s.composeSubject;
        _bodyCtrl.loadFromTextOrHtml(s.composeBody);
        _lastExternalBody = s.composeBody;
        _lastLoadedDraftId = s.composeDraftId;
        if (s.composeStatus != ComposeStatus.closed ||
            widget.fullScreen) {
          _loadDefaultSignature();
        }
      }
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    final owner = _composeSession;
    if (owner != null &&
        !_isComposeOwnerCurrent &&
        (_hasDraftContent ||
            _cbToValue.isNotEmpty ||
            _cbSubCtrl.text.isNotEmpty ||
            _cbBodyCtrl.text.isNotEmpty ||
            _casboxFiles.isNotEmpty)) {
      _accountDrafts?[(owner.email, owner.credentialVersion)] = (
        tab: _tab.index,
        to: _toValue,
        cc: _ccValue,
        bcc: _bccValue,
        subject: _subCtrl.text,
        body: _bodyCtrl.formats.isEmpty ? _bodyCtrl.text : _bodyCtrl.toHtml(),
        casboxTo: _cbToValue,
        casboxSubject: _cbSubCtrl.text,
        casboxBody: _cbBodyCtrl.text,
        attachments: List.of(_emailFiles),
        casboxAttachments: List.of(_casboxFiles),
      );
    }
    _bodyCtrl.removeListener(_trackSelection);
    _cbBodyCtrl.removeListener(_trackSelection);
    _bodyFocus.dispose();
    _cbBodyFocus.dispose();
    _bodyScrollCtrl.dispose();
    _cbBodyScrollCtrl.dispose();
    _toFocus.dispose();
    _ccFocus.dispose();
    _bccFocus.dispose();
    _cbToFocus.dispose();
    _linkFocus.dispose();
    _tab.dispose();
    for (final c in [
      _toCtrl,
      _subCtrl,
      _bodyCtrl,
      _ccCtrl,
      _bccCtrl,
      _cbToCtrl,
      _cbSubCtrl,
      _cbBodyCtrl,
      _linkUrlCtrl,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  void _save() {
    final isCasbox = _tab.index == 1;
    final toVal = isCasbox ? _cbToValue : _toValue;
    ref
        .read(appUiProvider.notifier)
        .updateComposeDraft(
          to: toVal.isNotEmpty ? toVal : null,
          subject: isCasbox ? _cbSubCtrl.text : _subCtrl.text,
          body: isCasbox ? _cbBodyCtrl.text : _bodyCtrl.text,
        );
  }

  void _dismiss({String? msg}) {
    _emailFiles.clear();
    _casboxFiles.clear();
    _toChips.clear();
    _ccChips.clear();
    _bccChips.clear();
    _cbToChips.clear();
    _activeRecipientField = null;
    _activeToolPopover = null;
    _highlightedSuggestionIndex = 0;
    _showCcBcc = false;
    _linkUrlCtrl.clear();
    _toCtrl.clear();
    _subCtrl.clear();
    _bodyCtrl.clear();
    _ccCtrl.clear();
    _bccCtrl.clear();
    _cbToCtrl.clear();
    _cbSubCtrl.clear();
    _cbBodyCtrl.clear();
    _emailSignature = null;
    _casboxSignature = null;
    _lastExternalBody = '';
    _lastLoadedDraftId = '';
    ref.read(appUiProvider.notifier).clearComposeDraft();
    ref.read(appUiProvider.notifier).setComposeStatus(ComposeStatus.closed);
    if (msg != null) _snack(msg);
    final bool isComposeRoute = widget.fullScreen;
    if (isComposeRoute) {
      context.pop();
    }
  }

  static const String _casboxNonBnxError =
      'This recipient is not a BNXmail user. You can send messages only to registered BNXmail accounts through Casbox.';

  bool _isBnxMailRecipient(String raw) {
    var email = raw.trim();
    final angleMatch = RegExp(r'<([^<>]+)>').firstMatch(email);
    if (angleMatch != null) {
      email = angleMatch.group(1)!.trim();
    }
    final lower = email.toLowerCase();
    final atIndex = lower.indexOf('@');
    return atIndex > 0 && lower.endsWith('@bnxmail.com');
  }

  bool _hasInvalidCasboxRecipient(String toText) {
    final parts = toText
        .split(RegExp(r'[,;]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty);
    return parts.any((p) => !_isBnxMailRecipient(p));
  }

  Future<void> _send() async {
    if (!_isComposeOwnerCurrent) return;
    final isCasboxTab = _tab.index == 1;
    if (isCasboxTab && _sendingCasbox) return;
    final toText = isCasboxTab ? _cbToValue : _toValue;
    final ccText = _ccValue;
    final bccText = _bccValue;
    final subText = isCasboxTab ? _cbSubCtrl.text.trim() : _subCtrl.text.trim();
    final bodyCtrl = isCasboxTab ? _cbBodyCtrl : _bodyCtrl;
    final textSettings = ref.read(settingsProvider);
    final configuredFont =
        (textSettings.fontFamily ?? textSettings.settings?.fontFamily ?? '')
            .trim();
    final configuredSize =
        (textSettings.textStyleFontSize ??
                textSettings.settings?.textStyleFontSize ??
                '')
            .trim();
    final configuredColor =
        UserSettings.normalizeHexColor(
          textSettings.textColor ?? textSettings.settings?.textColor,
        ) ??
        '#000000';
    final hasCustomDefaultStyle =
        !isCasboxTab &&
        (UserSettings.resolveComposeFontFamily(configuredFont) != null ||
            (configuredSize.isNotEmpty &&
                configuredSize.toLowerCase() != 'normal') ||
            !UserSettings.isDefaultBlackHex(configuredColor));
    final hasFormatting = !isCasboxTab && bodyCtrl.formats.isNotEmpty;
    final useHtmlBody = hasFormatting || hasCustomDefaultStyle;
    // Build body: use HTML when formatting or custom default text style exists
    String escPlain(String s) => s
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('\n', '<br>');
    String bodyRaw = hasFormatting
        ? bodyCtrl.toHtml()
        : (hasCustomDefaultStyle
              ? '<p>${escPlain(bodyCtrl.text)}</p>'
              : bodyCtrl.text);
    if (hasCustomDefaultStyle && bodyRaw.isNotEmpty) {
      final styleParts = <String>[
        if (configuredFont.isNotEmpty) 'font-family: $configuredFont',
        'font-size: ${UserSettings.composeCssFontSize(configuredSize)}',
        'color: $configuredColor',
      ];
      bodyRaw = '<div style="${styleParts.join('; ')};">$bodyRaw</div>';
    }

    final attachmentsToSend = List<AttachmentModel>.from(
      isCasboxTab ? _casboxFiles : _emailFiles,
    );

    if (toText.isEmpty) {
      setState(() => _sendError = 'Please add a recipient.');
      _snack('Please add a recipient.');
      return;
    }

    if (isCasboxTab && _hasInvalidCasboxRecipient(toText)) {
      setState(() => _sendError = _casboxNonBnxError);
      _snack(_casboxNonBnxError);
      return;
    }

    if (!isCasboxTab && subText.isEmpty) {
      setState(() => _sendError = 'Subject is required');
      _snack('Subject is required');
      return;
    }

    final plainBody = bodyCtrl.text.trim();
    if (plainBody.isEmpty &&
        !hasFormatting &&
        (_sig == null || _sig!.trim().isEmpty) &&
        attachmentsToSend.isEmpty) {
      setState(() => _sendError = 'Message body is required');
      _snack('Message body is required');
      return;
    }

    if (_sendError != null) {
      setState(() => _sendError = null);
    }

    final signature = _activeSignature;
    final signatureText = signature?.$1;
    final signatureHtml = signature?.$2;
    final body = signatureText == null || signatureText.trim().isEmpty
        ? bodyRaw
        : hasFormatting
        ? '$bodyRaw<br><br>--<br>${signatureHtml == null || signatureHtml.isEmpty ? signatureText.replaceAll('\n', '<br>') : signatureHtml}'
        : '$bodyRaw\n\n--\n$signatureText';

    if (isCasboxTab) {
      setState(() => _sendingCasbox = true);
      final casboxNotifier = ref.read(casboxMessagesProvider.notifier);
      final messenger = ScaffoldMessenger.maybeOf(context);
      _dismiss(msg: 'Sending Casbox message...');
      try {
        await casboxNotifier.addMessage(
          to: toText,
          subject: subText,
          body: body,
          attachments: attachmentsToSend,
          keepFailedMessage: false,
        );
        messenger?.hideCurrentSnackBar();
        messenger?.showSnackBar(
          const SnackBar(content: Text('Casbox message sent ✓')),
        );
      } catch (_) {
        messenger?.hideCurrentSnackBar();
        messenger?.showSnackBar(
          const SnackBar(
            content: Text('Could not send Casbox message. Try again.'),
          ),
        );
      } finally {
        if (mounted) setState(() => _sendingCasbox = false);
      }
      return;
    }

    final draftId = ref.read(appUiProvider).composeDraftId;
    final emailNotifier = ref.read(emailProvider.notifier);
    final appUiNotifier = ref.read(appUiProvider.notifier);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final errorColor = Theme.of(context).colorScheme.error;
    final ownerEmail = ref.read(activeAccountProvider).email;
    _dismiss(msg: 'Sending message...');
    try {
      final sentEmail = await emailNotifier.composeEmail(
        to: toText,
        cc: ccText.isNotEmpty ? ccText : null,
        bcc: bccText.isNotEmpty ? bccText : null,
        subject: subText,
        body: body,
        isHtml: useHtmlBody,
        attachments: attachmentsToSend,
        onPendingSendFailed: (errMsg) {
          final displayMsg = errMsg.toLowerCase().startsWith('failed to send')
              ? errMsg
              : 'Failed to send email: $errMsg';
          messenger?.hideCurrentSnackBar();
          messenger?.showSnackBar(
            SnackBar(
              content: Text(displayMsg, softWrap: true),
              backgroundColor: errorColor,
              behavior: SnackBarBehavior.floating,
              duration: const Duration(seconds: 6),
            ),
          );
        },
      );
      if (_isComposeOwnerCurrent && draftId.isNotEmpty) {
        await emailNotifier.permanentlyDeleteEmail(draftId, folder: 'Draft');
      }
      if (sentEmail != null && messenger != null) {
        showSendUndoSnackBar(
          messenger: messenger,
          sentEmail: sentEmail,
          sendId: emailNotifier.lastPendingSendId,
          ownerEmail: ownerEmail,
          onUndo: (id) =>
              emailNotifier.undoSend(id, optimisticEmailId: sentEmail.id),
          onRestoreCompose: (undoData) {
            final restoredAttachments = parseUndoAttachments(
              undoData?['attachments'],
            );
            appUiNotifier.updateComposeDraft(
              to: undoData?['to']?.toString() ?? toText,
              cc: undoData?['cc']?.toString() ?? ccText,
              bcc: undoData?['bcc']?.toString() ?? bccText,
              subject: undoData?['subject']?.toString() ?? subText,
              body: undoData?['body']?.toString() ?? body,
              draftId:
                  (undoData?['draftUid'] ?? undoData?['draftId'] ?? '')
                      ?.toString() ??
                  '',
              attachments: restoredAttachments.isNotEmpty
                  ? restoredAttachments
                  : attachmentsToSend,
            );
            appUiNotifier.setComposeStatus(ComposeStatus.normal);
          },
        );
      } else {
        _snack('Message sent ✓');
      }
    } catch (e) {
      if (e is ApiException && e.suppressToast) return;
      final errMsg = e is ApiException
          ? e.message
          : e.toString().replaceAll('ApiException', '').trim();
      final displayMsg = errMsg.isEmpty
          ? 'Failed to send email. Please try again.'
          : (errMsg.toLowerCase().startsWith('failed to send')
                ? errMsg
                : 'Failed to send email: $errMsg');
      messenger?.showSnackBar(
        SnackBar(
          content: Text(displayMsg, softWrap: true),
          backgroundColor: errorColor,
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 6),
        ),
      );
    }
  }

  void _snack(String msg) {
    if (!mounted || !_isComposeOwnerCurrent) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  // ──────────────────────────────────────────────
  // BUILD
  // ──────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    final ui = ref.watch(appUiProvider);
    final status = ui.composeStatus;
    final bool isComposeRoute = widget.fullScreen;

    if (!isComposeRoute &&
        (status == ComposeStatus.closed || ui.activeFolder == 'Templates')) {
      return const SizedBox.shrink();
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (isComposeRoute || status != ComposeStatus.closed) {
        if (ui.composeDraftId.isNotEmpty &&
            ui.composeDraftId != _lastLoadedDraftId) {
          _lastLoadedDraftId = ui.composeDraftId;
          _toChips.clear();
          _ccChips.clear();
          _bccChips.clear();
          _toCtrl.clear();
          _ccCtrl.clear();
          _bccCtrl.clear();
          _hydrateRecipientField(ui.composeTo, _toChips, _toCtrl);
          _hydrateRecipientField(ui.composeCc, _ccChips, _ccCtrl);
          _hydrateRecipientField(ui.composeBcc, _bccChips, _bccCtrl);
          _showCcBcc = ui.composeCc.isNotEmpty || ui.composeBcc.isNotEmpty;
          _subCtrl.text = ui.composeSubject;
          _bodyCtrl.loadFromTextOrHtml(ui.composeBody);
          _lastExternalBody = ui.composeBody;
          setState(() {});
          return;
        }
        if (_subCtrl.text != ui.composeSubject) {
          _subCtrl.text = ui.composeSubject;
        }
        if (ui.composeBody != _lastExternalBody &&
            _bodyCtrl.text != ui.composeBody) {
          _bodyCtrl.loadFromTextOrHtml(ui.composeBody);
          _lastExternalBody = ui.composeBody;
        }
        if (_tab.index == 0) {
          var ccBccChanged = false;
          if (ui.composeTo.isNotEmpty && _toValue != ui.composeTo) {
            _hydrateRecipientField(ui.composeTo, _toChips, _toCtrl);
            ccBccChanged = true;
          }
          if (ui.composeCc.isNotEmpty && _ccValue != ui.composeCc) {
            _hydrateRecipientField(ui.composeCc, _ccChips, _ccCtrl);
            _showCcBcc = true;
            ccBccChanged = true;
          }
          if (ui.composeBcc.isNotEmpty && _bccValue != ui.composeBcc) {
            _hydrateRecipientField(ui.composeBcc, _bccChips, _bccCtrl);
            _showCcBcc = true;
            ccBccChanged = true;
          }
          if (ui.composeAttachments.isNotEmpty && _emailFiles.isEmpty) {
            _emailFiles.addAll(ui.composeAttachments);
            ccBccChanged = true;
          }
          if (ccBccChanged && mounted) {
            setState(() {});
          }
        }
        if (_tab.index == 1 &&
            ui.composeTo.isNotEmpty &&
            _cbToValue != ui.composeTo) {
          _hydrateRecipientField(ui.composeTo, _cbToChips, _cbToCtrl);
        }
      }
    });

    final isDark = ui.isDarkMode;
    final mq = MediaQuery.of(context);
    final sw = mq.size.width;
    final sh = mq.size.height;
    final bool isDesktopOS =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.macOS ||
            defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.linux);
    final isMobile = sw < 600;
    final bool useMobileBottomInset = !isDesktopOS && isMobile;

    // ── Minimised pill ────────────────────────────
    if (!isComposeRoute && status == ComposeStatus.minimized) {
      return Align(
        alignment: Alignment.bottomRight,
        child: Padding(
          padding: EdgeInsets.only(
            right: 16,
            bottom: useMobileBottomInset ? 88 : 20,
          ),
          child: GestureDetector(
            onTap: () => ref
                .read(appUiProvider.notifier)
                .setComposeStatus(ComposeStatus.normal),
            child: Material(
              elevation: 8,
              borderRadius: BorderRadius.circular(28),
              color: const Color(0xFF195BAC),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.edit_outlined, color: Colors.white, size: 15),
                    SizedBox(width: 8),
                    Text(
                      'New Message',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                    SizedBox(width: 12),
                    Icon(
                      Icons.keyboard_arrow_up_rounded,
                      color: Colors.white,
                      size: 18,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    // Side margins so the card floats and is differentiated from the background
    final double sideMargin = (isMobile && !isComposeRoute) ? 10.0 : 0.0;
    final bool useDesktopWebCompose = !isMobile && (isDesktopOS || kIsWeb);
    final bool isMaximizedDesktop =
        useDesktopWebCompose &&
        !isComposeRoute &&
        status == ComposeStatus.maximized;

    // On desktop (macOS/Windows/Linux/Web) clamp the card width so it never
    // exceeds the visible area.
    final double desktopMaxW = sw < 760 ? (sw - 24.0) : (sw - 80.0);
    final double targetNormalW = useDesktopWebCompose ? 540.0 : 520.0;
    final double desktopCardW = desktopMaxW < targetNormalW
        ? desktopMaxW
        : targetNormalW;
    final double maximizedW = (sw * 0.84).clamp(420.0, 1080.0);
    final double maximizedH = (sh * 0.84).clamp(380.0, 740.0);
    final double cardW = isComposeRoute
        ? sw
        : (isMaximizedDesktop
              ? maximizedW
              : (status == ComposeStatus.maximized
                    ? sw
                    : (isMobile ? sw - sideMargin * 2 : desktopCardW)));
    // Compact floating card on mobile (~50% height), full only when maximised
    final double targetNormalH = useDesktopWebCompose ? 470.0 : 500.0;
    final double desktopCardH = (sh - 60.0) < targetNormalH
        ? (sh - 60.0).clamp(320.0, targetNormalH)
        : targetNormalH;
    final double cardH = isComposeRoute
        ? sh
        : (isMaximizedDesktop
              ? maximizedH
              : (status == ComposeStatus.maximized
                    ? sh
                    : (isMobile ? sh * 0.50 : desktopCardH)));

    final br = isComposeRoute
        ? BorderRadius.zero
        : (isMaximizedDesktop
              ? BorderRadius.circular(14)
              : (status == ComposeStatus.maximized
                    ? BorderRadius.zero
                    : (useDesktopWebCompose
                          ? const BorderRadius.vertical(
                              top: Radius.circular(14),
                            )
                          : BorderRadius.circular(18))));

    final card = Material(
      elevation: isComposeRoute ? 0 : 22,
      shadowColor: Colors.black38,
      borderRadius: br,
      clipBehavior: Clip.antiAlias,
      child: Container(
        width: cardW,
        height: cardH,
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF1A2435) : Colors.white,
          borderRadius: br,
          border: useDesktopWebCompose && !isComposeRoute
              ? Border.all(
                  color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
                )
              : null,
        ),
        child: Column(
          children: [
            useDesktopWebCompose
                ? _desktopHeader(
                    isDark,
                    isComposeRoute ? ComposeStatus.maximized : status,
                  )
                : _header(
                    isDark,
                    isComposeRoute ? ComposeStatus.maximized : status,
                  ),
            Expanded(
              child: TabBarView(
                controller: _tab,
                physics: const NeverScrollableScrollPhysics(),
                children: [
                  _emailTab(
                    isDark,
                    useDesktopWebCompose: useDesktopWebCompose,
                    cardW: cardW,
                  ),
                  _casboxTab(
                    isDark,
                    useDesktopWebCompose: useDesktopWebCompose,
                    cardW: cardW,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );

    if (isComposeRoute) {
      return SafeArea(child: card);
    }

    if (isMaximizedDesktop) {
      return Container(
        color: Colors.black.withValues(alpha: 0.12),
        alignment: Alignment.center,
        child: card,
      );
    }

    return Align(
      alignment: isMobile ? Alignment.bottomCenter : Alignment.bottomRight,
      child: Padding(
        padding: EdgeInsets.only(
          left: isMobile ? sideMargin : 0,
          right: isMobile ? sideMargin : (sw < 760 ? 12 : 76),
          bottom: useMobileBottomInset ? 80 : 0,
        ),
        child: card,
      ),
    );
  }

  Widget _desktopHeader(bool isDark, ComposeStatus status) {
    final bool isComposeRoute = widget.fullScreen;
    final bool isMax = status == ComposeStatus.maximized;
    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF3F6FA),
        border: Border(
          bottom: BorderSide(
            color: isDark ? Colors.white10 : const Color(0xFFE2E8F0),
          ),
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF0F172A) : const Color(0xFFE5EAF2),
              borderRadius: BorderRadius.circular(8),
            ),
            child: AnimatedBuilder(
              animation: _tab,
              builder: (_, _) {
                return Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _desktopSegmentedTab('Mail', 0, isDark),
                    _desktopSegmentedTab('Casbox', 1, isDark),
                  ],
                );
              },
            ),
          ),
          const Spacer(),
          if (!isComposeRoute) ...[
            _desktopWinBtn(Icons.remove_rounded, 'Minimize', isDark, () {
              _save();
              ref
                  .read(appUiProvider.notifier)
                  .setComposeStatus(ComposeStatus.minimized);
            }),
            _desktopWinBtn(
              isMax
                  ? Icons.close_fullscreen_rounded
                  : Icons.open_in_full_rounded,
              isMax ? 'Restore' : 'Maximize',
              isDark,
              () {
                ref
                    .read(appUiProvider.notifier)
                    .setComposeStatus(
                      isMax ? ComposeStatus.normal : ComposeStatus.maximized,
                    );
              },
            ),
          ],
          _desktopWinBtn(
            Icons.close_rounded,
            'Close',
            isDark,
            () => _handleCloseCompose(),
          ),
        ],
      ),
    );
  }

  Widget _desktopSegmentedTab(String label, int index, bool isDark) {
    final bool sel = _tab.index == index;
    return InkWell(
      onTap: () => setState(() => _tab.animateTo(index)),
      borderRadius: BorderRadius.circular(6),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          color: sel
              ? (isDark ? const Color(0xFF334155) : Colors.white)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
          boxShadow: sel
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.06),
                    blurRadius: 3,
                    offset: const Offset(0, 1),
                  ),
                ]
              : null,
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: sel
                ? (isDark ? Colors.white : const Color(0xFF195BAC))
                : (isDark ? Colors.white60 : const Color(0xFF475569)),
          ),
        ),
      ),
    );
  }

  Widget _desktopWinBtn(
    IconData icon,
    String tip,
    bool isDark,
    VoidCallback fn,
  ) => Tooltip(
    message: tip,
    child: InkWell(
      onTap: fn,
      borderRadius: BorderRadius.circular(6),
      child: SizedBox(
        width: 28,
        height: 28,
        child: Icon(
          icon,
          size: 16,
          color: isDark ? Colors.white70 : const Color(0xFF475569),
        ),
      ),
    ),
  );

  bool get _hasDraftContent =>
      _toValue.trim().isNotEmpty ||
      _ccValue.trim().isNotEmpty ||
      _bccValue.trim().isNotEmpty ||
      _subCtrl.text.trim().isNotEmpty ||
      _bodyCtrl.text.trim().isNotEmpty ||
      _emailFiles.isNotEmpty;

  Future<bool> _saveCurrentDraft({required String successMsg}) async {
    if (!_isComposeOwnerCurrent || !_hasDraftContent) return false;
    final oldDraftId = ref.read(appUiProvider).composeDraftId;
    await ref
        .read(emailProvider.notifier)
        .composeEmail(
          draftUid: oldDraftId.isNotEmpty ? oldDraftId : null,
          to: _toValue,
          cc: _ccValue.isNotEmpty ? _ccValue : null,
          bcc: _bccValue.isNotEmpty ? _bccValue : null,
          subject: _subCtrl.text,
          body: _bodyCtrl.formats.isNotEmpty
              ? _bodyCtrl.toHtml()
              : _bodyCtrl.text,
          isHtml: _bodyCtrl.formats.isNotEmpty,
          isDraft: true,
          attachments: List.from(_emailFiles),
        );
    if (mounted && _isComposeOwnerCurrent) _dismiss(msg: successMsg);
    return true;
  }

  Future<void> _handleCloseCompose() async {
    if (_tab.index == 1) {
      _cbToChips.clear();
      _cbToCtrl.clear();
      _cbSubCtrl.clear();
      _cbBodyCtrl.clear();
      _casboxFiles.clear();
      _dismiss();
      return;
    }
    if (_hasDraftContent) {
      try {
        await _saveCurrentDraft(successMsg: 'Draft saved.');
      } catch (e) {
        _snack('Failed to save draft: ${e.toString()}');
      }
    } else {
      _dismiss();
    }
  }

  // ────────────────────────────────────────────────────────────
  // HEADER  (tabs + window controls)
  // ────────────────────────────────────────────────────────────
  Widget _header(bool isDark, ComposeStatus status) {
    final bool isComposeRoute = widget.fullScreen;
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: isDark
              ? [const Color(0xFF0D1526), const Color(0xFF162035)]
              : [const Color(0xFF195BAC), const Color(0xFF2471D4)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Row(
        children: [
          Flexible(fit: FlexFit.loose, child: _tabPill('Email', 0, isDark)),
          Flexible(fit: FlexFit.loose, child: _tabPill('Casbox', 1, isDark)),
          const Spacer(),
          if (!isComposeRoute)
            _winBtn(Icons.remove_rounded, 'Minimize', isDark, () {
              _save();
              ref
                  .read(appUiProvider.notifier)
                  .setComposeStatus(ComposeStatus.minimized);
            }),
          _winBtn(
            Icons.close_rounded,
            'Close',
            isDark,
            () => _handleCloseCompose(),
          ),
          const SizedBox(width: 4),
        ],
      ),
    );
  }

  Widget _tabPill(String label, int index, bool isDark) {
    return AnimatedBuilder(
      animation: _tab,
      builder: (_, _) {
        final sel = _tab.index == index;
        return GestureDetector(
          onTap: () => setState(() => _tab.animateTo(index)),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            height: 34,
            margin: const EdgeInsets.symmetric(horizontal: 3, vertical: 6),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: sel
                  ? Colors.white.withValues(alpha: isDark ? 0.15 : 1.0)
                  : Colors.white.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(20),
              boxShadow: sel
                  ? [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.12),
                        blurRadius: 6,
                        offset: const Offset(0, 2),
                      ),
                    ]
                  : null,
            ),
            alignment: Alignment.center,
            child: Text(
              label,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.fade,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: sel
                    ? (isDark ? Colors.white : const Color(0xFF195BAC))
                    : Colors.white.withValues(alpha: 0.7),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _winBtn(IconData icon, String tip, bool isDark, VoidCallback fn) =>
      Tooltip(
        message: tip,
        child: InkWell(
          onTap: fn,
          borderRadius: BorderRadius.circular(20),
          child: SizedBox(
            width: 36,
            height: 36,
            child: Icon(
              icon,
              size: 17,
              color: Colors.white.withValues(alpha: 0.85),
            ),
          ),
        ),
      );

  // ────────────────────────────────────────────────────────────
  // RECIPIENT SUGGESTION HELPERS & OVERLAY
  // ────────────────────────────────────────────────────────────
  static const List<Color> _suggestionAvatarPalette = [
    Color(0xFF059669),
    Color(0xFF4F46E5),
    Color(0xFF0D9488),
    Color(0xFF2563EB),
    Color(0xFF7C3AED),
    Color(0xFF0284C7),
  ];

  List<RecipientSuggestion> _getSuggestionsFor(
    String fieldKey,
    List<String> chips,
    TextEditingController ctrl,
  ) {
    if (_activeRecipientField != fieldKey) return const [];
    final q = ctrl.text.trim();
    if (q.isEmpty) return const [];

    final emails = ref.watch(emailListProvider);
    final connections = ref.watch(casboxConnectionsProvider);
    final casboxMessages = ref.watch(casboxMessagesProvider);
    final accounts = ref.watch(accountsProvider);
    final activeAccount = ref.watch(activeAccountProvider);

    return collectRecipientSuggestions(
      query: q,
      emails: emails,
      connections: connections,
      casboxMessages: casboxMessages,
      accounts: accounts,
      currentUserEmail: activeAccount.email,
      excludeEmails: chips.toSet(),
      isCasbox: fieldKey == 'cb_to',
    );
  }

  Widget _buildRecipientFieldWithSuggestions({
    required String fieldKey,
    required LayerLink layerLink,
    required String label,
    required List<String> chips,
    required TextEditingController ctrl,
    required FocusNode focusNode,
    required String hint,
    required bool isDark,
    required List<RecipientSuggestion> suggestions,
    bool useMutedLabel = false,
    bool isToField = false,
    Widget? trailing,
  }) {
    focusNode.onKeyEvent = (node, event) {
      if (event is KeyDownEvent || event is KeyRepeatEvent) {
        if (event.logicalKey == LogicalKeyboardKey.arrowDown &&
            suggestions.isNotEmpty) {
          setState(() {
            _highlightedSuggestionIndex =
                (_highlightedSuggestionIndex + 1) % suggestions.length;
          });
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowUp &&
            suggestions.isNotEmpty) {
          setState(() {
            _highlightedSuggestionIndex =
                (_highlightedSuggestionIndex - 1 + suggestions.length) %
                suggestions.length;
          });
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.escape &&
            (_activeRecipientField == fieldKey || suggestions.isNotEmpty)) {
          setState(() => _activeRecipientField = null);
          return KeyEventResult.handled;
        }
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.backspace &&
            ctrl.text.isEmpty &&
            chips.isNotEmpty) {
          _removeChip(chips.last, chips, isToField: isToField);
          return KeyEventResult.handled;
        }
        if (event is KeyDownEvent &&
            (event.logicalKey == LogicalKeyboardKey.enter ||
                event.logicalKey == LogicalKeyboardKey.numpadEnter) &&
            suggestions.isNotEmpty) {
          final idx = _highlightedSuggestionIndex.clamp(
            0,
            suggestions.length - 1,
          );
          _selectSuggestion(
            suggestions[idx],
            chips,
            ctrl,
            focusNode,
            isToField: isToField,
          );
          return KeyEventResult.handled;
        }
      }
      return KeyEventResult.ignored;
    };

    return CompositedTransformTarget(
      link: layerLink,
      child: TapRegion(
        groupId: _recipientTapGroupId,
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: () {
            setState(() => _activeRecipientField = fieldKey);
            focusNode.requestFocus();
          },
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: 16,
              vertical: chips.isNotEmpty ? 6 : 8,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                SizedBox(
                  width: 34,
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: useMutedLabel
                          ? FontWeight.w600
                          : FontWeight.w700,
                      color: useMutedLabel
                          ? (isDark ? Colors.white54 : const Color(0xFF64748B))
                          : (isDark ? Colors.white54 : const Color(0xFF195BAC)),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, fieldConstraints) {
                      final double maxW = fieldConstraints.maxWidth > 0
                          ? fieldConstraints.maxWidth
                          : 160.0;
                      final double maxChipW = (maxW - 4)
                          .clamp(60.0, maxW)
                          .toDouble();
                      final bool showInput =
                          chips.isEmpty ||
                          focusNode.hasFocus ||
                          _activeRecipientField == fieldKey ||
                          ctrl.text.isNotEmpty;
                      final double minInputW = chips.isEmpty
                          ? maxW
                          : (ctrl.text.isEmpty ? 12.0 : 60.0);
                      return Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          for (final chip in chips)
                            _buildRecipientChip(
                              chip,
                              isDark: isDark,
                              maxWidth: maxChipW,
                              onRemove: () {
                                _removeChip(chip, chips, isToField: isToField);
                                focusNode.requestFocus();
                              },
                            ),
                          if (showInput)
                            IntrinsicWidth(
                              child: ConstrainedBox(
                                constraints: BoxConstraints(
                                  minWidth: minInputW,
                                  maxWidth: maxW,
                              ),
                              child: TextField(
                                controller: ctrl,
                                focusNode: focusNode,
                                onTap: () {
                                  if (_activeRecipientField != fieldKey) {
                                    setState(() {
                                      _activeRecipientField = fieldKey;
                                      _highlightedSuggestionIndex = 0;
                                    });
                                  }
                                },
                                onChanged: (v) {
                                  if (v.contains(',') || v.contains(';')) {
                                    _commitTrailingRecipient(
                                      chips,
                                      ctrl,
                                      isToField: isToField,
                                    );
                                  } else {
                                    setState(() {
                                      _activeRecipientField = fieldKey;
                                      _highlightedSuggestionIndex = 0;
                                    });
                                    if (isToField) {
                                      _syncToDraft();
                                    }
                                  }
                                },
                                onSubmitted: (_) {
                                  if (suggestions.isNotEmpty) {
                                    final idx = _highlightedSuggestionIndex
                                        .clamp(0, suggestions.length - 1);
                                    _selectSuggestion(
                                      suggestions[idx],
                                      chips,
                                      ctrl,
                                      focusNode,
                                      isToField: isToField,
                                    );
                                  } else {
                                    _commitTrailingRecipient(
                                      chips,
                                      ctrl,
                                      isToField: isToField,
                                    );
                                  }
                                },
                                style: TextStyle(
                                  fontSize: 14,
                                  color: isDark ? Colors.white : Colors.black87,
                                ),
                                decoration: InputDecoration(
                                  hintText: chips.isEmpty ? hint : null,
                                  hintStyle: TextStyle(
                                    color: Colors.grey.shade400,
                                    fontSize: 14,
                                  ),
                                  border: InputBorder.none,
                                  isDense: true,
                                  contentPadding: const EdgeInsets.symmetric(
                                    vertical: 2,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
                ?trailing,
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildRecipientChip(
    String email, {
    required bool isDark,
    required double maxWidth,
    required VoidCallback onRemove,
  }) {
    final bg = isDark ? const Color(0xFF1E3A5F) : const Color(0xFFEFF6FF);
    final border = isDark
        ? const Color(0xFF3B82F6).withValues(alpha: 0.45)
        : const Color(0xFFDBEAFE);
    final fg = isDark ? const Color(0xFF93C5FD) : const Color(0xFF2563EB);

    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.person_outline_rounded, size: 13.5, color: fg),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                email,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: fg,
                ),
              ),
            ),
            const SizedBox(width: 5),
            Tooltip(
              message: 'Remove $email',
              child: InkWell(
                canRequestFocus: false,
                onTap: onRemove,
                borderRadius: BorderRadius.circular(10),
                child: Padding(
                  padding: const EdgeInsets.all(1),
                  child: Icon(Icons.close_rounded, size: 13.5, color: fg),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSuggestionOverlay({
    required LayerLink layerLink,
    required List<RecipientSuggestion> suggestions,
    required double width,
    required double maxHeight,
    required bool isDark,
    required ValueChanged<RecipientSuggestion> onSelect,
  }) {
    return Positioned(
      left: 0,
      top: 0,
      child: CompositedTransformFollower(
        link: layerLink,
        showWhenUnlinked: false,
        targetAnchor: Alignment.bottomLeft,
        followerAnchor: Alignment.topLeft,
        offset: const Offset(10, 4),
        child: TapRegion(
          groupId: _recipientTapGroupId,
          onTapOutside: (_) {
            if (_activeRecipientField != null) {
              setState(() => _activeRecipientField = null);
            }
          },
          child: Material(
            color: isDark ? const Color(0xFF1E293B) : Colors.white,
            elevation: 10,
            shadowColor: Colors.black.withValues(alpha: isDark ? 0.45 : 0.16),
            borderRadius: BorderRadius.circular(14),
            clipBehavior: Clip.antiAlias,
            child: Container(
              width: width,
              constraints: BoxConstraints(maxHeight: maxHeight),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF1E293B) : Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
                ),
              ),
              child: ListView.separated(
                padding: const EdgeInsets.symmetric(vertical: 4),
                shrinkWrap: true,
                itemCount: suggestions.length,
                separatorBuilder: (_, _) => Divider(
                  height: 1,
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.06)
                      : const Color(0xFFF1F5F9),
                ),
                itemBuilder: (context, index) {
                  final item = suggestions[index];
                  final isHighlighted = index == _highlightedSuggestionIndex;
                  return _buildSuggestionTile(
                    item,
                    isDark: isDark,
                    isHighlighted: isHighlighted,
                    onTap: () => onSelect(item),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSuggestionTile(
    RecipientSuggestion item, {
    required bool isDark,
    required bool isHighlighted,
    required VoidCallback onTap,
  }) {
    final Color avatarColor = item.isNewEntry
        ? const Color(0xFF2563EB)
        : _suggestionAvatarPalette[item.email.hashCode.abs() %
              _suggestionAvatarPalette.length];

    final (Color badgeBg, Color badgeFg) = switch (item.source) {
      'Sent' =>
        isDark
            ? (
                const Color(0xFF064E3B).withValues(alpha: 0.45),
                const Color(0xFF6EE7B7),
              )
            : (const Color(0xFFECFDF5), const Color(0xFF059669)),
      'Contact' || 'Casbox' =>
        isDark
            ? (
                const Color(0xFF4C1D95).withValues(alpha: 0.45),
                const Color(0xFFC4B5FD),
              )
            : (const Color(0xFFF3E8FF), const Color(0xFF7C3AED)),
      'Draft' =>
        isDark
            ? (
                const Color(0xFF78350F).withValues(alpha: 0.45),
                const Color(0xFFFCD34D),
              )
            : (const Color(0xFFFEF3C7), const Color(0xFFD97706)),
      _ =>
        isDark
            ? (
                const Color(0xFF1E3A8A).withValues(alpha: 0.45),
                const Color(0xFF93C5FD),
              )
            : (const Color(0xFFEFF6FF), const Color(0xFF2563EB)),
    };

    final Color titleColor = item.isNewEntry
        ? (isDark ? const Color(0xFF93C5FD) : const Color(0xFF2563EB))
        : (isDark ? Colors.white : const Color(0xFF0F172A));

    return InkWell(
      canRequestFocus: false,
      onTap: onTap,
      hoverColor: isDark
          ? Colors.white.withValues(alpha: 0.06)
          : const Color(0xFFF1F6FF),
      child: Container(
        color: isHighlighted
            ? (isDark
                  ? Colors.white.withValues(alpha: 0.08)
                  : const Color(0xFFF1F6FF))
            : Colors.transparent,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: avatarColor,
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: item.isNewEntry
                  ? const Icon(
                      Icons.person_add_alt_1_outlined,
                      color: Colors.white,
                      size: 17,
                    )
                  : Text(
                      item.initials,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    item.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: titleColor,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    item.email,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: isDark ? Colors.white60 : const Color(0xFF64748B),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 3.5,
              ),
              decoration: BoxDecoration(
                color: badgeBg,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                item.source,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: badgeFg,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ────────────────────────────────────────────────────────────
  // EMAIL TAB
  // ────────────────────────────────────────────────────────────
  Widget _emailTab(
    bool isDark, {
    bool useDesktopWebCompose = false,
    double cardW = 540,
  }) {
    final div = isDark ? Colors.white10 : Colors.grey.shade200;
    final toSuggestions = _getSuggestionsFor('to', _toChips, _toCtrl);
    final ccSuggestions = _getSuggestionsFor('cc', _ccChips, _ccCtrl);
    final bccSuggestions = _getSuggestionsFor('bcc', _bccChips, _bccCtrl);

    LayerLink? activeLink;
    List<RecipientSuggestion> activeSuggestions = const [];
    void Function(RecipientSuggestion)? onSelectActive;

    if (_activeRecipientField == 'to' && toSuggestions.isNotEmpty) {
      activeLink = _toLayerLink;
      activeSuggestions = toSuggestions;
      onSelectActive = (s) =>
          _selectSuggestion(s, _toChips, _toCtrl, _toFocus, isToField: true);
    } else if (_activeRecipientField == 'cc' &&
        _showCcBcc &&
        ccSuggestions.isNotEmpty) {
      activeLink = _ccLayerLink;
      activeSuggestions = ccSuggestions;
      onSelectActive = (s) => _selectSuggestion(s, _ccChips, _ccCtrl, _ccFocus);
    } else if (_activeRecipientField == 'bcc' &&
        _showCcBcc &&
        bccSuggestions.isNotEmpty) {
      activeLink = _bccLayerLink;
      activeSuggestions = bccSuggestions;
      onSelectActive = (s) =>
          _selectSuggestion(s, _bccChips, _bccCtrl, _bccFocus);
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final double dropdownW = (constraints.maxWidth - 20)
            .clamp(200.0, constraints.maxWidth)
            .toDouble();
        final double maxDropdownH = (constraints.maxHeight - 80)
            .clamp(110.0, 260.0)
            .toDouble();

        return Stack(
          clipBehavior: Clip.none,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_sendError != null)
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0xFF450A0A)
                          : const Color(0xFFFEF2F2),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: isDark
                            ? const Color(0xFF991B1B)
                            : const Color(0xFFFECACA),
                      ),
                    ),
                    child: Text(
                      _sendError!,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: isDark
                            ? const Color(0xFFFCA5A5)
                            : const Color(0xFFDC2626),
                      ),
                    ),
                  ),
                _buildRecipientFieldWithSuggestions(
                  fieldKey: 'to',
                  layerLink: _toLayerLink,
                  label: 'To',
                  chips: _toChips,
                  ctrl: _toCtrl,
                  focusNode: _toFocus,
                  hint: 'Recipients',
                  isDark: isDark,
                  suggestions: toSuggestions,
                  useMutedLabel: useDesktopWebCompose,
                  isToField: true,
                  trailing: GestureDetector(
                    onTap: () => setState(() => _showCcBcc = !_showCcBcc),
                    child: Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: Text(
                        'Cc  Bcc',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: _showCcBcc
                              ? const Color(0xFF195BAC)
                              : Colors.grey.shade500,
                        ),
                      ),
                    ),
                  ),
                ),
                if (_showCcBcc) ...[
                  Divider(height: 1, color: div),
                  _buildRecipientFieldWithSuggestions(
                    fieldKey: 'cc',
                    layerLink: _ccLayerLink,
                    label: 'Cc:',
                    chips: _ccChips,
                    ctrl: _ccCtrl,
                    focusNode: _ccFocus,
                    hint: 'carboncopy@example.com',
                    isDark: isDark,
                    suggestions: ccSuggestions,
                    useMutedLabel: useDesktopWebCompose,
                  ),
                  Divider(height: 1, color: div),
                  _buildRecipientFieldWithSuggestions(
                    fieldKey: 'bcc',
                    layerLink: _bccLayerLink,
                    label: 'Bcc:',
                    chips: _bccChips,
                    ctrl: _bccCtrl,
                    focusNode: _bccFocus,
                    hint: 'blindcopy@example.com',
                    isDark: isDark,
                    suggestions: bccSuggestions,
                    useMutedLabel: useDesktopWebCompose,
                  ),
                ],
                Divider(height: 1, color: div),
                _subjectRow(isDark, useMutedLabel: useDesktopWebCompose),
                Divider(height: 1, color: div),
                Expanded(
                  child: _bodyArea(
                    _bodyCtrl,
                    isDark,
                    onChanged: (v) {
                      _lastExternalBody = v;
                      ref
                          .read(appUiProvider.notifier)
                          .updateComposeDraft(body: v);
                    },
                  ),
                ),
                if (_emailFiles.isNotEmpty) _attachChips(isDark, _emailFiles),
                if (useDesktopWebCompose) ...[
                  _formatToolbar(isDark, useDesktopWebCompose: true),
                  _desktopEmailFooter(isDark, showLabels: cardW >= 640),
                ] else ...[
                  Divider(height: 1, color: div),
                  _formatToolbar(isDark),
                  _emailFooter(isDark),
                ],
              ],
            ),
            if (activeLink != null &&
                activeSuggestions.isNotEmpty &&
                onSelectActive != null)
              _buildSuggestionOverlay(
                layerLink: activeLink,
                suggestions: activeSuggestions,
                width: dropdownW,
                maxHeight: maxDropdownH,
                isDark: isDark,
                onSelect: onSelectActive,
              ),
            if (_activeToolPopover == 'templates')
              _buildTemplatesPopover(
                isDark: isDark,
                maxW: constraints.maxWidth,
                maxH: constraints.maxHeight,
                bottomOffset: useDesktopWebCompose ? 54 : 68,
              ),
            if (_activeToolPopover == 'signatures')
              _buildSignaturesPopover(
                isDark: isDark,
                maxW: constraints.maxWidth,
                maxH: constraints.maxHeight,
                bottomOffset: useDesktopWebCompose ? 54 : 68,
              ),
            if (_activeToolPopover == 'link')
              _buildLinkPopover(
                isDark: isDark,
                maxW: constraints.maxWidth,
                bottomOffset:
                    (useDesktopWebCompose ? 50 : 64) +
                    (useDesktopWebCompose ? 48 : 50) +
                    6,
              )
            else if (_activeToolPopover == null &&
                _activeLinkAtCursor() != null)
              _buildLinkPreviewPopover(
                isDark: isDark,
                maxW: constraints.maxWidth,
                link: _activeLinkAtCursor()!,
                bottomOffset:
                    (useDesktopWebCompose ? 50 : 64) +
                    (useDesktopWebCompose ? 48 : 50) +
                    6,
              ),
          ],
        );
      },
    );
  }

  // ────────────────────────────────────────────────────────────
  // CASBOX TAB
  // ────────────────────────────────────────────────────────────
  Widget _casboxTab(
    bool isDark, {
    bool useDesktopWebCompose = false,
    double cardW = 540,
  }) {
    final div = isDark ? Colors.white10 : Colors.grey.shade200;
    final cbSuggestions = _getSuggestionsFor('cb_to', _cbToChips, _cbToCtrl);

    return LayoutBuilder(
      builder: (context, constraints) {
        final double dropdownW = (constraints.maxWidth - 20)
            .clamp(200.0, constraints.maxWidth)
            .toDouble();
        final double maxDropdownH = (constraints.maxHeight - 80)
            .clamp(110.0, 260.0)
            .toDouble();

        return Stack(
          clipBehavior: Clip.none,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_sendError != null)
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0xFF450A0A)
                          : const Color(0xFFFEF2F2),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: isDark
                            ? const Color(0xFF991B1B)
                            : const Color(0xFFFECACA),
                      ),
                    ),
                    child: Text(
                      _sendError!,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: isDark
                            ? const Color(0xFFFCA5A5)
                            : const Color(0xFFDC2626),
                      ),
                    ),
                  ),
                _buildRecipientFieldWithSuggestions(
                  fieldKey: 'cb_to',
                  layerLink: _cbToLayerLink,
                  label: 'To',
                  chips: _cbToChips,
                  ctrl: _cbToCtrl,
                  focusNode: _cbToFocus,
                  hint: useDesktopWebCompose
                      ? 'Chat / Casbox Recipient (Email or Username)'
                      : 'Casbox Contact Email',
                  isDark: isDark,
                  suggestions: cbSuggestions,
                  useMutedLabel: useDesktopWebCompose,
                  isToField: true,
                ),
                Divider(height: 1, color: div),
                _subjectRowFor(
                  _cbSubCtrl,
                  isDark,
                  useMutedLabel: useDesktopWebCompose,
                ),
                Divider(height: 1, color: div),
                Expanded(child: _bodyArea(_cbBodyCtrl, isDark)),
                if (_casboxFiles.isNotEmpty) _attachChips(isDark, _casboxFiles),
                if (useDesktopWebCompose) ...[
                  _formatToolbar(isDark, useDesktopWebCompose: true),
                  _desktopCasboxFooter(isDark, showLabels: cardW >= 640),
                ] else ...[
                  Divider(height: 1, color: div),
                  _formatToolbar(isDark),
                  _casboxFooter(isDark),
                ],
              ],
            ),
            if (_activeRecipientField == 'cb_to' && cbSuggestions.isNotEmpty)
              _buildSuggestionOverlay(
                layerLink: _cbToLayerLink,
                suggestions: cbSuggestions,
                width: dropdownW,
                maxHeight: maxDropdownH,
                isDark: isDark,
                onSelect: (s) => _selectSuggestion(
                  s,
                  _cbToChips,
                  _cbToCtrl,
                  _cbToFocus,
                  isToField: true,
                ),
              ),
            if (_activeToolPopover == 'templates')
              _buildTemplatesPopover(
                isDark: isDark,
                maxW: constraints.maxWidth,
                maxH: constraints.maxHeight,
                bottomOffset: useDesktopWebCompose ? 54 : 68,
              ),
            if (_activeToolPopover == 'signatures')
              _buildSignaturesPopover(
                isDark: isDark,
                maxW: constraints.maxWidth,
                maxH: constraints.maxHeight,
                bottomOffset: useDesktopWebCompose ? 54 : 68,
              ),
            if (_activeToolPopover == 'link')
              _buildLinkPopover(
                isDark: isDark,
                maxW: constraints.maxWidth,
                bottomOffset:
                    (useDesktopWebCompose ? 50 : 64) +
                    (useDesktopWebCompose ? 48 : 50) +
                    6,
              )
            else if (_activeToolPopover == null &&
                _activeLinkAtCursor() != null)
              _buildLinkPreviewPopover(
                isDark: isDark,
                maxW: constraints.maxWidth,
                link: _activeLinkAtCursor()!,
                bottomOffset:
                    (useDesktopWebCompose ? 50 : 64) +
                    (useDesktopWebCompose ? 48 : 50) +
                    6,
              ),
          ],
        );
      },
    );
  }

  Widget _subjectRow(bool isDark, {bool useMutedLabel = false}) =>
      _subjectRowFor(
        _subCtrl,
        isDark,
        useMutedLabel: useMutedLabel,
        onChanged: (v) {
          if (_sendError != null && v.trim().isNotEmpty) {
            setState(() => _sendError = null);
          }
          ref.read(appUiProvider.notifier).updateComposeDraft(subject: v);
        },
      );

  Widget _subjectRowFor(
    TextEditingController ctrl,
    bool isDark, {
    bool useMutedLabel = false,
    ValueChanged<String>? onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          Text(
            'Subject:',
            style: TextStyle(
              fontSize: 13,
              fontWeight: useMutedLabel ? FontWeight.w600 : FontWeight.w700,
              color: useMutedLabel
                  ? (isDark ? Colors.white54 : const Color(0xFF64748B))
                  : (isDark ? Colors.white54 : const Color(0xFF195BAC)),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(
              controller: ctrl,
              onChanged: onChanged,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white : Colors.black87,
              ),
              decoration: InputDecoration(
                hintText: 'Enter subject...',
                hintStyle: TextStyle(color: Colors.grey.shade400, fontSize: 14),
                border: InputBorder.none,
                isDense: true,
                contentPadding: EdgeInsets.zero,
              ),
            ),
          ),
        ],
      ),
    );
  }

  FocusNode get _activeBodyFocusNode =>
      _tab.index == 0 ? _bodyFocus : _cbBodyFocus;

  Widget _bodyArea(
    TextEditingController ctrl,
    bool isDark, {
    ValueChanged<String>? onChanged,
  }) {
    final focusNode = ctrl == _bodyCtrl ? _bodyFocus : _cbBodyFocus;
    final scrollCtrl = ctrl == _bodyCtrl ? _bodyScrollCtrl : _cbBodyScrollCtrl;
    final isMailBody = ctrl == _bodyCtrl;
    final textSettings = isMailBody ? ref.watch(settingsProvider) : null;
    final rawDefaultColor =
        textSettings?.textColor ?? textSettings?.settings?.textColor;
    final defaultMailColor = UserSettings.isDefaultBlackHex(rawDefaultColor)
        ? (isDark ? Colors.white : Colors.black87)
        : UserSettings.parseHexColor(
            rawDefaultColor,
            fallback: isDark ? Colors.white : Colors.black87,
          );
    final defaultMailFontFamily = isMailBody
        ? UserSettings.resolveComposeFontFamily(
            textSettings?.fontFamily ?? textSettings?.settings?.fontFamily,
          )
        : null;
    final defaultMailFontSize = isMailBody
        ? UserSettings.composeFontSizeValue(
            textSettings?.textStyleFontSize ??
                textSettings?.settings?.textStyleFontSize,
          )
        : 14.0;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: LayoutBuilder(
        builder: (context, constraints) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextField(
                controller: ctrl,
                focusNode: focusNode,
                scrollController: scrollCtrl,
                maxLines: null,
                expands: true,
                onChanged: onChanged,
                contextMenuBuilder: (context, editableTextState) {
                  final List<ContextMenuButtonItem> buttonItems =
                      editableTextState.contextMenuButtonItems;

                  buttonItems.insertAll(0, [
                    ContextMenuButtonItem(
                      label: 'Bold',
                      onPressed: () {
                        _applyFormat('bold');
                        editableTextState.hideToolbar();
                      },
                    ),
                    ContextMenuButtonItem(
                      label: 'Italic',
                      onPressed: () {
                        _applyFormat('italic');
                        editableTextState.hideToolbar();
                      },
                    ),
                    ContextMenuButtonItem(
                      label: 'Underline',
                      onPressed: () {
                        _applyFormat('underline');
                        editableTextState.hideToolbar();
                      },
                    ),
                  ]);

                  return AdaptiveTextSelectionToolbar.buttonItems(
                    anchors: editableTextState.contextMenuAnchors,
                    buttonItems: buttonItems,
                  );
                },
                style: TextStyle(
                  fontFamily: defaultMailFontFamily,
                  fontSize: defaultMailFontSize,
                  color: isMailBody
                      ? defaultMailColor
                      : (isDark ? Colors.white : Colors.black87),
                ),
                decoration: InputDecoration(
                  hintText: 'Type your message here...',
                  hintStyle: TextStyle(
                    color: Colors.grey.shade400,
                    fontSize: 14,
                  ),
                  border: InputBorder.none,
                  contentPadding: const EdgeInsets.only(top: 10),
                ),
              ),
            ),
            if (_sig != null && _sig!.trim().isNotEmpty)
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: constraints.maxHeight * 0.45,
                ),
                child: SingleChildScrollView(
                  primary: false,
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    decoration: BoxDecoration(
                      border: Border(
                        top: BorderSide(
                          color: isDark
                              ? Colors.white12
                              : const Color(0xFFE2E8F0),
                          width: 1,
                        ),
                      ),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '--',
                                style: TextStyle(
                                  color: isDark
                                      ? Colors.white38
                                      : Colors.grey.shade500,
                                  fontSize: 12,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                _sig!,
                                style: TextStyle(
                                  color: isDark
                                      ? Colors.white70
                                      : Colors.black87,
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ),
                        ),
                        InkWell(
                          onTap: () => setState(() {
                            _setSignature(null);
                          }),
                          borderRadius: BorderRadius.circular(12),
                          child: Padding(
                            padding: const EdgeInsets.all(4),
                            child: Icon(
                              Icons.close_rounded,
                              size: 16,
                              color: isDark
                                  ? Colors.white38
                                  : Colors.grey.shade500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _attachChips(bool isDark, List<AttachmentModel> filesList) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 0),
      child: Wrap(
        spacing: 4,
        runSpacing: 4,
        children: filesList.map((f) {
          IconData ic = Icons.insert_drive_file_rounded;
          Color cl = const Color(0xFF195BAC);
          if (f.fileType == 'pdf') {
            ic = Icons.picture_as_pdf_rounded;
            cl = Colors.red;
          } else if (f.fileType == 'image') {
            ic = Icons.image_rounded;
            cl = Colors.purple;
          } else if (f.fileType == 'code') {
            ic = Icons.code_rounded;
            cl = Colors.green;
          }
          return Chip(
            avatar: Icon(ic, size: 13, color: cl),
            label: Text(
              f.fileName,
              style: const TextStyle(fontSize: 11),
              overflow: TextOverflow.ellipsis,
            ),
            deleteIcon: const Icon(Icons.close_rounded, size: 13),
            onDeleted: () => setState(() => filesList.remove(f)),
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            padding: EdgeInsets.zero,
          );
        }).toList(),
      ),
    );
  }

  // ────────────────────────────────────────────────────────────
  // FORMAT TOOLBAR  (fixed height 40, horizontally scrollable)
  // ────────────────────────────────────────────────────────────
  Widget _formatToolbar(bool isDark, {bool useDesktopWebCompose = false}) {
    final bg = useDesktopWebCompose
        ? (isDark ? const Color(0xFF0F172A) : Colors.white)
        : (isDark ? const Color(0xFF0D1526) : const Color(0xFFF4F8FF));
    final borderClr = isDark ? Colors.white10 : const Color(0xFFE2E8F0);
    return TextFieldTapRegion(
      child: Container(
        height: useDesktopWebCompose ? 40 : 42,
        margin: useDesktopWebCompose
            ? const EdgeInsets.fromLTRB(12, 4, 12, 4)
            : EdgeInsets.zero,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: useDesktopWebCompose
              ? BorderRadius.circular(8)
              : BorderRadius.zero,
          border: useDesktopWebCompose
              ? Border.all(color: borderClr)
              : Border.symmetric(horizontal: BorderSide(color: borderClr)),
        ),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(
            children: [
              _styleDropdown(isDark),
              _vDiv(isDark),
              _fmtBtn(
                Icons.format_bold_rounded,
                _isFormatActive('bold'),
                () => _applyFormat('bold'),
                'Bold',
                isDark,
              ),
              _fmtBtn(
                Icons.format_italic_rounded,
                _isFormatActive('italic'),
                () => _applyFormat('italic'),
                'Italic',
                isDark,
              ),
              _fmtBtn(
                Icons.format_underlined_rounded,
                _isFormatActive('underline'),
                () => _applyFormat('underline'),
                'Underline',
                isDark,
              ),
              _fmtBtn(
                Icons.format_strikethrough_rounded,
                _isFormatActive('strike'),
                () => _applyFormat('strike'),
                'Strike',
                isDark,
              ),
              _fmtBtn(
                Icons.format_quote_rounded,
                false,
                _toggleQuote,
                'Quote',
                isDark,
              ),
              _vDiv(isDark),
              _fmtBtn(
                Icons.format_list_numbered_rounded,
                false,
                _toggleNumbered,
                'Numbered',
                isDark,
              ),
              _fmtBtn(
                Icons.format_list_bulleted_rounded,
                false,
                _toggleBullet,
                'Bullets',
                isDark,
              ),
              _fmtBtn(
                Icons.format_indent_increase_rounded,
                false,
                _indentIncrease,
                'Indent +',
                isDark,
              ),
              _fmtBtn(
                Icons.format_indent_decrease_rounded,
                false,
                _indentDecrease,
                'Indent -',
                isDark,
              ),
              _vDiv(isDark),
              TapRegion(
                groupId: _toolPopoverTapGroupId,
                child: _fmtBtn(
                  Icons.link_rounded,
                  _activeToolPopover == 'link' ||
                      (() {
                        final c = _activeBodyCtrl as RichTextEditingController;
                        final s = c.selection;
                        return s.isValid &&
                            s.start >= 0 &&
                            c.linkUrlAt(s.start, s.end) != null;
                      })(),
                  _toggleLinkPopover,
                  'Link',
                  isDark,
                ),
              ),
              _fmtBtn(
                Icons.format_clear_rounded,
                false,
                () {
                  (_activeBodyCtrl as RichTextEditingController)
                      .clearAllFormats();
                  setState(() => _fmt.style = 'Normal');
                },
                'Clear',
                isDark,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _styleDropdown(bool isDark) {
    return PopupMenuButton<String>(
      initialValue: _fmt.style,
      onSelected: (v) {
        _applyTextSize(v);
      },
      tooltip: 'Text size',
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      itemBuilder: (_) => ['Small', 'Normal', 'Big'].map((s) {
        final selected = _fmt.style == s;
        return PopupMenuItem(
          value: s,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                s,
                style: TextStyle(
                  fontSize: s == 'Small' ? 12 : (s == 'Big' ? 16 : 14),
                  fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
                  color: selected ? const Color(0xFF195BAC) : null,
                ),
              ),
              if (selected)
                const Icon(
                  Icons.check_rounded,
                  size: 16,
                  color: Color(0xFF195BAC),
                ),
            ],
          ),
        );
      }).toList(),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _fmt.style,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white70 : Colors.black87,
              ),
            ),
            Icon(
              Icons.unfold_more_rounded,
              size: 14,
              color: isDark ? Colors.white54 : Colors.black54,
            ),
          ],
        ),
      ),
    );
  }

  Widget _fmtBtn(
    IconData ic,
    bool active,
    VoidCallback fn,
    String tip,
    bool isDark,
  ) {
    return Tooltip(
      message: tip,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: fn,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          width: 36,
          height: 36,
          margin: const EdgeInsets.symmetric(horizontal: 1),
          decoration: active
              ? BoxDecoration(
                  color: const Color(0xFF195BAC).withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: const Color(0xFF195BAC).withValues(alpha: 0.3),
                  ),
                )
              : null,
          child: Icon(
            ic,
            size: 18,
            color: active
                ? const Color(0xFF195BAC)
                : (isDark ? Colors.white60 : Colors.black54),
          ),
        ),
      ),
    );
  }

  Widget _vDiv(bool isDark) => Container(
    width: 1,
    height: 22,
    margin: const EdgeInsets.symmetric(horizontal: 4),
    color: isDark ? Colors.white12 : Colors.grey.shade300,
  );

  Widget _desktopEmailFooter(bool isDark, {required bool showLabels}) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 6, 14, 12),
      color: isDark ? const Color(0xFF1A2435) : Colors.white,
      child: Row(
        children: [
          _desktopSendEmailSplitBtn(),
          const SizedBox(width: 10),
          _desktopFooterActionBtn(
            icon: Icons.attach_file_rounded,
            tooltip: 'Attach',
            onTap: _showAttachSheet,
            isDark: isDark,
          ),
          const SizedBox(width: 4),
          TapRegion(
            groupId: _toolPopoverTapGroupId,
            child: _desktopFooterActionBtn(
              icon: Icons.edit_note_rounded,
              label: showLabels ? 'Signature' : null,
              tooltip: 'Signature',
              isActive: _activeToolPopover == 'signatures',
              onTap: _toggleSignaturesPopover,
              isDark: isDark,
            ),
          ),
          const SizedBox(width: 4),
          TapRegion(
            groupId: _toolPopoverTapGroupId,
            child: _desktopFooterActionBtn(
              icon: Icons.description_outlined,
              label: showLabels ? 'Templates' : null,
              tooltip: 'Templates',
              isActive: _activeToolPopover == 'templates',
              onTap: _toggleTemplatesPopover,
              isDark: isDark,
            ),
          ),
          const Spacer(),
          _desktopFooterActionBtn(
            icon: Icons.delete_outline_rounded,
            label: showLabels ? 'Discard' : null,
            tooltip: 'Discard',
            onTap: _confirmAndDiscard,
            isDark: isDark,
            color: const Color(0xFFEF4444),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmAndDiscard({bool isCasbox = false}) async {
    final confirmed = await confirmDiscardDraft(context);
    if (!confirmed || !mounted) return;
    if (isCasbox) {
      _cbToCtrl.clear();
      _cbSubCtrl.clear();
      _cbBodyCtrl.clear();
      _dismiss(msg: 'Casbox draft discarded.');
    } else {
      _dismiss(msg: 'Message discarded.');
    }
  }

  Widget _desktopCasboxFooter(bool isDark, {required bool showLabels}) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 6, 14, 12),
      color: isDark ? const Color(0xFF1A2435) : Colors.white,
      child: Row(
        children: [
          Material(
            color: const Color(0xFF2563EB),
            borderRadius: BorderRadius.circular(20),
            child: InkWell(
              onTap: _send,
              borderRadius: BorderRadius.circular(20),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Send',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                        fontSize: 12.5,
                      ),
                    ),
                    SizedBox(width: 6),
                    Icon(Icons.send_rounded, color: Colors.white, size: 13.5),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          _desktopFooterActionBtn(
            icon: Icons.attach_file_rounded,
            tooltip: 'Attach',
            onTap: _showAttachSheet,
            isDark: isDark,
          ),
          const Spacer(),
          _desktopFooterActionBtn(
            icon: Icons.delete_outline_rounded,
            label: showLabels ? 'Discard' : null,
            tooltip: 'Discard',
            onTap: () => _confirmAndDiscard(isCasbox: true),
            isDark: isDark,
            color: const Color(0xFFEF4444),
          ),
        ],
      ),
    );
  }

  Widget _desktopSendEmailSplitBtn() {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF2563EB),
        borderRadius: BorderRadius.circular(20),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: _send,
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Send Email',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                      fontSize: 12.5,
                    ),
                  ),
                  SizedBox(width: 6),
                  Icon(Icons.send_rounded, color: Colors.white, size: 13.5),
                ],
              ),
            ),
          ),
          Container(
            width: 1,
            height: 22,
            color: Colors.white.withValues(alpha: 0.28),
          ),
          PopupMenuButton<String>(
            tooltip: 'Send options',
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            onSelected: (v) async {
              if (v == 'draft') {
                if (!_hasDraftContent) {
                  _snack('Cannot save an empty draft.');
                  return;
                }
                try {
                  await _saveCurrentDraft(successMsg: 'Saved as draft.');
                } catch (e) {
                  _snack('Failed to save draft: ${e.toString()}');
                }
              } else if (v == 'schedule') {
                _showScheduleDialog();
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'schedule',
                child: ListTile(
                  leading: Icon(Icons.schedule_send_rounded),
                  title: Text('Schedule send'),
                  dense: true,
                ),
              ),
              PopupMenuItem(
                value: 'draft',
                child: ListTile(
                  leading: Icon(Icons.drafts_outlined),
                  title: Text('Save as draft'),
                  dense: true,
                ),
              ),
            ],
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              child: Icon(
                Icons.keyboard_arrow_down_rounded,
                color: Colors.white,
                size: 16,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _desktopFooterActionBtn({
    required IconData icon,
    String? label,
    required String tooltip,
    required VoidCallback onTap,
    required bool isDark,
    bool isActive = false,
    Color? color,
  }) {
    final clr =
        color ??
        (isActive
            ? const Color(0xFF2563EB)
            : (isDark ? Colors.white60 : const Color(0xFF475569)));
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          decoration: isActive
              ? BoxDecoration(
                  color: const Color(0xFF2563EB).withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(8),
                )
              : null,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 17, color: clr),
              if (label != null) ...[
                const SizedBox(width: 5),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: clr,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  // ────────────────────────────────────────────────────────────
  // EMAIL FOOTER  (no overflow — "More" popup hides extras)
  // ────────────────────────────────────────────────────────────
  Widget _emailFooter(bool isDark) {
    final bg = isDark ? const Color(0xFF0D1526) : const Color(0xFFF4F8FF);
    final borderClr = isDark ? Colors.white10 : Colors.grey.shade200;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      decoration: BoxDecoration(
        color: bg,
        border: Border(top: BorderSide(color: borderClr)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // ── Primary row: Send btn + action icons ──
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // ── Send + caret ──
              Expanded(child: _sendSplitBtn()),
              const SizedBox(width: 10),
              // ── Attach ───────
              _labeledIconBtn(
                icon: Icons.attach_file_rounded,
                label: 'Attach',
                fn: _showAttachSheet,
                isDark: isDark,
              ),
              const SizedBox(width: 6),
              // ── More ─────────
              _labeledMoreMenu(isDark),
              const SizedBox(width: 6),
              // ── Discard ──────
              _labeledIconBtn(
                icon: Icons.delete_outline_rounded,
                label: 'Discard',
                fn: _confirmAndDiscard,
                isDark: isDark,
                color: Colors.redAccent,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _casboxFooter(bool isDark) {
    final bg = isDark ? const Color(0xFF0D1526) : const Color(0xFFF4F8FF);
    final borderClr = isDark ? Colors.white10 : Colors.grey.shade200;
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 12),
      decoration: BoxDecoration(
        color: bg,
        border: Border(top: BorderSide(color: borderClr)),
      ),
      child: Row(
        children: [
          Expanded(child: _casboxSendBtn()),
          const SizedBox(width: 6),
          _labeledIconBtn(
            icon: Icons.attach_file_rounded,
            label: 'Attach',
            fn: _showAttachSheet,
            isDark: isDark,
          ),
          const SizedBox(width: 4),
          _labeledMoreMenu(isDark),
          const SizedBox(width: 4),
          _labeledIconBtn(
            icon: Icons.delete_outline_rounded,
            label: 'Discard',
            fn: () => _confirmAndDiscard(isCasbox: true),
            isDark: isDark,
            color: Colors.redAccent,
          ),
        ],
      ),
    );
  }

  // ── Send split button (Send | ▾) ─────────────
  Widget _sendSplitBtn() {
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(
        height: 40,
        child: Row(
          children: [
            Expanded(
              child: GestureDetector(
                onTap: _send,
                child: Container(
                  height: 40,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      colors: [Color(0xFF195BAC), Color(0xFF2471D4)],
                    ),
                  ),
                  child: const FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.send_rounded, color: Colors.white, size: 15),
                        SizedBox(width: 7),
                        Text(
                          'Send',
                          maxLines: 1,
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Container(
              width: 1,
              height: 40,
              color: Colors.white.withValues(alpha: 0.3),
            ),
          PopupMenuButton<String>(
            tooltip: 'Send options',
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            onSelected: (v) async {
              if (v == 'draft') {
                if (!_hasDraftContent) {
                  _snack('Cannot save an empty draft.');
                  return;
                }
                try {
                  await _saveCurrentDraft(successMsg: 'Saved as draft.');
                } catch (e) {
                  _snack('Failed to save draft: ${e.toString()}');
                }
              } else if (v == 'schedule') {
                _showScheduleDialog();
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'schedule',
                child: ListTile(
                  leading: Icon(Icons.schedule_send_rounded),
                  title: Text('Schedule send'),
                  dense: true,
                ),
              ),
              PopupMenuItem(
                value: 'draft',
                child: ListTile(
                  leading: Icon(Icons.drafts_outlined),
                  title: Text('Save as draft'),
                  dense: true,
                ),
              ),
            ],
            child: Container(
              height: 40,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  colors: [Color(0xFF195BAC), Color(0xFF2471D4)],
                ),
              ),
              child: const Icon(
                Icons.arrow_drop_down_rounded,
                color: Colors.white,
                size: 20,
              ),
            ),
          ),
        ],
      ),
      ),
    );
  }

  Widget _casboxSendBtn() {
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: GestureDetector(
        onTap: _sendingCasbox ? null : _send,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 13),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [Color(0xFF195BAC), Color(0xFF2471D4)],
            ),
          ),
          child: const FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.send_rounded, color: Colors.white, size: 16),
                SizedBox(width: 6),
                Text(
                  'Send via Casbox',
                  maxLines: 1,
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Labeled icon button used in footers
  Widget _labeledIconBtn({
    required IconData icon,
    required String label,
    required VoidCallback fn,
    required bool isDark,
    Color? color,
  }) {
    final clr = color ?? (isDark ? Colors.white60 : Colors.grey.shade700);
    return Tooltip(
      message: label,
      child: InkWell(
        onTap: fn,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 20, color: clr),
              const SizedBox(height: 2),
              Text(
                label,
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  color: clr,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// More popup → Signature + Templates
  Widget _labeledMoreMenu(bool isDark) {
    final clr = isDark ? Colors.white60 : Colors.grey.shade700;
    return PopupMenuButton<String>(
      tooltip: 'More options',
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      onSelected: (v) {
        if (v == 'signature') {
          if (_tab.index == 1) {
            _toggleSignaturesPopover();
          } else {
            _loadDefaultSignature(userTriggered: true);
          }
        }
        if (v == 'templates') _toggleTemplatesPopover();
      },
      itemBuilder: (_) => const [
        PopupMenuItem(
          value: 'signature',
          child: ListTile(
            leading: Icon(Icons.draw_outlined, size: 18),
            title: Text('Signature'),
            dense: true,
          ),
        ),
        PopupMenuItem(
          value: 'templates',
          child: ListTile(
            leading: Icon(Icons.content_paste_rounded, size: 18),
            title: Text('Templates'),
            dense: true,
          ),
        ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.more_horiz_rounded, size: 20, color: clr),
            const SizedBox(height: 2),
            Text(
              'More',
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w600,
                color: clr,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ────────────────────────────────────────────────────────────
  // DIALOGS
  // ────────────────────────────────────────────────────────────
  void _showAttachSheet() {
    final isDark = ref.read(appUiProvider).isDarkMode;
    final targetList = _tab.index == 0 ? _emailFiles : _casboxFiles;
    showModalBottomSheet(
      context: context,
      backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Attach File',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: isDark ? Colors.white : BNXColors.lightTextPrimary,
                ),
              ),
              const SizedBox(height: 8),
              ListTile(
                leading: const Icon(
                  Icons.upload_file_rounded,
                  color: Color(0xFF195BAC),
                ),
                title: const Text('Choose from device'),
                onTap: () async {
                  Navigator.pop(context);
                  try {
                    final r = await FilePicker.platform.pickFiles(
                      allowMultiple: true,
                    );
                    if (r != null && r.files.isNotEmpty) {
                      setState(() {
                        for (final f in r.files) {
                          if (f.path == null) continue;
                          targetList.add(
                            AttachmentModel(
                              fileName: f.name,
                              fileType: f.extension ?? 'bin',
                              fileSize: f.size >= 1 << 20
                                  ? '${(f.size / (1 << 20)).toStringAsFixed(1)} MB'
                                  : f.size >= 1 << 10
                                  ? '${(f.size / (1 << 10)).toStringAsFixed(0)} KB'
                                  : '${f.size} B',
                              filePath: f.path,
                            ),
                          );
                        }
                      });
                    }
                  } catch (e) {
                    _snack('Failed: $e');
                  }
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showScheduleDialog() {
    if (_toValue.isEmpty) {
      _snack('Please add a recipient before scheduling.');
      return;
    }
    showDialog(
      context: context,
      builder: (_) => _ScheduleSendDialog(
        onScheduled: (scheduledDateTime, labelText) async {
          if (scheduledDateTime.isBefore(DateTime.now())) {
            _snack('Scheduled time must be in the future.');
            return;
          }
          try {
            await ref
                .read(emailProvider.notifier)
                .composeEmail(
                  to: _toValue,
                  subject: _subCtrl.text,
                  body: _bodyCtrl.formats.isNotEmpty
                      ? _bodyCtrl.toHtml()
                      : _bodyCtrl.text,
                  isHtml: _bodyCtrl.formats.isNotEmpty,
                  cc: _ccValue.isNotEmpty ? _ccValue : null,
                  bcc: _bccValue.isNotEmpty ? _bccValue : null,
                  isDraft: false,
                  scheduledAt: scheduledDateTime,
                  attachments: List.from(_emailFiles),
                );
            _dismiss(msg: 'Email scheduled for $labelText ✓');
          } catch (e) {
            _snack('Failed to schedule email: $e');
          }
        },
      ),
    );
  }

  void _toggleLinkPopover() {
    setState(() {
      if (_activeToolPopover == 'link') {
        _activeToolPopover = null;
        _savedLinkSelection = null;
      } else {
        final ctrl = _activeBodyCtrl as RichTextEditingController;
        final sel = ctrl.selection;
        _savedLinkSelection = (sel.isValid && sel.start >= 0) ? sel : null;
        final existingUrl = (sel.isValid && sel.start >= 0)
            ? ctrl.linkUrlAt(sel.start, sel.end)
            : null;
        _linkUrlCtrl.text = existingUrl ?? '';
        _linkUrlCtrl.selection = TextSelection.collapsed(
          offset: _linkUrlCtrl.text.length,
        );
        _activeToolPopover = 'link';
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _linkFocus.requestFocus();
        });
      }
    });
  }

  void _commitLink() {
    final rawUrl = _linkUrlCtrl.text.trim();
    final ctrl = _activeBodyCtrl as RichTextEditingController;
    final sel = _savedLinkSelection ?? ctrl.selection;
    final hasSelection =
        sel.isValid &&
        sel.start >= 0 &&
        sel.end <= ctrl.text.length &&
        sel.start < sel.end;

    if (hasSelection) {
      // Turn the selected characters themselves into a hyperlink (or remove
      // the link if the input was cleared). Never print the URL separately.
      ctrl.setLink(sel.start, sel.end, rawUrl);
      final collapsed = TextSelection.collapsed(offset: sel.end);
      ctrl.selection = collapsed;
      _suppressedLinkSelection = collapsed;
    } else if (rawUrl.isNotEmpty) {
      final normalized = RichTextEditingController.normalizeLinkUrl(rawUrl);
      if (normalized.isNotEmpty) {
        final pos = (sel.isValid && sel.start >= 0 && sel.start <= ctrl.text.length)
            ? sel.start
            : ctrl.text.length;
        final newText = ctrl.text.replaceRange(pos, pos, normalized);
        final collapsed = TextSelection.collapsed(
          offset: pos + normalized.length,
        );
        ctrl.value = TextEditingValue(
          text: newText,
          selection: collapsed,
        );
        ctrl.setLink(pos, pos + normalized.length, normalized);
        _suppressedLinkSelection = collapsed;
      }
    }

    if (_tab.index == 0) {
      ref.read(appUiProvider.notifier).updateComposeDraft(
        body: ctrl.formats.isNotEmpty ? ctrl.toHtml() : ctrl.text,
      );
    }
    setState(() {
      _activeToolPopover = null;
      _savedLinkSelection = null;
      _linkUrlCtrl.clear();
    });
    _activeBodyFocusNode.requestFocus();
  }

  Future<void> _toggleTemplatesPopover() async {
    final opening = _activeToolPopover != 'templates';
    setState(() {
      _activeToolPopover = opening ? 'templates' : null;
    });
    if (opening && !_loadingTemplates) {
      _loadingTemplates = true;
      try {
        final email = ref.read(activeAccountProvider).email;
        final fetched = await TemplateRepository.getTemplates(email);
        if (mounted && ref.read(activeAccountProvider).email == email) {
          setState(() {
            _customTemplates = fetched
                .map(
                  (t) => BNXTemplate(
                    id: t.id,
                    title: t.title,
                    category: t.category,
                    type: 'CUSTOM',
                    subject: t.subject,
                    body: t.body,
                  ),
                )
                .toList();
          });
        }
      } catch (e) {
        debugPrint('Templates load error: $e');
      } finally {
        _loadingTemplates = false;
      }
    }
  }

  Future<void> _toggleSignaturesPopover() async {
    final opening = _activeToolPopover != 'signatures';
    setState(() {
      _activeToolPopover = opening ? 'signatures' : null;
    });
    if (opening &&
        ref.read(settingsProvider).signatures.isEmpty &&
        !_loadingSignatures) {
      setState(() => _loadingSignatures = true);
      try {
        final account = ref.read(activeAccountProvider).email;
        final sigs = await SettingsRepository.getSignatures();
        if (mounted && ref.read(activeAccountProvider).email == account) {
          setState(() {
            _fetchedSignatures = sigs;
            _signatureAccount = account;
          });
        }
      } catch (_) {
      } finally {
        if (mounted) setState(() => _loadingSignatures = false);
      }
    }
  }

  void _selectSignature(SignatureModel sig) {
    String cleaned = _cleanHtml(sig.content);
    if (cleaned.isEmpty && sig.name.isNotEmpty) {
      cleaned = sig.name;
    }
    setState(() {
      _setSignature((cleaned, sig.content));
      _activeToolPopover = null;
    });
  }

  Widget _buildTemplatesPopover({
    required bool isDark,
    required double maxW,
    required double maxH,
    required double bottomOffset,
  }) {
    final allTemplates = [..._customTemplates, ...BNXTemplate.defaultTemplates];
    final cardWidth = (maxW - 24).clamp(180.0, 248.0).toDouble();
    final cardMaxH = (maxH - bottomOffset - 16).clamp(140.0, 236.0).toDouble();

    return Positioned(
      right: 12,
      bottom: bottomOffset,
      child: TapRegion(
        groupId: _toolPopoverTapGroupId,
        onTapOutside: (_) {
          if (_activeToolPopover == 'templates') {
            setState(() => _activeToolPopover = null);
          }
        },
        child: Material(
          color: isDark ? const Color(0xFF1E293B) : Colors.white,
          elevation: 10,
          shadowColor: Colors.black.withValues(alpha: isDark ? 0.45 : 0.16),
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: Container(
            width: cardWidth,
            constraints: BoxConstraints(maxHeight: cardMaxH),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF1E293B) : Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 10, 8),
                  child: Row(
                    children: [
                      Text(
                        'TEMPLATES',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.6,
                          color: isDark
                              ? Colors.white60
                              : const Color(0xFF64748B),
                        ),
                      ),
                      const Spacer(),
                      InkWell(
                        onTap: () => setState(() => _activeToolPopover = null),
                        borderRadius: BorderRadius.circular(8),
                        child: Padding(
                          padding: const EdgeInsets.all(2),
                          child: Icon(
                            Icons.close_rounded,
                            size: 15,
                            color: isDark
                                ? Colors.white54
                                : const Color(0xFF64748B),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Divider(
                  height: 1,
                  color: isDark ? Colors.white10 : const Color(0xFFF1F5F9),
                ),
                Flexible(
                  child: ListView.builder(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 6,
                    ),
                    shrinkWrap: true,
                    itemCount: allTemplates.length,
                    itemBuilder: (context, index) {
                      final t = allTemplates[index];
                      final preview = t.subject.isNotEmpty
                          ? t.subject
                          : t.body.replaceAll('\n', ' ');
                      return InkWell(
                        borderRadius: BorderRadius.circular(8),
                        hoverColor: isDark
                            ? Colors.white.withValues(alpha: 0.08)
                            : const Color(0xFFF1F5F9),
                        onTap: () {
                          _applyTemplate(t);
                          setState(() => _activeToolPopover = null);
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 8,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                t.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: isDark
                                      ? Colors.white
                                      : const Color(0xFF0F172A),
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                preview,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: isDark
                                      ? Colors.white54
                                      : const Color(0xFF64748B),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSignaturesPopover({
    required bool isDark,
    required double maxW,
    required double maxH,
    required double bottomOffset,
  }) {
    final settingsSignatures = ref.watch(settingsProvider).signatures;
    final account = ref.watch(activeAccountProvider).email;
    final signatures = settingsSignatures.isNotEmpty
        ? settingsSignatures
        : _signatureAccount == account
        ? _fetchedSignatures
        : const <SignatureModel>[];
    final cardWidth = (maxW - 24).clamp(180.0, 236.0).toDouble();
    final cardMaxH = (maxH - bottomOffset - 16).clamp(100.0, 220.0).toDouble();

    return Positioned(
      right: maxW >= 420 ? 32 : 12,
      bottom: bottomOffset,
      child: TapRegion(
        groupId: _toolPopoverTapGroupId,
        onTapOutside: (_) {
          if (_activeToolPopover == 'signatures') {
            setState(() => _activeToolPopover = null);
          }
        },
        child: Material(
          color: isDark ? const Color(0xFF1E293B) : Colors.white,
          elevation: 10,
          shadowColor: Colors.black.withValues(alpha: isDark ? 0.45 : 0.16),
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: Container(
            width: cardWidth,
            constraints: BoxConstraints(maxHeight: cardMaxH),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF1E293B) : Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 10, 8),
                  child: Row(
                    children: [
                      Text(
                        'SIGNATURES',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.6,
                          color: isDark
                              ? Colors.white60
                              : const Color(0xFF64748B),
                        ),
                      ),
                      const Spacer(),
                      InkWell(
                        onTap: () => setState(() => _activeToolPopover = null),
                        borderRadius: BorderRadius.circular(8),
                        child: Padding(
                          padding: const EdgeInsets.all(2),
                          child: Icon(
                            Icons.close_rounded,
                            size: 15,
                            color: isDark
                                ? Colors.white54
                                : const Color(0xFF64748B),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Divider(
                  height: 1,
                  color: isDark ? Colors.white10 : const Color(0xFFF1F5F9),
                ),
                if (signatures.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 18,
                    ),
                    child: Center(
                      child: Text(
                        _loadingSignatures
                            ? 'Loading signatures...'
                            : 'No signatures configured',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: isDark
                              ? Colors.white54
                              : const Color(0xFF94A3B8),
                        ),
                      ),
                    ),
                  )
                else
                  Flexible(
                    child: ListView(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 6,
                      ),
                      shrinkWrap: true,
                      children: [
                        for (final sig in signatures)
                          InkWell(
                            borderRadius: BorderRadius.circular(8),
                            hoverColor: isDark
                                ? Colors.white.withValues(alpha: 0.08)
                                : const Color(0xFFF1F5F9),
                            onTap: () => _selectSignature(sig),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 8,
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Row(
                                          children: [
                                            Flexible(
                                              child: Text(
                                                sig.name,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 12.5,
                                                  fontWeight: FontWeight.w700,
                                                  color: isDark
                                                      ? Colors.white
                                                      : const Color(0xFF0F172A),
                                                ),
                                              ),
                                            ),
                                            if (sig.isDefault) ...[
                                              const SizedBox(width: 6),
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 6,
                                                      vertical: 1.5,
                                                    ),
                                                decoration: BoxDecoration(
                                                  color: const Color(
                                                    0xFF2563EB,
                                                  ).withValues(alpha: 0.12),
                                                  borderRadius:
                                                      BorderRadius.circular(6),
                                                ),
                                                child: const Text(
                                                  'Default',
                                                  style: TextStyle(
                                                    fontSize: 9.5,
                                                    fontWeight: FontWeight.w600,
                                                    color: Color(0xFF2563EB),
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                        if (_cleanHtml(sig.content).isNotEmpty)
                                          Padding(
                                            padding: const EdgeInsets.only(
                                              top: 2,
                                            ),
                                            child: Text(
                                              _cleanHtml(
                                                sig.content,
                                              ).replaceAll('\n', ' '),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 11,
                                                color: isDark
                                                    ? Colors.white54
                                                    : const Color(0xFF64748B),
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                  if (_sig == _cleanHtml(sig.content))
                                    const Icon(
                                      Icons.check_rounded,
                                      size: 15,
                                      color: Color(0xFF2563EB),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        if (_sig != null && _sig!.trim().isNotEmpty) ...[
                          Divider(
                            height: 8,
                            color: isDark
                                ? Colors.white10
                                : const Color(0xFFF1F5F9),
                          ),
                          InkWell(
                            borderRadius: BorderRadius.circular(8),
                            onTap: () => setState(() {
                              _setSignature(null);
                              _activeToolPopover = null;
                            }),
                            child: const Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 7,
                              ),
                              child: Text(
                                'Remove signature',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFFEF4444),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  ({int start, int end, String url})? _activeLinkAtCursor() {
    final ctrl = _activeBodyCtrl as RichTextEditingController;
    final sel = ctrl.selection;
    if (!sel.isValid || sel.start < 0) return null;
    if (_suppressedLinkSelection != null) {
      if (sel == _suppressedLinkSelection) return null;
      _suppressedLinkSelection = null;
    }
    return ctrl.linkAt(sel.start, sel.end);
  }

  void _editExistingLink(({int start, int end, String url}) link) {
    setState(() {
      _savedLinkSelection = TextSelection(
        baseOffset: link.start,
        extentOffset: link.end,
      );
      _linkUrlCtrl.text = link.url;
      _linkUrlCtrl.selection = TextSelection.collapsed(
        offset: _linkUrlCtrl.text.length,
      );
      _activeToolPopover = 'link';
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _linkFocus.requestFocus();
    });
  }

  void _removeExistingLink(({int start, int end, String url}) link) {
    final ctrl = _activeBodyCtrl as RichTextEditingController;
    ctrl.setLink(link.start, link.end, '');
    if (_tab.index == 0) {
      ref.read(appUiProvider.notifier).updateComposeDraft(
        body: ctrl.formats.isNotEmpty ? ctrl.toHtml() : ctrl.text,
      );
    }
    setState(() {});
  }

  Widget _buildLinkPreviewPopover({
    required bool isDark,
    required double maxW,
    required ({int start, int end, String url}) link,
    required double bottomOffset,
  }) {
    final cardWidth = (maxW - 24).clamp(240.0, 360.0);
    return Positioned(
      right: 12,
      bottom: bottomOffset,
      child: TapRegion(
        groupId: _toolPopoverTapGroupId,
        child: Material(
          color: isDark ? const Color(0xFF1E293B) : Colors.white,
          elevation: 10,
          shadowColor: Colors.black.withValues(alpha: isDark ? 0.45 : 0.16),
          borderRadius: BorderRadius.circular(10),
          clipBehavior: Clip.antiAlias,
          child: Container(
            width: cardWidth,
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF1E293B) : Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
              ),
            ),
            child: _LinkPreviewBar(
              isDark: isDark,
              url: link.url,
              onEdit: () => _editExistingLink(link),
              onRemove: () => _removeExistingLink(link),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLinkPopover({
    required bool isDark,
    required double maxW,
    required double bottomOffset,
  }) {
    final cardWidth = (maxW - 24).clamp(220.0, 320.0).toDouble();
    return Positioned(
      right: 12,
      bottom: bottomOffset,
      child: TapRegion(
        groupId: _toolPopoverTapGroupId,
        onTapOutside: (_) {
          if (_activeToolPopover == 'link') {
            setState(() => _activeToolPopover = null);
          }
        },
        child: Material(
          color: isDark ? const Color(0xFF1E293B) : Colors.white,
          elevation: 10,
          shadowColor: Colors.black.withValues(alpha: isDark ? 0.45 : 0.16),
          borderRadius: BorderRadius.circular(10),
          clipBehavior: Clip.antiAlias,
          child: Container(
            width: cardWidth,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF1E293B) : Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
              ),
            ),
            child: Row(
              children: [
                Text(
                  'Enter link:',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: isDark ? Colors.white70 : const Color(0xFF334155),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _linkUrlCtrl,
                    focusNode: _linkFocus,
                    onSubmitted: (_) => _commitLink(),
                    style: TextStyle(
                      fontSize: 12,
                      color: isDark ? Colors.white : const Color(0xFF0F172A),
                    ),
                    decoration: InputDecoration(
                      hintText: 'https://...',
                      hintStyle: TextStyle(
                        fontSize: 12,
                        color: isDark
                            ? Colors.white38
                            : const Color(0xFF94A3B8),
                      ),
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 6,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(6),
                        borderSide: BorderSide(
                          color: isDark
                              ? Colors.white24
                              : const Color(0xFFCBD5E1),
                        ),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(6),
                        borderSide: BorderSide(
                          color: isDark
                              ? Colors.white24
                              : const Color(0xFFCBD5E1),
                        ),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(6),
                        borderSide: const BorderSide(
                          color: Color(0xFF3B82F6),
                          width: 1.4,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                InkWell(
                  onTap: _commitLink,
                  borderRadius: BorderRadius.circular(6),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                    child: Text(
                      'Save',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF2563EB),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _applyTemplate(BNXTemplate template) {
    final bool isCasbox = _tab.index == 1;
    if (isCasbox) {
      _cbSubCtrl.text = template.subject;
      _cbBodyCtrl.loadFromTextOrHtml(template.body);
      ref
          .read(appUiProvider.notifier)
          .updateComposeDraft(
            to: _cbToValue.isNotEmpty ? _cbToValue : null,
            subject: template.subject,
            body: template.body,
          );
    } else {
      _subCtrl.text = template.subject;
      _bodyCtrl.formats.clear();
      _bodyCtrl.text = template.body;
      ref
          .read(appUiProvider.notifier)
          .updateComposeDraft(
            to: _toValue.isNotEmpty ? _toValue : null,
            subject: template.subject,
            body: template.body,
          );
    }
  }

  TextEditingController get _activeBodyCtrl =>
      _tab.index == 0 ? _bodyCtrl : _cbBodyCtrl;

  /// Applies or removes a format type ('bold','italic','underline','strike')
  /// on the currently selected text.  Text content is NEVER modified;
  /// only the format-range metadata inside the controller changes.
  bool _isFormatActive(String formatType) {
    final ctrl = _activeBodyCtrl as RichTextEditingController;
    final sel = (ctrl.selection.isValid && !ctrl.selection.isCollapsed)
        ? ctrl.selection
        : _savedSelection;
    if (sel != null &&
        sel.isValid &&
        !sel.isCollapsed &&
        sel.end <= ctrl.text.length) {
      return ctrl.isRangeFormatted(sel.start, sel.end, formatType);
    }
    if (formatType == 'quote' && ctrl.selection.isValid) {
      return ctrl.activeTypingFormats.contains('quote') ||
          ctrl.isPosInQuote(ctrl.selection.baseOffset);
    }
    return ctrl.activeTypingFormats.contains(formatType);
  }

  void _applyTextSize(String sizeLabel) {
    final ctrl = _activeBodyCtrl as RichTextEditingController;
    final text = ctrl.text;

    TextSelection? sel;
    if (ctrl.selection.isValid && !ctrl.selection.isCollapsed) {
      sel = ctrl.selection;
    } else if (_savedSelection != null &&
        _savedSelection!.isValid &&
        !_savedSelection!.isCollapsed &&
        _savedSelection!.end <= text.length) {
      sel = _savedSelection;
    }

    setState(() {
      _fmt.style = sizeLabel;
      ctrl.activeTextSize = sizeLabel;
    });

    if (sel != null) {
      final start = sel.start;
      final end = sel.end;
      ctrl.removeFormat(start, end, 'size_small');
      ctrl.removeFormat(start, end, 'size_big');
      if (sizeLabel == 'Small') {
        ctrl.addFormat(start, end, 'size_small');
      } else if (sizeLabel == 'Big') {
        ctrl.addFormat(start, end, 'size_big');
      }
      _activeBodyFocusNode.requestFocus();
      ctrl.selection = TextSelection(baseOffset: start, extentOffset: end);
    } else {
      _activeBodyFocusNode.requestFocus();
    }
  }

  void _applyFormat(String formatType) {
    final ctrl = _activeBodyCtrl as RichTextEditingController;
    final text = ctrl.text;

    // Determine selection (live first, then saved fallback)
    TextSelection? sel;
    if (ctrl.selection.isValid && !ctrl.selection.isCollapsed) {
      sel = ctrl.selection;
    } else if (_savedSelection != null &&
        _savedSelection!.isValid &&
        !_savedSelection!.isCollapsed &&
        _savedSelection!.end <= text.length) {
      sel = _savedSelection!;
    }

    if (sel == null) {
      // Collapsed cursor: toggle typing format so subsequent typing gets formatted
      setState(() {
        if (ctrl.activeTypingFormats.contains(formatType)) {
          ctrl.activeTypingFormats.remove(formatType);
        } else {
          ctrl.activeTypingFormats.add(formatType);
        }
      });
      _activeBodyFocusNode.requestFocus();
      return;
    }

    final start = sel.start;
    final end = sel.end;

    // Toggle: already formatted → remove, otherwise → add
    setState(() {
      if (ctrl.isRangeFormatted(start, end, formatType)) {
        ctrl.removeFormat(start, end, formatType);
      } else {
        ctrl.addFormat(start, end, formatType);
      }
    });

    _savedSelection = sel;
    _activeBodyFocusNode.requestFocus();
    // Restore the selection so the user can apply more formats
    ctrl.selection = TextSelection(baseOffset: start, extentOffset: end);
  }

  void _modifyLines(String Function(int index, String line) modifier) {
    final ctrl = _activeBodyCtrl;
    final text = ctrl.text;
    final selection = ctrl.selection;

    int start = selection.isValid && selection.start >= 0
        ? selection.start
        : text.length;
    int end = selection.isValid && selection.end >= 0
        ? selection.end
        : text.length;

    // Find line boundaries
    int lineStart = start;
    while (lineStart > 0 && text[lineStart - 1] != '\n') {
      lineStart--;
    }

    int lineEnd = end;
    while (lineEnd < text.length && text[lineEnd] != '\n') {
      lineEnd++;
    }

    final selectedLinesText = text.substring(lineStart, lineEnd);
    final lines = selectedLinesText.split('\n');

    final newLines = <String>[];
    for (int i = 0; i < lines.length; i++) {
      newLines.add(modifier(i, lines[i]));
    }

    final replaced = newLines.join('\n');
    final newText = text.replaceRange(lineStart, lineEnd, replaced);

    ctrl.value = ctrl.value.copyWith(
      text: newText,
      selection: TextSelection(
        baseOffset: lineStart,
        extentOffset: lineStart + replaced.length,
      ),
    );
  }

  void _toggleQuote() {
    final ctrl = _activeBodyCtrl as RichTextEditingController;
    final text = ctrl.text;

    TextSelection? sel;
    if (ctrl.selection.isValid && !ctrl.selection.isCollapsed) {
      sel = ctrl.selection;
    } else if (_savedSelection != null &&
        _savedSelection!.isValid &&
        !_savedSelection!.isCollapsed &&
        _savedSelection!.end <= text.length) {
      sel = _savedSelection;
    }

    if (sel != null) {
      final start = sel.start;
      final end = sel.end;
      final selectedText = text.substring(start, end);
      final bool isWrappedAscii = selectedText.length >= 2 &&
          selectedText.startsWith('"') &&
          selectedText.endsWith('"');
      final bool isWrappedCurly = selectedText.length >= 2 &&
          selectedText.startsWith('“') &&
          selectedText.endsWith('”');

      final String replacement;
      if (isWrappedAscii || isWrappedCurly) {
        replacement = selectedText.substring(1, selectedText.length - 1);
      } else {
        replacement = '"$selectedText"';
      }

      final newText = text.replaceRange(start, end, replacement);
      ctrl.value = ctrl.value.copyWith(
        text: newText,
        selection: TextSelection.collapsed(offset: start + replacement.length),
      );
      _savedSelection = null;
      _activeBodyFocusNode.requestFocus();
      return;
    }

    final int pos = ctrl.selection.isValid
        ? ctrl.selection.baseOffset.clamp(0, text.length)
        : text.length;
    final newText = text.replaceRange(pos, pos, '""');
    ctrl.value = ctrl.value.copyWith(
      text: newText,
      selection: TextSelection.collapsed(offset: pos + 1),
    );
    _savedSelection = null;
    _activeBodyFocusNode.requestFocus();
  }

  void _toggleNumbered() {
    _modifyLines((i, line) {
      final numberedRe = RegExp(r'^\d+\.\s');
      if (numberedRe.hasMatch(line)) {
        return line.replaceFirst(numberedRe, '');
      }
      return '${i + 1}. $line';
    });
  }

  void _toggleBullet() {
    _modifyLines((i, line) {
      if (line.startsWith('• ')) {
        return line.substring(2);
      }
      return '• $line';
    });
  }

  void _indentIncrease() {
    _modifyLines((i, line) => '    $line');
  }

  void _indentDecrease() {
    _modifyLines((i, line) {
      if (line.startsWith('    ')) return line.substring(4);
      if (line.startsWith('   ')) return line.substring(3);
      if (line.startsWith('  ')) return line.substring(2);
      if (line.startsWith(' ')) return line.substring(1);
      return line;
    });
  }
}

class _ScheduleSendDialog extends StatefulWidget {
  final Function(DateTime scheduledDateTime, String label) onScheduled;

  const _ScheduleSendDialog({required this.onScheduled});

  @override
  State<_ScheduleSendDialog> createState() => _ScheduleSendDialogState();
}

class _ScheduleSendDialogState extends State<_ScheduleSendDialog> {
  bool _showCustomPicker = false;
  late TextEditingController _dateTimeController;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    final defaultTime = now.add(const Duration(hours: 1));
    _dateTimeController = TextEditingController(
      text: _formatDateTime(defaultTime),
    );
  }

  @override
  void dispose() {
    _dateTimeController.dispose();
    super.dispose();
  }

  String _formatDateTime(DateTime dt) {
    final day = dt.day.toString().padLeft(2, '0');
    final month = dt.month.toString().padLeft(2, '0');
    final year = dt.year;
    final hour = dt.hour.toString().padLeft(2, '0');
    final minute = dt.minute.toString().padLeft(2, '0');
    return '$day-$month-$year $hour:$minute';
  }

  DateTime? _parseDateTime(String text) {
    try {
      final parts = text.trim().split(' ');
      if (parts.length != 2) return null;

      final dateParts = parts[0].split('-');
      final timeParts = parts[1].split(':');
      if (dateParts.length != 3 || timeParts.length != 2) return null;

      int day, month, year;
      if (dateParts[0].length == 4) {
        year = int.parse(dateParts[0]);
        month = int.parse(dateParts[1]);
        day = int.parse(dateParts[2]);
      } else {
        day = int.parse(dateParts[0]);
        month = int.parse(dateParts[1]);
        year = int.parse(dateParts[2]);
      }

      int hour = int.parse(timeParts[0]);
      int minute = int.parse(timeParts[1]);

      return DateTime(year, month, day, hour, minute);
    } catch (_) {
      return null;
    }
  }

  Future<void> _pickDateTime() async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: now,
      firstDate: now,
      lastDate: DateTime(now.year + 5),
    );
    if (date == null) return;

    if (!mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(now.add(const Duration(hours: 1))),
    );
    if (time == null) return;

    final selected = DateTime(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
    );
    setState(() {
      _dateTimeController.text = _formatDateTime(selected);
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
      elevation: 8,
      child: Container(
        width: 320,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header Row: Schedule send + Close (x)
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Schedule send',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded, size: 18),
                  onPressed: () => Navigator.pop(context),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  splashRadius: 18,
                  color: isDark ? Colors.white60 : Colors.grey.shade500,
                ),
              ],
            ),
            const SizedBox(height: 18),

            if (!_showCustomPicker) ...[
              // Presets View (Screenshot 1)
              _buildPresetRow(
                title: 'Later today',
                timeText: 'Thu, 6:00 PM',
                onTap: () {
                  final now = DateTime.now();
                  final scheduled = DateTime(
                    now.year,
                    now.month,
                    now.day,
                    18,
                    0,
                  );
                  widget.onScheduled(scheduled, 'Later today (6:00 PM)');
                  Navigator.pop(context);
                },
                isDark: isDark,
              ),
              const SizedBox(height: 14),
              _buildPresetRow(
                title: 'Tomorrow morning',
                timeText: 'Fri, 8:00 AM',
                onTap: () {
                  final tomorrow = DateTime.now().add(const Duration(days: 1));
                  final scheduled = DateTime(
                    tomorrow.year,
                    tomorrow.month,
                    tomorrow.day,
                    8,
                    0,
                  );
                  widget.onScheduled(scheduled, 'Tomorrow morning (8:00 AM)');
                  Navigator.pop(context);
                },
                isDark: isDark,
              ),
              const SizedBox(height: 14),
              _buildPresetRow(
                title: 'Monday morning',
                timeText: 'Mon, 8:00 AM',
                onTap: () {
                  final now = DateTime.now();
                  int daysUntilMonday = (DateTime.monday - now.weekday + 7) % 7;
                  if (daysUntilMonday == 0) daysUntilMonday = 7;
                  final nextMon = now.add(Duration(days: daysUntilMonday));
                  final scheduled = DateTime(
                    nextMon.year,
                    nextMon.month,
                    nextMon.day,
                    8,
                    0,
                  );
                  widget.onScheduled(scheduled, 'Monday morning (8:00 AM)');
                  Navigator.pop(context);
                },
                isDark: isDark,
              ),
              const SizedBox(height: 22),
              InkWell(
                onTap: () => setState(() => _showCustomPicker = true),
                borderRadius: BorderRadius.circular(8),
                child: const Padding(
                  padding: EdgeInsets.symmetric(vertical: 4.0, horizontal: 2.0),
                  child: Text(
                    'Select date & time',
                    style: TextStyle(
                      color: Color(0xFF195BAC),
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                    ),
                  ),
                ),
              ),
            ] else ...[
              // Custom Date & Time View (Screenshots 2 & 3)
              Text(
                'Select Date & Time',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: isDark ? Colors.white70 : Colors.grey.shade700,
                ),
              ),
              const SizedBox(height: 10),
              Container(
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF0F172A)
                      : const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: isDark ? Colors.white24 : Colors.grey.shade300,
                  ),
                ),
                child: TextField(
                  controller: _dateTimeController,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                  decoration: InputDecoration(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    border: InputBorder.none,
                    hintText: 'DD-MM-YYYY HH:mm',
                    hintStyle: TextStyle(
                      color: isDark ? Colors.white38 : Colors.grey.shade400,
                      fontSize: 13,
                    ),
                    suffixIcon: IconButton(
                      icon: const Icon(
                        Icons.calendar_today_rounded,
                        size: 18,
                        color: Color(0xFF195BAC),
                      ),
                      onPressed: _pickDateTime,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  TextButton(
                    onPressed: () => setState(() => _showCustomPicker = false),
                    child: Text(
                      'Back',
                      style: TextStyle(
                        color: isDark ? Colors.white70 : Colors.grey.shade700,
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                  ),
                  ElevatedButton(
                    onPressed: () {
                      final dt = _parseDateTime(_dateTimeController.text);
                      if (dt == null) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Invalid format. Use DD-MM-YYYY HH:mm',
                            ),
                          ),
                        );
                        return;
                      }
                      if (dt.isBefore(DateTime.now())) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Scheduled date & time must be in the future.',
                            ),
                          ),
                        );
                        return;
                      }
                      widget.onScheduled(dt, _dateTimeController.text);
                      Navigator.pop(context);
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF195BAC),
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 22,
                        vertical: 10,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                      ),
                    ),
                    child: const Text(
                      'Schedule',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildPresetRow({
    required String title,
    required String timeText,
    required VoidCallback onTap,
    required bool isDark,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4.0, horizontal: 2.0),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              title,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.bold,
                color: isDark ? Colors.white : Colors.black87,
              ),
            ),
            Text(
              timeText,
              style: TextStyle(
                fontSize: 12,
                color: isDark ? Colors.white38 : Colors.grey.shade500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TemplatesPickerDialog extends ConsumerStatefulWidget {
  final bool isDark;
  final ValueChanged<BNXTemplate> onSelectTemplate;
  final VoidCallback onManageTemplates;

  const _TemplatesPickerDialog({
    required this.isDark,
    required this.onSelectTemplate,
    required this.onManageTemplates,
  });

  @override
  ConsumerState<_TemplatesPickerDialog> createState() =>
      _TemplatesPickerDialogState();
}

class _TemplatesPickerDialogState
    extends ConsumerState<_TemplatesPickerDialog> {
  String _selectedCategory = 'All';
  String _searchQuery = '';
  List<BNXTemplate> _customTemplates = [];
  final _searchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _fetchCustomTemplates();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _fetchCustomTemplates() async {
    try {
      final email = ref.read(activeAccountProvider).email;
      final fetched = await TemplateRepository.getTemplates(email);
      if (mounted) {
        setState(() {
          _customTemplates = fetched
              .map(
                (t) => BNXTemplate(
                  id: t.id,
                  title: t.title,
                  category: t.category,
                  type: 'CUSTOM',
                  subject: t.subject,
                  body: t.body,
                ),
              )
              .toList();
        });
      }
    } catch (e) {
      debugPrint('Templates load error: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = widget.isDark;
    final allTemplates = [..._customTemplates, ...BNXTemplate.defaultTemplates];

    final categories = <String>[
      'All',
      'Business',
      'Out of Office',
      'Personal',
      'General',
    ];
    for (final t in allTemplates) {
      if (!categories.contains(t.category) && t.category.isNotEmpty) {
        categories.add(t.category);
      }
    }

    final query = _searchQuery.trim().toLowerCase();
    final filtered = allTemplates.where((t) {
      final matchesCategory =
          _selectedCategory == 'All' ||
          t.category.toLowerCase() == _selectedCategory.toLowerCase();
      final matchesQuery =
          query.isEmpty ||
          t.title.toLowerCase().contains(query) ||
          t.subject.toLowerCase().contains(query) ||
          t.body.toLowerCase().contains(query) ||
          t.category.toLowerCase().contains(query);
      return matchesCategory && matchesQuery;
    }).toList();

    final size = MediaQuery.of(context).size;
    final isMobile = size.width < 600;
    final bg = isDark ? const Color(0xFF131D31) : Colors.white;
    final borderClr = isDark ? Colors.white12 : Colors.grey.shade200;

    return Dialog(
      backgroundColor: bg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      insetPadding: EdgeInsets.symmetric(
        horizontal: isMobile ? 12 : 32,
        vertical: isMobile ? 24 : 32,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 620,
          maxHeight: isMobile ? size.height * 0.88 : 680,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // ── Top header bar ──
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: const Color(0xFF195BAC).withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.content_paste_rounded,
                      color: Color(0xFF195BAC),
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Email Templates',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: isDark
                                ? Colors.white
                                : const Color(0xFF0F172A),
                          ),
                        ),
                        Text(
                          'Insert pre-written subject and message into your draft',
                          style: TextStyle(
                            fontSize: 11,
                            color: isDark
                                ? Colors.white54
                                : Colors.grey.shade600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () {
                      Navigator.pop(context);
                      widget.onManageTemplates();
                    },
                    icon: const Icon(Icons.open_in_new_rounded, size: 14),
                    label: const Text('Manage', style: TextStyle(fontSize: 12)),
                    style: TextButton.styleFrom(
                      foregroundColor: const Color(0xFF195BAC),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: Icon(
                      Icons.close_rounded,
                      size: 20,
                      color: isDark ? Colors.white60 : Colors.grey.shade600,
                    ),
                    tooltip: 'Close',
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: borderClr),

            // ── Search field ──
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
              child: TextField(
                controller: _searchCtrl,
                onChanged: (v) => setState(() => _searchQuery = v),
                style: TextStyle(
                  fontSize: 13,
                  color: isDark ? Colors.white : Colors.black87,
                ),
                decoration: InputDecoration(
                  hintText: 'Search templates by title, subject or content...',
                  hintStyle: TextStyle(
                    fontSize: 12,
                    color: isDark ? Colors.white38 : Colors.grey.shade500,
                  ),
                  prefixIcon: Icon(
                    Icons.search_rounded,
                    size: 18,
                    color: isDark ? Colors.white54 : Colors.grey.shade500,
                  ),
                  suffixIcon: _searchQuery.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear_rounded, size: 16),
                          onPressed: () {
                            _searchCtrl.clear();
                            setState(() => _searchQuery = '');
                          },
                        )
                      : null,
                  filled: true,
                  fillColor: isDark
                      ? const Color(0xFF1B273F)
                      : const Color(0xFFF1F5F9),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),

            // ── Category chips ──
            SizedBox(
              height: 36,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                itemCount: categories.length,
                separatorBuilder: (context, index) => const SizedBox(width: 8),
                itemBuilder: (context, idx) {
                  final cat = categories[idx];
                  final isSelected = _selectedCategory == cat;
                  return ChoiceChip(
                    label: Text(
                      cat,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: isSelected
                            ? FontWeight.bold
                            : FontWeight.normal,
                        color: isSelected
                            ? Colors.white
                            : (isDark ? Colors.white70 : Colors.black87),
                      ),
                    ),
                    selected: isSelected,
                    onSelected: (_) => setState(() => _selectedCategory = cat),
                    selectedColor: const Color(0xFF195BAC),
                    backgroundColor: isDark
                        ? const Color(0xFF1E293B)
                        : const Color(0xFFF1F5F9),
                    side: BorderSide(
                      color: isSelected
                          ? const Color(0xFF195BAC)
                          : (isDark ? Colors.white10 : Colors.grey.shade300),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 0,
                    ),
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  );
                },
              ),
            ),
            const SizedBox(height: 8),
            Divider(height: 1, color: borderClr),

            // ── Template list / Empty state ──
            Expanded(
              child: filtered.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.search_off_rounded,
                            size: 40,
                            color: isDark
                                ? Colors.white24
                                : Colors.grey.shade400,
                          ),
                          const SizedBox(height: 10),
                          Text(
                            'No templates found',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: isDark ? Colors.white70 : Colors.black87,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Try a different search or category filter',
                            style: TextStyle(
                              fontSize: 12,
                              color: isDark
                                  ? Colors.white38
                                  : Colors.grey.shade500,
                            ),
                          ),
                        ],
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.all(16),
                      itemCount: filtered.length,
                      separatorBuilder: (context, index) =>
                          const SizedBox(height: 12),
                      itemBuilder: (context, idx) {
                        final t = filtered[idx];
                        final isDefault = t.type == 'DEFAULT';
                        return Material(
                          color: isDark
                              ? const Color(0xFF1A2436)
                              : const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(12),
                          child: InkWell(
                            onTap: () {
                              Navigator.pop(context);
                              widget.onSelectTemplate(t);
                            },
                            borderRadius: BorderRadius.circular(12),
                            child: Container(
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: isDark
                                      ? Colors.white.withValues(alpha: 0.08)
                                      : Colors.grey.shade200,
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: isDefault
                                              ? (isDark
                                                    ? Colors.blue.withValues(
                                                        alpha: 0.2,
                                                      )
                                                    : Colors.blue.shade50)
                                              : (isDark
                                                    ? Colors.purple.withValues(
                                                        alpha: 0.2,
                                                      )
                                                    : Colors.purple.shade50),
                                          borderRadius: BorderRadius.circular(
                                            4,
                                          ),
                                        ),
                                        child: Text(
                                          isDefault ? 'SYSTEM' : 'CUSTOM',
                                          style: TextStyle(
                                            fontSize: 9,
                                            fontWeight: FontWeight.bold,
                                            color: isDefault
                                                ? Colors.blue.shade400
                                                : Colors.purple.shade300,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: isDark
                                              ? Colors.white10
                                              : Colors.grey.shade200,
                                          borderRadius: BorderRadius.circular(
                                            4,
                                          ),
                                        ),
                                        child: Text(
                                          t.category,
                                          style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w500,
                                            color: isDark
                                                ? Colors.white70
                                                : Colors.grey.shade800,
                                          ),
                                        ),
                                      ),
                                      const Spacer(),
                                      FilledButton.tonalIcon(
                                        style: FilledButton.styleFrom(
                                          visualDensity: VisualDensity.compact,
                                          backgroundColor:
                                              const Color(
                                                0xFF195BAC,
                                              ).withValues(
                                                alpha: isDark ? 0.25 : 0.1,
                                              ),
                                          foregroundColor: const Color(
                                            0xFF195BAC,
                                          ),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 4,
                                          ),
                                        ),
                                        onPressed: () {
                                          Navigator.pop(context);
                                          widget.onSelectTemplate(t);
                                        },
                                        icon: const Icon(
                                          Icons.check_rounded,
                                          size: 14,
                                        ),
                                        label: const Text(
                                          'Use',
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    t.title,
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.bold,
                                      color: isDark
                                          ? Colors.white
                                          : const Color(0xFF0F172A),
                                    ),
                                  ),
                                  if (t.subject.isNotEmpty) ...[
                                    const SizedBox(height: 4),
                                    Row(
                                      children: [
                                        Icon(
                                          Icons.subject_rounded,
                                          size: 14,
                                          color: isDark
                                              ? Colors.white54
                                              : Colors.grey.shade600,
                                        ),
                                        const SizedBox(width: 4),
                                        Expanded(
                                          child: Text(
                                            t.subject,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600,
                                              color: isDark
                                                  ? Colors.white70
                                                  : Colors.grey.shade800,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                  const SizedBox(height: 6),
                                  Text(
                                    t.body,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: isDark
                                          ? Colors.white54
                                          : Colors.grey.shade600,
                                      height: 1.3,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Reusable rich-text formatting toolbar matching ComposeDialog's toolbar.
class ComposeRichTextToolbar extends StatefulWidget {
  final RichTextEditingController controller;
  final FocusNode focusNode;
  final bool isDark;
  final bool roundedTop;
  final bool roundedBottom;

  const ComposeRichTextToolbar({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.isDark,
    this.roundedTop = true,
    this.roundedBottom = false,
  });

  @override
  State<ComposeRichTextToolbar> createState() => _ComposeRichTextToolbarState();
}

class _ComposeRichTextToolbarState extends State<ComposeRichTextToolbar> {
  String _style = 'Normal';
  TextSelection? _savedSelection;
  bool _showLinkPopover = false;
  TextSelection? _savedLinkSelection;
  TextSelection? _suppressedLinkSelection;
  final TextEditingController _linkUrlCtrl = TextEditingController();
  final FocusNode _linkFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    _style = widget.controller.activeTextSize;
    widget.controller.addListener(_onControllerChanged);
  }

  @override
  void didUpdateWidget(covariant ComposeRichTextToolbar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
      _style = widget.controller.activeTextSize;
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    _linkUrlCtrl.dispose();
    _linkFocus.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    final sel = widget.controller.selection;
    if (sel.isValid && !sel.isCollapsed) {
      _savedSelection = sel;
    }
    if (mounted) setState(() {});
  }

  bool _isFormatActive(String formatType) {
    final ctrl = widget.controller;
    final sel = (ctrl.selection.isValid && !ctrl.selection.isCollapsed)
        ? ctrl.selection
        : _savedSelection;
    if (sel != null &&
        sel.isValid &&
        !sel.isCollapsed &&
        sel.end <= ctrl.text.length) {
      return ctrl.isRangeFormatted(sel.start, sel.end, formatType);
    }
    if (formatType == 'quote' && ctrl.selection.isValid) {
      return ctrl.activeTypingFormats.contains('quote') ||
          ctrl.isPosInQuote(ctrl.selection.baseOffset);
    }
    return ctrl.activeTypingFormats.contains(formatType);
  }

  void _applyTextSize(String sizeLabel) {
    final ctrl = widget.controller;
    final text = ctrl.text;
    TextSelection? sel;
    if (ctrl.selection.isValid && !ctrl.selection.isCollapsed) {
      sel = ctrl.selection;
    } else if (_savedSelection != null &&
        _savedSelection!.isValid &&
        !_savedSelection!.isCollapsed &&
        _savedSelection!.end <= text.length) {
      sel = _savedSelection;
    }

    setState(() {
      _style = sizeLabel;
      ctrl.activeTextSize = sizeLabel;
    });

    if (sel != null) {
      final start = sel.start;
      final end = sel.end;
      ctrl.removeFormat(start, end, 'size_small');
      ctrl.removeFormat(start, end, 'size_big');
      if (sizeLabel == 'Small') {
        ctrl.addFormat(start, end, 'size_small');
      } else if (sizeLabel == 'Big') {
        ctrl.addFormat(start, end, 'size_big');
      }
      widget.focusNode.requestFocus();
      ctrl.selection = TextSelection(baseOffset: start, extentOffset: end);
    } else {
      widget.focusNode.requestFocus();
    }
  }

  void _applyFormat(String formatType) {
    final ctrl = widget.controller;
    final text = ctrl.text;
    TextSelection? sel;
    if (ctrl.selection.isValid && !ctrl.selection.isCollapsed) {
      sel = ctrl.selection;
    } else if (_savedSelection != null &&
        _savedSelection!.isValid &&
        !_savedSelection!.isCollapsed &&
        _savedSelection!.end <= text.length) {
      sel = _savedSelection;
    }

    if (sel == null) {
      setState(() {
        if (ctrl.activeTypingFormats.contains(formatType)) {
          ctrl.activeTypingFormats.remove(formatType);
        } else {
          ctrl.activeTypingFormats.add(formatType);
        }
      });
      widget.focusNode.requestFocus();
      return;
    }

    final start = sel.start;
    final end = sel.end;
    setState(() {
      if (ctrl.isRangeFormatted(start, end, formatType)) {
        ctrl.removeFormat(start, end, formatType);
      } else {
        ctrl.addFormat(start, end, formatType);
      }
    });
    _savedSelection = sel;
    widget.focusNode.requestFocus();
    ctrl.selection = TextSelection(baseOffset: start, extentOffset: end);
  }

  void _modifyLines(String Function(int index, String line) modifier) {
    final ctrl = widget.controller;
    final text = ctrl.text;
    final selection = ctrl.selection;

    final int start = selection.isValid && selection.start >= 0
        ? selection.start
        : text.length;
    final int end = selection.isValid && selection.end >= 0
        ? selection.end
        : text.length;

    int lineStart = start;
    while (lineStart > 0 && text[lineStart - 1] != '\n') {
      lineStart--;
    }
    int lineEnd = end;
    while (lineEnd < text.length && text[lineEnd] != '\n') {
      lineEnd++;
    }

    final lines = text.substring(lineStart, lineEnd).split('\n');
    final newLines = <String>[];
    for (int i = 0; i < lines.length; i++) {
      newLines.add(modifier(i, lines[i]));
    }
    final replaced = newLines.join('\n');
    final newText = text.replaceRange(lineStart, lineEnd, replaced);

    ctrl.value = ctrl.value.copyWith(
      text: newText,
      selection: TextSelection(
        baseOffset: lineStart,
        extentOffset: lineStart + replaced.length,
      ),
    );
    widget.focusNode.requestFocus();
  }

  void _toggleQuote() {
    final ctrl = widget.controller;
    final text = ctrl.text;
    TextSelection? sel;
    if (ctrl.selection.isValid && !ctrl.selection.isCollapsed) {
      sel = ctrl.selection;
    } else if (_savedSelection != null &&
        _savedSelection!.isValid &&
        !_savedSelection!.isCollapsed &&
        _savedSelection!.end <= text.length) {
      sel = _savedSelection;
    }

    if (sel != null) {
      final start = sel.start;
      final end = sel.end;
      final selectedText = text.substring(start, end);
      final isWrapped = selectedText.length >= 2 &&
          ((selectedText.startsWith('"') && selectedText.endsWith('"')) ||
              (selectedText.startsWith('“') && selectedText.endsWith('”')));
      final replacement = isWrapped
          ? selectedText.substring(1, selectedText.length - 1)
          : '"$selectedText"';
      final newText = text.replaceRange(start, end, replacement);
      ctrl.value = ctrl.value.copyWith(
        text: newText,
        selection: TextSelection.collapsed(offset: start + replacement.length),
      );
      _savedSelection = null;
      widget.focusNode.requestFocus();
      return;
    }

    final int pos = ctrl.selection.isValid
        ? ctrl.selection.baseOffset.clamp(0, text.length)
        : text.length;
    final newText = text.replaceRange(pos, pos, '""');
    ctrl.value = ctrl.value.copyWith(
      text: newText,
      selection: TextSelection.collapsed(offset: pos + 1),
    );
    _savedSelection = null;
    widget.focusNode.requestFocus();
  }

  void _toggleNumbered() {
    _modifyLines((i, line) {
      final numberedRe = RegExp(r'^\d+\.\s');
      if (numberedRe.hasMatch(line)) {
        return line.replaceFirst(numberedRe, '');
      }
      return '${i + 1}. $line';
    });
  }

  void _toggleBullet() {
    _modifyLines((i, line) {
      if (line.startsWith('• ')) return line.substring(2);
      return '• $line';
    });
  }

  void _indentIncrease() => _modifyLines((i, line) => '    $line');

  void _indentDecrease() {
    _modifyLines((i, line) {
      if (line.startsWith('    ')) return line.substring(4);
      if (line.startsWith('   ')) return line.substring(3);
      if (line.startsWith('  ')) return line.substring(2);
      if (line.startsWith(' ')) return line.substring(1);
      return line;
    });
  }

  void _toggleLinkPopover() {
    setState(() {
      if (_showLinkPopover) {
        _showLinkPopover = false;
        _savedLinkSelection = null;
      } else {
        final ctrl = widget.controller;
        final sel = (ctrl.selection.isValid && !ctrl.selection.isCollapsed)
            ? ctrl.selection
            : (_savedSelection ?? ctrl.selection);
        _savedLinkSelection = (sel.isValid && sel.start >= 0) ? sel : null;
        final existingUrl = (sel.isValid && sel.start >= 0)
            ? ctrl.linkUrlAt(sel.start, sel.end)
            : null;
        _linkUrlCtrl.text = existingUrl ?? '';
        _linkUrlCtrl.selection = TextSelection.collapsed(
          offset: _linkUrlCtrl.text.length,
        );
        _showLinkPopover = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _linkFocus.requestFocus();
        });
      }
    });
  }

  void _commitLink() {
    final rawUrl = _linkUrlCtrl.text.trim();
    final ctrl = widget.controller;
    final sel = _savedLinkSelection ?? _savedSelection ?? ctrl.selection;
    final hasSelection =
        sel.isValid &&
        sel.start >= 0 &&
        sel.end <= ctrl.text.length &&
        sel.start < sel.end;

    if (hasSelection) {
      // Apply/update/remove hyperlink directly on the selected text without
      // printing the URL separately.
      ctrl.setLink(sel.start, sel.end, rawUrl);
      final collapsed = TextSelection.collapsed(offset: sel.end);
      ctrl.selection = collapsed;
      _suppressedLinkSelection = collapsed;
    } else if (rawUrl.isNotEmpty) {
      final normalized = RichTextEditingController.normalizeLinkUrl(rawUrl);
      if (normalized.isNotEmpty) {
        final pos = (sel.isValid && sel.start >= 0 && sel.start <= ctrl.text.length)
            ? sel.start
            : ctrl.text.length;
        final newText = ctrl.text.replaceRange(pos, pos, normalized);
        final collapsed = TextSelection.collapsed(
          offset: pos + normalized.length,
        );
        ctrl.value = TextEditingValue(
          text: newText,
          selection: collapsed,
        );
        ctrl.setLink(pos, pos + normalized.length, normalized);
        _suppressedLinkSelection = collapsed;
      }
    }

    setState(() {
      _showLinkPopover = false;
      _savedLinkSelection = null;
      _linkUrlCtrl.clear();
    });
    widget.focusNode.requestFocus();
  }

  Widget _fmtBtn(IconData ic, bool active, VoidCallback fn, String tip) {
    return Tooltip(
      message: tip,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: fn,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          width: 34,
          height: 34,
          margin: const EdgeInsets.symmetric(horizontal: 1),
          decoration: active
              ? BoxDecoration(
                  color: const Color(0xFF195BAC).withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: const Color(0xFF195BAC).withValues(alpha: 0.3),
                  ),
                )
              : null,
          child: Icon(
            ic,
            size: 18,
            color: active
                ? const Color(0xFF195BAC)
                : (widget.isDark ? Colors.white60 : Colors.black54),
          ),
        ),
      ),
    );
  }

  Widget _vDiv() => Container(
    width: 1,
    height: 20,
    margin: const EdgeInsets.symmetric(horizontal: 4),
    color: widget.isDark ? Colors.white12 : Colors.grey.shade300,
  );

  @override
  Widget build(BuildContext context) {
    final isDark = widget.isDark;
    final bg = isDark
        ? const Color(0xFF1A2435)
        : const Color(0xFFF8FAFC);
    final sel = widget.controller.selection;
    final isLinkActive =
        _showLinkPopover ||
        (sel.isValid &&
            sel.start >= 0 &&
            widget.controller.linkUrlAt(sel.start, sel.end) != null);

    final toolbar = Container(
      height: 44,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: widget.roundedBottom
            ? const BorderRadius.vertical(bottom: Radius.circular(9))
            : (widget.roundedTop
                  ? const BorderRadius.vertical(top: Radius.circular(9))
                  : BorderRadius.zero),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Row(
          children: [
            PopupMenuButton<String>(
              initialValue: _style,
              onSelected: _applyTextSize,
              tooltip: 'Text size',
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
              itemBuilder: (_) => ['Small', 'Normal', 'Big'].map((s) {
                final selected = _style == s;
                return PopupMenuItem(
                  value: s,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        s,
                        style: TextStyle(
                          fontSize: s == 'Small' ? 12 : (s == 'Big' ? 16 : 14),
                          fontWeight: selected
                              ? FontWeight.w600
                              : FontWeight.normal,
                          color: selected ? const Color(0xFF195BAC) : null,
                        ),
                      ),
                      if (selected)
                        const Icon(
                          Icons.check_rounded,
                          size: 16,
                          color: Color(0xFF195BAC),
                        ),
                    ],
                  ),
                );
              }).toList(),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _style,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: widget.isDark ? Colors.white70 : Colors.black87,
                      ),
                    ),
                    Icon(
                      Icons.unfold_more_rounded,
                      size: 14,
                      color: widget.isDark ? Colors.white54 : Colors.black54,
                    ),
                  ],
                ),
              ),
            ),
            _vDiv(),
            _fmtBtn(
              Icons.format_bold_rounded,
              _isFormatActive('bold'),
              () => _applyFormat('bold'),
              'Bold',
            ),
            _fmtBtn(
              Icons.format_italic_rounded,
              _isFormatActive('italic'),
              () => _applyFormat('italic'),
              'Italic',
            ),
            _fmtBtn(
              Icons.format_underlined_rounded,
              _isFormatActive('underline'),
              () => _applyFormat('underline'),
              'Underline',
            ),
            _fmtBtn(
              Icons.format_strikethrough_rounded,
              _isFormatActive('strike'),
              () => _applyFormat('strike'),
              'Strike',
            ),
            _fmtBtn(
              Icons.format_quote_rounded,
              false,
              _toggleQuote,
              'Quote',
            ),
            _vDiv(),
            _fmtBtn(
              Icons.format_list_numbered_rounded,
              false,
              _toggleNumbered,
              'Numbered',
            ),
            _fmtBtn(
              Icons.format_list_bulleted_rounded,
              false,
              _toggleBullet,
              'Bullets',
            ),
            _fmtBtn(
              Icons.format_indent_increase_rounded,
              false,
              _indentIncrease,
              'Indent +',
            ),
            _fmtBtn(
              Icons.format_indent_decrease_rounded,
              false,
              _indentDecrease,
              'Indent -',
            ),
            _vDiv(),
            _fmtBtn(Icons.link_rounded, isLinkActive, _toggleLinkPopover, 'Link'),
            _fmtBtn(
              Icons.format_clear_rounded,
              false,
              () {
                widget.controller.clearAllFormats();
                setState(() => _style = 'Normal');
              },
              'Clear',
            ),
          ],
        ),
      ),
    );

    if (!_showLinkPopover) {
      final isSuppressed =
          _suppressedLinkSelection != null && sel == _suppressedLinkSelection;
      if (_suppressedLinkSelection != null && !isSuppressed) {
        _suppressedLinkSelection = null;
      }
      final activeLink = (!isSuppressed && sel.isValid && sel.start >= 0)
          ? widget.controller.linkAt(sel.start, sel.end)
          : null;
      if (activeLink == null) return toolbar;
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: double.infinity,
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF1E293B) : Colors.white,
              border: Border(
                top: BorderSide(
                  color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
                ),
                bottom: BorderSide(
                  color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
                ),
              ),
            ),
            child: _LinkPreviewBar(
              isDark: isDark,
              url: activeLink.url,
              onEdit: () {
                setState(() {
                  _savedLinkSelection = TextSelection(
                    baseOffset: activeLink.start,
                    extentOffset: activeLink.end,
                  );
                  _linkUrlCtrl.text = activeLink.url;
                  _linkUrlCtrl.selection = TextSelection.collapsed(
                    offset: _linkUrlCtrl.text.length,
                  );
                  _showLinkPopover = true;
                });
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) _linkFocus.requestFocus();
                });
              },
              onRemove: () {
                widget.controller.setLink(
                  activeLink.start,
                  activeLink.end,
                  '',
                );
                setState(() {});
              },
            ),
          ),
          toolbar,
        ],
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF1E293B) : Colors.white,
            border: Border(
              top: BorderSide(
                color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
              ),
              bottom: BorderSide(
                color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
              ),
            ),
          ),
          child: Row(
            children: [
              Text(
                'Enter link:',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: isDark ? Colors.white70 : const Color(0xFF334155),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _linkUrlCtrl,
                  focusNode: _linkFocus,
                  onSubmitted: (_) => _commitLink(),
                  style: TextStyle(
                    fontSize: 12,
                    color: isDark ? Colors.white : const Color(0xFF0F172A),
                  ),
                  decoration: InputDecoration(
                    hintText: 'https://...',
                    hintStyle: TextStyle(
                      fontSize: 12,
                      color: isDark
                          ? Colors.white38
                          : const Color(0xFF94A3B8),
                    ),
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 6,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(6),
                      borderSide: BorderSide(
                        color: isDark
                            ? Colors.white24
                            : const Color(0xFFCBD5E1),
                      ),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(6),
                      borderSide: BorderSide(
                        color: isDark
                            ? Colors.white24
                            : const Color(0xFFCBD5E1),
                      ),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(6),
                      borderSide: const BorderSide(
                        color: Color(0xFF3B82F6),
                        width: 1.4,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              InkWell(
                onTap: _commitLink,
                borderRadius: BorderRadius.circular(6),
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  child: Text(
                    'Save',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF2563EB),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        toolbar,
      ],
    );
  }
}

/// Compact inline link bar shown when the cursor is inside a hyperlink:
/// `Visit URL: <clickable url>   Edit | Remove`
class _LinkPreviewBar extends StatelessWidget {
  final bool isDark;
  final String url;
  final VoidCallback onEdit;
  final VoidCallback onRemove;

  const _LinkPreviewBar({
    required this.isDark,
    required this.url,
    required this.onEdit,
    required this.onRemove,
  });

  Future<void> _openUrl() async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final linkColor = isDark
        ? const Color(0xFF60A5FA)
        : const Color(0xFF2563EB);
    final labelColor = isDark ? Colors.white70 : const Color(0xFF334155);
    final dividerColor = isDark ? Colors.white24 : const Color(0xFFCBD5E1);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          Text(
            'Visit URL:',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: labelColor,
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: InkWell(
              onTap: _openUrl,
              borderRadius: BorderRadius.circular(4),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(
                  url,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: linkColor,
                    decoration: TextDecoration.underline,
                    decorationColor: linkColor,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          InkWell(
            onTap: onEdit,
            borderRadius: BorderRadius.circular(4),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              child: Text(
                'Edit',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: labelColor,
                ),
              ),
            ),
          ),
          Container(
            width: 1,
            height: 14,
            margin: const EdgeInsets.symmetric(horizontal: 6),
            color: dividerColor,
          ),
          InkWell(
            onTap: onRemove,
            borderRadius: BorderRadius.circular(4),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              child: Text(
                'Remove',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: isDark ? Colors.white60 : const Color(0xFF475569),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
