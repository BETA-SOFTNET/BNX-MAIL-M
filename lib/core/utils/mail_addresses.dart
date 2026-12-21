/// Splits an address list while preserving commas in quoted display names.
List<String> splitMailAddresses(String input) {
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
