import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../golden/golden_tools.dart';
import 'frame.dart';

TextStyle _style(double size) =>
    TextStyle(fontFamily: 'Roboto', fontWeight: FontWeight.w900, fontSize: size, height: 1.05);

TextPainter _layout(String text, TextStyle style, double width) => TextPainter(
  text: TextSpan(text: text, style: style),
  textDirection: TextDirection.ltr,
)..layout(maxWidth: width);

Future<ui.Image> _solidCapture(Size size) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawRect(Offset.zero & size, Paint()..color = const Color(0xFF2E7D32));
  return recorder.endRecording().toImage(size.width.round(), size.height.round());
}

void main() {
  group('balancedWidth', () {
    testWidgets('leaves at least two words on the last line', (tester) async {
      await tester.runAsync(loadFonts);
      const text = 'See who tries to track you';
      final style = _style(150);
      final full = _layout(text, style, 1707);
      expect(full.computeLineMetrics().length, greaterThan(1));

      final width = balancedWidth(text, style, 1707);
      final painter = _layout(text, style, width);
      final lines = painter.computeLineMetrics();
      expect(lines.length, full.computeLineMetrics().length);
      final lastStart = painter.getPositionForOffset(Offset(0, lines.last.baseline)).offset;
      final lastLine = text.substring(lastStart).trim();
      expect(lastLine.split(' ').length, greaterThanOrEqualTo(2), reason: 'last line: $lastLine');
    });

    testWidgets('keeps a one-line caption at full width', (tester) async {
      await tester.runAsync(loadFonts);
      expect(balancedWidth('Blocks ads', _style(150), 1707), 1707);
    });
  });

  group('renderStoreFrame', () {
    for (final target in [duoOuterTarget, duoInnerTarget]) {
      for (final theme in StoreTheme.values) {
        testWidgets('${theme.name} ${target.device.name}', (tester) async {
          await tester.runAsync(loadFonts);
          final dir = Directory.systemTemp.createTempSync('store_frame_');
          addTearDown(() => dir.deleteSync(recursive: true));
          final capture = (await tester.runAsync(
            () => _solidCapture(target.device.flutterSize * 3),
          ))!;
          final out = File('${dir.path}/frame.png');

          await renderStoreFrame(
            tester,
            StoreFrame(
              theme: theme,
              target: target,
              capture: capture,
              title: 'Block *adult content* and apps',
              subtitle: theme == StoreTheme.six ? 'Your private weekly report' : null,
            ),
            target.pixels,
            out,
          );

          final size = (await tester.runAsync(() async {
            final codec = await ui.instantiateImageCodec(out.readAsBytesSync());
            final frame = await codec.getNextFrame();
            return Size(frame.image.width.toDouble(), frame.image.height.toDouble());
          }))!;
          expect(size, target.pixels);
        });
      }
    }
  });
}
