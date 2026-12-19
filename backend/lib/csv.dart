List<List<String>> parseCsv(String text) {
  final rows = <List<String>>[];
  var row = <String>[], field = StringBuffer();
  var quoted = false;
  for (var i = 0; i < text.length; i++) {
    final c = text[i];
    if (c == '"') {
      if (quoted && i + 1 < text.length && text[i + 1] == '"') {
        field.write('"');
        i++;
      } else {
        quoted = !quoted;
      }
    } else if (!quoted && c == ',') {
      row.add(field.toString());
      field = StringBuffer();
    } else if (!quoted && (c == '\n' || c == '\r')) {
      if (c == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
      row.add(field.toString());
      if (row.any((x) => x.trim().isNotEmpty)) rows.add(row);
      row = [];
      field = StringBuffer();
    } else {
      field.write(c);
    }
  }
  if (quoted) throw FormatException('Unclosed CSV quote');
  row.add(field.toString());
  if (row.any((x) => x.trim().isNotEmpty)) rows.add(row);
  return rows;
}
