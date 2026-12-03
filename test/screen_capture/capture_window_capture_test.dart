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
import 'package:saber/components/ink_ui/selection_bars/kit_capture_window.dart';
import 'package:saber/data/actions/app_action_ids.dart';
import 'package:saber/data/actions/app_action_registry.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/editor/text_box.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/select.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/editor/editor.dart';
import 'package:sbn/canvas_background_pattern.dart';
import 'package:sbn/tool_id.dart';

import '../utils/screen_capture.dart';
import '../utils/test_mock_channel_handlers.dart';

/// Writes screenshots of 화면 캡처 in a real editor (stage 2 Task 24) to
/// build/screen-review/t24/app-t24-*.png with the app's fonts at device
/// pixel ratio 2, the editor [_width] wide (its page fitted to it, as the
/// 12th draft's page 586 wide) on a grid note with the 12th draft's things
/// (`OBJ0`, line 5319; one stroke for each ink thing): the shape and the
/// photo lassoed and ⋯ 「화면 캡처」 run, as the preview's `capture`; the
/// same on a phone 360 wide (`capture360`); and the region's bottom corner
/// taken down near the foot, the bar over the region then. Runs only with
/// PIV_CAPTURE=1.
final _capture = Platform.environment['PIV_CAPTURE'] == '1';
final _outDir = captureDir('build/screen-review/t24');

const _width = 586.0;

/// The 12th draft's text box line (line 5329).
const _text = '회의 전에 3쪽 식을 다시 확인하고, 표는 다음 주까지 정리하기.';

/// The app's fonts, and the text box's (Neucha, the system's Korean), as
/// the Task 22 captures load them.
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

/// The 12th draft's photo (`img`, line 5346): the sun and the hills on
/// 200 x 140 on its pale blue, as PNG bytes.
Future<List<int>> _photoBytes() async {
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
    );
    stows.editorToolbarTools.value = const [];
    stows.pageToolbarLayout.value = const [];
    stows.selectRectangle.value = false;
    addTearDown(() {
      stows.lastTool.value = saved.$1;
      stows.editorToolbarTools.value = saved.$2;
      stows.pageToolbarLayout.value = saved.$3;
      stows.selectRectangle.value = saved.$4;
      Select.currentSelect.unselect();
    });
  });

  /// The 12th draft's things on [page] ([k] page units a preview pixel):
  /// one stroke for each ink thing across its box, the shape's square and
  /// circle, the photo and the text box.
  Future<void> putThings(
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
    ]);

    late List<int> bytes;
    await tester.runAsync(() async => bytes = await _photoBytes());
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
  }

  /// A real editor [width] wide and [height] high (with its toolbar) at
  /// device pixel ratio 2 on a grid note, the 12th draft's things on its
  /// first page, the shape and the photo lassoed with the stylus and
  /// 「화면 캡처」 run. Returns the boundary to capture.
  Future<GlobalKey> mountCapture(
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
              path: '/capture-window-capture-$name',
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
    final k = page.size.width / _width;
    await putThings(tester, editor, page, k);

    // the lasso round the shape and the photo
    final loop = const Rect.fromLTRB(60, 250, 530, 392).inflate(14);
    Offset onScreen(Offset point) => page.renderBox!.localToGlobal(point * k);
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
      await pen.moveTo(
        onScreen(point),
        timeStamp: Duration(milliseconds: time),
      );
    }
    await pen.up(timeStamp: Duration(milliseconds: time + 10));
    await tester.pumpAndSettle();
    expect(Select.currentSelect.selectResult.strokes, hasLength(2));
    expect(Select.currentSelect.selectResult.images, hasLength(1));

    final ran = tester
        .widget<AppActionScope>(find.byType(AppActionScope))
        .notifier!
        .run(
          AppActionIds.captureSelection,
          tester.element(find.byType(Editor)),
        );
    expect(ran, isTrue);
    await tester.pumpAndSettle();
    expect(find.byType(KitCaptureWindow), findsOneWidget);
    return boundary;
  }

  Future<void> save(
    WidgetTester tester,
    GlobalKey boundary,
    String name,
  ) async {
    // flutter_test draws shadows without their blur: the flag is read as
    // the bar paints, so everything paints again with it off
    void repaintAll() {
      void mark(RenderObject o) {
        o.markNeedsPaint();
        o.visitChildren(mark);
      }

      mark(boundary.currentContext!.findRenderObject()!);
    }

    debugDisableShadows = false;
    try {
      repaintAll();
      await tester.pump();
      await tester.runAsync(() async {
        final object =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final image = await object.toImage(pixelRatio: 2);
        final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
        Directory(_outDir).createSync(recursive: true);
        File('$_outDir/app-t24-$name.png')
            .writeAsBytesSync(png.buffer.asUint8List());
        image.dispose();
      });
    } finally {
      debugDisableShadows = true;
      repaintAll();
      await tester.pump();
    }
  }

  Future<void> end(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  }

  group('screen capture window captures', skip: !_capture, () {
    testWidgets('capture', (tester) async {
      final boundary = await mountCapture(tester, 'capture');
      await save(tester, boundary, 'capture');
      await end(tester);
    });

    testWidgets('capture360', (tester) async {
      final boundary = await mountCapture(
        tester,
        'capture360',
        width: 360,
        height: 46 + 600,
      );
      await save(tester, boundary, 'capture360');
      await end(tester);
    });

    testWidgets('the bar over the region', (tester) async {
      final boundary = await mountCapture(tester, 'flip');
      final window = find.byType(KitCaptureWindow);
      final area = tester.getRect(window);
      final corner = find.byKey(const ValueKey('capture-corner-se'));
      // the region's foot 60 over the area's: no room under it
      final hand = await tester.startGesture(tester.getCenter(corner));
      await hand.moveBy(
        Offset(0, area.bottom - 60 - tester.getCenter(corner).dy),
      );
      await hand.up();
      await tester.pumpAndSettle();
      final region = tester.widget<KitCaptureWindow>(window).region;
      final bar = tester.getRect(find.byKey(const ValueKey('capture-bar')));
      expect(bar.bottom, closeTo(area.top + region.top - 14, 1e-6));
      await save(tester, boundary, 'flip');
      await end(tester);
    });
  });
}
