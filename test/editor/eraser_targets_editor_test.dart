import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart'
    show Document, FlutterQuillLocalizations, QuillController;
import 'package:flutter_test/flutter_test.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/components/canvas/canvas_image.dart';
import 'package:saber/components/canvas/image/editor_image.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/editor/text_box.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/eraser.dart';
import 'package:saber/data/tools/eraser_targets.dart';
import 'package:saber/data/tools/pen.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/editor/editor.dart';
import 'package:sbn/tool_id.dart';

import '../utils/test_mock_channel_handlers.dart';

/// A 1 x 1 transparent PNG.
final _photoBytes = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, //
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, //
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00, //
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00, //
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49, //
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82, //
]);

/// The eraser's 「지울 대상」 사진 and 글상자 in the editor: off, the stroke
/// eraser passes over them; on, it rubs them out whole, and one drag is one
/// undo step that puts each back at its place.
void main() {
  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    setupMockPathProvider();
    setupMockPrinting();
    setupMockWindowManager();
    FlavorConfig.setup();
    await FileManager.init();
  });

  var mounts = 0;

  Future<EditorState> mountEditor(WidgetTester tester) async {
    const size = Size(1200, 2000);
    final previousLayout = stows.pageToolbarLayout.value;
    final previousTool = stows.lastTool.value;
    final previousMode = stows.eraserMode.value;
    final previousFinger = stows.editorFingerDrawing.value;
    stows.pageToolbarLayout.value = const [];
    stows.lastTool.value = stows.lastTool.defaultValue;
    stows.eraserMode.value = EraserMode.stroke;
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      stows.pageToolbarLayout.value = previousLayout;
      stows.lastTool.value = previousTool;
      stows.eraserMode.value = previousMode;
      stows.editorFingerDrawing.value = previousFinger;
      stows.eraserTargets.value = stows.eraserTargets.defaultValue;
      stows.eraserObjectTargets.value = stows.eraserObjectTargets.defaultValue;
      Pen.currentStroke = null;
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(size: size),
        child: TranslationProvider(
          child: MaterialApp(
            localizationsDelegates: const [FlutterQuillLocalizations.delegate],
            home: Editor(
              // each test its own note
              path: '/eraser-targets-${mounts++}',
              onSaveSnapshot: (_, _) async {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return tester.state<EditorState>(find.byType(Editor));
  }

  /// A line at [y], x 300 to 700.
  Stroke line(EditorState editor, double y) => Stroke(
    color: Colors.black,
    pressureEnabled: false,
    options: Pen.defaultOptions.copyWith(),
    pageIndex: 0,
    page: editor.coreInfo.pages.first,
    toolId: ToolId.ballpointPen,
  )..addPoints([Offset(300, y), Offset(500, y), Offset(700, y)]);

  EditorImage photo(EditorState editor, Rect at) => PngEditorImage(
    id: editor.coreInfo.nextImageId++,
    assetCache: editor.coreInfo.assetCache,
    extension: '.png',
    imageProvider: MemoryImage(_photoBytes),
    pageIndex: 0,
    pageSize: editor.coreInfo.pages.first.size,
    onMoveImage: null,
    onDeleteImage: null,
    onMiscChange: null,
    newImage: false,
    dstRect: at,
  );

  TextBox box(String id, Rect at, {bool fixedHeight = true}) => TextBox(
    id: id,
    rect: at,
    fixedHeight: fixedHeight,
    quill: QuillStruct(
      controller: QuillController(
        document: Document()..insert(0, 'note $id'),
        selection: const TextSelection.collapsed(offset: 0),
      ),
      focusNode: FocusNode(),
    ),
  );

  Future<void> show(WidgetTester tester, EditorState editor) async {
    // ignore: invalid_use_of_protected_member
    editor.setState(() {});
    await tester.pumpAndSettle();
  }

  Future<void> takeEraser(WidgetTester tester, EditorState editor) async {
    editor.rebuild(() => editor.currentTool = Eraser());
    await tester.pumpAndSettle();
  }

  /// Rubs with the stylus through [points] of the first page.
  Future<void> rub(
    WidgetTester tester,
    EditorState editor,
    List<Offset> points,
  ) async {
    final page = editor.coreInfo.pages.first;
    final gesture = await tester.startGesture(
      page.renderBox!.localToGlobal(points.first),
      kind: PointerDeviceKind.stylus,
    );
    var time = 0;
    for (final point in points.skip(1)) {
      time += 16;
      await gesture.moveTo(
        page.renderBox!.localToGlobal(point),
        timeStamp: Duration(milliseconds: time),
      );
    }
    await gesture.up(timeStamp: Duration(milliseconds: time + 10));
    await tester.pumpAndSettle();
  }

  /// A picture lets its image go 5 s after it leaves the screen; that timer
  /// must have run by the test's end.
  Future<void> close(WidgetTester tester, EditorState editor) async {
    editor.cancelAutosaveAndMarkSaved();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  }

  Matcher sameAs<T>(List<T> items) =>
      pairwiseCompare<T, T>(items, identical, 'the same object');

  testWidgets('with 사진 off the stroke eraser passes over a photo and it '
      'stays', (tester) async {
    final editor = await mountEditor(tester);
    final page = editor.coreInfo.pages.first;
    final kept = photo(editor, const Rect.fromLTWH(400, 400, 200, 200));
    final strokes = [line(editor, 500)];
    page.images.add(kept);
    page.strokes.addAll(strokes);
    await show(tester, editor);
    await takeEraser(tester, editor);
    expect(stows.eraserObjectTargets.value, isEmpty);

    // across the photo, and across the line that runs through it
    await rub(tester, editor, const [
      Offset(500, 420),
      Offset(500, 500),
      Offset(500, 580),
    ]);
    expect(page.strokes, isEmpty, reason: 'the eraser did rub');
    expect(page.images, sameAs([kept]));
    // the undo step holds the line only
    final swap = editor.history.peekUndo().swaps!.single.swap;
    expect(swap.removedImages, isEmpty);
    await close(tester, editor);
  });

  testWidgets('with 글상자 on rubbing a box removes it and one undo brings it '
      'back', (tester) async {
    final editor = await mountEditor(tester);
    EraserTargets.set(StrokeKind.textBox, true);
    final page = editor.coreInfo.pages.first;
    final boxes = [
      box('a', const Rect.fromLTWH(100, 100, 300, 80)),
      box('b', const Rect.fromLTWH(100, 400, 300, 80)),
      box('c', const Rect.fromLTWH(100, 700, 300, 80)),
    ];
    page.textBoxes.addAll(boxes);
    await show(tester, editor);
    await takeEraser(tester, editor);
    final before = editor.history.canUndo ? editor.history.peekUndo() : null;

    // over the middle box only
    await rub(tester, editor, const [Offset(200, 430), Offset(260, 440)]);
    expect(page.textBoxes, sameAs([boxes[0], boxes[2]]));
    expect(find.byKey(ObjectKey(boxes[1])), findsNothing);
    expect(boxes[1].quill.controller.document.toPlainText(), 'note b\n');

    editor.undo();
    await tester.pumpAndSettle();
    expect(page.textBoxes, sameAs(boxes));
    if (before != null) expect(editor.history.peekUndo(), same(before));
    // it is shown again
    expect(find.byKey(ObjectKey(boxes[1])), findsOneWidget);
    await close(tester, editor);
  });

  testWidgets('one drag that erases strokes, a photo and a box is one undo '
      'step', (tester) async {
    final editor = await mountEditor(tester);
    // as the window turns them on: the strokes stay on
    EraserTargets.set(StrokeKind.image, true);
    EraserTargets.set(StrokeKind.textBox, true);
    final page = editor.coreInfo.pages.first;
    // the drag goes down x 500: through the second of each
    final strokes = [line(editor, 200), line(editor, 900), line(editor, 1300)];
    final photos = [
      photo(editor, const Rect.fromLTWH(800, 100, 200, 200)),
      photo(editor, const Rect.fromLTWH(450, 300, 100, 100)),
      photo(editor, const Rect.fromLTWH(800, 500, 200, 200)),
    ];
    final boxes = [
      box('a', const Rect.fromLTWH(800, 900, 300, 80)),
      box('b', const Rect.fromLTWH(400, 1000, 300, 80)),
      box('c', const Rect.fromLTWH(800, 1100, 300, 80)),
    ];
    // strokes[0] at y 200 and strokes[2] at y 1300 are out of the way
    page.strokes.addAll(strokes);
    page.images.addAll(photos);
    page.textBoxes.addAll(boxes);
    await show(tester, editor);
    await takeEraser(tester, editor);
    final canUndoBefore = editor.history.canUndo;
    final before = canUndoBefore ? editor.history.peekUndo() : null;

    await rub(tester, editor, [
      for (var y = 320.0; y <= 1060; y += 20) Offset(500, y),
    ]);
    expect(page.strokes, sameAs([strokes[0], strokes[2]]));
    expect(page.images, sameAs([photos[0], photos[2]]));
    expect(page.textBoxes, sameAs([boxes[0], boxes[2]]));
    final swap = editor.history.peekUndo().swaps!.single.swap;
    expect(swap.removedStrokes, [(1, strokes[1])]);
    expect(swap.removedImages, [(1, photos[1])]);
    expect(swap.removedTextBoxes, [(1, boxes[1])]);

    // one undo puts all three back, each at its place
    editor.undo();
    await tester.pumpAndSettle();
    expect(page.strokes, sameAs(strokes));
    expect(page.images, sameAs(photos));
    expect(page.textBoxes, sameAs(boxes));
    expect(editor.history.canUndo, canUndoBefore);
    if (before != null) expect(editor.history.peekUndo(), same(before));
    // and one redo takes them off again
    editor.redo();
    await tester.pumpAndSettle();
    expect(page.strokes, sameAs([strokes[0], strokes[2]]));
    expect(page.images, sameAs([photos[0], photos[2]]));
    expect(page.textBoxes, sameAs([boxes[0], boxes[2]]));
    await close(tester, editor);
  });

  testWidgets('the partial eraser rubs a photo and a box out whole too', (
    tester,
  ) async {
    final editor = await mountEditor(tester);
    stows.eraserMode.value = EraserMode.partial;
    EraserTargets.set(StrokeKind.image, true);
    EraserTargets.set(StrokeKind.textBox, true);
    final page = editor.coreInfo.pages.first;
    final photos = [
      photo(editor, const Rect.fromLTWH(450, 300, 100, 100)),
      photo(editor, const Rect.fromLTWH(800, 300, 100, 100)),
    ];
    final boxes = [
      box('a', const Rect.fromLTWH(400, 600, 300, 80)),
      box('b', const Rect.fromLTWH(800, 600, 300, 80)),
    ];
    page.images.addAll(photos);
    page.textBoxes.addAll(boxes);
    await show(tester, editor);
    await takeEraser(tester, editor);

    // down through the first photo and into the first box
    await rub(tester, editor, [
      for (var y = 290.0; y <= 640; y += 10) Offset(500, y),
    ]);
    expect(page.images, sameAs([photos[1]]));
    expect(page.textBoxes, sameAs([boxes[1]]));
    editor.undo();
    await tester.pumpAndSettle();
    expect(page.images, sameAs(photos));
    expect(page.textBoxes, sameAs(boxes));
    await close(tester, editor);
  });

  testWidgets('a fast partial drag rubs out a small photo and a one-line box '
      'between two of its points', (tester) async {
    final editor = await mountEditor(tester);
    stows.eraserMode.value = EraserMode.partial;
    EraserTargets.set(StrokeKind.image, true);
    EraserTargets.set(StrokeKind.textBox, true);
    final page = editor.coreInfo.pages.first;
    final small = photo(editor, const Rect.fromLTWH(490, 400, 20, 20));
    final oneLine = box(
      'a',
      const Rect.fromLTWH(350, 600, 300, 0),
      fixedHeight: false,
    );
    page.images.add(small);
    page.textBoxes.add(oneLine);
    await show(tester, editor);
    await takeEraser(tester, editor);
    // a line of text: it ends well before the next point (700)
    expect(oneLine.rect.height, inInclusiveRange(1, 80));

    // each step 200: the photo and the box lie between two points, more
    // than the eraser's size (10) from each
    await rub(tester, editor, const [
      Offset(500, 300),
      Offset(500, 500),
      Offset(500, 700),
    ]);
    expect(page.images, isEmpty);
    expect(page.textBoxes, isEmpty);
    editor.undo();
    await tester.pumpAndSettle();
    expect(page.images, sameAs([small]));
    expect(page.textBoxes, sameAs([oneLine]));
    await close(tester, editor);
  });

  testWidgets('a box that grows with its text is rubbed out where it is '
      'drawn', (tester) async {
    final editor = await mountEditor(tester);
    EraserTargets.set(StrokeKind.textBox, true);
    final page = editor.coreInfo.pages.first;
    final grows = box(
      'a',
      const Rect.fromLTWH(100, 400, 300, 0),
      fixedHeight: false,
    )..quill.controller.document.insert(0, 'line two\nline three\n');
    page.textBoxes.add(grows);
    await show(tester, editor);
    await takeEraser(tester, editor);
    // the screen gave it the height it draws: three lines
    final drawn = grows.rect;
    expect(drawn.height, greaterThan(30));

    // near its foot, out of the eraser's reach (10) from its top
    final y = drawn.bottom - 5;
    await rub(tester, editor, [Offset(200, y), Offset(240, y)]);
    expect(page.textBoxes, isEmpty);
    await close(tester, editor);
  });

  testWidgets('a second finger during a partial erase puts an erased photo '
      'back and records nothing', (tester) async {
    final editor = await mountEditor(tester);
    stows.editorFingerDrawing.value = true;
    stows.eraserMode.value = EraserMode.partial;
    EraserTargets.set(StrokeKind.image, true);
    final page = editor.coreInfo.pages.first;
    final rubbed = photo(editor, const Rect.fromLTWH(450, 450, 100, 100));
    page.images.add(rubbed);
    await show(tester, editor);
    await takeEraser(tester, editor);
    final canUndo = editor.history.canUndo;
    Offset at(double x, double y) =>
        page.renderBox!.localToGlobal(Offset(x, y));

    // one finger rubs the photo away, then a second finger lands: a pinch,
    // so the first finger's erase is taken back
    final finger = await tester.startGesture(at(300, 500), pointer: 11);
    var time = 0;
    for (final x in const [400.0, 500.0, 600.0, 700.0]) {
      time += 16;
      await finger.moveTo(at(x, 500), timeStamp: Duration(milliseconds: time));
    }
    await tester.pump();
    expect(page.images, isEmpty);
    final second = await tester.startGesture(at(600, 900), pointer: 12);
    await second.moveTo(
      at(650, 960),
      timeStamp: Duration(milliseconds: time + 16),
    );
    await finger.up(timeStamp: Duration(milliseconds: time + 32));
    await second.up(timeStamp: Duration(milliseconds: time + 48));
    await tester.pumpAndSettle();
    expect(page.images, sameAs([rubbed]));
    expect(editor.history.canUndo, canUndo);
    await close(tester, editor);
  });

  /// Draws a loop with the stylus around (200, 200)-(800, 800) of the first
  /// page.
  Future<void> circle(WidgetTester tester, EditorState editor) => rub(
    tester,
    editor,
    const [
      Offset(200, 200),
      Offset(500, 190),
      Offset(800, 200),
      Offset(810, 500),
      Offset(800, 800),
      Offset(500, 810),
      Offset(200, 800),
      Offset(190, 500),
      Offset(200, 210),
    ],
  );

  testWidgets('the circle eraser takes a turned-on photo and box with the '
      'strokes, and one undo brings them back', (tester) async {
    final editor = await mountEditor(tester);
    stows.eraserMode.value = EraserMode.lasso;
    EraserTargets.set(StrokeKind.image, true);
    EraserTargets.set(StrokeKind.textBox, true);
    final page = editor.coreInfo.pages.first;
    // the second of each inside the loop
    final strokes = [line(editor, 100), line(editor, 500), line(editor, 1000)];
    final photos = [
      photo(editor, const Rect.fromLTWH(900, 300, 100, 100)),
      photo(editor, const Rect.fromLTWH(400, 300, 200, 100)),
      photo(editor, const Rect.fromLTWH(900, 600, 100, 100)),
    ];
    final boxes = [
      box('a', const Rect.fromLTWH(850, 100, 300, 80)),
      box('b', const Rect.fromLTWH(400, 600, 200, 80)),
      box('c', const Rect.fromLTWH(850, 900, 300, 80)),
    ];
    page.strokes.addAll(strokes);
    page.images.addAll(photos);
    page.textBoxes.addAll(boxes);
    await show(tester, editor);
    await takeEraser(tester, editor);
    final canUndo = editor.history.canUndo;

    await circle(tester, editor);
    expect(page.strokes, sameAs([strokes[0], strokes[2]]));
    expect(page.images, sameAs([photos[0], photos[2]]));
    expect(page.textBoxes, sameAs([boxes[0], boxes[2]]));

    editor.undo();
    await tester.pumpAndSettle();
    expect(page.strokes, sameAs(strokes));
    expect(page.images, sameAs(photos));
    expect(page.textBoxes, sameAs(boxes));
    expect(editor.history.canUndo, canUndo);
    await close(tester, editor);
  });

  testWidgets('a photo and a box the circle eraser takes leave the screen as '
      'the pen lifts', (tester) async {
    final editor = await mountEditor(tester);
    stows.eraserMode.value = EraserMode.lasso;
    EraserTargets.set(StrokeKind.image, true);
    EraserTargets.set(StrokeKind.textBox, true);
    final page = editor.coreInfo.pages.first;
    final taken = photo(editor, const Rect.fromLTWH(400, 300, 200, 100));
    final boxTaken = box('b', const Rect.fromLTWH(400, 600, 200, 80));
    page.images.add(taken);
    page.textBoxes.add(boxTaken);
    await show(tester, editor);
    await takeEraser(tester, editor);
    final photoShown = find.byWidgetPredicate(
      (widget) => widget is CanvasImage && identical(widget.image, taken),
    );
    final boxShown = find.byKey(ObjectKey(boxTaken));
    expect(photoShown, findsOneWidget);
    expect(boxShown, findsOneWidget);

    // the loop of [circle], drawn by hand so that only one frame follows
    // the lift
    Offset at(Offset point) => page.renderBox!.localToGlobal(point);
    final gesture = await tester.startGesture(
      at(const Offset(200, 200)),
      kind: PointerDeviceKind.stylus,
    );
    var time = 0;
    for (final point in const [
      Offset(500, 190),
      Offset(800, 200),
      Offset(810, 500),
      Offset(800, 800),
      Offset(500, 810),
      Offset(200, 800),
      Offset(190, 500),
      Offset(200, 210),
    ]) {
      time += 16;
      await gesture.moveTo(at(point), timeStamp: Duration(milliseconds: time));
    }
    // frames run while the pen moves: the rebuilds asked for at the pen
    // touch (the drag start, finger drawing turning off) are spent before
    // the lift
    await tester.pump();
    expect(page.images, hasLength(1));
    expect(photoShown, findsOneWidget);
    await gesture.up(timeStamp: Duration(milliseconds: time + 10));
    await tester.pump();
    expect(page.images, isEmpty);
    expect(page.textBoxes, isEmpty);
    expect(photoShown, findsNothing);
    expect(boxShown, findsNothing);
    await close(tester, editor);
  });

  testWidgets('with 사진 off the circle eraser leaves a photo inside the '
      'loop', (tester) async {
    final editor = await mountEditor(tester);
    stows.eraserMode.value = EraserMode.lasso;
    final page = editor.coreInfo.pages.first;
    final strokes = [line(editor, 500)];
    final kept = photo(editor, const Rect.fromLTWH(400, 300, 200, 100));
    page.strokes.addAll(strokes);
    page.images.add(kept);
    await show(tester, editor);
    await takeEraser(tester, editor);

    await circle(tester, editor);
    expect(page.strokes, isEmpty, reason: 'the loop did erase');
    expect(page.images, sameAs([kept]));
    await close(tester, editor);
  });
}
