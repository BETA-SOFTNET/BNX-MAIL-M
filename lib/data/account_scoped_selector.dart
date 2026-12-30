import '../models/email_model.dart';

class AccountScopedSelector {
  AccountScopedSelector(
    Iterable<EmailModel> eligible, {
    required int requestedPage,
    int pageSize = 20,
  }) {
    final sorted = eligible.toList()..sort((a, b) => b.date.compareTo(a.date));
    final keys = <(String?, String)>{};
    rows = List.unmodifiable(
      sorted.where((mail) => keys.add((mail.ownerEmail, mail.canonicalKey))),
    );
    duplicates = sorted.length - rows.length;
    totalPages = rows.isEmpty ? 1 : (rows.length + pageSize - 1) ~/ pageSize;
    page = requestedPage.clamp(1, totalPages);
    final offset = (page - 1) * pageSize;
    end = (offset + pageSize).clamp(0, rows.length);
    start = rows.isEmpty ? 0 : offset + 1;
    pageRows = List.unmodifiable(rows.sublist(offset, end));
  }

  late final List<EmailModel> rows;
  late final List<EmailModel> pageRows;
  late final int duplicates;
  late final int page;
  late final int totalPages;
  late final int start;
  late final int end;

  static bool isImportant(EmailModel message) =>
      message.isImportant || message.memberOfFolders.contains('Important');

  static bool isSpam(EmailModel message) =>
      message.isSpam || message.memberOfFolders.contains('Spam');

  static bool isTrash(EmailModel message) =>
      message.isTrash || message.memberOfFolders.contains('Trash');
}
