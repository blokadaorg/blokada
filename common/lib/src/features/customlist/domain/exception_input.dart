/// A domain typed or pasted into the Add exception dialog, reduced to the
/// form the API accepts: lowercase, no scheme, path, port or outer dots.
/// The API rejects anything else with a 400, which the app can only show as
/// a generic save error.
class ExceptionInput {
  final String domain;
  final bool wildcard;

  const ExceptionInput(this.domain, {required this.wildcard});
}

final _scheme = RegExp(r'^[a-z][a-z0-9+.-]*://');
final _port = RegExp(r':\d*$');

/// Returns null when nothing of a domain is left.
ExceptionInput? parseExceptionInput(String raw) {
  var s = raw.trim().toLowerCase();
  s = s.replaceFirst(_scheme, '');

  final end = s.indexOf(RegExp(r'[/?#]'));
  if (end >= 0) s = s.substring(0, end);
  final at = s.lastIndexOf('@');
  if (at >= 0) s = s.substring(at + 1);
  s = s.replaceFirst(_port, '');

  final wildcard = s.startsWith('*.');
  if (wildcard) s = s.substring(2);
  while (s.startsWith('.')) {
    s = s.substring(1);
  }
  while (s.endsWith('.')) {
    s = s.substring(0, s.length - 1);
  }
  if (s.isEmpty) return null;
  return ExceptionInput(s, wildcard: wildcard);
}
