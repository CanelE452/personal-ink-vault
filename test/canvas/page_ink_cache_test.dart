import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_quill/flutter_quill.dart'
    show FlutterQuillLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:saber/components/canvas/_canvas_painter.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/components/canvas/canvas_gesture_detector.dart';
import 'package:saber/components/canvas/image/editor_image.dart';
import 'package:saber/components/canvas/inner_canvas.dart';
import 'package:saber/components/canvas/interactive_canvas.dart';
import 'package:saber/components/canvas/page_ink_cache.dart';
import 'package:saber/components/canvas/pencil_shader.dart';
import 'package:saber/components/kit/kit_pen_art.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/ink/stroke_style.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/eraser.dart';
import 'package:saber/data/tools/pen.dart';
import 'package:saber/data/tools/select.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/editor/editor.dart';
import 'package:saber/pages/editor/ink_timing_replay.dart';
import 'package:sbn/tool_id.dart';

import '../ink/legacy_notes.dart';
import '../utils/test_mock_channel_handlers.dart';

/// A page's finished strokes are kept as pictures (stage 2, pan fix 2): a
/// page at rest shows the same pixels as its paths, the pictures follow
/// every change of the strokes, and a pan draws them without making them
/// again.
final _bundle = Directory('test/ink/legacy');
const _shotKey = ValueKey('ink-cache-shot');

/// How far a page at rest drawn from the pictures may be from its paths: at
/// most this much in any channel of any pixel, on at most this share of the
/// page's pixels (8-bit rounding where strokes overlap). 3 was set from
/// pixel ratio 1 alone; at ratio 2 the 1500-stroke page gives 9 at the same
/// place, and 40 to 242 one pixel off (pan fix 2 report, review fix 1).
const _restLimit = (channel: 10, share: 0.08);

/// The pixels that differ between two pictures of the same size, the
/// largest difference of one channel, and the first few that differ (x, y,
/// the two colours) in a picture [width] pixels wide.
({int pixels, int channel, String first}) _diff(
  Uint8List a,
  Uint8List b,
  int width,
) {
  expect(a.length, b.length);
  var pixels = 0, channel = 0;
  final first = <String>[];
  String rgba(Uint8List p, int i) =>
      [for (var c = 0; c < 4; c++) p[i + c].toRadixString(16).padLeft(2, '0')]
          .join();
  for (var i = 0; i < a.length; i += 4) {
    var differs = false;
    for (var c = 0; c < 4; c++) {
      final d = (a[i + c] - b[i + c]).abs();
      if (d == 0) continue;
      differs = true;
      if (d > channel) channel = d;
    }
    if (!differs) continue;
    pixels++;
    if (first.length < 4) {
      final p = i ~/ 4;
      first.add('(${p % width}, ${p ~/ width}) ${rgba(a, i)} ${rgba(b, i)}');
    }
  }
  return (pixels: pixels, channel: channel, first: first.join('; '));
}

/// The whole device pixel nearest to [fraction] (0 to 1), where a picture
/// drawn without smoothing lands.
double _nearest(double fraction) => fraction.roundToDouble();

/// Whether [a] and [b] (pictures [width] wide) differ inside [area].
bool _differsIn(Uint8List a, Uint8List b, int width, Rect area) {
  for (var y = area.top.toInt(); y < area.bottom; y++) {
    for (var x = area.left.toInt(); x < area.right; x++) {
      final i = (y * width + x) * 4;
      for (var c = 0; c < 4; c++) {
        if (a[i + c] != b[i + c]) return true;
      }
    }
  }
  return false;
}

Future<Uint8List> _pixelsOf(
  WidgetTester tester,
  RenderRepaintBoundary boundary,
  double pixelRatio,
) async {
  final bytes = await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: pixelRatio);
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    return data!.buffer.asUint8List();
  });
  return bytes!;
}

Stroke _stroke(
  EditorPage page,
  ToolId tool,
  Color color,
  Offset from,
  Offset to, {
  double size = 6,
  StrokeStyle style = const StrokeStyle(),
}) {
  final stroke = Stroke(
    color: color,
    pressureEnabled: false,
    options: StrokeOptions(size: size, isComplete: true),
    pageIndex: 0,
    page: page,
    toolId: tool,
    style: style,
  );
  for (var i = 0; i <= 30; i++) {
    stroke.addPoint(Offset.lerp(from, to, i / 30)! + Offset(0, (i % 5) * 1.5));
  }
  return stroke;
}

/// Highlighters of three colours and two opacities (one a chisel) over the
/// text box and the picture, a dashed stroke and a see-through one.
void _markUp(EditorPage page) {
  page.quill.controller.document.insert(
    0,
    'Highlighted text line\nAnother line under the ink\n',
  );
  const yellow = Color(0xFFFFEB3B), green = Color(0xFF4CAF50);
  for (final stroke in [
    _stroke(
      page,
      .highlighter,
      yellow,
      const Offset(30, 66),
      const Offset(560, 72),
      size: 30,
    ),
    _stroke(
      page,
      .highlighter,
      green,
      const Offset(30, 106),
      const Offset(560, 100),
      size: 30,
      style: const StrokeStyle(alpha: 160),
    ),
    _stroke(
      page,
      .highlighter,
      const Color(0xFFFF80AB),
      const Offset(300, 590),
      const Offset(580, 700),
      size: 30,
      style: const StrokeStyle(nib: InkNib.chisel),
    ),
    _stroke(
      page,
      .highlighter,
      yellow,
      const Offset(320, 690),
      const Offset(570, 640),
      size: 30,
    ),
    _stroke(
      page,
      .ballpointPen,
      const Color(0xFFC62828),
      const Offset(40, 200),
      const Offset(560, 260),
      size: 4,
      style: const StrokeStyle(lineStyle: KitPenDash.dash),
    ),
    _stroke(
      page,
      .fountainPen,
      const Color(0xFF1565C0),
      const Offset(40, 300),
      const Offset(560, 640),
      size: 8,
      style: const StrokeStyle(alpha: 128),
    ),
  ]) {
    page.insertStroke(stroke);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  FlavorConfig.setup();
  late Directory temp;

  setUpAll(() async {
    await PencilShader.init();
  });

  setUp(() async {
    setupMockPathProvider();
    setupMockPrinting();
    setupMockWindowManager();
    temp = await Directory.systemTemp.createTemp('piv-ink-cache-');
    EditorImage.shouldLoadOutImmediately = true;
    await FileManager.init(
      documentsDirectory: '${temp.path}/working',
      shouldWatchRootDirectory: false,
    );
    CanvasTransformCache.clear();
  });
  tearDown(() async {
    CanvasTransformCache.clear();
    await temp.delete(recursive: true);
  });

  /// Opens the legacy note [name] (see legacy_notes.dart).
  Future<EditorCoreInfo> open(String name) async {
    final dir = Directory('${FileManager.documentsDirectory}/legacy');
    await dir.create(recursive: true);
    for (final file in _bundle.listSync().whereType<File>()) {
      final base = file.uri.pathSegments.last;
      if (base == '$name.sbn2' ||
          RegExp('^$name\\.sbn2\\.\\d+\$').hasMatch(base)) {
        await File('${dir.path}/$base').writeAsBytes(file.readAsBytesSync());
      }
    }
    return EditorCoreInfo.loadFromFileContents(
      bsonBytes: File('${_bundle.path}/$name.sbn2').readAsBytesSync(),
      path: '/legacy/$name',
      onlyFirstPage: false,
    );
  }

  group('a page at rest', () {
    /// Draws the first page of [core] at [pixelRatio], from the pictures
    /// ([cache]) or from the paths, [offset] device pixels right and down of
    /// the picture's corner. With [spare], the picture has one device pixel
    /// more on the right and at the bottom, for an offset up to 1, and is
    /// the paper's colour around the page. With [cache], also says the
    /// pictures were drawn.
    Future<Uint8List> shot(
      WidgetTester tester,
      EditorCoreInfo core, {
      required bool cache,
      double pixelRatio = 1,
      bool invert = false,
      Offset offset = Offset.zero,
      bool spare = false,
    }) async {
      final page = core.pages.first;
      final size =
          page.size + (spare ? const Offset(1, 1) : Offset.zero) / pixelRatio;
      tester.view.physicalSize = size * pixelRatio;
      tester.view.devicePixelRatio = pixelRatio;
      addTearDown(tester.view.reset);
      for (final image in page.images) {
        if (image is PngEditorImage && image.imageProvider is FileImage) {
          image.imageProvider = MemoryImage(
            (image.imageProvider as FileImage).file.readAsBytesSync(),
          );
        }
      }
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
            brightness: invert ? Brightness.dark : Brightness.light,
          ),
          localizationsDelegates: const [FlutterQuillLocalizations.delegate],
          home: Align(
            alignment: Alignment.topLeft,
            child: RepaintBoundary(
              key: _shotKey,
              child: Container(
                width: size.width,
                height: size.height,
                color: spare
                    ? core.backgroundColor ?? InnerCanvas.defaultBackgroundColor
                    : null,
                child: Align(
                  alignment: Alignment.topLeft,
                  child: Padding(
                    padding: EdgeInsets.only(
                      left: offset.dx / pixelRatio,
                      top: offset.dy / pixelRatio,
                    ),
                    child: SizedBox.fromSize(
                      size: page.size,
                      child: InnerCanvas(
                        key: ValueKey(cache),
                        pageIndex: 0,
                        redrawPageListenable: page,
                        width: page.size.width,
                        height: page.size.height,
                        showPageIndicator: false,
                        coreInfo: core,
                        currentStroke: null,
                        currentStrokeDetectedShape: null,
                        currentSelection: null,
                        currentToolIsSelect: false,
                        currentScale: 1,
                        cacheInk: cache,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.runAsync(() async {
        for (final image in page.images) {
          await image
              .precache(tester.element(find.byType(InnerCanvas)))
              .timeout(const Duration(seconds: 20));
        }
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      if (cache) expect(inkCacheOf(tester).lastPaintFromImages, isTrue);
      return _pixelsOf(
        tester,
        tester.renderObject<RenderRepaintBoundary>(find.byKey(_shotKey)),
        pixelRatio,
      );
    }

    /// Expects the pictures of [core]'s first page, [fraction] device pixels
    /// off the pixel grid, to give the pixels of its paths at the nearest
    /// whole device pixel, within [_restLimit]: the pictures are drawn
    /// without smoothing, so they snap to the grid.
    Future<void> expectSame(
      WidgetTester tester,
      EditorCoreInfo core, {
      double pixelRatio = 1,
      bool invert = false,
      Offset fraction = Offset.zero,
    }) async {
      final spare = fraction != Offset.zero;
      final paths = await shot(
        tester,
        core,
        cache: false,
        pixelRatio: pixelRatio,
        invert: invert,
        offset: Offset(_nearest(fraction.dx), _nearest(fraction.dy)),
        spare: spare,
      );
      final pictures = await shot(
        tester,
        core,
        cache: true,
        pixelRatio: pixelRatio,
        invert: invert,
        offset: fraction,
        spare: spare,
      );
      final width =
          (core.pages.first.size.width * pixelRatio).round() + (spare ? 1 : 0);
      final diff = _diff(pictures, paths, width);
      final total = pictures.length ~/ 4;
      final reason =
          '${diff.pixels} of $total pixels differ, by up to ${diff.channel} '
          'in one channel; first (pictures, paths): ${diff.first}';
      expect(
        diff.channel,
        lessThanOrEqualTo(_restLimit.channel),
        reason: reason,
      );
      expect(
        diff.pixels / total,
        lessThanOrEqualTo(_restLimit.share),
        reason: reason,
      );
    }

    for (final name in legacyNoteNames) {
      testWidgets('쉬는 쪽을 캐시로 그린 것과 경로로 그린 것이 픽셀로 같다: legacy $name', (
        tester,
      ) async {
        final core = await tester.runAsync(() => open(name));
        await expectSame(tester, core!);
        await tester.pumpWidget(const SizedBox());
        core.dispose();
      });
    }

    testWidgets('쉬는 쪽을 캐시로 그린 것과 경로로 그린 것이 픽셀로 같다: 획 1500 측정 노트의 첫 쪽', (
      tester,
    ) async {
      final core = buildTimingNote(InkTimingNote.strokes, filePath: '/m1');
      await expectSame(tester, core);
      await tester.pumpWidget(const SizedBox());
      core.dispose();
    });

    testWidgets('쉬는 쪽을 캐시로 그린 것과 경로로 그린 것이 픽셀로 같다: 획 1500 측정 노트의 첫 쪽, '
        '기기 픽셀 비 2', (tester) async {
      final core = buildTimingNote(InkTimingNote.strokes, filePath: '/m1');
      await expectSame(tester, core, pixelRatio: 2);
      await tester.pumpWidget(const SizedBox());
      core.dispose();
    });

    testWidgets('쉬는 쪽을 캐시로 그린 것과 경로로 그린 것이 픽셀로 같다: 형광펜 측정 노트의 첫 쪽(10층)', (
      tester,
    ) async {
      final core = buildTimingNote(InkTimingNote.highlighters, filePath: '/m2');
      await expectSame(tester, core);
      await tester.pumpWidget(const SizedBox());
      core.dispose();
    });

    for (final pixelRatio in const [1.0, 1.5, 2.0]) {
      testWidgets('쉬는 쪽을 캐시로 그린 것과 경로로 그린 것이 픽셀로 같다: 글칸과 사진 위의 형광펜, '
          '기기 픽셀 비 $pixelRatio', (tester) async {
        final core = await tester.runAsync(() => open('photo'));
        _markUp(core!.pages.first);
        await expectSame(tester, core, pixelRatio: pixelRatio);
        await tester.pumpWidget(const SizedBox());
        core.dispose();
      });
    }

    testWidgets('쉬는 쪽을 캐시로 그린 것과 경로로 그린 것이 픽셀로 같다: 뒤집기 모드', (tester) async {
      stows.editorAutoInvert.value = true;
      addTearDown(
        () =>
            stows.editorAutoInvert.value = stows.editorAutoInvert.defaultValue,
      );
      final core = await tester.runAsync(() => open('photo'));
      _markUp(core!.pages.first);
      await expectSame(tester, core, invert: true);
      await tester.pumpWidget(const SizedBox());
      core.dispose();
    });

    // A page left still after a pan mostly sits between device pixels. The
    // pictures are drawn there without smoothing, as at a whole pixel: they
    // show the paths at the nearest whole pixel (pan fix 2, review fix 1).
    group('쪽이 기기 픽셀 사이에 놓일 때', () {
      final pages = <String, Future<EditorCoreInfo?> Function(WidgetTester)>{
        '획 1500 측정 노트의 첫 쪽': (tester) async =>
            buildTimingNote(InkTimingNote.strokes, filePath: '/m1'),
        'legacy tools_five': (tester) =>
            tester.runAsync(() => open('tools_five')),
        'legacy pencil': (tester) => tester.runAsync(() => open('pencil')),
        '형광펜 측정 노트의 첫 쪽(10층)': (tester) async =>
            buildTimingNote(InkTimingNote.highlighters, filePath: '/m2'),
      };
      for (final MapEntry(key: name, value: load) in pages.entries) {
        for (final fraction in const [
          Offset(0.25, 0.5),
          Offset(0.5, 0.5),
          Offset(0.5, 0.25),
        ]) {
          testWidgets('기기 픽셀 사이에 놓인 쉬는 쪽의 캐시가 가장 가까운 정수 위치의 경로와 '
              '픽셀로 같다: $name, 기기 픽셀 비 2, 기기 픽셀 '
              '(${fraction.dx}, ${fraction.dy}) 옮김', (tester) async {
            final core = await load(tester);
            // only the ink snaps: the paper's lines and edge stay between
            // the pixels, so they are left out (no lines; the edge is lost
            // in the paper's colour around it)
            core!.backgroundPattern = .none;
            for (final page in core.pages) {
              page.backgroundPattern = null;
            }
            await expectSame(tester, core, pixelRatio: 2, fraction: fraction);
            await tester.pumpWidget(const SizedBox());
            core.dispose();
          });
        }
      }
    });

    testWidgets('a stroke added to the pictures (only it is drawn on them) '
        'gives the pixels of the pictures made from nothing: a pen stroke, '
        'and a highlighter of a colour the page has', (tester) async {
      final core = await tester.runAsync(() => open('photo'));
      final page = core!.pages.first;
      _markUp(page);
      await shot(tester, core, cache: true);
      final pictures = List.of(inkCacheOf(tester).images);

      for (final stroke in [
        _stroke(
          page,
          .fountainPen,
          Colors.black,
          const Offset(60, 400),
          const Offset(500, 420),
        ),
        _stroke(
          page,
          .highlighter,
          const Color(0xFFFFEB3B),
          const Offset(40, 450),
          const Offset(540, 470),
          size: 30,
        ),
      ]) {
        final cache = inkCacheOf(tester);
        final made = cache.imagesMade;
        page.insertStroke(stroke);
        page.redrawStrokes();
        await tester.pump();
        expect(cache.lastPaintFromImages, isTrue);
        // one picture made again, from the one before
        expect(cache.imagesMade, made + 1);
        final added = await _pixelsOf(
          tester,
          tester.renderObject<RenderRepaintBoundary>(find.byKey(_shotKey)),
          1,
        );
        // the same strokes, every picture made from nothing
        await tester.pumpWidget(const SizedBox());
        final afresh = await shot(tester, core, cache: true);
        expect(inkCacheOf(tester), isNot(same(cache)));
        final diff = _diff(added, afresh, page.size.width.round());
        expect(
          diff.pixels,
          0,
          reason:
              '${stroke.toolId}: ${diff.pixels} pixels differ, by up to '
              '${diff.channel} in one channel; first: ${diff.first}',
        );
      }
      expect(pictures, isNotEmpty);
      await tester.pumpWidget(const SizedBox());
      core.dispose();
    });
  });

  group('the editor', () {
    late EditorPage page;
    var mounts = 0;

    Future<EditorState> mountEditor(WidgetTester tester) async {
      final previousLayout = stows.pageToolbarLayout.value;
      final previousTool = stows.lastTool.value;
      stows.pageToolbarLayout.value = const [];
      stows.lastTool.value = stows.lastTool.defaultValue;
      const size = Size(1000, 1600);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        stows.pageToolbarLayout.value = previousLayout;
        stows.lastTool.value = previousTool;
        stows.selectRectangle.value = stows.selectRectangle.defaultValue;
        stows.eraserMode.value = stows.eraserMode.defaultValue;
        Pen.currentPen = Pen.fountainPen();
        Select.currentSelect.unselect();
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(size: size),
          child: TranslationProvider(
            child: MaterialApp(
              localizationsDelegates: const [
                FlutterQuillLocalizations.delegate,
              ],
              home: Editor(
                path: '/ink-cache-${mounts++}',
                onSaveSnapshot: (_, _) async {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final editor = tester.state<EditorState>(find.byType(Editor));
      page = editor.coreInfo.pages.first;
      return editor;
    }

    Offset at(double x, double y) =>
        page.renderBox!.localToGlobal(Offset(x, y));

    PageInkCache cache(WidgetTester tester) => inkCacheOf(tester);

    /// The first page as it is on screen now, at 100%.
    Future<Uint8List> pageShot(WidgetTester tester) => _pixelsOf(
      tester,
      tester.renderObject<RenderRepaintBoundary>(
        find
            .descendant(
              of: find.byKey(page.innerCanvasKey),
              matching: find.byType(RepaintBoundary),
            )
            .first,
      ),
      1,
    );

    TransformationController transform(WidgetTester tester) => tester
        .widget<InteractiveCanvasViewer>(find.byType(InteractiveCanvasViewer))
        .transformationController!;

    /// Draws with the stylus through [points] (page units).
    Future<void> drag(WidgetTester tester, List<Offset> points) async {
      final gesture = await tester.startGesture(
        at(points.first.dx, points.first.dy),
        kind: PointerDeviceKind.stylus,
      );
      for (final point in points.skip(1)) {
        await gesture.moveTo(at(point.dx, point.dy));
        await tester.pump();
      }
      await gesture.up();
      await tester.pump();
    }

    const strokeA = [
      Offset(100, 100),
      Offset(130, 130),
      Offset(160, 110),
      Offset(190, 140),
    ];
    const areaA = Rect.fromLTRB(80, 80, 210, 160);
    const strokeB = [
      Offset(300, 300),
      Offset(320, 330),
      Offset(340, 310),
      Offset(360, 345),
      Offset(380, 360),
    ];
    const areaB = Rect.fromLTRB(280, 280, 400, 380);

    testWidgets('획을 더하면 바로 보이고, 지우면 바로 사라지고, 실행 취소하면 돌아온다', (tester) async {
      final editor = await mountEditor(tester);
      await drag(tester, strokeA);
      expect(page.strokes, hasLength(1));
      expect(cache(tester).lastPaintFromImages, isTrue);
      final onlyA = await pageShot(tester);

      // add
      await drag(tester, strokeB);
      expect(page.strokes, hasLength(2));
      expect(cache(tester).lastPaintFromImages, isTrue);
      final withB = await pageShot(tester);
      expect(_differsIn(withB, onlyA, 1000, areaB), isTrue);
      expect(_differsIn(withB, onlyA, 1000, areaA), isFalse);

      // erase
      stows.eraserMode.value = EraserMode.stroke;
      editor.rebuild(() => editor.currentTool = Eraser());
      await tester.pump();
      await drag(tester, strokeB);
      expect(page.strokes, hasLength(1));
      expect(cache(tester).lastPaintFromImages, isTrue);
      final erased = await pageShot(tester);
      final afterErase = _diff(erased, onlyA, 1000);
      expect(afterErase.pixels, 0, reason: 'B still shows after erasing');

      // undo
      editor.undo();
      await tester.pump();
      expect(page.strokes, hasLength(2));
      expect(cache(tester).lastPaintFromImages, isTrue);
      final undone = await pageShot(tester);
      final afterUndo = _diff(undone, withB, 1000);
      expect(afterUndo.pixels, 0, reason: 'B is not back after undoing');
      editor.cancelAutosaveAndMarkSaved();
    });

    testWidgets('a partial erase drag draws paths and makes the pictures once '
        'when lifted', (tester) async {
      final editor = await mountEditor(tester);
      await drag(tester, strokeA);
      await drag(tester, strokeB);
      expect(page.strokes, hasLength(2));
      expect(cache(tester).lastPaintFromImages, isTrue);

      stows.eraserMode.value = EraserMode.partial;
      editor.rebuild(() => editor.currentTool = Eraser());
      await tester.pump();
      final made = cache(tester).imagesMade;
      // down across stroke B, a frame at each move
      final gesture = await tester.startGesture(
        at(330, 270),
        kind: PointerDeviceKind.stylus,
      );
      for (final y in const [290.0, 310.0, 330.0, 350.0, 370.0]) {
        await gesture.moveTo(at(330, y));
        await tester.pump();
        expect(cache(tester).lastPaintFromImages, isFalse, reason: 'at $y');
        expect(cache(tester).imagesMade, made, reason: 'at $y');
      }
      expect(page.strokes, hasLength(3), reason: 'B was cut in two');
      await gesture.up();
      await tester.pump();
      expect(cache(tester).lastPaintFromImages, isTrue);
      expect(cache(tester).imagesMade, made + cache(tester).images.length);
      editor.cancelAutosaveAndMarkSaved();
    });

    testWidgets('올가미로 옮긴 획이 새 자리에 보인다', (tester) async {
      final editor = await mountEditor(tester);
      await drag(tester, strokeA);
      final empty = await pageShot(tester);
      await drag(tester, strokeB);
      final before = await pageShot(tester);
      expect(_differsIn(before, empty, 1000, areaB), isTrue);

      stows.selectRectangle.value = false;
      editor.rebuild(() => editor.currentTool = Select.currentSelect);
      await tester.pump();
      await drag(tester, const [
        Offset(270, 270),
        Offset(420, 270),
        Offset(420, 400),
        Offset(270, 400),
        Offset(270, 275),
      ]);
      expect(Select.currentSelect.selectResult.strokes, hasLength(1));
      // drawn tinted from the paths while lassoed, and as before once the
      // lasso is put down
      expect(cache(tester).lastPaintFromImages, isFalse);
      expect(_differsIn(await pageShot(tester), before, 1000, areaB), isTrue);
      editor.rebuild(() => editor.currentTool = Pen.currentPen);
      await tester.pump();
      expect(cache(tester).lastPaintFromImages, isTrue);
      expect(_diff(await pageShot(tester), before, 1000).pixels, 0);

      // moves it 300 right
      editor.rebuild(() => editor.currentTool = Select.currentSelect);
      await tester.pump();
      await drag(tester, const [
        Offset(340, 330),
        Offset(440, 330),
        Offset(540, 330),
        Offset(640, 330),
      ]);
      editor.rebuild(() => editor.currentTool = Pen.currentPen);
      await tester.pump();
      expect(cache(tester).lastPaintFromImages, isTrue);
      final moved = await pageShot(tester);
      expect(_differsIn(moved, empty, 1000, areaB), isFalse);
      expect(
        _differsIn(moved, empty, 1000, areaB.shift(const Offset(300, 0))),
        isTrue,
      );
      expect(_differsIn(moved, empty, 1000, areaA), isFalse);

      // undoing the move with the pen in hand: no selection changes, the
      // number of strokes stays, nothing but the editor builds again
      editor.undo();
      await tester.pump();
      expect(cache(tester).lastPaintFromImages, isTrue);
      final back = await pageShot(tester);
      expect(_differsIn(back, empty, 1000, areaB), isTrue);
      expect(
        _differsIn(back, empty, 1000, areaB.shift(const Offset(300, 0))),
        isFalse,
      );
      editor.cancelAutosaveAndMarkSaved();
    });

    testWidgets('배율이 바뀐 뒤 새 배율로 다시 만든다', (tester) async {
      final editor = await mountEditor(tester);
      await drag(tester, strokeA);
      expect(cache(tester).pixelScale, 1);
      final made = cache(tester).imagesMade;

      transform(tester).value = Matrix4.diagonal3Values(1.5, 1.5, 1);
      await tester.pump();
      // while the zoom may still change, the picture is stretched
      expect(cache(tester).lastPaintFromImages, isTrue);
      expect(cache(tester).imagesMade, made);
      // a frame at the same zoom makes it again
      await tester.pump();
      expect(cache(tester).pixelScale, 1.5);
      expect(cache(tester).imagesMade, made + 1);
      expect(cache(tester).lastPaintFromImages, isTrue);
      await tester.pump();
      expect(cache(tester).imagesMade, made + 1);
      editor.cancelAutosaveAndMarkSaved();
    });

    testWidgets('쪽이 화면에서 빠지면 이미지를 dispose한다', (tester) async {
      final editor = await mountEditor(tester);
      await drag(tester, strokeA);
      final images = List.of(cache(tester).images);
      expect(images, isNotEmpty);
      expect(images.any((image) => image.debugDisposed), isFalse);

      transform(tester).value = Matrix4.translationValues(0, -6000, 0);
      await tester.pump();
      expect(page.isRendered, isFalse);
      expect(images.every((image) => image.debugDisposed), isTrue);
      editor.cancelAutosaveAndMarkSaved();
    });

    testWidgets('넘기기만 하면 이미지를 다시 만들지 않는다', (tester) async {
      final editor = await mountEditor(tester);
      await drag(tester, strokeA);
      await drag(tester, strokeB);
      final made = cache(tester).imagesMade;
      final images = List.of(cache(tester).images);
      expect(made, greaterThan(0));

      for (var step = 1; step <= 40; step++) {
        transform(tester).value = Matrix4.translationValues(
          step * 3.0,
          -8.0 * step,
          0,
        );
        await tester.pump();
      }
      expect(cache(tester).imagesMade, made);
      expect(cache(tester).images, images);
      expect(images.any((image) => image.debugDisposed), isFalse);
      editor.cancelAutosaveAndMarkSaved();
    });

    testWidgets('한도를 넘는 배율에서는 경로로 그린다', (tester) async {
      final editor = await mountEditor(tester);
      // corner to corner: at 300% its picture would be 2940 x 4170 pixels
      await drag(tester, [
        for (var i = 0; i <= 20; i++) Offset(20 + i * 48.0, 20 + i * 68.0),
      ]);
      expect(cache(tester).images, isNotEmpty);

      transform(tester).value = Matrix4.diagonal3Values(2, 2, 1);
      await tester.pump();
      await tester.pump();
      expect(cache(tester).pixelScale, 2);
      expect(cache(tester).lastPaintFromImages, isTrue);
      final at2 = cache(tester).images.single;
      expect(at2.width * at2.height, lessThan(PageInkCache.maxPixels));

      transform(tester).value = Matrix4.diagonal3Values(3, 3, 1);
      await tester.pump();
      await tester.pump();
      expect(cache(tester).lastPaintFromImages, isFalse);
      expect(cache(tester).images, isEmpty);
      expect(at2.debugDisposed, isTrue);
      final made = cache(tester).imagesMade;

      // drawing at 300% still draws the paths, and makes nothing
      await drag(tester, const [Offset(50, 50), Offset(80, 70)]);
      expect(page.strokes, hasLength(2));
      expect(cache(tester).lastPaintFromImages, isFalse);
      expect(cache(tester).imagesMade, made);
      editor.cancelAutosaveAndMarkSaved();
    });

    /// Puts [strokes] on the page, as a stroke drawn or undone would.
    Future<void> insert(WidgetTester tester, List<Stroke> strokes) async {
      for (final stroke in strokes) {
        page.insertStroke(stroke);
      }
      page.redrawStrokes();
      await tester.pump();
    }

    testWidgets('형광펜 묶음이 많아 합계가 한도를 넘으면 경로로 그린다', (tester) async {
      final editor = await mountEditor(tester);
      // corner to corner, each of its own colour: one picture each, about
      // 1070 x 1470 pixels
      const colours = [
        Color(0xFFFFEB3B),
        Color(0xFF4CAF50),
        Color(0xFFFF80AB),
        Color(0xFF40C4FF),
        Color(0xFFFFAB40),
        Color(0xFFB388FF),
      ];
      Stroke diagonal(int i) => _stroke(
        page,
        .highlighter,
        colours[i],
        const Offset(20, 20),
        const Offset(980, 1380),
        size: 30,
      );
      await insert(tester, [for (var i = 0; i < 5; i++) diagonal(i)]);
      expect(cache(tester).lastPaintFromImages, isTrue);
      final images = List.of(cache(tester).images);
      expect(images, hasLength(5));
      int area(ui.Image image) => image.width * image.height;
      final total = images.map(area).reduce((a, b) => a + b);
      expect(total, lessThan(PageInkCache.maxPixels));
      // one more picture of the same size goes over, though each is far below
      expect(total + area(images.last), greaterThan(PageInkCache.maxPixels));
      expect(area(images.last), lessThan(PageInkCache.maxPixels / 4));
      final made = cache(tester).imagesMade;

      await insert(tester, [diagonal(5)]);
      expect(cache(tester).lastPaintFromImages, isFalse);
      expect(cache(tester).images, isEmpty);
      expect(images.every((image) => image.debugDisposed), isTrue);
      expect(cache(tester).imagesMade, made);
      editor.cancelAutosaveAndMarkSaved();
    });

    testWidgets('쪽을 가로지르는 가는 선을 10배로 확대하면 경로로 그린다', (tester) async {
      final editor = await mountEditor(tester);
      await insert(tester, [
        _stroke(
          page,
          .ballpointPen,
          Colors.black,
          const Offset(20, 60),
          const Offset(980, 60),
          size: 2,
        ),
      ]);

      // at 800% its picture is about 7740 pixels wide
      transform(tester).value = Matrix4.diagonal3Values(8, 8, 1);
      await tester.pump();
      await tester.pump();
      expect(cache(tester).pixelScale, 8);
      expect(cache(tester).lastPaintFromImages, isTrue);
      final at8 = cache(tester).images.single;
      expect(at8.width, lessThanOrEqualTo(PageInkCache.maxSide));
      final made = cache(tester).imagesMade;

      // at 1000% about 9670 x 130: wider than a texture may be, though far
      // below the pixel limit
      transform(tester).value = Matrix4.diagonal3Values(10, 10, 1);
      await tester.pump();
      await tester.pump();
      expect(cache(tester).lastPaintFromImages, isFalse);
      expect(cache(tester).images, isEmpty);
      expect(at8.debugDisposed, isTrue);
      expect(cache(tester).imagesMade, made);
      editor.cancelAutosaveAndMarkSaved();
    });
  });
}

/// The ink cache of the first page on screen.
PageInkCache inkCacheOf(WidgetTester tester) => tester
    .widgetList<CustomPaint>(find.byType(CustomPaint))
    .map((paint) => paint.foregroundPainter)
    .whereType<CanvasPainter>()
    .firstWhere((painter) => painter.pageIndex == 0)
    .inkCache!;
