import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_quill/flutter_quill.dart'
    show Document, FlutterQuillLocalizations, QuillController;
import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/components/canvas/canvas_image.dart';
import 'package:saber/components/canvas/image/editor_image.dart';
import 'package:saber/components/canvas/pencil_shader.dart';
import 'package:saber/data/actions/app_action_ids.dart';
import 'package:saber/data/actions/app_action_registry.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/editor_history.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/editor/text_box.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/pen.dart';
import 'package:saber/data/tools/select.dart';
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

/// The whole screen, for reading its pixels.
final _screen = GlobalKey();

const _red = Color(0xFFE53935);
const _blue = Color(0xFF1E5BD8);

/// Where the two crossing lines of a test meet on the first page.
const _crossing = Offset(500, 500);

/// 맨 앞으로 · 맨 뒤로 (lasso ⋯ top row, stage 2 Task 22): what the lasso
/// holds goes over (or under) the rest, any pen over any pen, a highlighter
/// only within its own colour and opacity so it stays under the ink. The
/// order is one undo step, is kept by saving, and alone never raises the
/// note's version (the note key `so` marks it).
void main() {
  setUpAll(PencilShader.init);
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
    final previousRectangle = stows.selectRectangle.value;
    stows.pageToolbarLayout.value = const [];
    stows.lastTool.value = stows.lastTool.defaultValue;
    stows.selectRectangle.value = false;
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      stows.pageToolbarLayout.value = previousLayout;
      stows.lastTool.value = previousTool;
      stows.selectRectangle.value = previousRectangle;
      Select.currentSelect.unselect();
      Pen.currentStroke = null;
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      RepaintBoundary(
        key: _screen,
        child: MediaQuery(
          data: const MediaQueryData(size: size),
          child: TranslationProvider(
            child: MaterialApp(
              localizationsDelegates: const [
                FlutterQuillLocalizations.delegate,
              ],
              home: Editor(
                // each test its own note
                path: '/stack-order-${mounts++}',
                onSaveSnapshot: (_, _) async {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return tester.state<EditorState>(find.byType(Editor));
  }

  /// A straight line from [from] to [to] on the first page.
  Stroke line(
    EditorState editor,
    Offset from,
    Offset to, {
    Color color = Colors.black,
    ToolId tool = ToolId.ballpointPen,
    double size = 12,
  }) {
    final stroke =
        Stroke(
          color: color,
          pressureEnabled: false,
          options: StrokeOptions(size: size, streamline: 0),
          pageIndex: 0,
          page: editor.coreInfo.pages.first,
          toolId: tool,
        )..addPoints([
          for (var i = 0; i <= 10; i++) Offset.lerp(from, to, i / 10)!,
        ]);
    stroke.options.isComplete = true;
    return stroke;
  }

  /// The horizontal and the vertical line through [_crossing].
  Stroke across(EditorState editor, Color color, {ToolId? tool}) => line(
    editor,
    const Offset(300, 500),
    const Offset(700, 500),
    color: color,
    tool: tool ?? ToolId.ballpointPen,
  );
  Stroke down(EditorState editor, Color color, {ToolId? tool}) => line(
    editor,
    const Offset(500, 300),
    const Offset(500, 700),
    color: color,
    tool: tool ?? ToolId.ballpointPen,
  );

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

  TextBox box(String id, Rect at, String text) => TextBox(
    id: id,
    rect: at,
    quill: QuillStruct(
      controller: QuillController(
        document: Document()..insert(0, text),
        selection: const TextSelection.collapsed(offset: 0),
      ),
      focusNode: FocusNode(),
    ),
  );

  /// The first page with [strokes], [images] and [boxes] on it, drawn.
  Future<EditorPage> put(
    WidgetTester tester,
    EditorState editor, {
    List<Stroke> strokes = const [],
    List<EditorImage> images = const [],
    List<TextBox> boxes = const [],
  }) async {
    final page = editor.coreInfo.pages.first;
    page.strokes.addAll(strokes);
    page.images.addAll(images);
    page.textBoxes.addAll(boxes);
    // ignore: invalid_use_of_protected_member
    editor.setState(() {});
    await tester.pumpAndSettle();
    return page;
  }

  /// Takes the lasso and loops around [loop] of the first page with the
  /// stylus.
  Future<void> lassoAround(
    WidgetTester tester,
    EditorState editor,
    Rect loop,
  ) async {
    editor.rebuild(() => editor.currentTool = Select.currentSelect);
    await tester.pump();
    final page = editor.coreInfo.pages.first;
    final gesture = await tester.startGesture(
      page.renderBox!.localToGlobal(loop.topLeft),
      kind: PointerDeviceKind.stylus,
    );
    var time = 0;
    for (final point in [
      loop.topCenter,
      loop.topRight,
      loop.centerRight,
      loop.bottomRight,
      loop.bottomCenter,
      loop.bottomLeft,
      loop.centerLeft,
      loop.topLeft + const Offset(0, 2),
    ]) {
      time += 16;
      await gesture.moveTo(
        page.renderBox!.localToGlobal(point),
        timeStamp: Duration(milliseconds: time),
      );
    }
    await gesture.up(timeStamp: Duration(milliseconds: time + 10));
    await tester.pumpAndSettle();
  }

  /// The lasso in hand holding [strokes], [images] and [boxes] of the
  /// first page, as a loop around them leaves it.
  Future<void> pick(
    WidgetTester tester,
    EditorState editor, {
    List<Stroke> strokes = const [],
    List<EditorImage> images = const [],
    List<TextBox> boxes = const [],
  }) async {
    editor.rebuild(() => editor.currentTool = Select.currentSelect);
    Select.currentSelect
      ..selectResult = SelectResult(
        pageIndex: 0,
        strokes: [...strokes],
        images: [...images],
        textBoxes: [...boxes],
        path: Path()..addRect(const Rect.fromLTRB(0, 0, 900, 900)),
      )
      ..doneSelecting = true;
    editor.rebuild(() {});
    await tester.pumpAndSettle();
  }

  bool run(WidgetTester tester, String id) => tester
      .widget<AppActionScope>(find.byType(AppActionScope))
      .notifier!
      .run(id, tester.element(find.byType(Editor)));

  Future<void> letGo(WidgetTester tester, EditorState editor) async {
    Select.currentSelect.unselect();
    editor.rebuild(() {});
    await tester.pumpAndSettle();
  }

  /// The colour the screen shows at [point] of [page].
  Future<Color> pixelAt(
    WidgetTester tester,
    EditorPage page,
    Offset point,
  ) async {
    final at = page.renderBox!.localToGlobal(point);
    final boundary =
        _screen.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    late Color colour;
    await tester.runAsync(() async {
      final image = await boundary.toImage();
      final pixels = (await image.toByteData())!;
      final i = (at.dy.floor() * image.width + at.dx.floor()) * 4;
      colour = Color.fromARGB(
        pixels.getUint8(i + 3),
        pixels.getUint8(i),
        pixels.getUint8(i + 1),
        pixels.getUint8(i + 2),
      );
      image.dispose();
    });
    return colour;
  }

  /// The largest gap between [a] and [b] in any of red, green and blue,
  /// 0 to 255.
  int gap(Color a, Color b) => [
    ((a.r - b.r) * 255).round().abs(),
    ((a.g - b.g) * 255).round().abs(),
    ((a.b - b.b) * 255).round().abs(),
  ].reduce((x, y) => x > y ? x : y);

  Future<EditorCoreInfo> reopen(EditorState editor) {
    final (bson, _) = editor.coreInfo.saveToBinary(currentPageIndex: null);
    return EditorCoreInfo.loadFromFileContents(
      bsonBytes: bson,
      path: '/stack-order/reopened',
      onlyFirstPage: false,
    );
  }

  testWidgets(
    'bringing the lower of two overlapping pen strokes to the front draws '
    'it on top and it stays after save and reopen',
    (tester) async {
      final editor = await mountEditor(tester);
      final lower = across(editor, _red);
      final upper = down(editor, _blue);
      final page = await put(tester, editor, strokes: [lower, upper]);
      expect(gap(await pixelAt(tester, page, _crossing), _blue), lessThan(8));

      // a loop around the horizontal line only (a quarter of the other)
      await lassoAround(
        tester,
        editor,
        const Rect.fromLTRB(260, 440, 740, 560),
      );
      expect(Select.currentSelect.selectResult.strokes, [lower]);
      final canUndo = editor.history.canUndo;

      expect(run(tester, AppActionIds.bringToFront), isTrue);
      await tester.pumpAndSettle();
      expect(page.strokes, [upper, lower]);
      // drawn again at once, the lasso still around it
      expect(
        gap(await pixelAt(tester, page, _crossing), _blue),
        greaterThan(60),
      );
      expect(Select.currentSelect.doneSelecting, isTrue);
      expect(Select.currentSelect.selectResult.strokes.single, same(lower));
      expect(editor.history.canUndo, isTrue);
      expect(canUndo, isFalse);
      expect(editor.history.peekUndo().type, EditorHistoryItemType.replace);

      await letGo(tester, editor);
      expect(gap(await pixelAt(tester, page, _crossing), _red), lessThan(8));

      final reopened = await reopen(editor);
      expect(
        [for (final s in reopened.pages.first.strokes) s.color],
        [_blue, _red],
      );
      editor.cancelAutosaveAndMarkSaved();
    },
  );

  testWidgets('a pencil stroke can go in front of a pen stroke', (
    tester,
  ) async {
    final editor = await mountEditor(tester);
    final pencil = across(editor, _red, tool: ToolId.pencil);
    final pen = down(editor, _blue);
    final page = await put(tester, editor, strokes: [pencil, pen]);
    await pick(tester, editor, strokes: [pencil]);

    expect(run(tester, AppActionIds.bringToFront), isTrue);
    await tester.pumpAndSettle();
    expect(page.strokes, [pen, pencil]);
    await letGo(tester, editor);
    expect(gap(await pixelAt(tester, page, _crossing), _blue), greaterThan(60));
    // and back under it
    await pick(tester, editor, strokes: [pencil]);
    expect(run(tester, AppActionIds.sendToBack), isTrue);
    await tester.pumpAndSettle();
    expect(page.strokes, [pencil, pen]);
    editor.cancelAutosaveAndMarkSaved();
  });

  testWidgets('a highlighter brought to front stays under the ink', (
    tester,
  ) async {
    final editor = await mountEditor(tester);
    const yellow = Color(0xFFFFEB3B);
    final first = line(
      editor,
      const Offset(300, 500),
      const Offset(700, 500),
      color: yellow,
      tool: ToolId.highlighter,
      size: 30,
    );
    final second = line(
      editor,
      const Offset(300, 650),
      const Offset(700, 650),
      color: yellow,
      tool: ToolId.highlighter,
      size: 30,
    );
    final ink = down(editor, _blue);
    // highlighters first, as the page keeps them
    final page = await put(tester, editor, strokes: [first, second, ink]);
    await pick(tester, editor, strokes: [first]);

    expect(run(tester, AppActionIds.bringToFront), isTrue);
    await tester.pumpAndSettle();
    // over the other highlighter of its colour, still before the ink
    expect(page.strokes, [second, first, ink]);
    await letGo(tester, editor);
    // the screen keeps it under the ink by its layers too (highlighters are
    // drawn under the other strokes): the list above is what this tests
    expect(gap(await pixelAt(tester, page, _crossing), _blue), lessThan(8));

    // the ink alone sent back stays over the highlighters too
    await pick(tester, editor, strokes: [ink]);
    final steps = editor.history.peekUndo();
    expect(run(tester, AppActionIds.sendToBack), isTrue);
    await tester.pumpAndSettle();
    expect(page.strokes, [second, first, ink]);
    expect(editor.history.peekUndo(), same(steps), reason: 'no new step');
    editor.cancelAutosaveAndMarkSaved();
  });

  testWidgets('send to back puts a photo under the other photos', (
    tester,
  ) async {
    final editor = await mountEditor(tester);
    final a = photo(editor, const Rect.fromLTWH(300, 300, 200, 200));
    final b = photo(editor, const Rect.fromLTWH(420, 300, 200, 200));
    final c = photo(editor, const Rect.fromLTWH(540, 300, 200, 200));
    final page = await put(tester, editor, images: [a, b, c]);
    await pick(tester, editor, images: [c]);

    expect(run(tester, AppActionIds.sendToBack), isTrue);
    await tester.pumpAndSettle();
    expect(page.images, [c, a, b]);
    // the page lays them out in that order: the first under the rest
    expect(
      [
        for (final w in tester.widgetList<CanvasImage>(
          find.byType(CanvasImage),
        ))
          w.image,
      ],
      [c, a, b],
    );
    expect(Select.currentSelect.selectResult.images.single, same(c));
    editor.cancelAutosaveAndMarkSaved();
    // a picture lets its image go 5 s after it leaves the screen
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  });

  /// The photos whose frame (the square line around them, not the round
  /// handles) shows they are picked out: tapped with the lasso in hand, they
  /// can be dragged.
  List<EditorImage> activePhotos(WidgetTester tester) => [
    for (final shown in tester.widgetList<CanvasImage>(
      find.byType(CanvasImage),
    ))
      if (find
          .descendant(
            of: find.byWidget(shown),
            matching: find.byWidgetPredicate(
              (w) => switch (w) {
                DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.rectangle,
                    color: null,
                    border: Border(top: BorderSide(:final color)),
                  ),
                ) =>
                  color != Colors.transparent,
                _ => false,
              },
            ),
          )
          .evaluate()
          .isNotEmpty)
        shown.image,
  ];

  testWidgets('after 맨 뒤로 the picked-out photo keeps its frame', (
    tester,
  ) async {
    final editor = await mountEditor(tester);
    final a = photo(editor, const Rect.fromLTWH(100, 300, 200, 200));
    final b = photo(editor, const Rect.fromLTWH(400, 300, 200, 200));
    final c = photo(editor, const Rect.fromLTWH(700, 300, 200, 200));
    final page = await put(tester, editor, images: [a, b, c]);
    editor.rebuild(() => editor.currentTool = Select.currentSelect);
    await tester.pumpAndSettle();
    await tester.tapAt(page.renderBox!.localToGlobal(c.dstRect.center));
    await tester.pumpAndSettle();
    expect(activePhotos(tester), [c]);
    await pick(tester, editor, images: [c]);
    expect(activePhotos(tester), [c]);

    expect(run(tester, AppActionIds.sendToBack), isTrue);
    await tester.pumpAndSettle();
    expect(page.images, [c, a, b]);
    // on the photo, not on the one now where it was
    expect(activePhotos(tester), [c]);
    editor.cancelAutosaveAndMarkSaved();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('one undo restores the order', (tester) async {
    final editor = await mountEditor(tester);
    final lower = across(editor, _red);
    final upper = down(editor, _blue);
    final a = photo(editor, const Rect.fromLTWH(100, 900, 100, 100));
    final b = photo(editor, const Rect.fromLTWH(150, 900, 100, 100));
    final boxA = box('box-a', const Rect.fromLTWH(100, 1100, 200, 0), 'a');
    final boxB = box('box-b', const Rect.fromLTWH(150, 1100, 200, 0), 'b');
    final page = await put(
      tester,
      editor,
      strokes: [lower, upper],
      images: [a, b],
      boxes: [boxA, boxB],
    );
    final canUndo = editor.history.canUndo;
    await pick(tester, editor, strokes: [lower], images: [a], boxes: [boxA]);

    expect(run(tester, AppActionIds.bringToFront), isTrue);
    await tester.pumpAndSettle();
    expect(page.strokes, [upper, lower]);
    expect(page.images, [b, a]);
    expect(page.textBoxes, [boxB, boxA]);
    await letGo(tester, editor);
    expect(gap(await pixelAt(tester, page, _crossing), _red), lessThan(8));

    // nothing lassoed: undo alone must draw the page again
    editor.undo();
    await tester.pumpAndSettle();
    expect(page.strokes, [lower, upper]);
    expect(page.images, [a, b]);
    expect(page.textBoxes, [boxA, boxB]);
    expect(editor.history.canUndo, canUndo, reason: 'one undo step');
    expect(gap(await pixelAt(tester, page, _crossing), _blue), lessThan(8));

    editor.redo();
    await tester.pumpAndSettle();
    expect(page.strokes, [upper, lower]);
    expect(page.images, [b, a]);
    expect(page.textBoxes, [boxB, boxA]);
    expect(gap(await pixelAt(tester, page, _crossing), _red), lessThan(8));

    // already in front: nothing to undo
    await pick(tester, editor, strokes: [lower]);
    final steps = editor.history.peekUndo();
    expect(run(tester, AppActionIds.bringToFront), isTrue);
    await tester.pumpAndSettle();
    expect(editor.history.peekUndo(), same(steps));
    editor.cancelAutosaveAndMarkSaved();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('changing only the order keeps the note v19', (tester) async {
    final editor = await mountEditor(tester);
    // opened the old way (by tool id) the pencil comes first
    final pencil = across(editor, _red, tool: ToolId.pencil);
    final pen = down(editor, _blue);
    await put(tester, editor, strokes: [pencil, pen]);
    final (before, _) = editor.coreInfo.toJson();
    expect(before['v'], 19);
    expect(before.containsKey('so'), isFalse);

    await pick(tester, editor, strokes: [pencil]);
    expect(run(tester, AppActionIds.bringToFront), isTrue);
    await tester.pumpAndSettle();
    final (json, _) = editor.coreInfo.toJson();
    expect(json['v'], 19);
    // the order mark, which older apps skip
    expect(json['so'], 1);

    final reopened = await reopen(editor);
    expect(
      [for (final s in reopened.pages.first.strokes) s.toolId],
      [ToolId.ballpointPen, ToolId.pencil],
    );
    editor.cancelAutosaveAndMarkSaved();
  });
}
