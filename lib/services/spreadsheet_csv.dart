/// Spreadsheet-safe text cells. Apostrophes are escaped as well so
/// importing an untouched export can recover literal leading apostrophes.
class SpreadsheetCsv {
  static bool _dangerous(String value) =>
      RegExp(r'^[\s\u0000-\u001f]*[=+\-@＝＋－＠]').hasMatch(value) ||
      RegExp(r'^[\t\r\n]').hasMatch(value);

  static String protect(String value) =>
      value.startsWith("'") || _dangerous(value) ? "'$value" : value;

  static String restore(String value) {
    if (!value.startsWith("'")) return value;
    final rest = value.substring(1);
    return rest.startsWith("'") || _dangerous(rest) ? rest : value;
  }

  static String cell(Object? value, {bool alwaysQuote = false}) {
    final text = value is String ? protect(value) : value?.toString() ?? '';
    if (alwaysQuote || RegExp(r'[;"\r\n]').hasMatch(text)) {
      return '"' + text.replaceAll('"', '""') + '"';
    }
    return text;
  }
}
