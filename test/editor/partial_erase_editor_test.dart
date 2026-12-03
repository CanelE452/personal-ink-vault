import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart'
    show FlutterQuillLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/components/canvas/pencil_shader.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/eraser.dart';
import 'package:saber/data/tools/highlighter.dart';
import 'package:saber/data/tools/pen.dart';
import 'package:saber/data/tools/pencil.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/editor/editor.dart';
import 'package:sbn/tool_id.dart';

import '../utils/test_mock_channel_handlers.dart';

/// 「일반 지우개」 in the editor: what it cuts is one undo step that puts the
/// original strokes back at their places, on the page the drag started on.
void main() {
  // the pencil lines are drawn with the pencil's shader
  setUpAll(PencilShader.init);
  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    setupMockPathProvider();
    setupMockPrinting();
    setupMockWindowManager();
    FlavorConfig.setup();
    await FileManager.init();
  });

  Future<EditorState> mountEditor(
    WidgetTester tester, {
    Size size = const Size(1200, 2000),
  }) async {
    final previousLayout = stows.pageToolbarLayout.value;
    final previousTool = stows.lastTool.value;
    final previousMode = stows.eraserMode.value;
    final previousFinger = stows.editorFingerDrawing.value;
    stows.pageToolbarLayout.value = const [];
    stows.lastTool.value = stows.lastTool.defaultValue;
    stows.eraserMode.value = EraserMode.partial;
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      stows.pageToolbarLayout.value = previousLayout;
      stows.lastTool.value = previousTool;
      stows.eraserMode.value = previousMode;
      stows.editorFingerDrawing.value = previousFinger;
      // a pen drag the eraser took over leaves its stroke unfinished
      Pen.currentStroke = null;
      Pen.currentPen = Pen.fountainPen();
      Pencil.currentPencil = Pencil();
      Highlighter.currentHighlighter = Highlighter();
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(size: size),
        child: TranslationProvider(
          child: MaterialApp(
            localizationsDelegates: const [FlutterQuillLocalizations.delegate],
            home: Editor(
              path: '/partial-erase',
              onSaveSnapshot: (_, _) async {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return tester.state<EditorState>(find.byType(Editor));
  }

  /// A straight line at [y] of page [index], x 300 to 700; a pencil line
  /// (tapered at both ends) with [pencil].
  Stroke line(EditorState editor, int index, double y, {bool pencil = false}) =>
      Stroke(
        color: Colors.black,
        pressureEnabled: false,
        options: pencil ? Pen.pencilOptions : Pen.defaultOptions.copyWith(),
        pageIndex: index,
        page: editor.coreInfo.pages[index],
        toolId: pencil ? ToolId.pencil : ToolId.ballpointPen,
      )..addPoints([Offset(300, y), Offset(500, y), Offset(700, y)]);

  Future<void> takeEraser(WidgetTester tester, EditorState editor) async {
    editor.rebuild(() => editor.currentTool = Eraser());
    await tester.pumpAndSettle();
  }

  /// Rubs with the stylus through [points] of page [index].
  Future<void> rub(
    WidgetTester tester,
    EditorState editor,
    List<Offset> points, {
    int index = 0,
  }) async {
    final page = editor.coreInfo.pages[index];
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

  Matcher sameStrokes(List<Stroke> strokes) =>
      pairwiseCompare<Stroke, Stroke>(strokes, identical, 'the same stroke');

  testWidgets('one undo after a partial erase brings back the one original '
      'stroke at its place', (tester) async {
    final editor = await mountEditor(tester);
    final page = editor.coreInfo.pages.first;
    final strokes = [
      for (final y in const [300.0, 500.0, 700.0]) line(editor, 0, y),
    ];
    page.strokes.addAll(strokes);
    await takeEraser(tester, editor);

    // across the middle line only
    await rub(tester, editor, const [Offset(500, 450), Offset(500, 550)]);
    expect(page.strokes, hasLength(4));
    expect(page.strokes.first, same(strokes[0]));
    expect(page.strokes.last, same(strokes[2]));
    expect(page.strokes, isNot(contains(strokes[1])));
    expect(page.strokes[1].toolId, ToolId.ballpointPen);

    editor.undo();
    await tester.pump();
    expect(page.strokes, sameStrokes(strokes));
    editor.cancelAutosaveAndMarkSaved();
  });

  testWidgets('a piece cut again during the same drag is only in the added '
      'list', (tester) async {
    final editor = await mountEditor(tester);
    final page = editor.coreInfo.pages.first;
    final strokes = [
      for (final y in const [300.0, 500.0, 700.0]) line(editor, 0, y),
    ];
    page.strokes.addAll(strokes);
    await takeEraser(tester, editor);

    // down across the middle line at 400, along under it, up across at 600:
    // the right piece of the first cut is cut again
    await rub(tester, editor, const [
      Offset(400, 450),
      Offset(400, 550),
      Offset(600, 550),
      Offset(600, 450),
    ]);
    final end = List.of(page.strokes);
    expect(end, hasLength(5));
    final swap = editor.history.peekUndo().swaps!.single.swap;
    expect(swap.removedStrokes, hasLength(1));
    expect(swap.removedStrokes.single.$1, 1);
    expect(swap.removedStrokes.single.$2, same(strokes[1]));
    expect(swap.addedStrokes.map((added) => added.$1), [1, 2, 3]);
    expect(
      swap.addedStrokes.map((added) => added.$2),
      sameStrokes(end.sublist(1, 4)),
    );

    editor.undo();
    await tester.pump();
    expect(page.strokes, sameStrokes(strokes));
    editor.redo();
    await tester.pump();
    expect(page.strokes, sameStrokes(end));
    editor.cancelAutosaveAndMarkSaved();
  });

  testWidgets('a partial erase drag onto the next page changes only the page '
      'it started on', (tester) async {
    final editor = await mountEditor(tester);
    // Small pages, so the first two are on screen at once.
    tester.view.physicalSize = const Size(400, 4000);
    await tester.pumpAndSettle();
    editor.createPage(1);
    final first = editor.coreInfo.pages[0];
    final next = editor.coreInfo.pages[1];
    // near the first page's bottom, and near the next page's top
    first.strokes.add(line(editor, 0, 1350));
    next.strokes.add(line(editor, 1, 50));
    // ignore: invalid_use_of_protected_member
    editor.setState(() {});
    await tester.pumpAndSettle();
    await takeEraser(tester, editor);
    final firstStart = List.of(first.strokes);
    final nextStart = List.of(next.strokes);

    final gesture = await tester.startGesture(
      first.renderBox!.localToGlobal(const Offset(500, 1300)),
      kind: PointerDeviceKind.stylus,
    );
    var time = 0;
    for (final (page, point) in [
      (first, const Offset(500, 1380)),
      (next, const Offset(500, 20)),
      (next, const Offset(500, 80)),
      (next, const Offset(500, 120)),
    ]) {
      time += 16;
      await gesture.moveTo(
        page.renderBox!.localToGlobal(point),
        timeStamp: Duration(milliseconds: time),
      );
    }
    await gesture.up(timeStamp: Duration(milliseconds: time + 10));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    expect(next.strokes, sameStrokes(nextStart), reason: 'not the next page');
    expect(first.strokes, hasLength(2), reason: 'the first page was cut');
    editor.undo();
    await tester.pump();
    expect(first.strokes, sameStrokes(firstStart));
    expect(next.strokes, sameStrokes(nextStart));
    editor.cancelAutosaveAndMarkSaved();
  });

  testWidgets('a second finger during a partial erase puts every stroke back', (
    tester,
  ) async {
    final editor = await mountEditor(tester);
    stows.editorFingerDrawing.value = true;
    final page = editor.coreInfo.pages.first;
    final strokes = [
      for (final y in const [300.0, 500.0, 700.0]) line(editor, 0, y),
    ];
    page.strokes.addAll(strokes);
    // ignore: invalid_use_of_protected_member
    editor.setState(() {});
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('지우개'));
    await tester.pumpAndSettle();
    expect(stows.eraserMode.value, EraserMode.partial);
    final canUndo = editor.history.canUndo;
    Offset at(double x, double y) =>
        page.renderBox!.localToGlobal(Offset(x, y));

    // One finger rubs the middle line away, then a second finger lands: a
    // pinch, so the first finger's erase is taken back.
    final finger = await tester.startGesture(at(300, 500), pointer: 11);
    var time = 0;
    for (final x in const [400.0, 500.0, 600.0, 700.0, 800.0]) {
      time += 16;
      await finger.moveTo(at(x, 500), timeStamp: Duration(milliseconds: time));
    }
    expect(page.strokes, sameStrokes([strokes[0], strokes[2]]));
    final second = await tester.startGesture(at(600, 900), pointer: 12);
    await second.moveTo(
      at(650, 960),
      timeStamp: Duration(milliseconds: time + 16),
    );
    await finger.up(timeStamp: Duration(milliseconds: time + 32));
    await second.up(timeStamp: Duration(milliseconds: time + 48));
    await tester.pumpAndSettle();
    expect(page.strokes, sameStrokes(strokes));
    expect(editor.history.canUndo, canUndo);
    editor.cancelAutosaveAndMarkSaved();
  });

  testWidgets('a pen drag that becomes the eraser midway records nothing', (
    tester,
  ) async {
    final editor = await mountEditor(tester);
    final page = editor.coreInfo.pages.first;
    final strokes = [
      for (final y in const [300.0, 500.0, 700.0]) line(editor, 0, y),
    ];
    page.strokes.addAll(strokes);
    // ignore: invalid_use_of_protected_member
    editor.setState(() {});
    await tester.pumpAndSettle();
    expect(editor.history.canUndo, isFalse);
    Offset at(double x, double y) =>
        page.renderBox!.localToGlobal(Offset(x, y));

    // The pen touches down away from the lines; the eraser is picked (a
    // finger on the toolbar, or a key) before the pen lifts.
    final gesture = await tester.startGesture(
      at(500, 900),
      kind: PointerDeviceKind.stylus,
    );
    await gesture.moveTo(
      at(520, 900),
      timeStamp: const Duration(milliseconds: 16),
    );
    editor.rebuild(() => editor.currentTool = Eraser());
    await tester.pump();
    await gesture.moveTo(
      at(540, 900),
      timeStamp: const Duration(milliseconds: 32),
    );
    await gesture.up(timeStamp: const Duration(milliseconds: 48));
    await tester.pumpAndSettle();

    expect(page.strokes, sameStrokes(strokes));
    expect(editor.history.canUndo, isFalse, reason: 'nothing was recorded');
    editor.undo();
    await tester.pump();
    expect(page.strokes, sameStrokes(strokes));
    editor.cancelAutosaveAndMarkSaved();
  });

  testWidgets('a partial erase drag that becomes the pen midway is still '
      'recorded', (tester) async {
    final editor = await mountEditor(tester);
    final page = editor.coreInfo.pages.first;
    final strokes = [
      for (final y in const [300.0, 500.0, 700.0]) line(editor, 0, y),
    ];
    page.strokes.addAll(strokes);
    await takeEraser(tester, editor);
    Offset at(double x, double y) =>
        page.renderBox!.localToGlobal(Offset(x, y));

    // across the middle line, then the pen is picked before the eraser lifts
    final gesture = await tester.startGesture(
      at(500, 450),
      kind: PointerDeviceKind.stylus,
    );
    await gesture.moveTo(
      at(500, 550),
      timeStamp: const Duration(milliseconds: 16),
    );
    await tester.pump();
    expect(page.strokes, hasLength(4));
    editor.rebuild(() => editor.currentTool = Pen.currentPen);
    await tester.pump();
    await gesture.moveTo(
      at(500, 600),
      timeStamp: const Duration(milliseconds: 32),
    );
    await gesture.up(timeStamp: const Duration(milliseconds: 48));
    await tester.pumpAndSettle();

    expect(page.strokes, hasLength(4), reason: 'the cut stays, nothing drawn');
    expect(page.inkChanging, isFalse);
    expect(editor.currentTool, same(Pen.currentPen));
    expect(editor.history.canUndo, isTrue, reason: 'the cut was recorded');
    editor.undo();
    await tester.pump();
    expect(page.strokes, sameStrokes(strokes));
    editor.cancelAutosaveAndMarkSaved();
  });

  testWidgets('a partially erased v19 note still saves as v19', (tester) async {
    final editor = await mountEditor(tester);
    final page = editor.coreInfo.pages.first;
    final pencil = line(editor, 0, 300, pencil: true);
    final pen = line(editor, 0, 500);
    page.strokes.addAll([pencil, pen]);
    expect(editor.coreInfo.versionToWrite(), 19);
    await takeEraser(tester, editor);

    await rub(tester, editor, const [Offset(500, 250), Offset(500, 550)]);
    expect(page.strokes, hasLength(4));
    expect(editor.coreInfo.versionToWrite(), 19);
    final (json, _) = editor.coreInfo.toJson();
    expect(json['v'], 19);
    final [pencilA, pencilB, penA, penB] = page.strokes;
    for (final (piece, original) in [
      (pencilA, pencil),
      (pencilB, pencil),
      (penA, pen),
      (penB, pen),
    ]) {
      expect(piece.needsV21, isFalse);
      // the original as it is now (drawn once, so its settings are final)
      final keys = original.toJson().keys.toSet();
      final pieceKeys = piece.toJson().keys.toSet();
      expect(
        pieceKeys.difference(keys),
        isEmpty,
        reason: 'a piece writes only keys its stroke wrote',
      );
    }
    // the cut ends of the pencil have no taper key, its outer ends keep theirs
    expect(pencil.toJson(), containsPair('ts', 1));
    expect(pencilA.toJson(), containsPair('ts', 1));
    expect(pencilA.toJson().containsKey('te'), isFalse);
    expect(pencilB.toJson().containsKey('ts'), isFalse);
    expect(pencilB.toJson(), containsPair('te', 1));
    editor.cancelAutosaveAndMarkSaved();
  });
}
