import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart'
    show FlutterQuillLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/components/canvas/canvas_gesture_detector.dart';
import 'package:saber/components/ink_ui/selection_bars/kit_align_guides.dart';
import 'package:saber/components/kit/kit_tokens.dart';
import 'package:saber/data/actions/app_action_ids.dart';
import 'package:saber/data/actions/app_action_registry.dart';
import 'package:saber/data/editor/editor_history.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/editor/text_box.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/_tool.dart';
import 'package:saber/data/tools/pen.dart';
import 'package:saber/data/tools/select.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/editor/editor.dart';
import 'package:saber/pages/editor/editor_ink_input.dart';
import 'package:sbn/tool_id.dart';

import '../utils/test_mock_channel_handlers.dart';

/// 객체 정렬 (stage 2 Task 22, preview 12th draft 1-f 「크기 · 정렬」): what
/// the lasso holds, or a text box, moved within 6 screen pixels of another
/// thing's left, centre or right (top, middle, bottom) or of the page's
/// centre, snaps there and a pink guide shows until the hand lifts. With the
/// document ⋯ switch off nothing snaps.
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
    final previous = (
      stows.pageToolbarLayout.value,
      stows.lastTool.value,
      stows.selectRectangle.value,
      stows.objectAlignment.value,
    );
    stows.pageToolbarLayout.value = const [];
    stows.lastTool.value = stows.lastTool.defaultValue;
    stows.selectRectangle.value = false;
    stows.objectAlignment.value = stows.objectAlignment.defaultValue;
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      stows.pageToolbarLayout.value = previous.$1;
      stows.lastTool.value = previous.$2;
      stows.selectRectangle.value = previous.$3;
      stows.objectAlignment.value = previous.$4;
      Select.currentSelect.unselect();
      Pen.currentStroke = null;
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(size: size),
        child: TranslationProvider(
          child: MaterialApp(
            localizationsDelegates: const [FlutterQuillLocalizations.delegate],
            home: Editor(
              // each test its own note
              path: '/object-align-${mounts++}',
              onSaveSnapshot: (_, _) async {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return tester.state<EditorState>(find.byType(Editor));
  }

  /// A straight line from [from] to [to] on the first page, 12 wide.
  Stroke line(
    EditorState editor,
    Offset from,
    Offset to, {
    ToolId tool = ToolId.ballpointPen,
  }) {
    final stroke =
        Stroke(
          color: Colors.black,
          pressureEnabled: false,
          options: StrokeOptions(size: 12, streamline: 0),
          pageIndex: 0,
          page: editor.coreInfo.pages.first,
          toolId: tool,
        )..addPoints([
          for (var i = 0; i <= 10; i++) Offset.lerp(from, to, i / 10)!,
        ]);
    stroke.options.isComplete = true;
    return stroke;
  }

  Rect boundsOf(Stroke stroke) => stroke.lowQualityPath.getBounds();

  /// The first page with [strokes] on it, drawn.
  Future<EditorPage> put(
    WidgetTester tester,
    EditorState editor,
    List<Stroke> strokes,
  ) async {
    final page = editor.coreInfo.pages.first;
    page.strokes.addAll(strokes);
    // ignore: invalid_use_of_protected_member
    editor.setState(() {});
    await tester.pumpAndSettle();
    return page;
  }

  /// The lasso in hand holding [stroke], as a loop around it leaves it.
  Future<void> pick(
    WidgetTester tester,
    EditorState editor,
    Stroke stroke,
  ) async {
    editor.rebuild(() => editor.currentTool = Select.currentSelect);
    Select.currentSelect
      ..selectResult = SelectResult(
        pageIndex: 0,
        strokes: [stroke],
        images: const [],
        path: Path()..addRect(boundsOf(stroke).inflate(30)),
      )
      ..doneSelecting = true;
    editor.rebuild(() {});
    await tester.pumpAndSettle();
  }

  /// The guide lines on screen, each by its two ends (global).
  List<(Offset, Offset)> guides(WidgetTester tester) {
    final shown = find.byType(KitAlignGuides);
    if (shown.evaluate().isEmpty) return const [];
    final origin = tester.getTopLeft(shown);
    return [
      for (final (a, b) in tester.widget<KitAlignGuides>(shown).lines)
        (origin + a, origin + b),
    ];
  }

  var time = 0;

  /// Moves [hand] [by] screen pixels in two moves, a frame after each, as
  /// on a device.
  Future<void> move(WidgetTester tester, TestGesture hand, Offset by) async {
    for (var i = 0; i < 2; i++) {
      time += 16;
      await hand.moveBy(by / 2, timeStamp: Duration(milliseconds: time));
      await tester.pump();
    }
  }

  /// The stylus down at [at] on [page], moved [first] screen pixels (past
  /// the drag's start) and held.
  Future<TestGesture> hold(
    WidgetTester tester,
    EditorPage page,
    Offset at,
    Offset first,
  ) async {
    time = 0;
    final pen = await tester.startGesture(
      page.renderBox!.localToGlobal(at),
      kind: PointerDeviceKind.stylus,
    );
    await move(tester, pen, first);
    return pen;
  }

  /// Another thing (`other`) and the line to move (`moved`, 80 long), far
  /// below it.
  ({Stroke other, Stroke moved}) twoLines(EditorState editor) => (
    other: line(editor, const Offset(200, 300), const Offset(400, 300)),
    moved: line(editor, const Offset(500, 1000), const Offset(580, 1000)),
  );

  /// Lassoes `moved` of [twoLines] and takes its left edge 3 screen pixels
  /// right of [other]'s, the stylus still down.
  Future<TestGesture> toThreeRightOf(
    WidgetTester tester,
    EditorPage page,
    Stroke moved,
    Stroke other,
  ) async {
    final k = screenScaleOf(page);
    final pen = await hold(
      tester,
      page,
      boundsOf(moved).center,
      const Offset(-100, 0),
    );
    expect(guides(tester), isEmpty, reason: 'near nothing yet');
    final left = boundsOf(moved).left;
    await move(
      tester,
      pen,
      Offset((boundsOf(other).left + 3 / k - left) * k, 0),
    );
    return pen;
  }

  testWidgets("a move within 6 px of another object's left edge snaps and "
      'shows a guide', (tester) async {
    final editor = await mountEditor(tester);
    final (:other, :moved) = twoLines(editor);
    final page = await put(tester, editor, [other, moved]);
    final start = boundsOf(moved);
    final target = boundsOf(other);
    await pick(tester, editor, moved);
    final canUndo = editor.history.canUndo;

    final pen = await toThreeRightOf(tester, page, moved, other);
    // on the other line's left edge, not 3 px off it
    expect(boundsOf(moved).left, closeTo(target.left, 1e-3));
    expect(boundsOf(moved).top, closeTo(start.top, 1e-3), reason: 'only x');
    Offset onScreen(Offset point) => page.renderBox!.localToGlobal(point);
    final shown = guides(tester);
    expect(shown, hasLength(1));
    final (a, b) = shown.single;
    // down through both, at that edge
    expect(a.dx, closeTo(onScreen(Offset(target.left, 0)).dx, 1e-6));
    expect(b.dx, a.dx);
    expect(a.dy, closeTo(onScreen(Offset(0, target.top)).dy, 1e-3));
    expect(b.dy, closeTo(onScreen(Offset(0, start.bottom)).dy, 1e-3));

    // one undo step, the snap included
    await pen.up(timeStamp: Duration(milliseconds: time + 10));
    await tester.pumpAndSettle();
    final item = editor.history.peekUndo();
    expect(item.type, EditorHistoryItemType.move);
    expect(
      item.offset!.left,
      closeTo(boundsOf(moved).left - start.left, 1e-3),
    );
    editor.undo();
    await tester.pumpAndSettle();
    expect(boundsOf(moved).left, closeTo(start.left, 1e-3));
    expect(editor.history.canUndo, canUndo);
    editor.cancelAutosaveAndMarkSaved();
  });

  testWidgets('the page centre snaps too', (tester) async {
    final editor = await mountEditor(tester);
    final moved = line(editor, const Offset(500, 1000), const Offset(580, 1000));
    final page = await put(tester, editor, [moved]);
    await pick(tester, editor, moved);
    final k = screenScaleOf(page);

    // right, away from the centre, then its middle 3 px right of the
    // page's
    final pen = await hold(
      tester,
      page,
      boundsOf(moved).center,
      const Offset(100, 0),
    );
    expect(guides(tester), isEmpty);
    final centre = page.size.width / 2;
    await move(
      tester,
      pen,
      Offset((centre + 3 / k - boundsOf(moved).center.dx) * k, 0),
    );
    expect(boundsOf(moved).center.dx, closeTo(centre, 1e-3));
    // down the whole page
    final shown = guides(tester);
    expect(shown, hasLength(1));
    final (a, b) = shown.single;
    final top = page.renderBox!.localToGlobal(Offset(centre, 0));
    final bottom = page.renderBox!.localToGlobal(
      Offset(centre, page.size.height),
    );
    expect(a.dx, closeTo(top.dx, 1e-6));
    expect(a.dy, closeTo(top.dy, 1e-6));
    expect(b.dx, closeTo(bottom.dx, 1e-6));
    expect(b.dy, closeTo(bottom.dy, 1e-6));
    await pen.up(timeStamp: Duration(milliseconds: time + 10));
    await tester.pumpAndSettle();
    editor.cancelAutosaveAndMarkSaved();
  });

  testWidgets('with 객체 정렬 off nothing snaps', (tester) async {
    final editor = await mountEditor(tester);
    stows.objectAlignment.value = false;
    final (:other, :moved) = twoLines(editor);
    final page = await put(tester, editor, [other, moved]);
    await pick(tester, editor, moved);
    final k = screenScaleOf(page);

    final pen = await toThreeRightOf(tester, page, moved, other);
    expect(boundsOf(moved).left, closeTo(boundsOf(other).left + 3 / k, 1e-3));
    expect(guides(tester), isEmpty);
    await pen.up(timeStamp: Duration(milliseconds: time + 10));
    await tester.pumpAndSettle();
    expect(boundsOf(moved).left, closeTo(boundsOf(other).left + 3 / k, 1e-3));
    editor.cancelAutosaveAndMarkSaved();
  });

  testWidgets('guides go away when the finger lifts', (tester) async {
    final editor = await mountEditor(tester);
    final (:other, :moved) = twoLines(editor);
    final page = await put(tester, editor, [other, moved]);
    await pick(tester, editor, moved);

    final pen = await toThreeRightOf(tester, page, moved, other);
    expect(guides(tester), hasLength(1));
    await pen.up(timeStamp: Duration(milliseconds: time + 10));
    await tester.pump();
    expect(guides(tester), isEmpty);
    // where it snapped
    expect(boundsOf(moved).left, closeTo(boundsOf(other).left, 1e-3));
    editor.cancelAutosaveAndMarkSaved();
  });

  testWidgets('snapped, a hand moved more than 6 px further pulls it free', (
    tester,
  ) async {
    final editor = await mountEditor(tester);
    final (:other, :moved) = twoLines(editor);
    final page = await put(tester, editor, [other, moved]);
    await pick(tester, editor, moved);
    final k = screenScaleOf(page);
    final target = boundsOf(other).left;

    final pen = await toThreeRightOf(tester, page, moved, other);
    expect(boundsOf(moved).left, closeTo(target, 1e-3));
    // the hand 7 px past the edge (10 more): free, where the hand is
    await move(tester, pen, const Offset(-10, 0));
    expect(boundsOf(moved).left, closeTo(target - 7 / k, 1e-3));
    expect(guides(tester), isEmpty);
    // and back within 6: snapped again
    await move(tester, pen, const Offset(4, 0));
    expect(boundsOf(moved).left, closeTo(target, 1e-3));
    expect(guides(tester), hasLength(1));
    await pen.up(timeStamp: Duration(milliseconds: time + 10));
    await tester.pumpAndSettle();
    editor.cancelAutosaveAndMarkSaved();
  });

  testWidgets('zoomed in, the 6 px are screen pixels, not page units', (
    tester,
  ) async {
    final editor = await mountEditor(tester);
    tester
        .state<CanvasGestureDetectorState>(find.byType(CanvasGestureDetector))
        .zoomTo(2);
    await tester.pumpAndSettle();
    final page = editor.coreInfo.pages.first;
    final k = screenScaleOf(page);
    expect(k, greaterThan(1.5), reason: 'so 9 px is less than 6 units');

    // the two lines round the middle of the screen, the moved one away
    // from the page's middle
    final middle = page.renderBox!.globalToLocal(const Offset(600, 1000));
    final other = line(
      editor,
      middle + const Offset(-150, -150),
      middle + const Offset(-50, -150),
    );
    final moved = line(
      editor,
      middle + const Offset(50, 150),
      middle + const Offset(130, 150),
    );
    expect(
      (boundsOf(moved).center.dy - page.size.height / 2).abs(),
      greaterThan(30),
      reason: 'not near the page centre across',
    );
    await put(tester, editor, [other, moved]);
    await pick(tester, editor, moved);
    final target = boundsOf(other).left;

    final pen = await hold(
      tester,
      page,
      boundsOf(moved).center,
      const Offset(-100, 0),
    );
    expect(guides(tester), isEmpty, reason: 'near nothing yet');
    // 9 screen pixels right of the other line's left edge: no snap
    await move(
      tester,
      pen,
      Offset((target + 9 / k - boundsOf(moved).left) * k, 0),
    );
    expect(boundsOf(moved).left, closeTo(target + 9 / k, 1e-3));
    expect(guides(tester), isEmpty);
    // 4 screen pixels right of it: it snaps
    await move(tester, pen, const Offset(-5, 0));
    expect(boundsOf(moved).left, closeTo(target, 1e-3));
    expect(guides(tester), hasLength(1));
    await pen.up(timeStamp: Duration(milliseconds: time + 10));
    await tester.pumpAndSettle();
    editor.cancelAutosaveAndMarkSaved();
  });

  testWidgets('what the lasso holds does not snap to where it was', (
    tester,
  ) async {
    final editor = await mountEditor(tester);
    // its left edge far from the page centre
    final moved = line(editor, const Offset(600, 1000), const Offset(680, 1000));
    final page = await put(tester, editor, [moved]);
    final start = boundsOf(moved);
    await pick(tester, editor, moved);
    final k = screenScaleOf(page);

    final pen = await hold(tester, page, start.center, const Offset(100, 0));
    await move(
      tester,
      pen,
      Offset((start.left + 3 / k - boundsOf(moved).left) * k, 0),
    );
    expect(boundsOf(moved).left, closeTo(start.left + 3 / k, 1e-3));
    expect(guides(tester), isEmpty);
    await pen.up(timeStamp: Duration(milliseconds: time + 10));
    await tester.pumpAndSettle();
    editor.cancelAutosaveAndMarkSaved();
  });

  testWidgets('a highlighter is not a thing to snap to', (tester) async {
    final editor = await mountEditor(tester);
    final marked = line(
      editor,
      const Offset(200, 300),
      const Offset(400, 300),
      tool: ToolId.highlighter,
    );
    final moved = line(editor, const Offset(500, 1000), const Offset(580, 1000));
    final page = await put(tester, editor, [marked, moved]);
    await pick(tester, editor, moved);
    final k = screenScaleOf(page);

    final pen = await toThreeRightOf(tester, page, moved, marked);
    expect(boundsOf(moved).left, closeTo(boundsOf(marked).left + 3 / k, 1e-3));
    expect(guides(tester), isEmpty);
    await pen.up(timeStamp: Duration(milliseconds: time + 10));
    await tester.pumpAndSettle();
    editor.cancelAutosaveAndMarkSaved();
  });

  group('a text box moved by its handle', () {
    /// The text tool in hand and a box 250 wide at (100, 400) with the
    /// focus, its frame shown.
    Future<TextBox> focusedBox(WidgetTester tester, EditorState editor) async {
      tester
          .widget<AppActionScope>(find.byType(AppActionScope))
          .notifier!
          .run(AppActionIds.toolText, tester.element(find.byType(Editor)));
      await tester.pump();
      expect(editor.currentTool, Tool.textEditing);
      final box = editor.addTextBox(
        editor.coreInfo.pages.first,
        const Rect.fromLTWH(100, 400, 250, 0),
      )!;
      await tester.pump();
      box.quill.focusNode.requestFocus();
      await tester.pump();
      await tester.pump();
      return box;
    }

    /// Takes [box] by its move handle until its left edge is 3 screen pixels
    /// right of [other]'s, the hand still down.
    Future<TestGesture> boxToThreeRightOf(
      WidgetTester tester,
      EditorPage page,
      TextBox box,
      Stroke other,
    ) async {
      final k = screenScaleOf(page);
      time = 0;
      final hand = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey('text-box-move'))),
      );
      await move(tester, hand, const Offset(40, 0));
      expect(guides(tester), isEmpty, reason: 'near nothing yet');
      await move(
        tester,
        hand,
        Offset((boundsOf(other).left + 3 / k - box.rect.left) * k, 0),
      );
      return hand;
    }

    testWidgets('snaps to another object and shows the same guide', (
      tester,
    ) async {
      final editor = await mountEditor(tester);
      final other = line(editor, const Offset(200, 300), const Offset(400, 300));
      final page = await put(tester, editor, [other]);
      final box = await focusedBox(tester, editor);
      final before = box.rect;
      final target = boundsOf(other);

      final hand = await boxToThreeRightOf(tester, page, box, other);
      expect(box.rect.left, closeTo(target.left, 1e-6));
      expect(box.rect.top, before.top, reason: 'only x');
      final shown = guides(tester);
      expect(shown, hasLength(1));
      final (a, b) = shown.single;
      Offset onScreen(Offset point) => page.renderBox!.localToGlobal(point);
      expect(a.dx, closeTo(onScreen(Offset(target.left, 0)).dx, 1e-6));
      expect(b.dx, a.dx);
      expect(a.dy, closeTo(onScreen(Offset(0, target.top)).dy, 1e-3));
      expect(b.dy, closeTo(onScreen(Offset(0, box.rect.bottom)).dy, 1e-3));
      // the hand 7 px past the edge: free; back within 6: snapped again
      final k = screenScaleOf(page);
      await move(tester, hand, const Offset(-10, 0));
      expect(box.rect.left, closeTo(target.left - 7 / k, 1e-6));
      expect(guides(tester), isEmpty);
      await move(tester, hand, const Offset(4, 0));
      expect(box.rect.left, closeTo(target.left, 1e-6));
      expect(guides(tester), hasLength(1));

      await hand.up();
      await tester.pump();
      expect(guides(tester), isEmpty, reason: 'gone when let go');
      final item = editor.history.peekUndo();
      expect(item.type, EditorHistoryItemType.moveTextBox);
      expect(item.offset!.left, closeTo(target.left - before.left, 1e-6));
      editor.undo();
      await tester.pump();
      expect(box.rect.left, before.left);
      editor.cancelAutosaveAndMarkSaved();
    });

    testWidgets('with 객체 정렬 off it does not snap', (tester) async {
      final editor = await mountEditor(tester);
      stows.objectAlignment.value = false;
      final other = line(editor, const Offset(200, 300), const Offset(400, 300));
      final page = await put(tester, editor, [other]);
      final box = await focusedBox(tester, editor);
      final k = screenScaleOf(page);

      final hand = await boxToThreeRightOf(tester, page, box, other);
      expect(box.rect.left, closeTo(boundsOf(other).left + 3 / k, 1e-6));
      expect(guides(tester), isEmpty);
      await hand.up();
      await tester.pump();
      editor.cancelAutosaveAndMarkSaved();
    });
  });

  testWidgets('the guide is 1 px #e0457b, 12 past the ends, within the page', (
    tester,
  ) async {
    expect(KitTokens.alignGuide, const Color(0xffe0457b));
    tester.view.physicalSize = const Size(400, 400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      const MediaQuery(
        data: MediaQueryData(size: Size(400, 400)),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: KitAlignGuides(
            lines: [
              (Offset(100.4, 50), Offset(100.4, 150)),
              (Offset(20, 300), Offset(390, 300)),
            ],
            within: Rect.fromLTWH(10, 10, 370, 370),
          ),
        ),
      ),
    );
    expect(
      find.byType(KitAlignGuides),
      paints
        ..rect(
          rect: const Rect.fromLTRB(100, 50 - 12, 101, 150 + 12),
          color: const Color(0xffe0457b),
        )
        // cut where the page ends
        ..rect(
          rect: const Rect.fromLTRB(10, 300, 380, 301),
          color: const Color(0xffe0457b),
        ),
    );
  });
}
