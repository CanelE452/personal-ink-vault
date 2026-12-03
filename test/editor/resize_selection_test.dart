import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_quill/flutter_quill.dart'
    show Attribute, Document, FlutterQuillLocalizations, QuillController;
import 'package:flutter_test/flutter_test.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/components/canvas/canvas_image.dart';
import 'package:saber/components/canvas/image/editor_image.dart';
import 'package:saber/components/canvas/inner_canvas.dart';
import 'package:saber/components/canvas/text_box_picture.dart';
import 'package:saber/components/ink_ui/selection_bars/kit_resize_handles.dart';
import 'package:saber/components/ink_ui/selection_bars/selection_frame_parts.dart';
import 'package:saber/components/kit/kit_tokens.dart';
import 'package:saber/data/actions/app_action_ids.dart';
import 'package:saber/data/actions/app_action_registry.dart';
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
import 'package:saber/pages/editor/editor_ink_input.dart';
import 'package:sbn/tool_id.dart';

import '../utils/paint_counts.dart';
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

final _se = find.byKey(const ValueKey('resize-handle-se'));
final _pill = find.byKey(const ValueKey('resize-pill'));
final _lifted = find.byKey(const ValueKey('resize-lifted'));

/// The whole screen, for reading its pixels.
final _screen = GlobalKey();

/// 「크기 바꾸기」 (preview 12th draft 1-f 「크기 · 정렬」): the lasso ⋯ row
/// shows four corner handles; dragging one scales what the lasso holds with
/// its ratio kept, drawn only through a screen transform while the hand
/// moves, and swapped for scaled copies in one undo step when let go.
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
                path: '/resize-selection-${mounts++}',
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

  /// A line at [y], x 300 to [right].
  Stroke line(EditorState editor, double y, {double right = 700}) => Stroke(
    color: Colors.black,
    pressureEnabled: false,
    options: Pen.defaultOptions.copyWith(),
    pageIndex: 0,
    page: editor.coreInfo.pages.first,
    toolId: ToolId.ballpointPen,
  )..addPoints([
    Offset(300, y),
    Offset((300 + right) / 2, y),
    Offset(right, y),
  ]);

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

  /// A box keeping its height, with [text] in it at the size it was given.
  TextBox box(String id, Rect at, String text) => TextBox(
    id: id,
    rect: at,
    fixedHeight: true,
    quill: QuillStruct(
      controller: QuillController(
        document: Document()
          ..insert(0, text)
          ..format(0, text.length, Attribute.fromKeyValue('size', '24')),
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
  /// stylus, a little outside the middle of each side.
  Future<void> lassoAround(
    WidgetTester tester,
    EditorState editor, {
    Rect loop = const Rect.fromLTRB(200, 200, 800, 800),
  }) async {
    editor.rebuild(() => editor.currentTool = Select.currentSelect);
    await tester.pump();
    final page = editor.coreInfo.pages.first;
    final gesture = await tester.startGesture(
      page.renderBox!.localToGlobal(loop.topLeft),
      kind: PointerDeviceKind.stylus,
    );
    var time = 0;
    for (final point in [
      Offset(loop.center.dx, loop.top - 10),
      loop.topRight,
      Offset(loop.right + 10, loop.center.dy),
      loop.bottomRight,
      Offset(loop.center.dx, loop.bottom + 10),
      loop.bottomLeft,
      Offset(loop.left - 10, loop.center.dy),
      loop.topLeft + const Offset(0, 10),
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

  bool run(WidgetTester tester, String id) => tester
      .widget<AppActionScope>(find.byType(AppActionScope))
      .notifier!
      .run(id, tester.element(find.byType(Editor)));

  /// Screen pixels per page unit.
  double screenScale(EditorPage page) =>
      page.renderBox!.localToGlobal(const Offset(1, 0)).dx -
      page.renderBox!.localToGlobal(Offset.zero).dx;

  /// The rectangle around [strokes], [images] and [boxes] on their page.
  Rect areaOf({
    List<Stroke> strokes = const [],
    List<EditorImage> images = const [],
    List<TextBox> boxes = const [],
  }) => [
    for (final stroke in strokes) stroke.lowQualityPath.getBounds(),
    for (final image in images) image.dstRect,
    for (final box in boxes) box.rect,
  ].reduce((a, b) => a.expandToInclude(b));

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

  Matcher near(Offset expected) => isA<Offset>()
      .having((o) => o.dx, 'dx', closeTo(expected.dx, 1e-6))
      .having((o) => o.dy, 'dy', closeTo(expected.dy, 1e-6));

  testWidgets(
    'dragging a corner to double size doubles stroke width and one undo '
    'restores it',
    (tester) async {
      final editor = await mountEditor(tester);
      // twice as wide still inside the page
      final top = line(editor, 300, right: 600);
      final bottom = line(editor, 500, right: 600);
      final page = await put(tester, editor, strokes: [top, bottom]);
      final width = top.options.size;
      final topFirst = top.points.first;
      await lassoAround(tester, editor);
      expect(Select.currentSelect.selectResult.strokes, [top, bottom]);
      // the handles wait for 「크기 바꾸기」
      expect(_se, findsNothing);
      final canUndo = editor.history.canUndo;

      expect(run(tester, AppActionIds.resizeSelection), isTrue);
      await tester.pumpAndSettle();
      expect(_se, findsOneWidget);
      final area = areaOf(strokes: [top, bottom]);
      final k = screenScale(page);
      final gesture = await tester.startGesture(tester.getCenter(_se));
      await gesture.moveBy(Offset(area.width * k / 2, area.height * k / 2));
      await tester.pump();
      await gesture.moveBy(Offset(area.width * k / 2, area.height * k / 2));
      await tester.pump();
      expect(find.text('200%'), findsOneWidget);
      await gesture.up();
      await tester.pumpAndSettle();

      expect(page.strokes, hasLength(2));
      final (topCopy, bottomCopy) = (page.strokes[0], page.strokes[1]);
      expect(identical(topCopy, top), isFalse);
      expect(identical(bottomCopy, bottom), isFalse);
      expect(topCopy.options.size, closeTo(width * 2, 1e-9));
      expect(bottomCopy.options.size, closeTo(width * 2, 1e-9));
      // about the corner across from the one dragged
      expect(
        topCopy.points.first,
        near(area.topLeft + (topFirst - area.topLeft) * 2),
      );
      expect(top.options.size, width, reason: 'the original stays');
      expect(top.points.first, topFirst);
      // the lasso holds the copies, and their handles stay
      final selected = Select.currentSelect.selectResult;
      expect(selected.strokes, [topCopy, bottomCopy]);
      expect(Select.currentSelect.doneSelecting, isTrue);
      expect(_se, findsOneWidget);
      expect(editor.history.peekUndo().type, EditorHistoryItemType.replace);

      editor.undo();
      await tester.pumpAndSettle();
      expect(page.strokes, hasLength(2));
      expect(identical(page.strokes[0], top), isTrue);
      expect(identical(page.strokes[1], bottom), isTrue);
      expect(page.strokes[0].options.size, width);
      expect(editor.history.canUndo, canUndo, reason: 'one undo step');
      expect(_se, findsNothing, reason: 'undo lets the lasso go');
      editor.redo();
      await tester.pumpAndSettle();
      expect(page.strokes, [topCopy, bottomCopy]);
      editor.cancelAutosaveAndMarkSaved();
    },
  );

  testWidgets('a photo scales its rect and a box only its width', (
    tester,
  ) async {
    final editor = await mountEditor(tester);
    final picture = photo(editor, const Rect.fromLTWH(300, 300, 200, 100));
    final note = box('note', const Rect.fromLTWH(350, 500, 300, 100), 'note');
    final page = await put(tester, editor, images: [picture], boxes: [note]);
    final text = note.quill.controller.document.toDelta().toJson();
    await lassoAround(tester, editor);
    expect(Select.currentSelect.selectResult.images, [picture]);
    expect(Select.currentSelect.selectResult.textBoxes, [note]);
    // (300, 300)-(650, 600), doubled about its top left
    final area = areaOf(images: [picture], boxes: [note]);
    expect(area, const Rect.fromLTRB(300, 300, 650, 600));

    expect(run(tester, AppActionIds.resizeSelection), isTrue);
    await tester.pumpAndSettle();
    final k = screenScale(page);
    final gesture = await tester.startGesture(tester.getCenter(_se));
    await gesture.moveBy(Offset(area.width * k, area.height * k));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    final pictureCopy = page.images.single;
    expect(identical(pictureCopy, picture), isFalse);
    expect(pictureCopy.dstRect, const Rect.fromLTWH(300, 300, 400, 200));
    expect(picture.dstRect, const Rect.fromLTWH(300, 300, 200, 100));
    final noteCopy = page.textBoxes.single;
    expect(identical(noteCopy, note), isFalse);
    // its place and width follow; its height and its letters do not
    expect(noteCopy.rect, const Rect.fromLTWH(400, 700, 600, 100));
    expect(noteCopy.quill.controller.document.toDelta().toJson(), text);
    final placed = tester.widget<Positioned>(find.byKey(ObjectKey(noteCopy)));
    expect(placed.width, 600);
    expect(Select.currentSelect.selectResult.images, [pictureCopy]);
    expect(Select.currentSelect.selectResult.textBoxes, [noteCopy]);

    editor.undo();
    await tester.pumpAndSettle();
    expect(page.images, [picture]);
    expect(page.textBoxes, [note]);
    expect(note.rect, const Rect.fromLTWH(350, 500, 300, 100));
    editor.cancelAutosaveAndMarkSaved();
    // a picture lets its image go 5 s after it leaves the screen
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('no stroke is rebuilt while dragging', (tester) async {
    final editor = await mountEditor(tester);
    final stroke = line(editor, 300);
    final page = await put(tester, editor, strokes: [stroke]);
    await lassoAround(tester, editor);
    expect(run(tester, AppActionIds.resizeSelection), isTrue);
    await tester.pumpAndSettle();
    final boundary =
        page.innerCanvasKey.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
    final path = stroke.highQualityPath;
    final width = stroke.options.size;

    final gesture = await tester.startGesture(tester.getCenter(_se));
    await gesture.moveBy(const Offset(30, 10));
    await tester.pump();
    final before = paintCounts(boundary);
    for (var i = 0; i < 4; i++) {
      await gesture.moveBy(const Offset(30, 10));
      // a frame after each move, as on a device
      await tester.pump();
    }
    expect(_pill, findsOneWidget, reason: 'the drag is under way');
    expect(page.strokes, hasLength(1));
    expect(identical(page.strokes.single, stroke), isTrue);
    expect(identical(stroke.highQualityPath, path), isTrue);
    expect(stroke.options.size, width);
    expectNotPainted(boundary, before);

    await gesture.up();
    await tester.pumpAndSettle();
    expect(identical(page.strokes.single, stroke), isFalse, reason: 'let go');
    expect(_pill, findsNothing);

    // a locked note shows no handles
    expect(_se, findsOneWidget);
    editor.inkLocked.value = true;
    await tester.pump();
    expect(_se, findsNothing);
    editor.inkLocked.value = false;
    editor.cancelAutosaveAndMarkSaved();
  });

  testWidgets('shrinking draws the strokes once, at their new size, while '
      'dragging', (tester) async {
    final editor = await mountEditor(tester);
    final stroke = line(editor, 300);
    final page = await put(tester, editor, strokes: [stroke]);
    await lassoAround(tester, editor);
    expect(run(tester, AppActionIds.resizeSelection), isTrue);
    await tester.pumpAndSettle();
    final paper = await pixelAt(tester, page, const Offset(550, 400));
    expect(
      gap(await pixelAt(tester, page, const Offset(550, 300)), paper),
      greaterThan(100),
      reason: 'the line is drawn there before the drag',
    );

    // to half its size: the line (drawn to about 570) comes back to about 430
    final area = areaOf(strokes: [stroke]);
    final k = screenScale(page);
    final gesture = await tester.startGesture(tester.getCenter(_se));
    await gesture.moveBy(Offset(-area.width * k / 2, -area.height * k / 2));
    await tester.pump();
    expect(find.text('50%'), findsOneWidget);
    expect(
      gap(await pixelAt(tester, page, const Offset(550, 300)), paper),
      lessThan(8),
      reason: 'the line at its old size is not drawn',
    );
    final halfway = area.topLeft + (const Offset(400, 300) - area.topLeft) / 2;
    expect(
      gap(await pixelAt(tester, page, halfway), paper),
      greaterThan(100),
      reason: 'the line at its new size is',
    );
    await gesture.up();
    await tester.pumpAndSettle();
    expect(
      gap(await pixelAt(tester, page, const Offset(550, 300)), paper),
      lessThan(8),
    );
    editor.cancelAutosaveAndMarkSaved();
  });

  testWidgets('a highlighter is not drawn twice while dragging', (
    tester,
  ) async {
    final editor = await mountEditor(tester);
    final marker = Stroke(
      color: Colors.yellow,
      pressureEnabled: false,
      options: Pen.defaultOptions.copyWith(size: 20),
      pageIndex: 0,
      page: editor.coreInfo.pages.first,
      toolId: ToolId.highlighter,
    )..addPoints(const [Offset(300, 300), Offset(500, 300), Offset(700, 300)]);
    final page = await put(tester, editor, strokes: [marker]);
    await lassoAround(tester, editor);
    expect(Select.currentSelect.selectResult.strokes, [marker]);
    expect(run(tester, AppActionIds.resizeSelection), isTrue);
    await tester.pumpAndSettle();
    const spot = Offset(350, 300);
    final once = await pixelAt(tester, page, spot);

    // 10% larger: the spot stays inside the marker
    final area = areaOf(strokes: [marker]);
    final k = screenScale(page);
    final gesture = await tester.startGesture(tester.getCenter(_se));
    await gesture.moveBy(Offset(area.width * k / 10, area.height * k / 10));
    await tester.pump();
    expect(find.text('110%'), findsOneWidget);
    expect(gap(await pixelAt(tester, page, spot), once), lessThan(6));
    await gesture.up();
    await tester.pumpAndSettle();
    editor.cancelAutosaveAndMarkSaved();
  });

  testWidgets('a photo and a box follow the drag and leave the page while '
      'it goes on', (tester) async {
    final editor = await mountEditor(tester);
    final picture = photo(editor, const Rect.fromLTWH(300, 300, 200, 100));
    final note = box('note', const Rect.fromLTWH(350, 500, 300, 100), 'note');
    final page = await put(tester, editor, images: [picture], boxes: [note]);
    await lassoAround(tester, editor);
    expect(run(tester, AppActionIds.resizeSelection), isTrue);
    await tester.pumpAndSettle();
    final area = areaOf(images: [picture], boxes: [note]);
    final k = screenScale(page);
    Rect onScreen(Rect rect) => Rect.fromPoints(
      page.renderBox!.localToGlobal(rect.topLeft),
      page.renderBox!.localToGlobal(rect.bottomRight),
    );
    Matcher about(Rect rect) => isA<Rect>()
        .having((r) => r.left, 'left', closeTo(rect.left, 0.5))
        .having((r) => r.top, 'top', closeTo(rect.top, 0.5))
        .having((r) => r.width, 'width', closeTo(rect.width, 0.5));
    final onPage = find.descendant(
      of: find.byType(InnerCanvas),
      matching: find.byType(Opacity),
    );

    final gesture = await tester.startGesture(tester.getCenter(_se));
    await gesture.moveBy(Offset(area.width * k / 2, area.height * k / 2));
    await tester.pump();
    await gesture.moveBy(Offset(area.width * k / 2, area.height * k / 2));
    await tester.pump();
    // twice as large about the top left, as they will be
    final shownPhoto = find.descendant(
      of: _lifted,
      matching: find.byType(CanvasImage),
    );
    expect(
      tester.getRect(shownPhoto),
      about(onScreen(const Rect.fromLTWH(300, 300, 400, 200))),
    );
    final shownBox = find.descendant(
      of: _lifted,
      matching: find.byType(TextBoxPicture),
    );
    expect(
      tester.getRect(shownBox),
      about(onScreen(const Rect.fromLTWH(400, 700, 600, 100))),
    );
    // and not on the page meanwhile
    expect(
      [for (final o in tester.widgetList<Opacity>(onPage)) o.opacity],
      allOf(isNotEmpty, everyElement(0.0)),
    );
    await gesture.up();
    await tester.pumpAndSettle();
    expect(_lifted, findsNothing);
    expect(
      [for (final o in tester.widgetList<Opacity>(onPage)) o.opacity],
      everyElement(1.0),
    );
    expect(page.images.single.dstRect, const Rect.fromLTWH(300, 300, 400, 200));
    editor.cancelAutosaveAndMarkSaved();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('the scale stops at the edge of the page', (tester) async {
    final editor = await mountEditor(tester);
    // its right end 50 from the page's right edge
    final stroke = Stroke(
      color: Colors.black,
      pressureEnabled: false,
      options: Pen.defaultOptions.copyWith(),
      pageIndex: 0,
      page: editor.coreInfo.pages.first,
      toolId: ToolId.ballpointPen,
    )..addPoints(const [Offset(700, 900), Offset(800, 900), Offset(950, 900)]);
    final page = await put(tester, editor, strokes: [stroke]);
    await lassoAround(
      tester,
      editor,
      loop: const Rect.fromLTRB(650, 850, 985, 950),
    );
    expect(Select.currentSelect.selectResult.strokes, [stroke]);
    expect(run(tester, AppActionIds.resizeSelection), isTrue);
    await tester.pumpAndSettle();
    final area = areaOf(strokes: [stroke]);
    final k = screenScale(page);
    // as far as the page's right edge, not three times as large
    final edge = (page.size.width - area.left) / area.width;
    expect(edge, inInclusiveRange(1.1, 1.3));

    final gesture = await tester.startGesture(tester.getCenter(_se));
    await gesture.moveBy(Offset(area.width * k * 2, area.height * k * 2));
    await tester.pump();
    expect(find.text('${(edge * 100).round()}%'), findsOneWidget);
    await gesture.up();
    await tester.pumpAndSettle();
    final copy = page.strokes.single;
    expect(copy.options.size, closeTo(stroke.options.size * edge, 1e-6));
    expect(
      copy.lowQualityPath.getBounds().right,
      lessThanOrEqualTo(page.size.width + 1),
    );
    editor.cancelAutosaveAndMarkSaved();
  });

  testWidgets('nothing changes when a lassoed stroke has left its page', (
    tester,
  ) async {
    final editor = await mountEditor(tester);
    final top = line(editor, 300);
    final bottom = line(editor, 500);
    final page = await put(tester, editor, strokes: [top, bottom]);
    await lassoAround(tester, editor);
    expect(run(tester, AppActionIds.resizeSelection), isTrue);
    await tester.pumpAndSettle();
    final canUndo = editor.history.canUndo;
    page.strokes.remove(bottom);

    final gesture = await tester.startGesture(tester.getCenter(_se));
    await gesture.moveBy(const Offset(-60, -20));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(page.strokes, hasLength(1));
    expect(identical(page.strokes.single, top), isTrue);
    expect(editor.history.canUndo, canUndo);
    editor.cancelAutosaveAndMarkSaved();
  });

  testWidgets('a box made 30% as large stops at the narrowest box', (
    tester,
  ) async {
    final editor = await mountEditor(tester);
    final note = box('note', const Rect.fromLTWH(350, 500, 300, 100), 'note');
    final page = await put(tester, editor, boxes: [note]);
    await lassoAround(tester, editor);
    expect(run(tester, AppActionIds.resizeSelection), isTrue);
    await tester.pumpAndSettle();
    final k = screenScale(page);
    final gesture = await tester.startGesture(tester.getCenter(_se));
    await gesture.moveBy(Offset(-300 * k, -100 * k));
    await tester.pump();
    expect(find.text('30%'), findsOneWidget);
    await gesture.up();
    await tester.pumpAndSettle();
    final copy = page.textBoxes.single;
    expect(copy.rect.topLeft, note.rect.topLeft);
    // not 90: the text box frame's narrowest, 120 of the preview's 586
    expect(copy.rect.width, closeTo(page.size.width * 120 / 586, 1e-6));
    expect(copy.rect.height, note.rect.height);
    editor.cancelAutosaveAndMarkSaved();
  });

  testWidgets('the lasso loop hides while the handles show', (tester) async {
    final editor = await mountEditor(tester);
    final page = await put(tester, editor, strokes: [line(editor, 300)]);
    await lassoAround(tester, editor);
    // inside the loop, away from the line, and outside it
    const inside = Offset(260, 700);
    const outside = Offset(900, 1100);
    expect(
      gap(
        await pixelAt(tester, page, inside),
        await pixelAt(tester, page, outside),
      ),
      greaterThan(2),
      reason: 'the loop is filled',
    );

    expect(run(tester, AppActionIds.resizeSelection), isTrue);
    await tester.pumpAndSettle();
    expect(_se, findsOneWidget);
    expect(
      gap(
        await pixelAt(tester, page, inside),
        await pixelAt(tester, page, outside),
      ),
      0,
      reason: 'only the handles frame shows',
    );
    editor.cancelAutosaveAndMarkSaved();
  });

  testWidgets('while the lasso moves, one dashed frame shows and no loop', (
    tester,
  ) async {
    final editor = await mountEditor(tester);
    final page = await put(tester, editor, strokes: [line(editor, 300)]);
    await lassoAround(tester, editor);
    // inside the loop before and after the move, away from the line, and
    // outside it
    const inside = Offset(360, 700);
    const outside = Offset(900, 1100);
    const frame = ValueKey('move-frame');
    expect(find.byKey(frame), findsNothing);
    final before = selectionArea(Select.currentSelect.selectResult)!;

    // the stylus down inside the loop and 100 page units to the right
    final k = screenScale(page);
    final hand = await tester.startGesture(
      page.renderBox!.localToGlobal(const Offset(500, 500)),
      kind: PointerDeviceKind.stylus,
    );
    for (var i = 1; i <= 2; i++) {
      await hand.moveBy(
        Offset(50 * k, 0),
        timeStamp: Duration(milliseconds: 16 * i),
      );
      await tester.pump();
    }
    expect(
      gap(
        await pixelAt(tester, page, inside),
        await pixelAt(tester, page, outside),
      ),
      0,
      reason: 'no loop (nor its fill) while it moves',
    );
    expect(find.byKey(frame), findsOneWidget);
    final painter = tester.widget<CustomPaint>(find.byKey(frame)).painter;
    expect(painter, isA<SelectionFramePainter>());
    // round what the lasso holds now, [KitTokens.selectionGap] out
    final area = selectionArea(Select.currentSelect.selectResult)!;
    final onScreen = Rect.fromPoints(
      page.renderBox!.localToGlobal(area.topLeft),
      page.renderBox!.localToGlobal(area.bottomRight),
    ).inflate(KitTokens.selectionGap);
    final shown = tester.getRect(find.byKey(frame));
    expect(shown.topLeft, near(onScreen.topLeft));
    expect(shown.bottomRight, near(onScreen.bottomRight));
    expect(area.left - before.left, closeTo(100, 1e-6), reason: 'it moved');
    expect(_se, findsNothing, reason: 'no resize handles');

    await hand.up(timeStamp: const Duration(milliseconds: 48));
    await tester.pumpAndSettle();
    expect(find.byKey(frame), findsNothing);
    expect(
      gap(
        await pixelAt(tester, page, inside),
        await pixelAt(tester, page, outside),
      ),
      greaterThan(2),
      reason: 'the loop is back as before the move',
    );
    editor.cancelAutosaveAndMarkSaved();
  });

  testWidgets('the pill reads 120% at 1.2', (tester) async {
    const size = Size(800, 600);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const rect = Rect.fromLTWH(100, 200, 200, 100);
    final scales = <double>[];
    double? ended;
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(size: size),
        child: MaterialApp(
          home: Material(
            child: KitResizeHandles(
              rect: rect,
              onScale: scales.add,
              onEnd: (scale) => ended = scale,
            ),
          ),
        ),
      ),
    );
    for (final corner in const ['nw', 'ne', 'sw', 'se']) {
      expect(
        tester.getSize(find.byKey(ValueKey('resize-handle-$corner'))),
        const Size.square(KitTokens.selBarButton),
        reason: 'pressed over 44',
      );
    }
    expect(_pill, findsNothing);

    // the bottom right corner 20% further out: the top left stays
    final gesture = await tester.startGesture(tester.getCenter(_se));
    await gesture.moveBy(const Offset(40, 20));
    await tester.pump();
    expect(scales.last, closeTo(1.2, 1e-9));
    expect(find.text('120%'), findsOneWidget);
    // over the middle of the scaled box, 40 over its frame (8 off it)
    final scaled = Rect.fromLTWH(rect.left, rect.top, 240, 120);
    final pill = tester.getRect(_pill);
    expect(pill.center.dx, closeTo(scaled.center.dx, 0.5));
    expect(pill.top, closeTo(scaled.top - KitTokens.selectionGap - 40, 0.5));
    expect(pill.height, KitTokens.selectionPillHeight);
    await gesture.up();
    await tester.pump();
    expect(ended, closeTo(1.2, 1e-9));
    expect(_pill, findsNothing);
  });
}
