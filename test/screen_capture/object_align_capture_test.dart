import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart'
    show Document, FlutterQuillLocalizations, QuillController;
import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:saber/components/canvas/_circle_stroke.dart';
import 'package:saber/components/canvas/_rectangle_stroke.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/components/canvas/image/editor_image.dart';
import 'package:saber/components/ink_ui/selection_bars/kit_align_guides.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/editor/text_box.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/select.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/editor/editor.dart';
import 'package:saber/pages/editor/editor_ink_input.dart';
import 'package:sbn/canvas_background_pattern.dart';
import 'package:sbn/tool_id.dart';

import '../utils/screen_capture.dart';
import '../utils/test_mock_channel_handlers.dart';

/// Writes screenshots of 객체 정렬 and the lasso ⋯ top row in a real editor
/// (stage 2 Task 22) to build/screen-review/t22/app-t22-*.png with the app's
/// fonts at device pixel ratio 2, the editor [_width] wide on a grid note
/// with the 12th draft's things (`OBJ0`, line 5319; one stroke for each of
/// its ink things): the shape lassoed and held where the preview's
/// `lassoguide` puts it (its top on the photo's), the guides showing; the
/// same on a phone 360 wide (`lassoguide360`); the lasso ⋯ menu open; the
/// document ⋯ menu at 「정렬·설정」. Runs only with PIV_CAPTURE=1.
final _capture = Platform.environment['PIV_CAPTURE'] == '1';
final _outDir = captureDir('build/screen-review/t22');

const _width = 586.0;

/// The 12th draft's text box line (line 5329).
const _text = '회의 전에 3쪽 식을 다시 확인하고, 표는 다음 주까지 정리하기.';

/// The app's fonts, and the text box's: Neucha, and for Korean the system
/// font as a device finds it (its fallback list ends in sans-serif), as the
/// text box captures (Task 17) load them.
Future<void> _fonts() async {
  await loadCaptureFonts();
  final neucha = FontLoader('Neucha')
    ..addFont(
      Future.value(
        ByteData.sublistView(
          File('assets/google_fonts/Neucha/Neucha-Regular.ttf')
              .readAsBytesSync(),
        ),
      ),
    );
  await neucha.load();
  final path = File('C:/Windows/Fonts/NotoSansKR-VF.ttf').existsSync()
      ? 'C:/Windows/Fonts/NotoSansKR-VF.ttf'
      : 'C:/Windows/Fonts/malgun.ttf';
  final korean = FontLoader('sans-serif')
    ..addFont(Future.value(ByteData.sublistView(File(path).readAsBytesSync())));
  await korean.load();
}

void main() {
  FlavorConfig.setup();

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    setupMockPathProvider();
    setupMockPrinting();
    setupMockWindowManager();
    await FileManager.init();
    final saved = (
      stows.lastTool.value,
      stows.editorToolbarTools.value,
      stows.pageToolbarLayout.value,
      stows.selectRectangle.value,
      stows.objectAlignment.value,
    );
    stows.editorToolbarTools.value = const [];
    stows.pageToolbarLayout.value = const [];
    stows.selectRectangle.value = false;
    stows.objectAlignment.value = true;
    addTearDown(() {
      stows.lastTool.value = saved.$1;
      stows.editorToolbarTools.value = saved.$2;
      stows.pageToolbarLayout.value = saved.$3;
      stows.selectRectangle.value = saved.$4;
      stows.objectAlignment.value = saved.$5;
      Select.currentSelect.unselect();
    });
  });

  /// The 12th draft's photo (`img`, line 5346): the sun and the hills on
  /// 200 x 140 on its pale blue, as PNG bytes.
  Future<List<int>> photoBytes() async {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawRect(
      const Rect.fromLTWH(0, 0, 200, 140),
      Paint()..color = const Color(0xffe3ecf8),
    );
    canvas.drawCircle(
      const Offset(150, 38),
      14,
      Paint()..color = const Color(0xfff7c948),
    );
    canvas.drawPath(
      Path()
        ..moveTo(0, 140)
        ..lineTo(60, 66)
        ..lineTo(104, 112)
        ..lineTo(136, 84)
        ..lineTo(200, 140)
        ..close(),
      Paint()..color = const Color(0xff8fb3d9),
    );
    final image = await recorder.endRecording().toImage(200, 140);
    final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    image.dispose();
    return png.buffer.asUint8List();
  }

  /// The 12th draft's things on [page] (preview units [k] page units each):
  /// one stroke for each ink thing across its box, the shape's square and
  /// circle, the photo and the text box. Returns the shape's strokes.
  Future<List<Stroke>> putThings(
    WidgetTester tester,
    EditorState editor,
    EditorPage page,
    double k,
  ) async {
    Stroke zigzag(
      Rect box,
      Color colour, {
      ToolId tool = ToolId.ballpointPen,
      double width = 2.2,
    }) {
      final stroke =
          Stroke(
            color: colour,
            pressureEnabled: false,
            options: StrokeOptions(size: width * k, streamline: 0),
            pageIndex: 0,
            page: page,
            toolId: tool,
          )..addPoints([
            for (var i = 0; i <= 12; i++)
              Offset(
                box.left + box.width * i / 12,
                i.isEven ? box.top : box.bottom,
              ) *
                  k,
          ]);
      stroke.options.isComplete = true;
      return stroke;
    }

    Stroke marker(Rect box, Color colour) {
      final stroke =
          Stroke(
            color: colour,
            pressureEnabled: false,
            options: StrokeOptions(size: box.height * k, streamline: 0),
            pageIndex: 0,
            page: page,
            toolId: ToolId.highlighter,
          )..addPoints([
            for (var i = 0; i <= 4; i++)
              Offset(box.left + box.width * i / 4, box.center.dy) * k,
          ]);
      stroke.options.isComplete = true;
      return stroke;
    }

    const ink = Color(0xff1f2a44);
    // `shp` (line 5344): a square and a circle
    const at = Offset(60, 262);
    final options = StrokeOptions(size: 2.2 * k);
    final shape = <Stroke>[
      RectangleStroke(
        color: ink,
        pressureEnabled: false,
        options: options,
        pageIndex: 0,
        page: page,
        toolId: .shapePen,
        rect: Rect.fromLTWH((at.dx + 2) * k, (at.dy + 2) * k, 124 * k, 96 * k),
      ),
      CircleStroke(
        color: const Color(0xffd24b3d),
        pressureEnabled: false,
        options: options.copyWith(),
        pageIndex: 0,
        page: page,
        toolId: .shapePen,
        center: (at + const Offset(146, 66)) * k,
        radius: 62 * k,
      ),
    ];
    page.strokes.addAll([
      marker(const Rect.fromLTWH(36, 46, 210, 16), const Color(0x99ffe066)),
      marker(const Rect.fromLTWH(36, 72, 150, 16), const Color(0x99ffe066)),
      marker(const Rect.fromLTWH(336, 199, 150, 16), const Color(0x999be7c4)),
      zigzag(const Rect.fromLTWH(44, 44, 292, 60), ink),
      zigzag(const Rect.fromLTWH(44, 142, 242, 36), ink),
      zigzag(
        const Rect.fromLTWH(346, 130, 158, 60),
        const Color(0xe66b7280),
        tool: ToolId.pencil,
        width: 1.6,
      ),
      ...shape,
    ]);

    late List<int> bytes;
    await tester.runAsync(() async => bytes = await photoBytes());
    final photo = MemoryImage(Uint8List.fromList(bytes));
    page.images.add(
      PngEditorImage(
        id: editor.coreInfo.nextImageId++,
        assetCache: editor.coreInfo.assetCache,
        extension: '.png',
        imageProvider: photo,
        pageIndex: 0,
        pageSize: page.size,
        onMoveImage: null,
        onDeleteImage: null,
        onMiscChange: null,
        newImage: false,
        dstRect: Rect.fromLTWH(330 * k, 250 * k, 200 * k, 140 * k),
      ),
    );
    page.textBoxes.add(
      TextBox(
        id: 'capture-text',
        rect: Rect.fromLTWH(60 * k, 452 * k, 280 * k, 0),
        quill: QuillStruct(
          controller: QuillController(
            document: Document()..insert(0, _text),
            selection: const TextSelection.collapsed(offset: 0),
          ),
          focusNode: FocusNode(),
        ),
      ),
    );
    editor.rebuild(() => editor.currentTool = Select.currentSelect);
    await tester.pumpAndSettle();
    // the photo decoded before the shot (a test pump does not wait for it)
    await tester.runAsync(
      () => precacheImage(photo, tester.element(find.byType(Editor))),
    );
    await tester.pumpAndSettle();
    return shape;
  }

  /// A real editor [width] wide and [height] high (with its toolbar) at
  /// device pixel ratio 2 on a grid note, the 12th draft's things on its
  /// first page and the shape lassoed with the stylus. Returns the editor,
  /// the page units of a preview pixel and the boundary to capture.
  Future<(EditorState, double, GlobalKey)> mountLassoed(
    WidgetTester tester,
    String name, {
    double width = _width,
    double height = 46 + 734,
  }) async {
    await tester.runAsync(_fonts);
    final size = Size(width, height);
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final boundary = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: TranslationProvider(
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            localizationsDelegates: const [FlutterQuillLocalizations.delegate],
            theme: ThemeData(
              fontFamily: captureLatin,
              fontFamilyFallback: const [captureKorean],
            ),
            home: Editor(
              path: '/object-align-capture-$name',
              customTitle: '강의노트 3주차',
              showDocumentHeader: false,
              onSaveSnapshot: (_, _) async {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final editor = tester.state<EditorState>(find.byType(Editor));
    addTearDown(editor.cancelAutosaveAndMarkSaved);
    editor.coreInfo.backgroundPattern = CanvasBackgroundPattern.grid;
    final page = editor.coreInfo.pages.first;
    // the page fitted to the screen's width, as the 12th draft's page
    // (586 wide, its things scaled with it on a phone)
    final k = page.size.width / _width;
    final shape = await putThings(tester, editor, page, k);

    // the lasso around the shape
    final loop = const Rect.fromLTWH(60, 262, 210, 130).inflate(16);
    Offset onScreen(Offset point) =>
        page.renderBox!.localToGlobal(point * k);
    final pen = await tester.startGesture(
      onScreen(loop.topLeft),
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
      loop.topLeft + const Offset(0, 4),
    ]) {
      time += 16;
      await pen.moveTo(onScreen(point), timeStamp: Duration(milliseconds: time));
    }
    await pen.up(timeStamp: Duration(milliseconds: time + 10));
    await tester.pumpAndSettle();
    expect(Select.currentSelect.selectResult.strokes, shape);
    return (editor, k, boundary);
  }

  Future<void> save(WidgetTester tester, GlobalKey boundary, String name) async {
    debugDisableShadows = false;
    try {
      await tester.runAsync(() async {
        final object =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final image = await object.toImage(pixelRatio: 2);
        final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
        Directory(_outDir).createSync(recursive: true);
        File(
          '$_outDir/app-t22-$name.png',
        ).writeAsBytesSync(png.buffer.asUint8List());
        image.dispose();
      });
    } finally {
      debugDisableShadows = true;
    }
  }

  /// The shape held with its top on the photo's and its left 4 right of
  /// where it was ([right] preview pixels, the 12th draft's `o.x = 64`), the
  /// guides showing.
  Future<void> shootGuides(
    WidgetTester tester,
    String name, {
    double width = _width,
    double height = 46 + 734,
    double right = 4,
  }) async {
    final (editor, k, boundary) = await mountLassoed(
      tester,
      name,
      width: width,
      height: height,
    );
    final page = editor.coreInfo.pages.first;
    final start = selectionArea(Select.currentSelect.selectResult)!;
    final pageScale = screenScaleOf(page);
    final hand = await tester.startGesture(
      page.renderBox!.localToGlobal(start.center),
      kind: PointerDeviceKind.stylus,
    );
    // down first (past the drag's start), then to the 12th draft's place
    // (the hand counts, not where a snap put the shape on the way)
    const first = Offset(0, 40);
    await hand.moveBy(first);
    await tester.pump();
    await hand.moveBy(Offset(right, 250 - 262) * k * pageScale - first);
    await tester.pump();
    await tester.pump();
    expect(
      tester.widget<KitAlignGuides>(find.byType(KitAlignGuides)).lines,
      hasLength(2),
    );
    await save(tester, boundary, name);
    await hand.up();
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  }

  group('object align captures', skip: !_capture, () {
    testWidgets('lassoguide', (tester) => shootGuides(tester, 'lassoguide'));

    testWidgets(
      'lassoguide360',
      (tester) => shootGuides(
        tester,
        'lassoguide360',
        width: 360,
        height: 46 + 600,
        right: 0,
      ),
    );

    testWidgets('the lasso menu', (tester) async {
      final (_, _, boundary) = await mountLassoed(tester, 'lasso-menu');
      await tester.tap(find.byKey(const ValueKey('lasso-bar-more')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('lasso-menu-front')), findsOneWidget);
      await save(tester, boundary, 'lasso-menu');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('the doc menu at 정렬·설정', (tester) async {
      final (_, _, boundary) = await mountLassoed(
        tester,
        'doc-align',
        height: 46 + 1100,
      );
      await tester.tap(find.byKey(const ValueKey('editor-doc-menu')));
      await tester.pumpAndSettle();
      final row = find.byKey(const ValueKey('editor-doc-alignObjects'));
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      expect(row, findsOneWidget);
      await save(tester, boundary, 'doc-align');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 6));
    });
  });
}
