import 'package:common/src/core/core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../golden/golden_tools.dart';
import 'capture.dart';
import 'sets.dart';

void main() {
  group('store captures', skip: goldenSkip, () {
    for (final shot in sixSet.shots) {
      for (final d in storeDevices) {
        testWidgets('six ${shot.id} ${d.name}', (tester) async {
          await bootModules(tester, platform: PlatformType.iOS, flavor: sixSet.flavor);
          await shot.seed(tester);
          final img = await captureScreen(
            tester,
            device: d,
            shell: sixSet.shell(),
            isFamily: sixSet.isFamily,
            open: shot.open,
            dpr: 1,
          );
          expect(img.width, d.flutterSize.width);
          expect(img.height, d.flutterSize.height);
          await expectLater(img, matchesGoldenFile('goldens/six_${shot.id}_${d.name}.png'));
        });
      }
    }
  });
}
