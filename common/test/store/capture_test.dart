import 'package:common/src/app_variants/v6/widget/main_screen.dart';
import 'package:common/src/core/core.dart';
import 'package:common/src/platform/app/channel.pg.dart';
import 'package:common/src/shared/navigation.dart';
import 'package:common/src/shared/ui/top_bar.dart';
import 'package:flutter_test/flutter_test.dart';

import '../golden/fixtures.dart';
import '../golden/golden_tools.dart';
import 'capture.dart';

void main() {
  group('store captures', skip: goldenSkip, () {
    testWidgets('v6 home duo_outer', (tester) async {
      await bootModules(tester, platform: PlatformType.iOS);
      await seedCloudAccount(tester);
      seedDevice();
      seedStats();
      seedAppStatus(AppStatus.activatedCloud);
      final img = await captureScreen(
        tester,
        device: duoOuter,
        shell: V6MainScreen(ctrl: Core.get<TopBarController>(), nav: NavigationPopObserver()),
        isFamily: false,
        dpr: 1,
      );
      expect(img.width, 382);
      expect(img.height, 678);
      await expectLater(img, matchesGoldenFile('goldens/six_home_duo_outer.png'));
    });
  });
}
