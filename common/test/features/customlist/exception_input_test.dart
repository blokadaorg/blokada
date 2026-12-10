import 'package:common/src/features/customlist/domain/exception_input.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parseExceptionInput', () {
    void expectParsed(String raw, String domain, {bool wildcard = false}) {
      final parsed = parseExceptionInput(raw);
      expect(parsed, isNotNull, reason: raw);
      expect(parsed!.domain, domain, reason: raw);
      expect(parsed.wildcard, wildcard, reason: raw);
    }

    test('keeps a plain domain', () {
      expectParsed('example.com', 'example.com');
    });

    test('lowercases, as a keyboard capitalizes the first letter', () {
      expectParsed('Example.COM', 'example.com');
    });

    test('strips a pasted URL down to its host', () {
      expectParsed('https://www.example.com/path?q=1#top', 'www.example.com');
      expectParsed('http://example.com/', 'example.com');
      expectParsed('example.com/', 'example.com');
      expectParsed('HTTPS://Example.com', 'example.com');
    });

    test('drops port, credentials and outer dots', () {
      expectParsed('example.com:8080', 'example.com');
      expectParsed('https://user:pass@example.com:443/x', 'example.com');
      expectParsed('example.com.', 'example.com');
      expectParsed('.example.com', 'example.com');
    });

    test('keeps the wildcard prefix as a flag', () {
      expectParsed('*.example.com', 'example.com', wildcard: true);
      expectParsed('  *.Example.com/ ', 'example.com', wildcard: true);
    });

    test('returns null when no domain is left', () {
      expect(parseExceptionInput(''), isNull);
      expect(parseExceptionInput('   '), isNull);
      expect(parseExceptionInput('*.'), isNull);
      expect(parseExceptionInput('https://'), isNull);
      expect(parseExceptionInput('/path'), isNull);
    });
  });
}
