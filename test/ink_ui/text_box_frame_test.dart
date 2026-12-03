import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart'
    show FlutterQuillLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:saber/components/ink_ui/text_box/kit_text_box_frame.dart';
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
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/editor/editor.dart';

import '../utils/test_mock_channel_handlers.dart';

/// The text box's frame (task 17, preview 12th draft 1-f 「글상자」): the
/// move handle over the box, the width handles at its sides with the width
/// pill, the box height following its text, and a move as one undo step.
void main() {
  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    setupMockPathProvider();
    setupMockPrinting();
    setupMockWindowManager();
    FlavorConfig.setup();
    await FileManager.init();
    // the editor opens with the tool last in hand: each test starts alike
    final lastTool = stows.lastTool.value;
    addTearDown(() => stows.lastTool.value = lastTool);
  });

  /// The frame alone over [start], changing its rect as the editor does.
  Future<ValueNotifier<Rect>> mountFrame(WidgetTester tester, Rect start) async {
    const size = Size(800, 600);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final rect = ValueNotifier(start);
    addTearDown(rect.dispose);
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(size: size),
        child: MaterialApp(
          home: Material(
            child: ValueListenableBuilder(
              valueListenable: rect,
              builder: (context, now, _) => KitTextBoxFrame(
                rect: now,
                onMove: (by) => rect.value = rect.value.shift(by),
                onWidth: (width, {required keepRight}) =>
                    rect.value = Rect.fromLTWH(
                      keepRight ? rect.value.right - width : rect.value.left,
                      rect.value.top,
                      width,
                      rect.value.height,
                    ),
                onEnd: () {},
              ),
            ),
          ),
        ),
      ),
    );
    return rect;
  }

  testWidgets('the width handle stops at 120', (tester) async {
    const start = Rect.fromLTWH(200, 200, 300, 80);
    final rect = await mountFrame(tester, start);
    expect(KitTokens.textBoxMinWidth, 120);

    // the right handle, far to the left: the box keeps its left edge
    final right = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('text-box-width-right'))),
    );
    await right.moveBy(const Offset(-500, 0));
    await tester.pump();
    expect(rect.value.width, 120);
    expect(rect.value.left, start.left);
    expect(find.text('폭 120'), findsOneWidget, reason: 'the width pill');
    await right.up();
    await tester.pump();
    expect(find.text('폭 120'), findsNothing, reason: 'gone when let go');

    // the left handle, far to the right: the box keeps its right edge
    rect.value = start;
    await tester.pump();
    final left = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('text-box-width-left'))),
    );
    await left.moveBy(const Offset(500, 0));
    await tester.pump();
    expect(rect.value.width, 120);
    expect(rect.value.right, start.right);
    await left.up();
    await tester.pump();

    // wider to the right follows the hand
    rect.value = start;
    await tester.pump();
    await tester.drag(
      find.byKey(const ValueKey('text-box-width-right')),
      const Offset(40, 0),
    );
    await tester.pump();
    expect(rect.value, const Rect.fromLTWH(200, 200, 340, 80));
  });

  group('in the editor', () {
    Future<EditorState> mountEditor(WidgetTester tester, String path) async {
      const size = Size(1200, 1600);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(size: size),
          child: TranslationProvider(
            child: MaterialApp(
              localizationsDelegates: const [
                FlutterQuillLocalizations.delegate,
              ],
              home: Editor(
                key: ValueKey(path),
                path: path,
                onSaveSnapshot: (_, _) async {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return tester.state<EditorState>(find.byType(Editor));
    }

    /// The text tool in hand, and a box at [at] on the first page with the
    /// focus, its frame shown.
    Future<TextBox> focusedBox(
      WidgetTester tester,
      EditorState editor, [
      Rect at = const Rect.fromLTWH(100, 400, 300, 0),
    ]) async {
      final actions = tester
          .widget<AppActionScope>(find.byType(AppActionScope))
          .notifier!;
      if (tester.state<EditorState>(find.byType(Editor)).currentTool !=
          Tool.textEditing) {
        actions.run(AppActionIds.toolText, tester.element(find.byType(Editor)));
      }
      await tester.pump();
      final box = editor.addTextBox(editor.coreInfo.pages.first, at)!;
      await tester.pump();
      box.quill.focusNode.requestFocus();
      await tester.pump();
      await tester.pump();
      return box;
    }

    /// Screen pixels per page unit of [page].
    double scaleOf(EditorPage page) =>
        page.renderBox!.getTransformTo(null).getMaxScaleOnAxis();

    Rect frameRect(WidgetTester tester) =>
        tester.widget<KitTextBoxFrame>(find.byType(KitTextBoxFrame)).rect;

    /// [box] on [page] on screen, and the frame's dashed line drawn there.
    Rect onScreen(EditorPage page, TextBox box) => Rect.fromPoints(
      page.renderBox!.localToGlobal(box.rect.topLeft),
      page.renderBox!.localToGlobal(box.rect.bottomRight),
    );
    Rect dashedLine(WidgetTester tester) =>
        tester.getRect(find.byKey(const ValueKey('text-box-frame')));

    testWidgets('dragging the move handle moves the box and one undo moves '
        'it back', (tester) async {
      final editor = await mountEditor(tester, '/text-box-frame-move');
      final page = editor.coreInfo.pages.first;
      final box = await focusedBox(tester, editor);
      expect(find.byType(KitTextBoxFrame), findsOneWidget);
      final before = box.rect;
      final made = editor.history.peekUndo();
      final scale = scaleOf(page);

      await tester.drag(
        find.byKey(const ValueKey('text-box-move')),
        const Offset(120, 60),
      );
      await tester.pump();
      expect(box.rect.left, closeTo(before.left + 120 / scale, 1e-6));
      expect(box.rect.top, closeTo(before.top + 60 / scale, 1e-6));
      expect(box.rect.width, before.width);
      expect(
        editor.history.peekUndo().type,
        EditorHistoryItemType.moveTextBox,
      );
      expect(page.textBoxes.single, same(box), reason: 'no new box');
      await tester.pump();
      expect(
        dashedLine(tester),
        rectMoreOrLessEquals(
          onScreen(page, box).inflate(KitTokens.textBoxFrameGap),
        ),
        reason: 'the frame follows the box, 2 off it',
      );

      editor.undo();
      await tester.pump();
      expect(box.rect.topLeft, before.topLeft);
      expect(editor.history.peekUndo(), same(made), reason: 'one step');
      editor.cancelAutosaveAndMarkSaved();
    });

    testWidgets('the height follows the text', (tester) async {
      final editor = await mountEditor(tester, '/text-box-frame-height');
      final page = editor.coreInfo.pages.first;
      final box = await focusedBox(tester, editor);
      final one = box.rect.height;
      expect(one, greaterThan(0), reason: 'the drawn height of one line');
      final frameOne = frameRect(tester).height;

      box.quill.controller.replaceText(0, 0, 'one\ntwo\nthree', null);
      await tester.pump();
      await tester.pump();
      // two more lines of the note's line height
      expect(
        box.rect.height,
        closeTo(one + 2 * editor.coreInfo.lineHeight, 1),
      );
      expect(
        dashedLine(tester),
        rectMoreOrLessEquals(
          onScreen(page, box).inflate(KitTokens.textBoxFrameGap),
        ),
      );
      final scale = scaleOf(page);
      expect(
        frameRect(tester).height - frameOne,
        closeTo((box.rect.height - one) * scale, 1e-6),
      );
      // the drawn height is not an undo step
      expect(editor.history.peekUndo().type, EditorHistoryItemType.quillChange);
      expect(box.toJson().containsKey('h'), isFalse);
      editor.cancelAutosaveAndMarkSaved();
    });

    testWidgets('left width handle at the page edge keeps the right edge', (
      tester,
    ) async {
      final editor = await mountEditor(tester, '/text-box-frame-left-edge');
      final box = await focusedBox(tester, editor);
      final before = box.rect;
      expect(before.left, 100);

      // past the page's left edge: the box stops there, its right edge stays
      final hand = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey('text-box-width-left'))),
      );
      await hand.moveBy(const Offset(-20, 0));
      await hand.moveBy(const Offset(-480, 0));
      await tester.pump();
      expect(box.rect.left, closeTo(0, 1e-6));
      expect(box.rect.right, closeTo(before.right, 1e-6));

      // and back to where the hand began
      await hand.moveBy(const Offset(500, 0));
      await tester.pump();
      expect(box.rect.left, closeTo(before.left, 1e-6));
      expect(box.rect.right, closeTo(before.right, 1e-6));
      await hand.up();
      await tester.pump();
      editor.cancelAutosaveAndMarkSaved();
    });

    testWidgets('left handle inward on a box against the right page edge '
        'keeps the right edge', (tester) async {
      final editor = await mountEditor(tester, '/text-box-frame-right-edge');
      final page = editor.coreInfo.pages.first;
      final width = page.size.width;
      final box = await focusedBox(
        tester,
        editor,
        Rect.fromLTWH(width - 400, 400, 400, 0),
      );
      expect(box.rect.right, width, reason: 'against the right edge');
      final scale = scaleOf(page);

      // inward by 100 on screen: the left edge follows the hand
      final hand = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey('text-box-width-left'))),
      );
      await hand.moveBy(const Offset(20, 0));
      await hand.moveBy(const Offset(80, 0));
      await tester.pump();
      expect(box.rect.left, closeTo(width - 400 + 100 / scale, 1e-6));
      expect(box.rect.right, closeTo(width, 1e-6));

      // and back out to where it began
      await hand.moveBy(const Offset(-100, 0));
      await tester.pump();
      expect(box.rect.left, closeTo(width - 400, 1e-6));
      expect(box.rect.right, closeTo(width, 1e-6));
      await hand.up();
      await tester.pump();
      editor.cancelAutosaveAndMarkSaved();
    });

    testWidgets('the width stops at the preview minimum in page units, as '
        'the pill reads', (tester) async {
      final editor = await mountEditor(tester, '/text-box-frame-min');
      final page = editor.coreInfo.pages.first;
      final box = await focusedBox(tester, editor);
      // 120 of the preview's 586-wide page, whatever the zoom
      final least = KitTokens.textBoxMinWidth * page.size.width / 586;
      expect(scaleOf(page), isNot(closeTo(586 / page.size.width, 0.01)));

      final hand = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey('text-box-width-right'))),
      );
      await hand.moveBy(const Offset(-20, 0));
      await hand.moveBy(const Offset(-480, 0));
      await tester.pump();
      expect(box.rect.width, closeTo(least, 1e-6));
      expect(box.rect.left, 100);
      expect(find.text('폭 ${least.round()}'), findsOneWidget);
      await hand.up();
      await tester.pump();

      // the left handle stops there too, its right edge kept
      final right = box.rect.right;
      final left = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey('text-box-width-left'))),
      );
      await left.moveBy(const Offset(20, 0));
      await left.moveBy(const Offset(480, 0));
      await tester.pump();
      expect(box.rect.width, closeTo(least, 1e-6));
      expect(box.rect.right, closeTo(right, 1e-6));
      await left.up();
      await tester.pump();
      editor.cancelAutosaveAndMarkSaved();
    });

    testWidgets('a locked note keeps its boxes where they are', (
      tester,
    ) async {
      final editor = await mountEditor(tester, '/text-box-frame-locked');
      final page = editor.coreInfo.pages.first;
      final box = await focusedBox(tester, editor);
      final last = editor.history.peekUndo();
      final before = box.rect;

      editor.inkLocked.value = true;
      addTearDown(() => editor.inkLocked.value = false);
      await tester.pump();
      await tester.pump();
      expect(find.byType(KitTextBoxFrame), findsNothing, reason: 'no handles');

      // a move that reaches the editor anyway is put back, unrecorded
      box.rect = before.shift(const Offset(30, 40));
      editor.recordTextBoxMove(page, box, before);
      expect(box.rect, before);
      expect(editor.history.peekUndo(), same(last));
      editor.inkLocked.value = false;
      editor.cancelAutosaveAndMarkSaved();
    });
  });
}
