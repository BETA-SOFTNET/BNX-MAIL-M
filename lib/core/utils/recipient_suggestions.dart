import '../../data/colab_provider.dart';
import '../../models/account_model.dart';
import '../../models/email_model.dart';

/// A deduplicated recipient suggestion derived dynamically from loaded emails,
/// accepted contacts, logged-in mailboxes, Casbox conversations, or a newly
/// typed address (`isNewEntry == true`).
class RecipientSuggestion {
  final String email;
  final String displayName;
  final String source; // 'Inbox', 'Sent', 'Contact', 'Casbox', 'Draft', 'New'
  final DateTime? lastSeen;
  final int frequency;
  final bool isNewEntry;

  const RecipientSuggestion({
    required this.email,
    required this.displayName,
    required this.source,
    this.lastSeen,
    this.frequency = 1,
    this.isNewEntry = false,
  });

  /// Returns 1-2 uppercase initials derived from [displayName] or [email].
  String get initials {
    final cleaned = displayName
        .replaceAll(RegExp(r'''["'<>()]'''), ' ')
        .trim();
    final parts = cleaned
        .split(RegExp(r'\s+'))
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.length >= 2) {
      final first = _firstAlnum(parts[0]);
      final second = _firstAlnum(parts[1]);
      if (first.isNotEmpty && second.isNotEmpty) {
        return '$first$second'.toUpperCase();
      }
    }
    if (parts.isNotEmpty) {
      final first = _firstAlnum(parts[0]);
      if (first.isNotEmpty) return first.toUpperCase();
    }
    final fallback = _firstAlnum(email);
    return fallback.isNotEmpty ? fallback.toUpperCase() : '?';
  }

  static String _firstAlnum(String value) {
    final match = RegExp(r'[A-Za-z0-9]').firstMatch(value);
    return match?.group(0) ?? '';
  }
}

class _ParsedRecipient {
  final String email;
  final String name;
  const _ParsedRecipient({required this.email, required this.name});
}

/// Collects and ranks recipient suggestions matching [query] from in-memory
/// loaded emails, accepted contacts, and Casbox threads without hardcoding any
/// addresses or making network requests.
List<RecipientSuggestion> collectRecipientSuggestions({
  required String query,
  required List<EmailModel> emails,
  List<Map<String, dynamic>> connections = const [],
  List<CasboxMessage> casboxMessages = const [],
  List<AccountModel> accounts = const [],
  String currentUserEmail = '',
  Set<String> excludeEmails = const {},
  bool isCasbox = false,
  int maxResults = 20,
}) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return const [];

  final me = currentUserEmail.trim().toLowerCase();
  final myHandle = me.contains('@') ? me.split('@').first : me;
  final excluded = excludeEmails.map((e) => e.trim().toLowerCase()).toSet();

  final Map<String, RecipientSuggestion> byEmail = {};

  bool shouldSkip(String rawAddress) {
    final addr = rawAddress.trim().toLowerCase();
    if (addr.isEmpty) return true;
    if (addr == 'unknown' ||
        addr == 'no sender' ||
        addr == 'me' ||
        addr == '(no recipient)' ||
        addr == 'none' ||
        addr == 'null') {
      return true;
    }
    if (me.isNotEmpty && addr == me) return true;
    if (excluded.contains(addr)) return true;
    if (!isCasbox && !_looksLikeEmail(addr)) return true;
    if (isCasbox && addr == myHandle) return true;
    return false;
  }

  void mergeCandidate({
    required String rawAddress,
    required String rawName,
    required String source,
    DateTime? seenAt,
    bool preferExistingSourceOverContact = true,
  }) {
    final key = rawAddress.trim().toLowerCase();
    if (shouldSkip(key)) return;

    final candidateName = _normalizeDisplayName(rawName, key);
    final existing = byEmail[key];

    if (existing == null) {
      byEmail[key] = RecipientSuggestion(
        email: key,
        displayName: candidateName,
        source: source,
        lastSeen: seenAt,
        frequency: 1,
      );
      return;
    }

    final existingHuman = _isHumanName(existing.displayName, key);
    final candidateHuman = _isHumanName(candidateName, key);
    final chosenName = candidateHuman && !existingHuman
        ? candidateName
        : (candidateHuman && existingHuman && candidateName.length > existing.displayName.length
            ? candidateName
            : existing.displayName);

    DateTime? latest = existing.lastSeen;
    if (seenAt != null && (latest == null || seenAt.isAfter(latest))) {
      latest = seenAt;
    }

    String chosenSource = existing.source;
    if (preferExistingSourceOverContact &&
        source == 'Contact' &&
        (existing.source == 'Inbox' || existing.source == 'Sent')) {
      chosenSource = existing.source;
    } else if (existing.source == 'Draft' &&
        (source == 'Inbox' || source == 'Sent' || source == 'Contact')) {
      chosenSource = source;
    } else if (seenAt != null &&
        (existing.lastSeen == null || seenAt.isAfter(existing.lastSeen!)) &&
        source != 'Contact') {
      chosenSource = source;
    }

    byEmail[key] = RecipientSuggestion(
      email: key,
      displayName: chosenName,
      source: chosenSource,
      lastSeen: latest,
      frequency: existing.frequency + 1,
    );
  }

  // Sort emails newest-first so most recent folder/name wins naturally.
  final sortedEmails = List<EmailModel>.from(emails)
    ..sort((a, b) => b.date.compareTo(a.date));

  for (final e in sortedEmails) {
    if (e.isSpam || e.memberOfFolders.contains('Spam')) continue;

    final bool isSentMail =
        e.isSent ||
        e.memberOfFolders.contains('Sent') ||
        e.memberOfFolders.contains('Scheduled');
    final bool isDraftMail = e.isDraft || e.memberOfFolders.contains('Draft');

    if (isSentMail || isDraftMail) {
      final src = isSentMail ? 'Sent' : 'Draft';
      for (final parsed in _parseRecipientList(e.recipient)) {
        mergeCandidate(
          rawAddress: parsed.email,
          rawName: parsed.name,
          source: src,
          seenAt: e.date,
        );
      }
      if (e.senderEmail.trim().isNotEmpty) {
        for (final parsed in _parseRecipientList(e.senderEmail)) {
          mergeCandidate(
            rawAddress: parsed.email,
            rawName: parsed.name.isNotEmpty ? parsed.name : e.senderName,
            source: src,
            seenAt: e.date,
          );
        }
      }
    } else {
      // Inbox / Archive / Starred / All Mail / etc.
      if (e.senderEmail.trim().isNotEmpty) {
        for (final parsed in _parseRecipientList(e.senderEmail)) {
          mergeCandidate(
            rawAddress: parsed.email,
            rawName: parsed.name.isNotEmpty ? parsed.name : e.senderName,
            source: 'Inbox',
            seenAt: e.date,
          );
        }
      }
      for (final parsed in _parseRecipientList(e.recipient)) {
        mergeCandidate(
          rawAddress: parsed.email,
          rawName: parsed.name,
          source: 'Inbox',
          seenAt: e.date,
        );
      }
    }
  }

  // Merge other signed-in mailboxes as available contacts (excluding self).
  for (final acc in accounts) {
    if (acc.email.trim().isEmpty) continue;
    mergeCandidate(
      rawAddress: acc.email,
      rawName: acc.name,
      source: 'Contact',
      preferExistingSourceOverContact: true,
    );
  }

  // Merge accepted Casbox / account connections with 'Contact' badge.
  for (final c in connections) {
    final addr =
        (c['email'] ?? c['contactEmail'] ?? c['handle'] ?? '')
            .toString()
            .replaceFirst(RegExp(r'^@'), '')
            .trim()
            .toLowerCase();
    if (addr.isEmpty) continue;
    final name = (c['name'] ?? c['customName'] ?? '').toString().trim();
    mergeCandidate(
      rawAddress: addr,
      rawName: name,
      source: 'Contact',
      preferExistingSourceOverContact: true,
    );
  }

  // In Casbox mode, also include existing Casbox conversation peers.
  if (isCasbox) {
    for (final m in casboxMessages) {
      if (m.sender.trim().isNotEmpty) {
        mergeCandidate(
          rawAddress: m.sender,
          rawName: '',
          source: 'Casbox',
          seenAt: m.timestamp,
        );
      }
      if (m.to.trim().isNotEmpty) {
        mergeCandidate(
          rawAddress: m.to,
          rawName: '',
          source: 'Casbox',
          seenAt: m.timestamp,
        );
      }
    }
  }

  // Filter by query across display name OR email address.
  final matches = byEmail.values.where((s) {
    return s.email.contains(q) || s.displayName.toLowerCase().contains(q);
  }).toList();

  int matchScore(RecipientSuggestion s) {
    final lowerName = s.displayName.toLowerCase();
    final lowerEmail = s.email.toLowerCase();
    final localPart = lowerEmail.contains('@')
        ? lowerEmail.split('@').first
        : lowerEmail;
    if (lowerName == q || localPart == q || lowerEmail == q) return 0;
    if (lowerName.startsWith(q) || localPart.startsWith(q)) return 1;
    final words = lowerName.split(RegExp(r'\s+'));
    if (words.any((w) => w.startsWith(q))) return 2;
    if (lowerName.contains(q)) return 3;
    return 4;
  }

  matches.sort((a, b) {
    final scoreCmp = matchScore(a).compareTo(matchScore(b));
    if (scoreCmp != 0) return scoreCmp;
    final aTime = a.lastSeen?.millisecondsSinceEpoch ?? 0;
    final bTime = b.lastSeen?.millisecondsSinceEpoch ?? 0;
    if (aTime != bTime) return bTime.compareTo(aTime);
    if (a.frequency != b.frequency) return b.frequency.compareTo(a.frequency);
    return a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
  });

  final results = matches.length > maxResults
      ? matches.sublist(0, maxResults)
      : matches;

  // When the user types a valid new email (or username in Casbox) that has
  // no exact match in existing suggestions or chips, offer an `Add "<q>"` row.
  final bool hasExactMatch = results.any((s) => s.email == q) ||
      excluded.contains(q);
  final bool canOfferNew = isCasbox
      ? (q.length >= 2 && !q.contains(' ') && q != myHandle && q != me)
      : _isCompleteEmail(q);

  if (!hasExactMatch && canOfferNew) {
    final trimmedTyped = query.trim();
    results.add(
      RecipientSuggestion(
        email: q,
        displayName: 'Add "$trimmedTyped"',
        source: 'New',
        isNewEntry: true,
      ),
    );
  }

  return results;
}

bool _isCompleteEmail(String value) {
  return RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]{2,}$').hasMatch(value);
}

bool _looksLikeEmail(String value) {
  final atIdx = value.indexOf('@');
  return atIdx > 0 && atIdx < value.length - 1;
}

bool _isHumanName(String name, String email) {
  final n = name.trim();
  if (n.isEmpty) return false;
  if (n.toLowerCase() == email.toLowerCase()) return false;
  final local = email.contains('@') ? email.split('@').first : email;
  if (n.toLowerCase() == local.toLowerCase()) return false;
  if (n.contains('@')) return false;
  return true;
}

String _normalizeDisplayName(String rawName, String email) {
  final cleaned = rawName.replaceAll('"', '').trim();
  if (cleaned.isNotEmpty &&
      cleaned.toLowerCase() != 'unknown' &&
      cleaned.toLowerCase() != 'no sender' &&
      cleaned.toLowerCase() != 'me') {
    return cleaned;
  }
  final local = email.contains('@') ? email.split('@').first : email;
  return local.isNotEmpty ? local : email;
}

List<_ParsedRecipient> _parseRecipientList(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return const [];

  final segments = _splitAddressList(trimmed);
  final out = <_ParsedRecipient>[];
  final angleRegex = RegExp(r'<([^<>]+)>');

  for (final seg in segments) {
    final s = seg.trim();
    if (s.isEmpty) continue;
    final angleMatch = angleRegex.firstMatch(s);
    if (angleMatch != null) {
      final addr = angleMatch.group(1)?.trim() ?? '';
      final name = s.substring(0, angleMatch.start).replaceAll('"', '').trim();
      if (addr.isNotEmpty) {
        out.add(_ParsedRecipient(email: addr, name: name));
      }
    } else {
      final addr = s.replaceAll('"', '').trim();
      if (addr.isNotEmpty) {
        out.add(_ParsedRecipient(email: addr, name: ''));
      }
    }
  }
  return out;
}

List<String> _splitAddressList(String input) {
  final result = <String>[];
  final buf = StringBuffer();
  bool inQuotes = false;

  for (int i = 0; i < input.length; i++) {
    final ch = input[i];
    if (ch == '"') {
      inQuotes = !inQuotes;
      buf.write(ch);
    } else if (!inQuotes && (ch == ',' || ch == ';')) {
      final part = buf.toString().trim();
      if (part.isNotEmpty) result.add(part);
      buf.clear();
    } else {
      buf.write(ch);
    }
  }
  final tail = buf.toString().trim();
  if (tail.isNotEmpty) result.add(tail);
  return result;
}
