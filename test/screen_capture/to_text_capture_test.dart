import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_quill/flutter_quill.dart'
    show FlutterQuillLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/data/actions/app_action_ids.dart';
import 'package:saber/data/actions/app_action_registry.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/planner/handwriting_recognizer.dart';
import 'package:saber/data/planner/planner_models.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/select.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/editor/editor.dart';
import 'package:sbn/canvas_background_pattern.dart';
import 'package:sbn/tool_id.dart';

import '../utils/screen_capture.dart';
import '../utils/test_mock_channel_handlers.dart';

/// Writes screenshots of 「글자로 바꾸기」 on the lasso (stage 2 Task 25) in
/// a real editor to build/screen-review/t25/ with the app's fonts at device
/// pixel ratio 2, 586 wide (1172 pixels, as the Task 22 to 24 captures):
/// the lasso ⋯ menu with the row on, the same where the device has no
/// engine (the row dimmed), and the candidate window with the readings of
/// the planner preview window (회의, 회외, 희의). Runs only with
/// PIV_CAPTURE=1.
final _capture = Platform.environment['PIV_CAPTURE'] == '1';
final _outDir = captureDir('build/screen-review/t25');

/// Reads nothing; answers the planner preview's three readings.
class _Recognizer implements HandwritingRecognizer {
  new(this.state);

  final HandwritingModelState state;

  @override
  late final models = HandwritingModels((_) async {});

  @override
  Future<HandwritingModelState> modelState(String language) async => state;

  @override
  Future<void> downloadModel(String language) async {}

  @override
  Future<List<String>> recognize(
    List<InkStroke> strokes, {
    String language = 'ko',
    required Size area,
  }) async => const ['회의', '회외', '희의'];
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
    );
    stows.editorToolbarTools.value = const [];
    stows.pageToolbarLayout.value = const [];
    addTearDown(() {
      stows.lastTool.value = saved.$1;
      stows.editorToolbarTools.value = saved.$2;
      stows.pageToolbarLayout.value = saved.$3;
      Select.currentSelect.unselect();
    });
  });

  /// The editor with writing lassoed; [step] then shows what is shot.
  Future<void> shoot(
    WidgetTester tester,
    String name,
    HandwritingModelState engine,
    Future<void> Function() step,
  ) async {
    await tester.runAsync(loadCaptureFonts);
    const size = Size(586, 46 + 734);
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final boundary = GlobalKey();
    await tester.pumpWidget(
      HandwritingRecognizerScope(
        recognizer: _Recognizer(engine),
        child: RepaintBoundary(
          key: boundary,
          child: TranslationProvider(
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              localizationsDelegates: const [
                FlutterQuillLocalizations.delegate,
              ],
              theme: ThemeData(
                fontFamily: captureLatin,
                fontFamilyFallback: const [captureKorean],
              ),
              home: Editor(
                path: '/to-text-capture-$name',
                customTitle: '강의노트 3주차',
                showDocumentHeader: false,
                onSaveSnapshot: (_, _) async {},
              ),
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
    // preview pixels on the page fitted to 586
    final k = page.size.width / 586;
    final writing =
        Stroke(
          color: const Color(0xff1f2a44),
          pressureEnabled: false,
          options: StrokeOptions(size: 2.2 * k, streamline: 0),
          pageIndex: 0,
          page: page,
          toolId: ToolId.ballpointPen,
        )..addPoints([
          for (var i = 0; i <= 12; i++)
            Offset(44 + 242 * i / 12, i.isEven ? 142 : 178) * k,
        ]);
    writing.options.isComplete = true;
    page.strokes.add(writing);
    editor.rebuild(() => editor.currentTool = Select.currentSelect);
    Select.currentSelect
      ..selectResult = SelectResult(
        pageIndex: 0,
        strokes: [writing],
        images: const [],
        path: Path()..addRect(Rect.fromLTRB(36 * k, 130 * k, 300 * k, 190 * k)),
      )
      ..doneSelecting = true;
    editor.rebuild(() {});
    await tester.pumpAndSettle();
    await step();

    // flutter_test draws shadows unblurred: draw them blurred
    debugDisableShadows = false;
    try {
      void mark(RenderObject object) {
        object.markNeedsPaint();
        object.visitChildren(mark);
      }

      mark(boundary.currentContext!.findRenderObject()!);
      await tester.pump();
      await tester.runAsync(() async {
        final object =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final image = await object.toImage(pixelRatio: 2);
        final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
        Directory(_outDir).createSync(recursive: true);
        File('$_outDir/app-t25-$name.png')
            .writeAsBytesSync(png.buffer.asUint8List());
        image.dispose();
      });
    } finally {
      debugDisableShadows = true;
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  }

  Future<void> openMenu(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('lasso-bar-more')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('lasso-menu-to-text')), findsOneWidget);
  }

  group('to-text captures', skip: !_capture, () {
    testWidgets('the lasso menu with the row on', (tester) async {
      await shoot(
        tester,
        'menu',
        HandwritingModelState.ready,
        () => openMenu(tester),
      );
    });

    testWidgets('the lasso menu on a device without an engine', (tester) async {
      await shoot(
        tester,
        'menu-dimmed',
        HandwritingModelState.unavailable,
        () => openMenu(tester),
      );
    });

    testWidgets('the candidate window', (tester) async {
      await shoot(tester, 'window', HandwritingModelState.ready, () async {
        final registry = tester
            .widget<AppActionScope>(find.byType(AppActionScope))
            .notifier!;
        expect(
          registry.run(
            AppActionIds.selectionToText,
            tester.element(find.byType(Editor)),
          ),
          isTrue,
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('kit-to-text-window')),
          findsOneWidget,
        );
      });
    });
  });
}
