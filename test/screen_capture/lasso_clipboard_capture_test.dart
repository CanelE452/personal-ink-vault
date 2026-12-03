import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_quill/flutter_quill.dart'
    show FlutterQuillLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:saber/components/canvas/_rectangle_stroke.dart';
import 'package:saber/components/canvas/_stroke.dart';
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

/// Writes screenshots of the lasso ⋯ menu with its clipboard rows (stage 2
/// Task 23: 자르기 · 맨 앞으로 · 맨 뒤로 on top, 복사하기 · 복제 ·
/// 붙여넣기 first) in a real editor to build/screen-review/t23/ with the
/// app's fonts at device pixel ratio 2: 586 wide (1172 pixels, as Task 22's
/// capture) and 360 wide. A zigzag and a square are lassoed. Runs only with
/// PIV_CAPTURE=1.
final _capture = Platform.environment['PIV_CAPTURE'] == '1';
final _outDir = captureDir('build/screen-review/t23');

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

  Future<void> shootMenu(WidgetTester tester, double width, String name) async {
    await tester.runAsync(loadCaptureFonts);
    final size = Size(width, 46 + 734);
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
              path: '/lasso-clipboard-capture-$name',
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
    // preview pixels on the page fitted to 586
    final k = page.size.width / 586;
    const ink = Color(0xff1f2a44);
    final zigzag =
        Stroke(
          color: ink,
          pressureEnabled: false,
          options: StrokeOptions(size: 2.2 * k, streamline: 0),
          pageIndex: 0,
          page: page,
          toolId: ToolId.ballpointPen,
        )..addPoints([
          for (var i = 0; i <= 12; i++)
            Offset(44 + 242 * i / 12, i.isEven ? 142 : 178) * k,
        ]);
    zigzag.options.isComplete = true;
    final square = RectangleStroke(
      color: ink,
      pressureEnabled: false,
      options: StrokeOptions(size: 2.2 * k),
      pageIndex: 0,
      page: page,
      toolId: .shapePen,
      rect: Rect.fromLTWH(62 * k, 196 * k, 124 * k, 96 * k),
    );
    page.strokes.addAll([zigzag, square]);
    editor.rebuild(() => editor.currentTool = Select.currentSelect);
    Select.currentSelect
      ..selectResult = SelectResult(
        pageIndex: 0,
        strokes: [zigzag, square],
        images: const [],
        path: Path()..addRect(Rect.fromLTRB(36 * k, 130 * k, 300 * k, 306 * k)),
      )
      ..doneSelecting = true;
    editor.rebuild(() {});
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('lasso-bar-more')));
    await tester.pumpAndSettle();
    for (final key in const [
      'lasso-menu-cut',
      'lasso-menu-front',
      'lasso-menu-back',
      'lasso-menu-copy',
      'lasso-menu-duplicate',
      'lasso-menu-paste',
    ]) {
      expect(find.byKey(ValueKey(key)), findsOneWidget, reason: key);
    }

    debugDisableShadows = false;
    try {
      await tester.runAsync(() async {
        final object =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final image = await object.toImage(pixelRatio: 2);
        final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
        Directory(_outDir).createSync(recursive: true);
        File('$_outDir/app-t23-$name.png')
            .writeAsBytesSync(png.buffer.asUint8List());
        image.dispose();
      });
    } finally {
      debugDisableShadows = true;
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  }

  group('lasso clipboard captures', skip: !_capture, () {
    testWidgets(
      'the lasso menu',
      (tester) => shootMenu(tester, 586, 'lasso-menu'),
    );
    testWidgets(
      'the lasso menu 360',
      (tester) => shootMenu(tester, 360, 'lasso-menu360'),
    );
  });
}
