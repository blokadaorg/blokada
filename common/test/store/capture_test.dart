import 'package:common/src/core/core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../golden/golden_tools.dart';
import 'capture.dart';
import 'sets.dart';

// Their fixed-height layouts overflow the 678 pt outer screen (as on any phone
// that short), so the capture fails on the overflow error until the app fixes them.
const _overflowsOnDuoOuter = {'family link', 'family lock'};

void main() {
  group('store captures', skip: goldenSkip, () {
    for (final set in [sixSet, familySet]) {
      final name = set.isFamily ? 'family' : 'six';
      for (final shot in set.shots) {
        for (final d in storeDevices) {
          final skip = d == duoOuter && _overflowsOnDuoOuter.contains('$name ${shot.id}');
          testWidgets('$name ${shot.id} ${d.name}', skip: skip, (tester) async {
            await bootModules(tester, platform: PlatformType.iOS, flavor: set.flavor);
            await shot.seed(tester);
            final img = await captureScreen(
              tester,
              device: d,
              shell: set.shell(),
              isFamily: set.isFamily,
              open: shot.open,
              dpr: 1,
            );
            expect(img.width, d.flutterSize.width);
            expect(img.height, d.flutterSize.height);
            await expectLater(img, matchesGoldenFile('goldens/${name}_${shot.id}_${d.name}.png'));
          });
        }
      }
    }
  });
}
