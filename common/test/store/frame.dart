import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'capture.dart';
import 'captions.dart';

/// The look of a store frame: Blokada 6 or Family.
enum StoreTheme { six, family }

/// A store screenshot slot: the device the app is captured on and the image size.
class StoreTarget {
  const StoreTarget(this.device, this.pixels);

  final StoreDevice device;
  final Size pixels;
}

const duoOuterTarget = StoreTarget(duoOuter, Size(1398, 2034));
const duoInnerTarget = StoreTarget(duoInner, Size(2007, 2853));
const duoInnerLandscapeTarget = StoreTarget(duoInnerLandscape, Size(2853, 2007));
const storeTargets = [duoOuterTarget, duoInnerTarget, duoInnerLandscapeTarget];

/// The targets `make store-screenshots` renders for upload. Landscape inner
/// waits for a wide Home layout; its captures stay checked as goldens.
const publishedTargets = [duoOuterTarget, duoInnerTarget];

/// Where the caption and the phone sit on a target, in store pixels. With
/// [captionWidth] set, the caption is a column of that width at [captionSide],
/// centred vertically beside the phone; otherwise it spans the top.
class _Layout {
  const _Layout({
    required this.captionTop,
    required this.captionSize,
    double? captionMinSize,
    required this.captionSide,
    this.captionWidth,
    required this.phoneTop,
    required this.phoneLeft,
    required this.scale,
    required this.bezel,
    required this.radius,
    required this.tilt,
    this.shadow = _shadow,
  }) : captionMinSize = captionMinSize ?? captionSize;

  final double captionTop, captionSize, captionSide;

  /// The caption shrinks down to this size while its last line is one word.
  final double captionMinSize;
  final double? captionWidth;
  final double phoneTop, phoneLeft, scale, bezel, radius, tilt;
  final List<BoxShadow> shadow;
}

_Layout _layoutFor(StoreTarget target, StoreTheme theme) {
  final straight = theme == StoreTheme.family;
  if (target.device.isLandscape) {
    // Caption in the left third, the screen in the right two thirds, no bezel.
    const scale = 2.0, side = 120.0, gap = 90.0;
    final size = target.device.logical * scale;
    final left = target.pixels.width - side - size.width;
    return _Layout(
      captionTop: 0,
      captionSize: 110,
      // The column is narrow: long words leave a lone last word at full size.
      captionMinSize: 86,
      captionSide: side,
      captionWidth: left - side - gap,
      phoneTop: (target.pixels.height - size.height) / 2,
      phoneLeft: left,
      scale: scale,
      bezel: 0,
      radius: 40,
      tilt: 0,
      // The whole screen shows, so a soft shadow: the default reads as a slab below it.
      shadow: _softShadow,
    );
  }
  switch (target.device.bar) {
    case BarStyle.duoColumn:
      const scale = 2.0, bezel = 12.0;
      final centred = (target.pixels.width - (target.device.logical.width + bezel * 2) * scale) / 2;
      return _Layout(
        captionTop: 120,
        captionSize: 110,
        captionSide: 96,
        phoneTop: straight ? 640 : 700,
        phoneLeft: straight ? centred : 230,
        scale: scale,
        bezel: bezel,
        radius: 44,
        tilt: straight ? 0 : -0.12,
      );
    case BarStyle.duoCorner:
      const scale = 2.42;
      final centred = (target.pixels.width - target.device.logical.width * scale) / 2;
      return _Layout(
        captionTop: 190,
        captionSize: 150,
        captionSide: 150,
        phoneTop: straight ? 700 : 760,
        phoneLeft: centred,
        scale: scale,
        bezel: 0,
        radius: 36,
        tilt: 0,
      );
  }
}

const _sixBackground = BoxDecoration(
  gradient: LinearGradient(
    begin: Alignment(-0.6, -1),
    end: Alignment(0.6, 1),
    colors: [Color(0xFFFF9A3C), Color(0xFFF2682A), Color(0xFFD9472B)],
    stops: [0, 0.55, 1],
  ),
);

const _familyAccent = Color(0xFF8F7CFF);

/// Black at the top, fading into purple and blue at the bottom.
const _familyBackground = Stack(
  fit: StackFit.expand,
  children: [
    DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: [Color(0xFF5B2A86), Color(0xFF1E4FD8)]),
      ),
    ),
    DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.black, Colors.black, Color(0x00000000)],
          stops: [0, 0.4, 1],
        ),
      ),
    ),
  ],
);

const _shadow = [BoxShadow(color: Color(0x66000000), blurRadius: 40, offset: Offset(0, 20))];
const _softShadow = [BoxShadow(color: Color(0x4D000000), blurRadius: 36, offset: Offset(0, 6))];

/// The narrowest width, searched down from [maxWidth] in 8 px steps and never below
/// `maxWidth * 0.6` or the widest word (so no word breaks), that keeps the line count of [maxWidth] and leaves at least two
/// words on the last line. Returns [maxWidth] when no such width exists.
double balancedWidth(String text, TextStyle style, double maxWidth) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
  );
  try {
    painter.layout(maxWidth: maxWidth);
    final lineCount = painter.computeLineMetrics().length;
    if (lineCount <= 1) return maxWidth;

    var widestWord = 0.0;
    for (final word in text.split(RegExp(r'\s+'))) {
      final p = TextPainter(
        text: TextSpan(text: word, style: style),
        textDirection: TextDirection.ltr,
      )..layout();
      widestWord = widestWord > p.width ? widestWord : p.width;
      p.dispose();
    }

    double? best;
    for (var w = maxWidth; w >= maxWidth * 0.6 && w >= widestWord; w -= 8) {
      painter.layout(maxWidth: w);
      if (painter.computeLineMetrics().length != lineCount) break;
      final last = painter.getLineBoundary(TextPosition(offset: text.length));
      final words = text.substring(last.start, last.end).trim().split(RegExp(r'\s+'));
      if (words.length >= 2) best = w;
    }
    return best ?? maxWidth;
  } finally {
    painter.dispose();
  }
}

/// Whether [text] laid out at [width] wraps and ends on a line of one word.
bool endsOnOneWord(String text, TextStyle style, double width) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
  );
  try {
    painter.layout(maxWidth: width);
    if (painter.computeLineMetrics().length <= 1) return false;
    final last = painter.getLineBoundary(TextPosition(offset: text.length));
    return text.substring(last.start, last.end).trim().split(RegExp(r'\s+')).length < 2;
  } finally {
    painter.dispose();
  }
}

const _barText = TextStyle(
  fontFamily: 'Roboto',
  fontWeight: FontWeight.w600,
  fontSize: 17,
  color: Colors.white,
);

const _signal = Icon(CupertinoIcons.antenna_radiowaves_left_right, color: Colors.white, size: 18);
const _wifi = Icon(Icons.wifi, color: Colors.white, size: 20);
const _battery = Icon(CupertinoIcons.battery_full, color: Colors.white, size: 24);

/// The system status bar, drawn where [device] really puts it. Place it in a
/// [Stack] the size of the device screen, in points.
class StoreStatusBar extends StatelessWidget {
  const StoreStatusBar({super.key, required this.device});

  final StoreDevice device;

  @override
  Widget build(BuildContext context) {
    switch (device.bar) {
      case BarStyle.duoColumn:
        // Outer display: camera, time and icons stacked in the right-edge column.
        return Positioned(
          top: 28,
          right: 0,
          width: device.right,
          child: Column(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: const BoxDecoration(
                  color: Colors.black,
                  shape: BoxShape.circle,
                  boxShadow: [BoxShadow(color: Color(0x33FFFFFF), spreadRadius: 1)],
                ),
              ),
              const SizedBox(height: 18),
              const Text('9:41', style: _barText),
              const SizedBox(height: 8),
              _signal,
              const SizedBox(height: 6),
              _wifi,
              const SizedBox(height: 6),
              _battery,
            ],
          ),
        );
      case BarStyle.duoCorner:
        // Inner display, portrait: a small cluster in the top-right corner.
        return const Positioned(
          top: 26,
          right: 26,
          child: Row(
            children: [
              Text('9:41', style: _barText),
              SizedBox(width: 8),
              _signal,
              SizedBox(width: 4),
              _wifi,
              SizedBox(width: 6),
              _battery,
            ],
          ),
        );
    }
  }
}

/// The device screen in points: the capture at the left, the black inset strip,
/// the status bar and the home indicator.
class _Screen extends StatelessWidget {
  const _Screen({required this.capture, required this.device});

  final ui.Image capture;
  final StoreDevice device;

  @override
  Widget build(BuildContext context) {
    final w = device.flutterSize.width;
    return SizedBox.fromSize(
      size: device.logical,
      child: Stack(
        children: [
          const Positioned.fill(child: ColoredBox(color: Colors.black)),
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: w,
            child: RawImage(image: capture, fit: BoxFit.fill, filterQuality: FilterQuality.high),
          ),
          StoreStatusBar(device: device),
          Positioned(
            bottom: 8,
            left: w * 0.33,
            width: w * 0.34,
            height: 5,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.85),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The caption: a bold title, accent spans coloured for Family, and an optional subtitle.
class _Caption extends StatelessWidget {
  const _Caption({
    required this.theme,
    required this.title,
    required this.subtitle,
    required this.size,
    required this.minSize,
    required this.maxWidth,
    required this.centred,
  });

  final StoreTheme theme;
  final String title;
  final String? subtitle;
  final double size, minSize;
  final double maxWidth;
  final bool centred;

  static TextStyle _titleStyle(double size) => TextStyle(
    fontFamily: 'Roboto',
    fontWeight: FontWeight.w900,
    fontSize: size,
    height: 1.05,
    letterSpacing: -0.5,
    color: Colors.white,
  );

  @override
  Widget build(BuildContext context) {
    final family = theme == StoreTheme.family;
    final spans = accentSpans(title);
    final plain = spans.map((s) => s.$1).join();
    // Shrink, down to minSize, while no balanced width avoids a lone last word.
    var fitted = size;
    while (fitted > minSize &&
        endsOnOneWord(
          plain,
          _titleStyle(fitted),
          balancedWidth(plain, _titleStyle(fitted), maxWidth),
        )) {
      fitted -= 2;
    }
    final style = _titleStyle(fitted);
    final subStyle = TextStyle(
      fontFamily: 'Roboto',
      fontWeight: FontWeight.w500,
      fontSize: fitted * 0.42,
      color: Colors.white.withValues(alpha: 0.9),
    );
    final align = centred ? TextAlign.center : TextAlign.left;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: centred ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: balancedWidth(plain, style, maxWidth),
          child: Text.rich(
            TextSpan(
              style: style,
              children: [
                for (final (text, accent) in spans)
                  TextSpan(
                    text: text,
                    style: accent && family ? const TextStyle(color: _familyAccent) : null,
                  ),
              ],
            ),
            textAlign: align,
          ),
        ),
        if (subtitle != null) ...[
          SizedBox(height: fitted * 0.3),
          // Balanced on its own: the title's width would orphan its last word.
          SizedBox(
            width: balancedWidth(subtitle!, subStyle, maxWidth),
            child: Text(subtitle!, textAlign: align, style: subStyle),
          ),
        ],
      ],
    );
  }
}

/// A store screenshot: background, caption and the device around an app [capture]
/// (the dpr-3 image from `captureScreen`). Lay it out at `target.pixels`, dpr 1.
class StoreFrame extends StatelessWidget {
  const StoreFrame({
    super.key,
    required this.theme,
    required this.target,
    required this.capture,
    required this.title,
    this.subtitle,
  });

  final StoreTheme theme;
  final StoreTarget target;
  final ui.Image capture;
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final layout = _layoutFor(target, theme);
    final device = target.device;
    final family = theme == StoreTheme.family;
    final screen = _Screen(capture: capture, device: device);

    final Widget phone = layout.bezel > 0
        ? Container(
            padding: EdgeInsets.all(layout.bezel),
            decoration: BoxDecoration(
              color: const Color(0xFF1B1B1B),
              borderRadius: BorderRadius.circular(layout.radius + layout.bezel),
              boxShadow: _shadow,
            ),
            child: ClipRRect(borderRadius: BorderRadius.circular(layout.radius), child: screen),
          )
        : DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(layout.radius),
              boxShadow: layout.shadow,
            ),
            child: ClipRRect(borderRadius: BorderRadius.circular(layout.radius), child: screen),
          );

    final side = layout.captionWidth != null;
    final captionWidth = layout.captionWidth ?? target.pixels.width - layout.captionSide * 2;
    final caption = _Caption(
      theme: theme,
      title: title,
      subtitle: family ? null : subtitle,
      size: layout.captionSize,
      minSize: layout.captionMinSize,
      maxWidth: captionWidth,
      centred: family && !side,
    );

    return SizedBox.fromSize(
      size: target.pixels,
      child: Stack(
        clipBehavior: Clip.hardEdge,
        children: [
          Positioned.fill(
            child: family ? _familyBackground : const DecoratedBox(decoration: _sixBackground),
          ),
          if (side)
            Positioned(
              left: layout.captionSide,
              width: captionWidth,
              top: 0,
              bottom: 0,
              child: Align(alignment: Alignment.centerLeft, child: caption),
            )
          else
            Positioned(
              left: layout.captionSide,
              right: layout.captionSide,
              top: layout.captionTop,
              child: Align(
                alignment: family ? Alignment.topCenter : Alignment.topLeft,
                child: caption,
              ),
            ),
          Positioned(
            left: layout.phoneLeft,
            top: layout.phoneTop,
            child: Transform.rotate(
              angle: layout.tilt,
              child: Transform.scale(
                scale: layout.scale,
                alignment: Alignment.topLeft,
                child: phone,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Lays [frame] out at [pixels] with dpr 1 and writes it to [out] as a PNG.
Future<void> renderStoreFrame(WidgetTester tester, Widget frame, Size pixels, File out) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = pixels;
  tester.view.padding = FakeViewPadding.zero;
  tester.view.viewPadding = FakeViewPadding.zero;
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: MediaQuery(
        data: MediaQueryData(size: pixels),
        child: frame,
      ),
    ),
  );
  await tester.pump();
  final img = await grab(tester);
  await tester.runAsync(() async {
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    await out.create(recursive: true);
    await out.writeAsBytes(bytes!.buffer.asUint8List());
  });
  img.dispose();
}
