@Tags(['store'])
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:common/src/core/core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../golden/golden_tools.dart';
import 'capture.dart';
import 'captions.dart';
import 'frame.dart';
import 'sets.dart';
import 'showcase.dart';

/// Renders the App Store screenshots into `$STORE_OUT/<app>/en-US/`. Skipped by default
/// (see dart_test.yaml); run `make store-screenshots`.
void main() {
  final outEnv = Platform.environment['STORE_OUT'];
  final out = (outEnv == null || outEnv.isEmpty) ? 'build/store_screenshots' : outEnv;
  const locale = 'en-US';
  // Lazy, so a default run that skips the tag never reads the translate repo.
  late final captions = Captions.load(locale);

  for (final set in [sixSet, familySet]) {
    for (final (i, shot) in set.shots.indexed) {
      final nn = '${i + 1}'.padLeft(2, '0');
      for (final target in publishedTargets) {
        final d = target.device;
        testWidgets('${set.name} ${shot.id} ${d.name}', (tester) async {
          if (skipIfOverflows(set, shot, d)) return;
          await bootModules(tester,
              platform: PlatformType.iOS, flavor: set.flavor, http: ShowcaseHttpChannel());
          await shot.seed(tester);
          final capture = await captureScreen(
            tester,
            device: d,
            shell: set.shell(),
            isFamily: set.isFamily,
            open: shot.open,
            covered: coveredOverflows(set, d),
            dpr: 3,
          );
          final file = File('$out/${set.app}/$locale/${nn}_${shot.id}_${d.name}.png');
          try {
            await renderStoreFrame(
              tester,
              StoreFrame(
                theme: set.theme,
                target: target,
                capture: capture,
                title: captions.get(shot.titleKey),
                subtitle: shot.subtitleKey == null ? null : captions.get(shot.subtitleKey!),
              ),
              target.pixels,
              file,
            );
          } finally {
            capture.dispose();
          }

          expect(file.existsSync(), isTrue);
          final decoded = await tester.runAsync(() async {
            final codec = await ui.instantiateImageCodec(await file.readAsBytes());
            final frame = await codec.getNextFrame();
            codec.dispose();
            return frame.image;
          });
          expect(decoded!.width, target.pixels.width);
          expect(decoded.height, target.pixels.height);
          decoded.dispose();
        });
      }
    }
  }
}
