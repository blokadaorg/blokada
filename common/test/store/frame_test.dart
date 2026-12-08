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

/// The words on the last laid-out line: the line holding the last character.
List<String> _lastLineWords(TextPainter painter, String text) {
  final lines = painter.computeLineMetrics();
  final range = painter.getLineBoundary(TextPosition(offset: text.length - 1));
  final last = painter.getBoxesForSelection(
    TextSelection(baseOffset: range.start, extentOffset: range.end),
  );
  // The range must sit on the last line, not an earlier one.
  final line = lines.last;
  expect(
    last.first.toRect().center.dy,
    inInclusiveRange(line.baseline - line.height, line.baseline + line.descent),
  );
  return text.substring(range.start, range.end).trim().split(RegExp(r'\s+'));
}

Future<ui.Image> _solidCapture(Size size) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawRect(Offset.zero & size, Paint()..color = const Color(0xFF2E7D32));
  return recorder.endRecording().toImage(size.width.round(), size.height.round());
}

void main() {
  group('balancedWidth', () {
    testWidgets('narrows a caption that ends on one word', (tester) async {
      await tester.runAsync(loadFonts);
      const text = 'See who tries to track you';
      const maxWidth = 1707.0;
      final style = _style(150);
      final full = _layout(text, style, maxWidth);
      final lineCount = full.computeLineMetrics().length;
      expect(lineCount, greaterThan(1));
      expect(_lastLineWords(full, text), [
        'you',
      ], reason: 'precondition: full width orphans a word');

      final width = balancedWidth(text, style, maxWidth);
      expect(width, lessThan(maxWidth));
      expect(width, greaterThanOrEqualTo(maxWidth * 0.6));
      final painter = _layout(text, style, width);
      expect(painter.computeLineMetrics().length, lineCount);
      expect(_lastLineWords(painter, text).length, greaterThanOrEqualTo(2));
    });

    testWidgets('keeps full width when no narrower width avoids the orphan', (tester) async {
      await tester.runAsync(loadFonts);
      // Two equal long words: wrapped, the last line is always one word.
      const word = 'Supercalifragilistic';
      const text = '$word $word';
      final style = _style(150);
      final wordWidth = _layout(word, style, double.infinity).width;
      final maxWidth = wordWidth * 1.8;
      final full = _layout(text, style, maxWidth);
      expect(full.computeLineMetrics().length, 2);
      expect(_lastLineWords(full, text), [word]);

      expect(balancedWidth(text, style, maxWidth), maxWidth);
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
