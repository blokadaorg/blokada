import 'dart:ui' as ui;

import 'package:common/src/shared/ui/app.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../golden/golden_tools.dart';

/// Where a device draws its system status bar.
enum BarStyle { duoColumn, duoCorner }

/// A store screenshot target. [logical] is the full screen in points; [top],
/// [right] and [bottom] are its safe-area insets, measured in the simulator.
class StoreDevice {
  const StoreDevice(
    this.name,
    this.logical, {
    required this.top,
    this.right = 0,
    required this.bottom,
    required this.bar,
  });

  final String name;
  final Size logical;
  final double top, right, bottom;
  final BarStyle bar;

  bool get isLandscape => logical.width > logical.height;

  /// The iOS host keeps the Flutter view out of horizontal safe areas, so the
  /// app renders narrower than the screen.
  Size get flutterSize => Size(logical.width - right, logical.height);
}

const duoOuter = StoreDevice(
  'duo_outer',
  Size(466, 678),
  top: 40,
  right: 84,
  bottom: 34,
  bar: BarStyle.duoColumn,
);
const duoInner = StoreDevice(
  'duo_inner',
  Size(669, 951),
  top: 40,
  bottom: 34,
  bar: BarStyle.duoCorner,
);
/// The inner display unfolded, in landscape: the camera and status bar move to a
/// right-edge column like [duoOuter], and the app is wide enough for two panes.
const duoInnerLandscape = StoreDevice(
  'duo_inner_land',
  Size(951, 669),
  top: 40,
  right: 84,
  bottom: 20,
  bar: BarStyle.duoColumn,
);
const storeDevices = [duoOuter, duoInner, duoInnerLandscape];

/// Captures what is on screen at the view's physical size.
Future<ui.Image> grab(WidgetTester tester) async {
  final rv = tester.binding.renderViews.first;
  final layer = rv.debugLayer! as OffsetLayer;
  // The root layer already scales logical to physical pixels, so toImage keeps
  // its default pixelRatio; passing the view's ratio would scale twice.
  final physical = rv.size * tester.view.devicePixelRatio;
  return (await tester.runAsync(() => layer.toImage(Offset.zero & physical)))!;
}

/// Renders [shell] in the real app on iOS, dark, at [device]'s Flutter size and
/// [dpr], runs [open] to navigate, and returns the settled screen as an image of
/// `device.flutterSize * dpr` pixels.
///
/// An overflow inside a widget of a [covered] type is held back while the app
/// runs; it fails the capture only if that widget is still on screen at the end,
/// so a known app overflow on a screen [open] covers does not block the shot.
///
/// Capture once per test: a second capture in the same test hits disposed
/// controllers from the first app instance.
Future<ui.Image> captureScreen(
  WidgetTester tester, {
  required StoreDevice device,
  required Widget shell,
  required bool isFamily,
  Future<void> Function(WidgetTester)? open,
  double dpr = 3,
  Set<Type> covered = const {},
}) async {
  final held = <FlutterErrorDetails>[];
  final report = FlutterError.onError;
  if (covered.isNotEmpty) {
    FlutterError.onError = (d) => _overflowIn(d, covered) ? held.add(d) : report?.call(d);
  }
  try {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    tester.view.devicePixelRatio = dpr;
    tester.view.physicalSize = device.flutterSize * dpr;
    final pad = FakeViewPadding(top: device.top * dpr, bottom: device.bottom * dpr);
    tester.view.padding = pad;
    tester.view.viewPadding = pad;
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    WidgetsApp.debugAllowBannerOverride = false;

    await tester.pumpWidget(BlokadaApp(content: shell, isFamily: isFamily));
    await tester.pump();
    if (open != null) await open(tester);
    await settleScreen(tester);
    FlutterError.onError = report;
    if (held.isNotEmpty && covered.any((type) => find.byType(type).evaluate().isNotEmpty)) {
      held.forEach(FlutterError.reportError);
    }
    final img = await grab(tester);
    await unmountShell(tester);
    return img;
  } finally {
    FlutterError.onError = report;
    debugDefaultTargetPlatformOverride = null;
    tester.view.reset();
    tester.platformDispatcher.clearPlatformBrightnessTestValue();
    WidgetsApp.debugAllowBannerOverride = true;
  }
}

/// Whether [details] reports a layout overflow inside a widget of one of [types].
bool _overflowIn(FlutterErrorDetails details, Set<Type> types) {
  if (!details.exceptionAsString().contains('overflowed')) return false;
  for (final node in details.informationCollector?.call() ?? const <DiagnosticsNode>[]) {
    final creator = node.value;
    if (creator is! DebugCreator) continue;
    var inside = types.contains(creator.element.widget.runtimeType);
    creator.element.visitAncestorElements((e) {
      inside = inside || types.contains(e.widget.runtimeType);
      return !inside;
    });
    return inside;
  }
  return false;
}
