import 'dart:io';

/// Parses an Apple `.strings` source: `"key" = "value";` entries, with `//` and
/// `/* */` comments skipped. Unescapes `\"`, `\\` and `\n`.
Map<String, String> parseStrings(String source) {
  final withoutBlocks = source.replaceAll(RegExp(r'/\*.*?\*/', dotAll: true), '');
  final entry = RegExp(r'^\s*"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)"\s*;\s*$');
  final result = <String, String>{};
  for (final line in withoutBlocks.split('\n')) {
    final trimmed = line.trim();
    if (trimmed.isEmpty || trimmed.startsWith('//')) continue;
    final match = entry.firstMatch(line);
    if (match == null) throw FormatException('Unparseable strings line: $line');
    result[_unescape(match.group(1)!)] = _unescape(match.group(2)!);
  }
  return result;
}

String _unescape(String s) => s.replaceAllMapped(RegExp(r'\\(.)'), (m) {
  final c = m.group(1)!;
  return c == 'n' ? '\n' : c;
});

/// Splits a caption on `*accent*` markers into (text, accent) spans.
List<(String text, bool accent)> accentSpans(String caption) {
  final spans = <(String, bool)>[];
  final parts = caption.split('*');
  for (var i = 0; i < parts.length; i++) {
    if (parts[i].isEmpty) continue;
    spans.add((parts[i], i.isOdd));
  }
  return spans;
}

/// Store captions from the translate repo. Paths are relative to `common/`.
class Captions {
  final Map<String, String> _strings;

  Captions._(this._strings);

  static Captions load(String locale) {
    final path = storeStringsPath(locale, exists: (p) => File(p).existsSync());
    return Captions._(parseStrings(File(path).readAsStringSync()));
  }

  String get(String key) {
    final value = _strings[key];
    if (value == null) throw StateError('missing store caption: $key');
    return value;
  }
}

/// Resolves the Store.strings path for [locale]: the exact `<locale>.lproj` first, then the
/// language-only `<lang>.lproj`. en-US reads the source file.
String storeStringsPath(String locale, {required bool Function(String path) exists}) {
  if (locale == 'en-US') return '../deps/translate/v6/Store.strings';
  String lproj(String l) => '../deps/translate/build/v6/$l.lproj/Store.strings';
  for (final l in [locale, locale.split('-').first]) {
    if (exists(lproj(l))) return lproj(l);
  }
  throw StateError('no store captions for locale: $locale');
}
