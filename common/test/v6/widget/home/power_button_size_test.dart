import 'package:common/src/app_variants/v6/widget/home/power_button.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('powerButtonSize', () {
    test('is full size on regular phones and tablets', () {
      expect(powerButtonSize(800), 180);
      expect(powerButtonSize(844), 180);
      expect(powerButtonSize(1366), 180);
    });

    test('shrinks on short screens', () {
      // Folded iPhone Duo.
      expect(powerButtonSize(678), 140);
      expect(powerButtonSize(740), 160);
    });

    test('never goes below 140', () {
      expect(powerButtonSize(568), 140);
    });
  });
}
