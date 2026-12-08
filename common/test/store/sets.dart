import 'package:common/src/app_variants/v6/widget/main_screen.dart';
import 'package:common/src/core/core.dart';
import 'package:common/src/platform/app/channel.pg.dart';
import 'package:common/src/shared/navigation.dart';
import 'package:common/src/shared/ui/top_bar.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../golden/fixtures.dart';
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
