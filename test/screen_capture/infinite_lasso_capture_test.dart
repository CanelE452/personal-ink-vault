import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saber/components/canvas/pencil_shader.dart';
import 'package:saber/data/actions/app_action_ids.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/ink/ink_clipboard.dart';
import 'package:saber/data/ink/ink_fragment.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/vault/infinite_document.dart';
import 'package:saber/pages/workspace/infinite_canvas.dart';
import 'package:saber/pages/workspace/infinite_clipboard.dart';

import '../utils/screen_capture.dart';
import '../workspace/infinite_canvas_harness.dart' show actionsOf;

/// Writes screenshots of the infinite note's lasso (stage 2 Task 28) to
/// build/screen-review/t28/app-t28-*.png, with the app's fonts at device
/// pixel ratio 2, 586 wide as the Task 27 captures: the lasso bar under
/// the strokes it holds, its ⋯ menu open, the notice line after a paste
/// that left a photo and a text box out, a resize handle half way through
/// its drag, and the copy 복제 made, held with the bar. Runs only with
/// PIV_CAPTURE=1.
final _capture = Platform.environment['PIV_CAPTURE'] == '1';
final _outDir = captureDir('build/screen-review/t28');
const _page = 420.0;

/// Two pen lines and a highlighter over them, in the upper middle.
final _document = InfiniteDocument(
  strokes: [
    for (final (i, y) in const [120.0, 150.0].indexed)
      InfiniteStroke(
        id: 'pen-$i',
        tool: InfiniteInkTool.pen,
        color: 0xff1f2329,
        width: 3,
        points: [
          for (var x = 180.0; x <= 400; x += 8)
            InfinitePoint(x, y + (x % 48 < 24 ? 4 : -4), pressure: .7),
        ],
      ),
    InfiniteStroke(
      id: 'marker',
      tool: InfiniteInkTool.highlighterChisel,
      color: 0xffffd400,
      width: 12.5,
      points: const [InfinitePoint(190, 135), InfinitePoint(390, 135)],
    ),
  ],
);

void main() {
  FlavorConfig.setup();
  setUpAll(PencilShader.init);

  /// The infinite note under [clipboard] on the screen, the lasso holding
  /// its strokes; [then] runs, and `[file].png` is written.
  Future<void> shoot(
    WidgetTester tester,
    String file, {
    Future<void> Function(InkClipboard clipboard)? then,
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
    stows.selectRectangle.value = false;
    stows.selectInk.value = true;
    stows.selectHighlighter.value = true;
    final clipboard = InkClipboard(bridge: const NoSystemClipboard());
    addTearDown(clipboard.dispose);
    final boundary = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: InkClipboardScope(
          clipboard: clipboard,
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
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('editor-tool-lasso')));
    await tester.pumpAndSettle();
    final origin = tester.getTopLeft(
      find.byKey(const ValueKey('infinite-surface')),
    );
    final gesture = await tester.createGesture(kind: PointerDeviceKind.stylus);
    await gesture.down(origin + const Offset(160, 90));
    for (final point in const [
      Offset(420, 90),
      Offset(420, 175),
      Offset(160, 175),
      Offset(160, 90),
    ]) {
      await gesture.moveTo(origin + point);
    }
    await gesture.up();
    await tester.pumpAndSettle();
    await then?.call(clipboard);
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

  group('infinite lasso captures', skip: !_capture, () {
    testWidgets('bar', (tester) => shoot(tester, 'app-t28-bar'));
    testWidgets(
      'more menu',
      (tester) => shoot(
        tester,
        'app-t28-more',
        then: (_) async {
          await tester.tap(find.byKey(const ValueKey('lasso-bar-more')));
          await tester.pumpAndSettle();
        },
      ),
    );
    testWidgets(
      'paste notice',
      (tester) => shoot(
        tester,
        'app-t28-notice',
        then: (clipboard) async {
          final strokes = fragmentOfInfinite(
            _document.strokes.take(2).toList(),
          );
          await clipboard.copy(
            InkFragment(
              strokes: strokes.strokes,
              images: const [
                {'id': 0, 'a': 0},
              ],
              imageBytes: const [],
              textBoxes: const [
                {'id': 'box'},
              ],
              bounds: strokes.bounds,
            ),
          );
          actionsOf(tester).run(
            AppActionIds.paste,
            tester.element(find.byType(InfiniteCanvas)),
          );
          await tester.pumpAndSettle();
        },
      ),
    );
    testWidgets('resize while dragging', (tester) async {
      TestGesture? drag;
      await shoot(
        tester,
        'app-t28-resize',
        then: (_) async {
          actionsOf(tester).run(
            AppActionIds.resizeSelection,
            tester.element(find.byType(InfiniteCanvas)),
          );
          await tester.pumpAndSettle();
          drag = await tester.startGesture(
            tester.getCenter(find.byKey(const ValueKey('resize-handle-se'))),
          );
          await drag!.moveBy(const Offset(30, 10));
          await tester.pump();
          await drag!.moveBy(const Offset(30, 10));
          await tester.pump();
        },
      );
      await drag?.up();
    });
    testWidgets(
      'duplicate, held with the bar',
      (tester) => shoot(
        tester,
        'app-t28-bar-dupdel',
        then: (_) async {
          await tester.tap(find.byKey(const ValueKey('lasso-bar-duplicate')));
          await tester.pumpAndSettle();
        },
      ),
    );
  });
}
