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
const storeDevices = [duoOuter, duoInner];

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
/// Capture once per test: a second capture in the same test hits disposed
/// controllers from the first app instance.
Future<ui.Image> captureScreen(
  WidgetTester tester, {
  required StoreDevice device,
  required Widget shell,
  required bool isFamily,
  Future<void> Function(WidgetTester)? open,
  double dpr = 3,
}) async {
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
    final img = await grab(tester);
    await unmountShell(tester);
    return img;
  } finally {
    debugDefaultTargetPlatformOverride = null;
    tester.view.reset();
    tester.platformDispatcher.clearPlatformBrightnessTestValue();
    WidgetsApp.debugAllowBannerOverride = true;
  }
}
