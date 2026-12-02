import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart'
    show FlutterQuillLocalizations, QuillEditor;
import 'package:flutter_test/flutter_test.dart';
import 'package:saber/components/canvas/_canvas_painter.dart';
import 'package:saber/components/canvas/canvas_gesture_detector.dart';
import 'package:saber/components/canvas/canvas_image.dart';
import 'package:saber/components/canvas/inner_canvas.dart';
import 'package:saber/components/canvas/interactive_canvas.dart';
import 'package:saber/data/actions/app_action_ids.dart';
import 'package:saber/data/actions/app_action_registry.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/extensions/matrix4_extensions.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/eraser.dart';
import 'package:saber/data/tools/pen.dart';
import 'package:saber/data/tools/select.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/editor/editor.dart';

import '../utils/test_mock_channel_handlers.dart';

/// Panning only moves the view: the canvas gives Flutter the page widgets it
/// built last, so the pages on screen are not built again at each frame
/// (stage 2, pan fix 1). They are built again when the zoom, the canvas
/// size or the pages change, when a page comes back on screen, and when the
/// editor builds the canvas again (drawing, the lasso).
/// A 1 x 1 transparent PNG.
final _onePixelPng = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, //
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, //
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00, //
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00, //
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49, //
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82, //
]);

/// A picture the picker hands over.
final class _PickedPhoto extends PlatformFile {
  @override
  String get name => 'photo.png';

  @override
  String? get path => null;

  @override
  Future<Uint8List> readAsBytes() async => _onePixelPng;

  @override
  dynamic noSuchMethod(Invocation invocation) => throw StateError(
    'Unexpected picked file access: ${invocation.memberName}',
  );
}

/// The picture picker: it hands over one picture at once.
final class _OnePhotoPicker extends FilePickerPlatform {
  @override
  Future<List<PlatformFile>> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async => [_PickedPhoto()];
}

void main() {
  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    setupMockPathProvider();
    setupMockPrinting();
    setupMockWindowManager();
    FlavorConfig.setup();
    await FileManager.init();
    CanvasTransformCache.clear();
  });
  tearDown(CanvasTransformCache.clear);

  group('a canvas with a counting page builder', () {
    late List<EditorPage> pages;
    late TransformationController controller;

    /// The number of times the page builder built each page.
    late List<int> builds;

    /// The zoom each page build read.
    late List<double> scales;
    late ValueNotifier<double> width;
    late ValueNotifier<int> generation;
    var mounts = 0;

    /// A canvas 1000 x 600 over three pages of 1000 x 1400, at 100%.
    Future<void> mount(WidgetTester tester) async {
      pages = [for (var i = 0; i < 3; i++) EditorPage()];
      controller = TransformationController();
      builds = [0, 0, 0];
      scales = [];
      width = ValueNotifier(1000);
      generation = ValueNotifier(0);
      const size = Size(1000, 600);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        for (final page in pages) {
          page.dispose();
        }
      });
      Widget pageBuilder(BuildContext context, int index) {
        while (builds.length <= index) {
          builds.add(0);
        }
        builds[index]++;
        scales.add(controller.value.approxScale);
        final page = pages[index];
        return SizedBox(width: page.size.width, height: page.size.height);
      }

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(size: size),
          child: TranslationProvider(
            child: MaterialApp(
              home: ValueListenableBuilder<double>(
                valueListenable: width,
                builder: (context, w, child) => Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(width: w, height: size.height, child: child),
                ),
                // the same canvas widget while only the width changes; a new
                // one (the editor built again) at each generation
                child: ValueListenableBuilder<int>(
                  valueListenable: generation,
                  builder: (context, _, _) => CanvasGestureDetector(
                    // a path of its own: a failed test leaves its view behind
                    filePath: '/pan-rebuild/${++mounts}',
                    isDrawGesture: (_) => false,
                    onDrawStart: (_) {},
                    onDrawUpdate: (_) {},
                    onDrawEnd: (_) {},
                    updatePointerData: (_, _) {},
                    onHovering: () {},
                    onHoveringEnd: () {},
                    onStylusButtonChanged: (_) {},
                    undo: () {},
                    redo: () {},
                    pages: pages,
                    initialPageIndex: null,
                    pageBuilder: pageBuilder,
                    placeholderPageBuilder: (context, index) {
                      final page = pages[index];
                      return SizedBox(
                        width: page.size.width,
                        height: page.size.height,
                      );
                    },
                    isTextEditing: () => false,
                    transformationController: controller,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    Set<int> rendered() => {
      for (var i = 0; i < pages.length; i++)
        if (pages[i].isRendered) i,
    };

    Future<void> panTo(WidgetTester tester, double y, {double scale = 1}) {
      controller.value = Matrix4.diagonal3Values(scale, scale, 1)
        ..setTranslationRaw(0, -y, 0);
      return tester.pump();
    }

    testWidgets('변환만 20 px씩 100번 바꾸면 보이는 쪽의 pageBuilder가 다시 불리지 '
        '않는다', (tester) async {
      await mount(tester);
      expect(rendered(), {0});
      expect(builds, [1, 0, 0]);

      // down 1,600 px and back up 400: the second page comes on screen, the
      // first leaves and comes back
      var shown = rendered();
      final want = List.of(builds);
      final entered = <int>[];
      for (var step = 1; step <= 100; step++) {
        final y = step <= 80 ? 20.0 * step : 1600 - 20.0 * (step - 80);
        await panTo(tester, y);
        final now = rendered();
        for (final index in now.difference(shown)) {
          want[index]++;
          entered.add(index);
        }
        shown = now;
        expect(builds, want, reason: 'step $step (y $y)');
      }
      // the pan went past pages coming on screen and going (the count
      // could fail)
      expect(entered, [1, 0]);
      expect(builds, [2, 1, 0]);
    });

    testWidgets('배율이 바뀌면 쪽을 다시 짓는다', (tester) async {
      await mount(tester);
      await panTo(tester, 100);
      expect(builds, [1, 0, 0]);

      await panTo(tester, 100, scale: 1.5);
      expect(builds, [2, 0, 0]);
      expect(scales.last, 1.5);
      // then panning at the new zoom builds nothing again
      await panTo(tester, 140, scale: 1.5);
      expect(builds, [2, 0, 0]);
    });

    testWidgets('the canvas size changing builds the pages on screen again', (
      tester,
    ) async {
      await mount(tester);
      await panTo(tester, 100);
      expect(builds, [1, 0, 0]);
      width.value = 900;
      await tester.pump();
      expect(builds, [2, 0, 0]);
    });

    testWidgets('the editor building the canvas again builds the pages on '
        'screen again', (tester) async {
      await mount(tester);
      await panTo(tester, 100);
      expect(builds, [1, 0, 0]);
      generation.value++;
      await tester.pump();
      expect(builds, [2, 0, 0]);
    });

    testWidgets('a page added without the editor building again (a text box '
        'change adds the empty last page) builds the pages on screen again at '
        'the next pan: each draws the number of pages', (tester) async {
      await mount(tester);
      await panTo(tester, 100);
      expect(builds, [1, 0, 0]);
      pages.add(EditorPage());
      await panTo(tester, 120);
      expect(builds, [2, 0, 0]);
    });
  });

  group('the editor, panned', () {
    late EditorPage page;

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
                path: '/pan-rebuild',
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

    /// The first page's painter as it is on screen now.
    CanvasPainter painter(WidgetTester tester) => tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((paint) => paint.foregroundPainter)
        .whereType<CanvasPainter>()
        .firstWhere((painter) => painter.pageIndex == 0);

    InnerCanvas innerCanvas(WidgetTester tester) =>
        tester.widgetList<InnerCanvas>(find.byType(InnerCanvas)).first;

    /// Pans 8 px down five times, and checks the page was not built again.
    Future<void> pan(WidgetTester tester) async {
      final transform = tester
          .widget<InteractiveCanvasViewer>(find.byType(InteractiveCanvasViewer))
          .transformationController!;
      final before = innerCanvas(tester);
      for (var step = 1; step <= 5; step++) {
        transform.value = Matrix4.translationValues(0, -8.0 * step, 0);
        await tester.pump();
      }
      expect(innerCanvas(tester), same(before));
    }

    /// Draws a pen stroke from (300, 300) to (380, 360).
    Future<void> drawStroke(WidgetTester tester) async {
      final gesture = await tester.startGesture(
        at(300, 300),
        kind: PointerDeviceKind.stylus,
      );
      for (final point in const [
        Offset(320, 330),
        Offset(340, 310),
        Offset(360, 345),
        Offset(380, 360),
      ]) {
        await gesture.moveTo(at(point.dx, point.dy));
        await tester.pump();
      }
      await gesture.up();
      await tester.pump();
    }

    /// Puts the stylus down at (220, 220) and goes round (220..480, 220..480)
    /// with it, still down.
    Future<TestGesture> loop(WidgetTester tester) async {
      final gesture = await tester.startGesture(
        at(220, 220),
        kind: PointerDeviceKind.stylus,
      );
      for (final point in const [
        Offset(350, 220),
        Offset(480, 220),
        Offset(480, 350),
        Offset(480, 480),
        Offset(350, 480),
        Offset(220, 480),
        Offset(220, 350),
        Offset(220, 230),
      ]) {
        await gesture.moveTo(at(point.dx, point.dy));
        await tester.pump();
      }
      return gesture;
    }

    testWidgets('넘긴 뒤 그리기를 시작하면 새 획이 보인다', (tester) async {
      final editor = await mountEditor(tester);
      await pan(tester);
      expect(painter(tester).currentStroke, isNull);

      final gesture = await tester.startGesture(
        at(300, 300),
        kind: PointerDeviceKind.stylus,
      );
      await gesture.moveTo(at(330, 320));
      await tester.pump();
      final stroke = Pen.currentStroke;
      expect(stroke, isNotNull);
      expect(painter(tester).currentStroke, same(stroke));
      await gesture.up();
      await tester.pump();
      expect(page.strokes, [same(stroke)]);
      expect(painter(tester).currentStroke, isNull);
      editor.cancelAutosaveAndMarkSaved();
    });

    testWidgets('넘긴 뒤 올가미로 고른 것이 보인다', (tester) async {
      final editor = await mountEditor(tester);
      stows.selectRectangle.value = false;
      await drawStroke(tester);
      final stroke = page.strokes.single;
      editor.rebuild(() => editor.currentTool = Select.currentSelect);
      await tester.pump();
      await pan(tester);
      expect(painter(tester).currentSelection, isNull);

      final gesture = await loop(tester);
      final select = Select.currentSelect;
      // the loop shows while it is drawn
      expect(painter(tester).currentSelection, same(select.selectResult));
      await gesture.up();
      await tester.pump();
      expect(select.selectResult.strokes, [same(stroke)]);
      expect(painter(tester).currentSelection, same(select.selectResult));
      editor.cancelAutosaveAndMarkSaved();
    });

    testWidgets('넘긴 뒤 사진을 넣으면 보인다', (tester) async {
      final previous = FilePickerPlatform.instance;
      FilePickerPlatform.instance = _OnePhotoPicker();
      addTearDown(() => FilePickerPlatform.instance = previous);
      final editor = await mountEditor(tester);
      await pan(tester);
      expect(find.byType(CanvasImage), findsNothing);
      expect(innerCanvas(tester).currentToolIsSelect, isFalse);

      // the 'photo' action, as the toolbar runs it
      final actions = tester
          .widget<AppActionScope>(find.byType(AppActionScope))
          .notifier!;
      expect(
        actions.run(
          AppActionIds.pickPhoto,
          tester.element(find.byType(Editor)),
        ),
        isTrue,
      );
      await tester.pump();
      expect(page.images, hasLength(1));
      // the frame the change asks for
      await tester.pump();
      // on the page at once, and the lasso in hand to move it
      expect(find.byType(CanvasImage), findsOneWidget);
      expect(editor.currentTool, same(Select.currentSelect));
      expect(innerCanvas(tester).currentToolIsSelect, isTrue);
      editor.cancelAutosaveAndMarkSaved();
      // the picture lets go of its pixels 5 s after it leaves the screen
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('넘긴 뒤 지우개 올가미가 보인다', (tester) async {
      final editor = await mountEditor(tester);
      stows.eraserMode.value = EraserMode.lasso;
      final eraser = Eraser();
      editor.rebuild(() => editor.currentTool = eraser);
      await tester.pump();
      await pan(tester);
      expect(painter(tester).currentSelection, isNull);

      final gesture = await loop(tester);
      expect(eraser.lassoPath, isNotNull);
      expect(painter(tester).currentSelection?.path, same(eraser.lassoPath));
      await gesture.up();
      await tester.pump();
      expect(painter(tester).currentSelection, isNull);
      editor.cancelAutosaveAndMarkSaved();
    });
  });

  testWidgets('InnerCanvas는 다시 지어져도 같은 ScrollController를 쓴다', (tester) async {
    final core = EditorCoreInfo(filePath: '/pan-rebuild/inner')
      ..pages.add(EditorPage());
    addTearDown(core.dispose);
    var scale = 1.0;
    late StateSetter rebuild;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [FlutterQuillLocalizations.delegate],
        home: Center(
          child: StatefulBuilder(
            builder: (context, setState) {
              rebuild = setState;
              return InnerCanvas(
                pageIndex: 0,
                width: 500,
                height: 700,
                coreInfo: core,
                currentStroke: null,
                currentStrokeDetectedShape: null,
                currentSelection: null,
                currentToolIsSelect: false,
                currentScale: scale,
              );
            },
          ),
        ),
      ),
    );
    ScrollController controller() =>
        tester.widget<QuillEditor>(find.byType(QuillEditor)).scrollController;
    final first = controller();
    rebuild(() => scale = 2);
    await tester.pump();
    // the canvas was built again (the count could fail)
    expect(
      tester.widget<InnerCanvas>(find.byType(InnerCanvas)).currentScale,
      2,
    );
    expect(controller(), same(first));

    // and it goes with the canvas
    expect(ChangeNotifier.debugAssertNotDisposed(first), isTrue);
    await tester.pumpWidget(const SizedBox());
    expect(
      () => ChangeNotifier.debugAssertNotDisposed(first),
      throwsFlutterError,
    );
  });
}
