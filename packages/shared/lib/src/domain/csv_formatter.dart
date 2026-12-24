/// Pure-Dart RFC 4180 CSV encoder with spreadsheet formula-injection escaping.
///
/// Prefixes any cell beginning with `=`, `+`, `-`, or `@` with a single quote
/// (`'`) so exports open safely in Excel and Google Sheets without triggering
/// formula evaluation, then applies RFC 4180 quoting (`"` doubled to `""`).
String escapeCsvCell(String value) {
  var safe = value;
  if (safe.isNotEmpty) {
    final first = safe[0];
    if (first == '=' || first == '+' || first == '-' || first == '@') {
      safe = "'$safe";
    }
  }
  final needsQuoting = safe.contains(',') ||
      safe.contains('"') ||
      safe.contains('\n') ||
      safe.contains('\r');
  if (!needsQuoting) {
    return safe;
  }
  final escapedQuotes = safe.replaceAll('"', '""');
  return '"$escapedQuotes"';
}

/// Formats [headers] and [rows] as an RFC 4180 UTF-8 CSV document with CRLF
/// (`\r\n`) line terminators.
String formatCsvDocument({
  required List<String> headers,
  required Iterable<List<String>> rows,
}) {
  final buffer = StringBuffer()
    ..write(headers.map(escapeCsvCell).join(','))
    ..write('\r\n');
  for (final row in rows) {
    buffer
      ..write(row.map(escapeCsvCell).join(','))
      ..write('\r\n');
  }
  return buffer.toString();
}
