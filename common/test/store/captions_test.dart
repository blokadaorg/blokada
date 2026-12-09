import 'package:flutter_test/flutter_test.dart';

import 'captions.dart';
import 'sets.dart';

void main() {
  group('parseStrings', () {
    test('skips line comments and unescapes quotes', () {
      expect(parseStrings('// c\n"a b" = "x \\"y\\"";\n'), {'a b': 'x "y"'});
    });

    test('skips block comments', () {
      expect(parseStrings('/* c */\n"k" = "v";'), {'k': 'v'});
    });
  });

  group('accentSpans', () {
    test('splits on accent markers', () {
      expect(accentSpans('Block *adult content* and apps'), [
        ('Block ', false),
        ('adult content', true),
        (' and apps', false),
      ]);
    });

    test('keeps a caption without accent whole', () {
      expect(accentSpans('No accent'), [('No accent', false)]);
    });
  });

  group('Captions', () {
    test('resolves every caption key of both sets in en-US', () {
      final captions = Captions.load('en-US');
      for (final set in [sixSet, familySet]) {
        for (final shot in set.shots) {
          expect(captions.get(shot.titleKey), isNotEmpty, reason: shot.titleKey);
          if (shot.subtitleKey != null) {
            expect(captions.get(shot.subtitleKey!), isNotEmpty, reason: shot.subtitleKey);
          }
        }
      }
    });

    test('throws on an unknown key', () {
      expect(() => Captions.load('en-US').get('nope'), throwsStateError);
    });
  });

  group('storeStringsPath', () {
    String lproj(String l) => '../deps/translate/build/v6/$l.lproj/Store.strings';

    test('prefers the exact locale', () {
      final path = storeStringsPath('pt-BR', exists: (p) => true);
      expect(path, lproj('pt-BR'));
    });

    test('falls back to the language', () {
      final path = storeStringsPath('de-DE', exists: (p) => p == lproj('de'));
      expect(path, lproj('de'));
    });

    test('throws naming the locale when nothing exists', () {
      expect(
        () => storeStringsPath('xx-YY', exists: (p) => false),
        throwsA(isA<StateError>().having((e) => e.message, 'message', contains('xx-YY'))),
      );
    });
  });
}
