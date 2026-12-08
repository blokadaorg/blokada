import 'package:common/src/app_variants/family/widget/device/device_section.dart';
import 'package:common/src/app_variants/family/widget/home/home_devices.dart';
import 'package:common/src/app_variants/family/widget/main_screen.dart';
import 'package:common/src/app_variants/v6/widget/main_screen.dart';
import 'package:common/src/core/core.dart';
import 'package:common/src/features/filter/ui/filter.dart';
import 'package:common/src/features/lock/domain/lock.dart';
import 'package:common/src/features/modal/domain/modal.dart';
import 'package:common/src/platform/app/channel.pg.dart';
import 'package:common/src/platform/stage/channel.pg.dart';
import 'package:common/src/platform/stage/stage.dart';
import 'package:common/src/shared/layout/window_shape.dart';
import 'package:common/src/shared/navigation.dart';
import 'package:common/src/shared/ui/common_card.dart';
import 'package:common/src/shared/ui/top_bar.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobx/mobx.dart';

import '../golden/fixtures.dart';
import '../golden/golden_tools.dart';
import 'capture.dart';
import 'family_fixtures.dart';
import 'frame.dart';
import 'showcase.dart';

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

const _shortSheet = 'fixed-height layout overflows the short screen';

/// Shots skipped per device name, keyed `'<set name> <shot id>'`, with the reason.
/// The app's layout overflows these screens, so the capture fails on the overflow
/// error until the app fixes them:
/// - the link sheet and the lock screen have fixed heights taller than the 678 pt
///   outer screen and the 669 pt landscape inner screen;
/// - Family home on an expanded window lays the devices out in two 500 pt columns,
///   wider than the 867 pt landscape inner screen.
const appOverflows = {
  'duo_outer': {'family link': _shortSheet, 'family lock': _shortSheet},
  'duo_inner_land': {
    'family home': 'two-column device list is wider than the screen',
    'family link': _shortSheet,
    'family lock': _shortSheet,
  },
};

/// Marks the running test skipped, with the reason, when [shot] of [set] overflows
/// [device]; returns whether it did. Call it first in the test body: a `skip:` argument
/// would not hold, since `make store-screenshots` runs with `--run-skipped`.
bool skipIfOverflows(StoreSet set, StoreShot shot, StoreDevice device) {
  final reason = appOverflows[device.name]?['${set.name} ${shot.id}'];
  if (reason == null) return false;
  markTestSkipped('app layout overflows ${device.name}: $reason');
  return true;
}

/// Widgets whose overflow on [device] a capture of [set] tolerates while they are
/// covered by the screen it captures (see `captureScreen`). Family home sits under
/// every device page; its overflow is the one `appOverflows` skips.
Set<Type> coveredOverflows(StoreSet set, StoreDevice device) =>
    set.isFamily && device == duoInnerLandscape ? const {HomeDevices} : const {};

/// Whether the app lays [t]'s view out in two panes.
bool isTwoPane(WidgetTester t) =>
    windowShapeFor(t.view.physicalSize / t.view.devicePixelRatio) == WindowShape.expanded;

/// Opens [p] the way the app does and lets the route transition run.
Future<void> openPath(WidgetTester t, Paths p, {Object? arguments}) async {
  Navigation.open(p, arguments: arguments);
  await t.pump(const Duration(milliseconds: 600));
}

/// Seeds the state every shot shares, then [extra].
Future<void> Function(WidgetTester) _seed(Future<void> Function(WidgetTester) extra) =>
    (t) async {
      seedShowcaseDevice();
      seedShowcaseStats();
      await extra(t);
      // After the account: the request names it.
      await seedShowcaseLists(t);
    };

Future<void> _cloud(WidgetTester t) async {
  await seedShowcaseAccount(t, 'cloud');
  seedAppStatus(AppStatus.activatedCloud);
}

/// A shot that opens [open], or runs [openWide] instead when the app shows two panes.
StoreShot _sixShot(String id, Future<void> Function(WidgetTester) seed,
        {Paths? open, Future<void> Function(WidgetTester)? openWide}) =>
    StoreShot(
      id: id,
      titleKey: 'store six $id title',
      subtitleKey: 'store six $id subtitle',
      seed: _seed(seed),
      open: open == null
          ? null
          : (t) => openWide != null && isTwoPane(t) ? openWide(t) : openPath(t, open),
    );

/// Taps the master row showing [text], so its detail fills the pane.
Future<void> _select(WidgetTester t, String text) async {
  await settleScreen(t);
  await t.tap(find.text(text).first);
  await t.pump(const Duration(milliseconds: 600));
}

final sixSet = StoreSet(
  app: 'ios-six',
  flavor: Flavor.v6,
  theme: StoreTheme.six,
  shell: () => V6MainScreen(ctrl: Core.get<TopBarController>(), nav: NavigationPopObserver()),
  shots: [
    _sixShot('home', _cloud),
    // Wide, Privacy Pulse already spreads into two columns. A domain detail would
    // split it, but its favicons need the platform's image cache.
    _sixShot('pulse', _cloud, open: Paths.privacyPulse),
    _sixShot('activity', _cloud, open: Paths.activity, openWide: (t) async {
      await openPath(t, Paths.activity);
      await _select(t, 'events.appsflyer.com');
    }),
    _sixShot('plus', (t) async {
      await seedShowcaseAccount(t, 'plus');
      await seedShowcasePlusActive(t);
    }),
    _sixShot('blocklists', (t) async {
      await seedShowcaseAccount(t, 'cloud');
      await seedShowcaseBlocklists(t);
      seedAppStatus(AppStatus.activatedCloud);
    }, open: Paths.advanced),
    _sixShot('devices', (t) async {
      await seedShowcaseAccount(t, 'plus');
      await seedShowcaseVpnDevices(t);
      seedAppStatus(AppStatus.activatedPlus);
    },
        open: Paths.settingsVpnDevices,
        // From Settings, so the list opens in its pane beside the settings.
        openWide: (t) async {
          await openPath(t, Paths.settings);
          await openPath(t, Paths.settingsVpnDevices);
        }),
  ],
);

StoreShot _familyShot(String id, {Future<void> Function(WidgetTester)? open}) => StoreShot(
      id: id,
      titleKey: 'store family $id title',
      seed: seedFamily,
      open: open,
    );

/// Opens the device page's [p]: pushed on narrow screens, in the device page's
/// pane on two-pane ones.
Future<void> Function(WidgetTester) _openDevice(Paths p) => (t) async {
      if (isTwoPane(t)) await openPath(t, Paths.device, arguments: firstFamilyDevice());
      await openPath(t, p, arguments: firstFamilyDevice());
    };

final familySet = StoreSet(
  app: 'ios-family',
  flavor: Flavor.family,
  theme: StoreTheme.family,
  shell: () => FamilyMainScreen(ctrl: Core.get<TopBarController>(), nav: NavigationPopObserver()),
  shots: [
    _familyShot('home'),
    _familyShot('shields', open: (t) async {
      await openPath(t, Paths.device, arguments: firstFamilyDevice());
      if (isTwoPane(t)) {
        // Wide: the device page beside its blocklists, scrolled to adult content.
        await openPath(t, Paths.deviceFilters, arguments: firstFamilyDevice());
        final pane = t.state<ScrollableState>(find
            .ancestor(of: find.text('Child Profile'), matching: find.byType(Scrollable))
            .first);
        final adult = find.text('Adult Content');
        for (var i = 0; i < 10 && adult.evaluate().isEmpty; i++) {
          pane.position.jumpTo(pane.position.pixels + 200);
          await t.pump();
        }
        // Start the card cleanly below the 100 pt top bar, with a gap.
        final card = find.ancestor(of: adult.first, matching: find.byType(FilterWidget)).first;
        await Scrollable.ensureVisible(t.element(card));
        await t.pump();
        pane.position.jumpTo(pane.position.pixels + t.getRect(card).top - 116);
        await t.pump();
        return;
      }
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
