import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart'
    show Document, FlutterQuillLocalizations, QuillController;
import 'package:flutter_test/flutter_test.dart';
import 'package:saber/components/canvas/_stroke.dart';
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
import 'package:sbn/tool_id.dart';

import '../utils/test_mock_channel_handlers.dart';

/// The lasso's 「선택 대상」 글상자 in the editor: a loop around a box and a
/// stroke moves both, and one undo moves both back; 복제, 삭제 and 링크 take
/// the boxes too.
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
      stows.selectTextBoxes.value = stows.selectTextBoxes.defaultValue;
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
              path: '/lasso-text-box-${mounts++}',
              onSaveSnapshot: (_, _) async {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return tester.state<EditorState>(find.byType(Editor));
  }

  /// A line at [y], x 300 to 700.
  Stroke line(EditorState editor, double y) => Stroke(
    color: Colors.black,
    pressureEnabled: false,
    options: Pen.defaultOptions.copyWith(),
    pageIndex: 0,
    page: editor.coreInfo.pages.first,
    toolId: ToolId.ballpointPen,
  )..addPoints([Offset(300, y), Offset(500, y), Offset(700, y)]);

  /// A box that grows with its text (its height is the one drawn).
  TextBox box(String id, Offset at, String text) => TextBox(
    id: id,
    rect: Rect.fromLTWH(at.dx, at.dy, 300, 0),
    quill: QuillStruct(
      controller: QuillController(
        document: Document()..insert(0, text),
        selection: const TextSelection.collapsed(offset: 0),
      ),
      focusNode: FocusNode(),
    ),
  );

  /// Drags with the stylus through [points] of the first page.
  Future<void> drag(
    WidgetTester tester,
    EditorState editor,
    List<Offset> points,
  ) async {
    final page = editor.coreInfo.pages.first;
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

  Matcher near(Offset expected) => isA<Offset>()
      .having((o) => o.dx, 'dx', closeTo(expected.dx, 1e-6))
      .having((o) => o.dy, 'dy', closeTo(expected.dy, 1e-6));

  /// Where the page shows [box].
  Offset shownAt(WidgetTester tester, TextBox box) {
    final placed = tester.widget<Positioned>(find.byKey(ObjectKey(box)));
    return Offset(placed.left!, placed.top!);
  }

  testWidgets(
    'a loop around a box and a stroke moves both and one undo moves both back',
    (tester) async {
      final editor = await mountEditor(tester);
      final page = editor.coreInfo.pages.first;
      final stroke = line(editor, 300);
      final moved = box('moved', const Offset(350, 450), 'note');
      // its top inside the loop, most of its drawn height below it
      final tall = box(
        'tall',
        const Offset(350, 700),
        List.filled(30, 'line').join('\n'),
      );
      page.strokes.add(stroke);
      page.textBoxes.addAll([moved, tall]);
      // ignore: invalid_use_of_protected_member
      editor.setState(() {});
      await tester.pumpAndSettle();
      expect(moved.rect.height, greaterThan(0), reason: 'drawn height set');
      expect(
        tall.rect.height,
        greaterThan(300),
        reason: 'the tall box is mostly outside the loop only as drawn',
      );
      expect(stows.selectTextBoxes.value, isTrue);
      final strokeStart = stroke.points.first;
      final movedStart = moved.rect;
      final tallStart = tall.rect;

      editor.rebuild(() => editor.currentTool = Select.currentSelect);
      await tester.pump();
      // a loop around (200, 200)-(800, 800)
      await drag(tester, editor, const [
        Offset(200, 200),
        Offset(500, 190),
        Offset(800, 200),
        Offset(810, 500),
        Offset(800, 800),
        Offset(500, 810),
        Offset(200, 800),
        Offset(190, 500),
        Offset(200, 210),
      ]);
      final selected = Select.currentSelect.selectResult;
      expect(selected.strokes, [stroke]);
      expect(selected.textBoxes, [moved]);

      // from inside the loop, about 100 right and 50 down; the box follows
      // on screen before the pen lifts
      Offset at(Offset point) => page.renderBox!.localToGlobal(point);
      final pen = await tester.startGesture(
        at(const Offset(500, 500)),
        kind: PointerDeviceKind.stylus,
      );
      var time = 0;
      for (final point in const [
        Offset(540, 520),
        Offset(580, 540),
        Offset(600, 550),
      ]) {
        time += 16;
        await pen.moveTo(at(point), timeStamp: Duration(milliseconds: time));
        // a frame after each move, as on a device
        await tester.pump();
      }
      expect(moved.rect.topLeft, isNot(near(movedStart.topLeft)));
      expect(shownAt(tester, moved), near(moved.rect.topLeft));
      await pen.up(timeStamp: Duration(milliseconds: time + 10));
      await tester.pumpAndSettle();
      final item = editor.history.peekUndo();
      expect(item.type, EditorHistoryItemType.move);
      expect(item.textBoxes, [moved]);
      final by = item.offset!.topLeft;
      expect(by.dx, closeTo(100, 20));
      expect(by.dy, closeTo(50, 20));
      expect(stroke.points.first.x, closeTo(strokeStart.x + by.dx, 1e-6));
      expect(stroke.points.first.y, closeTo(strokeStart.y + by.dy, 1e-6));
      expect(moved.rect.topLeft, near(movedStart.topLeft + by));
      expect(moved.rect.width, movedStart.width);
      expect(shownAt(tester, moved), near(movedStart.topLeft + by));
      expect(tall.rect, tallStart, reason: 'not picked');

      editor.undo();
      await tester.pumpAndSettle();
      expect(stroke.points.first.x, closeTo(strokeStart.x, 1e-6));
      expect(stroke.points.first.y, closeTo(strokeStart.y, 1e-6));
      expect(moved.rect.topLeft, near(movedStart.topLeft));
      expect(shownAt(tester, moved), near(movedStart.topLeft));
      expect(tall.rect, tallStart);

      editor.redo();
      await tester.pumpAndSettle();
      expect(stroke.points.first.x, closeTo(strokeStart.x + by.dx, 1e-6));
      expect(moved.rect.topLeft, near(movedStart.topLeft + by));
      expect(shownAt(tester, moved), near(movedStart.topLeft + by));
      expect(tall.rect, tallStart);

      editor.cancelAutosaveAndMarkSaved();
    },
  );

  AppActionRegistry actionsOf(WidgetTester tester) =>
      tester.widget<AppActionScope>(find.byType(AppActionScope)).notifier!;

  bool run(WidgetTester tester, String id) =>
      actionsOf(tester).run(id, tester.element(find.byType(Editor)));

  /// Takes the lasso and loops around (200, 200)-(800, 800) of the first
  /// page.
  Future<SelectResult> lassoAround(
    WidgetTester tester,
    EditorState editor,
  ) async {
    editor.rebuild(() => editor.currentTool = Select.currentSelect);
    await tester.pump();
    await drag(tester, editor, const [
      Offset(200, 200),
      Offset(500, 190),
      Offset(800, 200),
      Offset(810, 500),
      Offset(800, 800),
      Offset(500, 810),
      Offset(200, 800),
      Offset(190, 500),
      Offset(200, 210),
    ]);
    return Select.currentSelect.selectResult;
  }

  /// [page] with [stroke] and [boxes] on it, drawn.
  Future<void> put(
    WidgetTester tester,
    EditorState editor, {
    Stroke? stroke,
    List<TextBox> boxes = const [],
  }) async {
    final page = editor.coreInfo.pages.first;
    if (stroke != null) page.strokes.add(stroke);
    page.textBoxes.addAll(boxes);
    // ignore: invalid_use_of_protected_member
    editor.setState(() {});
    await tester.pumpAndSettle();
  }

  String textOf(TextBox box) => box.quill.controller.document.toPlainText();

  testWidgets('복제 copies the stroke and the box, the lasso holds the copies '
      'only, and one undo takes them back', (tester) async {
    final editor = await mountEditor(tester);
    final page = editor.coreInfo.pages.first;
    final stroke = line(editor, 300);
    final original = box('original', const Offset(350, 450), 'note');
    await put(tester, editor, stroke: stroke, boxes: [original]);
    final originalAt = original.rect;
    await lassoAround(tester, editor);
    final canUndo = editor.history.canUndo;

    expect(run(tester, AppActionIds.duplicateSelection), isTrue);
    await tester.pumpAndSettle();
    expect(page.strokes, hasLength(2));
    expect(page.textBoxes, hasLength(2));
    final strokeCopy = page.strokes.last;
    final copy = page.textBoxes.last;
    expect(identical(copy, original), isFalse);
    expect(copy.id, isNot(original.id));
    expect(textOf(copy), textOf(original));
    expect(copy.rect.topLeft, near(originalAt.topLeft + const Offset(25, -25)));
    expect(find.byKey(ObjectKey(copy)), findsOneWidget, reason: 'drawn');
    final selected = Select.currentSelect.selectResult;
    expect(selected.strokes, [strokeCopy]);
    expect(selected.textBoxes, [copy]);

    // dragging the lasso moves the copies only
    final copyAt = copy.rect;
    final strokeFirst = stroke.points.first;
    await drag(tester, editor, const [
      Offset(525, 475),
      Offset(565, 495),
      Offset(625, 525),
    ]);
    final by = editor.history.peekUndo().offset!.topLeft;
    expect(by, isNot(Offset.zero));
    expect(copy.rect.topLeft, near(copyAt.topLeft + by));
    expect(original.rect, originalAt, reason: 'the original box stays');
    expect(stroke.points.first, strokeFirst, reason: 'the original stays');

    // the copy hears its own text changes, as a box put on the page does
    copy.quill.controller.replaceText(0, 0, 'more ', null);
    await tester.pump();
    final typed = editor.history.peekUndo();
    expect(typed.type, EditorHistoryItemType.quillChange);
    expect(typed.textBoxId, copy.id);
    editor.undo();
    await tester.pump();

    editor.undo(); // the move
    await tester.pumpAndSettle();
    editor.undo(); // the copies
    await tester.pumpAndSettle();
    expect(page.strokes, [stroke]);
    expect(page.textBoxes, [original]);
    expect(find.byKey(ObjectKey(copy)), findsNothing);
    expect(editor.history.canUndo, canUndo, reason: 'one step for both');
    editor.redo();
    await tester.pumpAndSettle();
    expect(page.strokes, [stroke, strokeCopy]);
    expect(page.textBoxes, [original, copy]);
    editor.cancelAutosaveAndMarkSaved();
  });

  testWidgets('복제 of boxes only copies them; with nothing lassoed it records '
      'nothing', (tester) async {
    final editor = await mountEditor(tester);
    final page = editor.coreInfo.pages.first;
    final original = box('original', const Offset(350, 450), 'note');
    await put(tester, editor, boxes: [original]);
    final picked = await lassoAround(tester, editor);
    expect(picked.strokes, isEmpty);
    expect(picked.textBoxes, [original]);
    final canUndo = editor.history.canUndo;

    expect(run(tester, AppActionIds.duplicateSelection), isTrue);
    await tester.pumpAndSettle();
    expect(page.textBoxes, hasLength(2));
    final copy = page.textBoxes.last;
    expect(Select.currentSelect.selectResult.textBoxes, [copy]);
    expect(editor.history.peekUndo().type, EditorHistoryItemType.replace);
    editor.undo();
    await tester.pumpAndSettle();
    expect(page.textBoxes, [original]);
    expect(editor.history.canUndo, canUndo);

    // a lasso holding nothing: no copy, no step, the loop stays
    final select = Select.currentSelect;
    select.selectResult = SelectResult(
      pageIndex: 0,
      strokes: [],
      images: [],
      path: Path()..addRect(const Rect.fromLTWH(200, 200, 600, 600)),
    );
    select.doneSelecting = true;
    // the actions are published again with the lasso done
    editor.rebuild(() {});
    await tester.pump();
    await tester.pump();
    expect(run(tester, AppActionIds.duplicateSelection), isTrue);
    await tester.pumpAndSettle();
    expect(page.textBoxes, [original]);
    expect(editor.history.canUndo, canUndo, reason: 'nothing recorded');
    expect(
      select.selectResult.path.getBounds(),
      const Rect.fromLTWH(200, 200, 600, 600),
    );
    editor.cancelAutosaveAndMarkSaved();
  });

  testWidgets('삭제 of a stroke and a box takes both off as one undo step', (
    tester,
  ) async {
    final editor = await mountEditor(tester);
    final page = editor.coreInfo.pages.first;
    final stroke = line(editor, 300);
    final taken = box('taken', const Offset(350, 450), 'note');
    final away = box('away', const Offset(850, 1200), 'other');
    await put(tester, editor, stroke: stroke, boxes: [away, taken]);
    await lassoAround(tester, editor);
    final canUndo = editor.history.canUndo;

    expect(run(tester, AppActionIds.deleteSelection), isTrue);
    await tester.pumpAndSettle();
    expect(page.strokes, isEmpty);
    expect(page.textBoxes, [away]);
    expect(find.byKey(ObjectKey(taken)), findsNothing);
    editor.undo();
    await tester.pumpAndSettle();
    expect(page.strokes, [stroke]);
    expect(page.textBoxes, [away, taken], reason: 'back at its place');
    expect(editor.history.canUndo, canUndo, reason: 'one step for both');
    editor.redo();
    await tester.pumpAndSettle();
    expect(page.strokes, isEmpty);
    expect(page.textBoxes, [away]);
    editor.cancelAutosaveAndMarkSaved();
  });

  testWidgets('삭제 of boxes only takes them off as one undo step', (
    tester,
  ) async {
    final editor = await mountEditor(tester);
    final page = editor.coreInfo.pages.first;
    final first = box('first', const Offset(300, 300), 'one');
    final second = box('second', const Offset(300, 500), 'two');
    await put(tester, editor, boxes: [first, second]);
    final picked = await lassoAround(tester, editor);
    expect(picked.textBoxes, [first, second]);
    final canUndo = editor.history.canUndo;

    expect(run(tester, AppActionIds.deleteSelection), isTrue);
    await tester.pumpAndSettle();
    expect(page.textBoxes, isEmpty);
    editor.undo();
    await tester.pumpAndSettle();
    expect(page.textBoxes, [first, second]);
    expect(editor.history.canUndo, canUndo);
    editor.cancelAutosaveAndMarkSaved();
  });

  testWidgets('링크 over boxes only covers the boxes', (tester) async {
    final editor = await mountEditor(tester);
    final page = editor.coreInfo.pages.first;
    final linked = box('linked', const Offset(350, 450), 'note');
    await put(tester, editor, boxes: [linked]);
    await lassoAround(tester, editor);

    expect(run(tester, AppActionIds.linkSelection), isTrue);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('link-dialog')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('link-tab-web')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('link-web-url')),
      'https://example.com',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('link-dialog-add')));
    await tester.pumpAndSettle();
    expect(page.links, hasLength(1));
    expect(page.links.single.rect, linked.rect);
    editor.cancelAutosaveAndMarkSaved();
  });
}
