import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saber/components/canvas/pencil_shader.dart';
import 'package:saber/components/kit/kit_pen_art.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/eraser.dart';
import 'package:saber/data/vault/infinite_document.dart';
import 'package:saber/pages/workspace/infinite_canvas.dart';

import '../utils/screen_capture.dart';

/// Writes screenshots of the infinite note with its seven pens (stage 2
/// Task 27) to build/screen-review/t27/app-t27-*.png, with the app's fonts
/// at device pixel ratio 2, 586 wide as the Task 18 captures: the bar over
/// a stroke of each pen, the pen window with the pencil (its opacity row),
/// the highlighter window (its opacity row) and the eraser's kind window on
/// 부분. Runs only with PIV_CAPTURE=1.
final _capture = Platform.environment['PIV_CAPTURE'] == '1';
final _outDir = captureDir('build/screen-review/t27');
const _page = 420.0;

/// A wavy stroke of each pen, the fine pen's dotted.
final _document = InfiniteDocument(
  strokes: [
    for (final (i, tool) in InfiniteInkTool.values.indexed)
      InfiniteStroke(
        id: 'pen-$i',
        tool: tool,
        color: tool.isHighlighter ? 0xffffd400 : 0xff1f2329,
        width: tool.isHighlighter ? 12.5 : 3,
        style: tool == InfiniteInkTool.finePen
            ? const StrokeStyle(lineStyle: KitPenDash.dot)
            : const StrokeStyle(),
        points: [
          for (var x = 60.0; x <= 400; x += 8)
            InfinitePoint(
              x,
              130 + 40.0 * i + (x % 48 < 24 ? 4 : -4),
              pressure: .5 + .4 * ((x - 60) / 340),
            ),
        ],
      ),
  ],
);

void main() {
  FlavorConfig.setup();
  setUpAll(PencilShader.init);

  /// The infinite note on the screen; [then] runs, and `[file].png` is
  /// written.
  Future<void> shoot(
    WidgetTester tester,
    String file, {
    Future<void> Function()? then,
  }) async {
    await tester.runAsync(loadCaptureFonts);
    const size = Size(586, 46 + _page);
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    stows.editorToolbarTools.value = const [];
    stows.pageToolbarLayout.value = const [];
    stows.editorGestureMode.value = false;
    stows.floatingBarPosition.value = 'top';
    stows.penPanelCollapsed.value = false;
    stows.recentColorsPositioned.value = const [];
    stows.eraserMode.value = EraserMode.stroke;
    final boundary = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
            fontFamily: captureLatin,
            fontFamilyFallback: const [captureKorean],
          ),
          home: Material(
            child: InfiniteCanvas(
              initialDocument: _document,
              onSave: (_) async {},
              autosaveDelay: const Duration(hours: 1),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await then?.call();
    await tester.pumpAndSettle();
    debugDisableShadows = false;
    try {
      void mark(RenderObject o) {
        o.markNeedsPaint();
        o.visitChildren(mark);
      }

      mark(boundary.currentContext!.findRenderObject()!);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await tester.pump();
      await tester.runAsync(() async {
        final object =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final image = await object.toImage(pixelRatio: 2);
        final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
        Directory(_outDir).createSync(recursive: true);
        File('$_outDir/$file.png').writeAsBytesSync(png.buffer.asUint8List());
        image.dispose();
      });
    } finally {
      debugDisableShadows = true;
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(ValueKey(key)));
    await tester.pumpAndSettle();
  }

  group('infinite pens captures', skip: !_capture, () {
    testWidgets('bar', (tester) => shoot(tester, 'app-t27-bar'));
    testWidgets(
      'pen window, pencil',
      (tester) => shoot(
        tester,
        'app-t27-penpanel-pencil',
        then: () async {
          // the pen slot opens the pen window, where the pencil is chosen
          await tap(tester, 'floating-bar-slot-pen');
          await tap(tester, 'pen-panel-pen-pencil');
        },
      ),
    );
    testWidgets(
      'highlighter window',
      (tester) => shoot(
        tester,
        'app-t27-penpanel-highlighter',
        then: () async {
          await tap(tester, 'floating-bar-slot-highlighter');
          await tap(tester, 'floating-bar-slot-highlighter');
        },
      ),
    );
    testWidgets(
      'eraser kind, partial',
      (tester) => shoot(
        tester,
        'app-t27-eraser-partial',
        then: () async {
          stows.eraserMode.value = EraserMode.partial;
          await tap(tester, 'editor-tool-eraser');
          await tap(tester, 'floating-bar-eraser-kind');
        },
      ),
    );
  });
}
