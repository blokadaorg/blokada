import 'package:common/src/core/core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../golden/golden_tools.dart';
import 'capture.dart';
import 'sets.dart';
import 'showcase.dart';

void main() {
  group('store captures', skip: goldenSkip, () {
    for (final set in [sixSet, familySet]) {
      final name = set.name;
      for (final shot in set.shots) {
        for (final d in storeDevices) {
          testWidgets('$name ${shot.id} ${d.name}', (tester) async {
            if (skipIfOverflows(set, shot, d)) return;
            await bootModules(tester,
              platform: PlatformType.iOS, flavor: set.flavor, http: ShowcaseHttpChannel());
            await shot.seed(tester);
            final img = await captureScreen(
              tester,
              device: d,
              shell: set.shell(),
              isFamily: set.isFamily,
              open: shot.open,
              covered: coveredOverflows(set, d),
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
