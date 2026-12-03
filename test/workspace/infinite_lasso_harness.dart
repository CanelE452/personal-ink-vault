import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/data/actions/app_action_ids.dart';
import 'package:saber/data/ink/ink_clipboard.dart';
import 'package:saber/data/vault/infinite_document.dart';
import 'package:saber/pages/workspace/infinite_canvas.dart';
import 'package:sbn/has_size.dart';
import 'package:sbn/tool_id.dart';

import '../editor/lasso_clipboard_harness.dart' as ed;
import 'infinite_canvas_harness.dart';

// What the infinite note's lasso tests share (stage 2 Task 28): the note
// on an 800 x 600 screen under a clipboard, its actions, a lasso loop, its
// layers' painters, a picture's size and an editor stroke.

/// The infinite note under [clipboard] on an 800 x 600 screen.
Future<GlobalKey<InfiniteCanvasState>> openInfinite(
  WidgetTester tester,
  InkClipboard clipboard, {
  InfiniteDocument initial = const InfiniteDocument.empty(),
  InfiniteViewport viewport = const InfiniteViewport(),
  String? title,
}) async {
  resetInkSettings();
  const size = Size(800, 600);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final key = GlobalKey<InfiniteCanvasState>();
  await tester.pumpWidget(
    InkClipboardScope(
      clipboard: clipboard,
      child: MediaQuery(
        data: const MediaQueryData(size: size),
        child: MaterialApp(
          home: Scaffold(
            body: InfiniteCanvas(
              key: key,
              initialDocument: initial,
              initialViewport: viewport,
              title: title,
              onSave: (_) async {},
              autosaveDelay: const Duration(hours: 1),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return key;
}

/// Runs the infinite note's action [id] and lets it end.
Future<void> runInfinite(WidgetTester tester, String id) async {
  expect(
    actionsOf(tester).run(id, tester.element(find.byType(InfiniteCanvas))),
    isTrue,
    reason: id,
  );
  await tester.pumpAndSettle();
}

bool canUndo(WidgetTester tester) =>
    actionsOf(tester).lookup(AppActionIds.undo)!.enabled;

/// The painter of the note's layer [key] (`infinite-strokes`,
/// `infinite-active`).
CustomPainter painterOf(WidgetTester tester, String key) => tester
    .widget<CustomPaint>(
      find.descendant(
        of: byKey(key),
        matching: find.byType(CustomPaint),
        matchRoot: true,
      ),
    )
    .painter!;

/// [png]'s width and height.
Future<(int, int)> sizeOf(WidgetTester tester, Uint8List png) async =>
    (await tester.runAsync(() async {
      final codec = await ui.instantiateImageCodec(png);
      final image = (await codec.getNextFrame()).image;
      final size = (image.width, image.height);
      image.dispose();
      codec.dispose();
      return size;
    }))!;

/// Runs the action [id] and waits for the picture it puts on [bridge].
Future<void> runAndPut(
  WidgetTester tester,
  ed.FakeBridge bridge,
  String id,
) async {
  await tester.runAsync(() async {
    final put = bridge.nextPut();
    expect(
      actionsOf(tester).run(id, tester.element(find.byType(InfiniteCanvas))),
      isTrue,
    );
    await put.timeout(const Duration(seconds: 30));
  });
  await tester.pumpAndSettle();
}

Rect boxOf(Iterable<InfiniteStroke> strokes) =>
    strokes.map((s) => s.bounds).reduce((a, b) => a.expandToInclude(b));

/// A lasso loop round [area] (in the surface's coordinates); the lasso
/// taken up first (pressed again, its button opens its window).
Future<void> lassoAround(WidgetTester tester, Rect area) async {
  if (!checked(tester, AppActionIds.toolLasso)) {
    await press(tester, byKey('editor-tool-lasso'));
  }
  await draw(tester, [
    area.topLeft,
    area.topRight,
    area.bottomRight,
    area.bottomLeft,
    area.topLeft,
  ]);
}

Matcher near(Offset expected, [double within = 1e-3]) => predicate<Offset>(
  (o) => (o - expected).distance < within,
  'within $within of $expected',
);

/// An editor stroke of [tool] with [style] on [page], through [points]
/// (x, y, pressure).
Stroke editorStroke(
  HasSize page,
  ToolId tool,
  List<(double, double, double)> points, {
  int colour = 0xff1e5bd8,
  double size = 4,
  bool pressure = true,
  StrokeStyle style = const StrokeStyle(),
}) {
  final stroke = Stroke(
    color: Color(colour),
    pressureEnabled: pressure,
    options: StrokeOptions(size: size, streamline: 0),
    pageIndex: 0,
    page: page,
    toolId: tool,
    style: style,
  );
  for (final (x, y, p) in points) {
    stroke.addPoint(Offset(x, y), p);
  }
  stroke.options.isComplete = true;
  return stroke;
}
