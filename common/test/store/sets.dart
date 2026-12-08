import 'package:common/src/app_variants/family/widget/device/device_section.dart';
import 'package:common/src/app_variants/family/widget/main_screen.dart';
import 'package:common/src/app_variants/v6/widget/main_screen.dart';
import 'package:common/src/core/core.dart';
import 'package:common/src/features/lock/domain/lock.dart';
import 'package:common/src/features/modal/domain/modal.dart';
import 'package:common/src/platform/app/channel.pg.dart';
import 'package:common/src/platform/stage/channel.pg.dart';
import 'package:common/src/platform/stage/stage.dart';
import 'package:common/src/shared/navigation.dart';
import 'package:common/src/shared/ui/common_card.dart';
import 'package:common/src/shared/ui/top_bar.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobx/mobx.dart';

import '../golden/fixtures.dart';
import 'capture.dart';
import 'family_fixtures.dart';
import 'frame.dart';

/// One store screenshot: the state to seed, the screen to open and its caption keys.
class StoreShot {
  const StoreShot({
    required this.id,
    required this.titleKey,
    this.subtitleKey,
    required this.seed,
    this.open,
  });

  final String id;
  final String titleKey;
  final String? subtitleKey;
  final Future<void> Function(WidgetTester) seed;
  final Future<void> Function(WidgetTester)? open;
}

/// The screenshots of one app listing, in store order.
class StoreSet {
  const StoreSet({
    required this.app,
    required this.flavor,
    required this.theme,
    required this.shell,
    required this.shots,
  });

  /// `ios-six` or `ios-family`.
  final String app;
  final Flavor flavor;
  final StoreTheme theme;
  final Widget Function() shell;
  final List<StoreShot> shots;

  bool get isFamily => flavor == Flavor.family;

  /// `six` or `family`: the prefix of test names and golden files.
  String get name => isFamily ? 'family' : 'six';
}

/// Shots skipped on the Duo outer screen, keyed `'<set name> <shot id>'`. Their
/// fixed-height layouts overflow the 678 pt outer screen (as on any phone that
/// short), so the capture fails on the overflow error until the app fixes them.
const overflowsOnDuoOuter = {'family link', 'family lock'};

/// Marks the running test skipped, with the reason, when [shot] of [set] overflows
/// [device]; returns whether it did. Call it first in the test body: a `skip:` argument
/// would not hold, since `make store-screenshots` runs with `--run-skipped`.
bool skipIfOverflows(StoreSet set, StoreShot shot, StoreDevice device) {
  if (device != duoOuter || !overflowsOnDuoOuter.contains('${set.name} ${shot.id}')) {
    return false;
  }
  markTestSkipped('app layout overflows the 678 pt Duo outer screen');
  return true;
}

/// Opens [p] the way the app does and lets the route transition run.
Future<void> openPath(WidgetTester t, Paths p, {Object? arguments}) async {
  Navigation.open(p, arguments: arguments);
  await t.pump(const Duration(milliseconds: 600));
}

/// Seeds the state every shot shares, then [extra].
Future<void> Function(WidgetTester) _seed(Future<void> Function(WidgetTester) extra) =>
    (t) async {
      seedDevice();
      seedStats();
      await extra(t);
    };

Future<void> _cloud(WidgetTester t) async {
  await seedCloudAccount(t);
  seedAppStatus(AppStatus.activatedCloud);
}

StoreShot _sixShot(String id, Future<void> Function(WidgetTester) seed, {Paths? open}) =>
    StoreShot(
      id: id,
      titleKey: 'store six $id title',
      subtitleKey: 'store six $id subtitle',
      seed: _seed(seed),
      open: open == null ? null : (t) => openPath(t, open),
    );

final sixSet = StoreSet(
  app: 'ios-six',
  flavor: Flavor.v6,
  theme: StoreTheme.six,
  shell: () => V6MainScreen(ctrl: Core.get<TopBarController>(), nav: NavigationPopObserver()),
  shots: [
    _sixShot('home', _cloud),
    _sixShot('pulse', _cloud, open: Paths.privacyPulse),
    _sixShot('activity', _cloud, open: Paths.activity),
    _sixShot('plus', (t) async {
      await seedPlusAccount(t);
      await seedPlusActive(t);
    }),
    _sixShot('blocklists', (t) async {
      await seedCloudAccount(t);
      await seedBlocklists(t);
      seedAppStatus(AppStatus.activatedCloud);
    }, open: Paths.advanced),
    _sixShot('devices', (t) async {
      await seedPlusAccount(t);
      await seedVpnDevices(t);
      seedAppStatus(AppStatus.activatedPlus);
    }, open: Paths.settingsVpnDevices),
  ],
);

StoreShot _familyShot(String id, {Future<void> Function(WidgetTester)? open}) => StoreShot(
      id: id,
      titleKey: 'store family $id title',
      seed: seedFamily,
      open: open,
    );

Future<void> Function(WidgetTester) _openDevice(Paths p) =>
    (t) => openPath(t, p, arguments: firstFamilyDevice());

final familySet = StoreSet(
  app: 'ios-family',
  flavor: Flavor.family,
  theme: StoreTheme.family,
  shell: () => FamilyMainScreen(ctrl: Core.get<TopBarController>(), nav: NavigationPopObserver()),
  shots: [
    _familyShot('home'),
    _familyShot('shields', open: (t) async {
      await openPath(t, Paths.device, arguments: firstFamilyDevice());
      // On short screens, scroll until the settings card with the blocklist count shows.
      // The list builds lazily, so step it down until the card exists, then align its end.
      final list = t.state<ScrollableState>(find
          .descendant(of: find.byType(DeviceSection), matching: find.byType(Scrollable))
          .first);
      final card = find.ancestor(
          of: find.byIcon(CupertinoIcons.shield), matching: find.byType(CommonCard));
      for (var i = 0; i < 10 && card.evaluate().isEmpty; i++) {
        list.position.jumpTo(list.position.pixels + 200);
        await t.pump();
      }
      await Scrollable.ensureVisible(t.element(card),
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
      await t.pump();
    }),
    _familyShot('safesearch', open: _openDevice(Paths.deviceFilters)),
    _familyShot('stats', open: _openDevice(Paths.deviceStats)),
    _familyShot('link', open: (t) async {
      await t.runAsync(
          () => Core.get<CurrentModalValue>().change(Markers.testing, Modal.familyLinkDevice));
      // The sheet shows its QR code a second after the link device is created.
      await t.pump(const Duration(milliseconds: 1500));
    }),
    _familyShot('lock', open: (t) async {
      Core.get<IsLocked>().now = true;
      Core.get<HasPin>().now = true;
      final stage = Core.get<StageStore>();
      runInAction(() => stage.route = stage.route.newModal(StageModal.lock));
      // The first frame builds the lock screen; then past the 5 s it shows its header
      // text, so the lock icon has faded in by the capture.
      await t.pump();
      await t.pump(const Duration(seconds: 6));
    }),
  ],
);
