import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_quill/flutter_quill.dart'
    show FlutterQuillLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:saber/components/canvas/_circle_stroke.dart';
import 'package:saber/components/canvas/_rectangle_stroke.dart';
import 'package:saber/data/actions/app_action_ids.dart';
import 'package:saber/data/actions/app_action_registry.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/select.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/editor/editor.dart';
import 'package:sbn/canvas_background_pattern.dart';

import '../utils/screen_capture.dart';
import '../utils/test_mock_channel_handlers.dart';

/// Writes screenshots of the lasso's resize handles in a real editor (stage
/// 2 Task 21, fix round 1) to build/screen-review/t21/app-t21-*.png with the
/// app's fonts at device pixel ratio 2, the editor 586 wide (its page fitted
/// to 586, as the 12th draft's page) on a grid note: the preview's shape
/// (60, 262, 210 x 130 on its page) lassoed and its bottom right handle held
/// at 80% and at 120%. Only the scaled shape shows while the hand is down.
/// Runs only with PIV_CAPTURE=1.
final _capture = Platform.environment['PIV_CAPTURE'] == '1';
final _outDir = captureDir('build/screen-review/t21');

/// The page units of a point on the preview's page, 586 wide.
const _k = 1000 / 586;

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

  /// The shape lassoed in a real editor, its resize handles shown, the
  /// bottom right one held where it scales the shape to [percent]; the
  /// picture goes to app-t21-[name].png.
  Future<void> shoot(WidgetTester tester, String name, int percent) async {
    await tester.runAsync(loadCaptureFonts);
    const size = Size(586, 46 + 734);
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
              path: '/lasso-resize-capture-$name',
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

    // the preview's `shp` (line 5344): a square and a circle
    const at = Offset(60, 262);
    final options = StrokeOptions(size: 2.2 * _k);
    page.strokes.addAll([
      RectangleStroke(
        color: const Color(0xff1f2a44),
        pressureEnabled: false,
        options: options,
        pageIndex: 0,
        page: page,
        toolId: .shapePen,
        rect: Rect.fromLTWH(
          (at.dx + 2) * _k,
          (at.dy + 2) * _k,
          124 * _k,
          96 * _k,
        ),
      ),
      CircleStroke(
        color: const Color(0xffd24b3d),
        pressureEnabled: false,
        options: options.copyWith(),
        pageIndex: 0,
        page: page,
        toolId: .shapePen,
        center: (at + const Offset(146, 66)) * _k,
        radius: 62 * _k,
      ),
    ]);
    editor.rebuild(() => editor.currentTool = Select.currentSelect);
    await tester.pumpAndSettle();

    // the lasso around it, with the stylus
    final loop = Rect.fromLTWH(at.dx, at.dy, 210, 130).inflate(24);
    Offset onScreen(Offset point) =>
        page.renderBox!.localToGlobal(point * _k);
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

    final ran = tester
        .widget<AppActionScope>(find.byType(AppActionScope))
        .notifier!
        .run(AppActionIds.resizeSelection, tester.element(find.byType(Editor)));
    expect(ran, isTrue);
    await tester.pumpAndSettle();

    final handle = find.byKey(const ValueKey('resize-handle-se'));
    final area = page.strokes
        .map((stroke) => stroke.lowQualityPath.getBounds())
        .reduce((a, b) => a.expandToInclude(b));
    final k = onScreen(const Offset(1 / _k, 0)).dx - onScreen(Offset.zero).dx;
    final hand = await tester.startGesture(tester.getCenter(handle));
    final grow = (percent - 100) / 100;
    await hand.moveBy(Offset(area.width * k * grow, area.height * k * grow));
    await tester.pump();
    expect(find.text('$percent%'), findsOneWidget);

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
          '$_outDir/app-t21-$name.png',
        ).writeAsBytesSync(png.buffer.asUint8List());
        image.dispose();
      });
    } finally {
      debugDisableShadows = true;
    }
    await hand.up();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  group('lasso resize captures', skip: !_capture, () {
    testWidgets(
      'shrink to 80%',
      (tester) => shoot(tester, 'lasso-resize-80-editor-fix1', 80),
    );
    testWidgets(
      'grow to 120%',
      (tester) => shoot(tester, 'lasso-resize-120-editor-fix1', 120),
    );
  });
}
