import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart'
    show Document, QuillController;
import 'package:flutter_test/flutter_test.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/components/canvas/image/editor_image.dart';
import 'package:saber/components/canvas/pencil_shader.dart';
import 'package:saber/components/kit/kit_motion.dart';
import 'package:saber/data/actions/app_action_ids.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/editor/text_box.dart';
import 'package:saber/data/tools/eraser_targets.dart';
import 'package:saber/pages/editor/editor.dart';
import 'package:sbn/tool_id.dart';

import 'eraser_window_harness.dart';

/// A 1 x 1 transparent PNG.
final _photoBytes = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, //
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, //
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00, //
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00, //
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49, //
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82, //
]);

final _panel = eraserAdvancedPanel;
final _bulk = find.byKey(const ValueKey('eraser-erase-targets'));

Finder _row(StrokeKind kind) =>
    find.byKey(ValueKey('eraser-target-${kind.name}'));

/// The eraser's 「켠 대상 지우기 (N개)」 (preview 12th draft 1-f): each row
/// shows how many of its kind the page in view holds, read as the window
/// opens; the button takes the kinds turned on off that page at once, with
/// no question, as one undo step, and says so with 「되돌리기」.
void main() {
  // the pencil strokes draw with it
  setUpAll(PencilShader.init);
  setUp(setUpEditorFiles);

  var mounts = 0;

  Future<EditorState> mountEditor(WidgetTester tester) =>
      mountEraserEditor(tester, '/selective-erase-${mounts++}');

  EditorImage photo(EditorState editor, Rect at) => PngEditorImage(
    id: editor.coreInfo.nextImageId++,
    assetCache: editor.coreInfo.assetCache,
    extension: '.png',
    imageProvider: MemoryImage(_photoBytes),
    pageIndex: 0,
    pageSize: editor.coreInfo.pages.first.size,
    onMoveImage: null,
    onDeleteImage: null,
    onMiscChange: null,
    newImage: false,
    dstRect: at,
  );

  /// A box at [at] with [text] in it (none: a blank box).
  TextBox box(String id, Rect at, {String text = 'note'}) => TextBox(
    id: id,
    rect: at,
    fixedHeight: true,
    quill: QuillStruct(
      controller: QuillController(
        document: text.isEmpty ? Document() : (Document()..insert(0, text)),
        selection: const TextSelection.collapsed(offset: 0),
      ),
      focusNode: FocusNode(),
    ),
  );

  Future<void> show(WidgetTester tester, EditorState editor) async {
    // ignore: invalid_use_of_protected_member
    editor.setState(() {});
    await tester.pumpAndSettle();
  }

  /// The count shown on [kind]'s row.
  Finder countOn(StrokeKind kind, String count) =>
      find.descendant(of: _row(kind), matching: find.text(count));

  Matcher sameAs<T>(List<T> items) =>
      pairwiseCompare<T, T>(items, identical, 'the same object');

  /// Page 0 with three pens, two pencils, two highlighters, a shape, two
  /// photos, two boxes with text and a blank box, mixed; on: 펜, 형광펜,
  /// 사진 and 글상자 (3 + 2 + 2 + 2 = 9), off: 연필 and 도형.
  ({List<Stroke> strokes, List<EditorImage> photos, List<TextBox> boxes})
  fillPage(EditorState editor) {
    final page = editor.coreInfo.pages.first;
    final strokes = [
      inkLine(editor, 100, ToolId.ballpointPen),
      inkLine(editor, 200, ToolId.pencil),
      inkLine(editor, 300, ToolId.fountainPen),
      inkLine(editor, 400, ToolId.highlighter),
      inkLine(editor, 500, ToolId.shapePen),
      inkLine(editor, 600, ToolId.ballpointPen),
      inkLine(editor, 700, ToolId.pencil),
      inkLine(editor, 800, ToolId.highlighter),
    ];
    final photos = [
      photo(editor, const Rect.fromLTWH(800, 100, 200, 200)),
      photo(editor, const Rect.fromLTWH(800, 400, 200, 200)),
    ];
    final boxes = [
      box('a', const Rect.fromLTWH(100, 1000, 300, 80)),
      box('blank', const Rect.fromLTWH(100, 1200, 300, 80), text: ''),
      box('b', const Rect.fromLTWH(100, 1400, 300, 80)),
    ];
    page.strokes.addAll(strokes);
    page.images.addAll(photos);
    page.textBoxes.addAll(boxes);
    EraserTargets.set(StrokeKind.image, true);
    EraserTargets.set(StrokeKind.textBox, true);
    EraserTargets.set(StrokeKind.pencil, false);
    EraserTargets.set(StrokeKind.shape, false);
    return (strokes: strokes, photos: photos, boxes: boxes);
  }

  testWidgets('켠 대상 지우기 (9개) erases only the kinds turned on, closes the '
      'window and shows 9개를 지웠습니다 · 되돌리기', (tester) async {
    final handle = tester.ensureSemantics();
    final editor = await mountEditor(tester);
    final page = editor.coreInfo.pages.first;
    final (:strokes, photos: _, :boxes) = fillPage(editor);
    await show(tester, editor);
    await openEraserAdvanced(tester);

    // each row: how many of its kind this page holds (the blank box is
    // nothing on the page)
    for (final (kind, count) in const [
      (StrokeKind.pen, '3개'),
      (StrokeKind.pencil, '2개'),
      (StrokeKind.highlighter, '2개'),
      (StrokeKind.shape, '1개'),
      (StrokeKind.image, '2개'),
      (StrokeKind.textBox, '2개'),
    ]) {
      expect(countOn(kind, count), findsOneWidget, reason: kind.name);
    }
    expect(
      find.descendant(of: _bulk, matching: find.text('켠 대상 지우기 (9개)')),
      findsOneWidget,
    );
    expect(semanticsEnabled(tester, _bulk), isTrue);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('eraser-clear-page')),
        matching: find.text('쪽 비우기'),
      ),
      findsOneWidget,
    );

    await tester.tap(_bulk);
    await tester.pumpAndSettle();
    // no question: the window closes and the kinds on are gone
    expect(_panel, findsNothing);
    expect(
      find.byKey(const ValueKey('eraser-clear-page-confirm')),
      findsNothing,
    );
    expect(page.strokes, sameAs([strokes[1], strokes[4], strokes[6]]));
    expect(page.images, isEmpty);
    expect(page.textBoxes, sameAs([boxes[1]]), reason: 'the blank box stays');
    expect(find.byKey(ObjectKey(boxes[0])), findsNothing);
    // the notice, with its undo, for the notice's 4 s
    final notice = editor.side.notice.notice;
    expect(notice?.text, '9개를 지웠습니다');
    expect(notice?.action, '되돌리기');
    expect(find.text('9개를 지웠습니다'), findsOneWidget);
    expect(find.text('되돌리기'), findsOneWidget);
    await tester.pump(
      KitMotion.undoNoticeShow - const Duration(milliseconds: 100),
    );
    expect(find.text('9개를 지웠습니다'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(find.text('9개를 지웠습니다'), findsNothing);
    handle.dispose();
    await closeEraserEditor(tester, editor);
  });

  testWidgets('one undo brings every erased thing back at its place', (
    tester,
  ) async {
    final editor = await mountEditor(tester);
    final page = editor.coreInfo.pages.first;
    final (:strokes, :photos, :boxes) = fillPage(editor);
    await show(tester, editor);
    final canUndoBefore = editor.history.canUndo;
    await openEraserAdvanced(tester);
    await tester.tap(_bulk);
    await tester.pumpAndSettle();
    expect(page.strokes, hasLength(3));

    // 되돌리기 in the notice is one undo
    await tester.tap(find.text('되돌리기'));
    await tester.pumpAndSettle();
    expect(page.strokes, sameAs(strokes));
    expect(page.images, sameAs(photos));
    expect(page.textBoxes, sameAs(boxes));
    expect(editor.history.canUndo, canUndoBefore);
    expect(find.byKey(ObjectKey(boxes[0])), findsOneWidget, reason: 'shown');
    // and one redo takes them off again
    editor.redo();
    await tester.pumpAndSettle();
    expect(page.strokes, sameAs([strokes[1], strokes[4], strokes[6]]));
    expect(page.images, isEmpty);
    expect(page.textBoxes, sameAs([boxes[1]]));
    await closeEraserEditor(tester, editor);
  });

  testWidgets('the button is dim when the sum is 0', (tester) async {
    final handle = tester.ensureSemantics();
    final editor = await mountEditor(tester);
    final page = editor.coreInfo.pages.first;
    final pencils = [
      inkLine(editor, 100, ToolId.pencil),
      inkLine(editor, 300, ToolId.pencil),
    ];
    page.strokes.addAll(pencils);
    // only 펜 on: none of this page's
    EraserTargets.set(StrokeKind.pencil, false);
    EraserTargets.set(StrokeKind.highlighter, false);
    EraserTargets.set(StrokeKind.shape, false);
    await show(tester, editor);
    await openEraserAdvanced(tester);
    expect(
      find.descendant(of: _bulk, matching: find.text('켠 대상 지우기 (0개)')),
      findsOneWidget,
    );
    expect(semanticsEnabled(tester, _bulk), isFalse);
    await tester.tap(_bulk, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(_panel, findsOneWidget, reason: 'a dim button does nothing');
    expect(page.strokes, sameAs(pencils));
    // 쪽 비우기 is not dim: the page has strokes
    expect(
      semanticsEnabled(tester, find.byKey(const ValueKey('eraser-clear-page'))),
      isTrue,
    );

    // 연필 on: the sum counts them
    await tester.tap(_row(StrokeKind.pencil));
    await tester.pump();
    expect(
      find.descendant(of: _bulk, matching: find.text('켠 대상 지우기 (2개)')),
      findsOneWidget,
    );
    expect(semanticsEnabled(tester, _bulk), isTrue);
    handle.dispose();
    await closeEraserEditor(tester, editor);
  });

  testWidgets('counts are read when the window opens', (tester) async {
    final editor = await mountEditor(tester);
    final page = editor.coreInfo.pages.first;
    page.strokes.addAll([
      inkLine(editor, 100, ToolId.ballpointPen),
      inkLine(editor, 300, ToolId.ballpointPen),
    ]);
    await show(tester, editor);
    await openEraserAdvanced(tester);
    expect(countOn(StrokeKind.pen, '2개'), findsOneWidget);

    // a stroke more while it is open: the window keeps what it read
    page.strokes.add(inkLine(editor, 500, ToolId.ballpointPen));
    await show(tester, editor);
    expect(countOn(StrokeKind.pen, '2개'), findsOneWidget);
    expect(
      find.descendant(of: _bulk, matching: find.text('켠 대상 지우기 (2개)')),
      findsOneWidget,
    );

    // opened again, it reads the page again
    await closeEraserAdvanced(tester);
    await openEraserAdvanced(tester);
    expect(countOn(StrokeKind.pen, '3개'), findsOneWidget);
    expect(
      find.descendant(of: _bulk, matching: find.text('켠 대상 지우기 (3개)')),
      findsOneWidget,
    );
    await closeEraserEditor(tester, editor);
  });

  testWidgets('a locked note dims both buttons and changes nothing', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final editor = await mountEditor(tester);
    final page = editor.coreInfo.pages.first;
    final (:strokes, photos: _, boxes: _) = fillPage(editor);
    await show(tester, editor);
    // ⋯ 「읽기 전용」
    editor.actions.run(
      AppActionIds.readOnly,
      tester.element(find.byType(Editor)),
    );
    await tester.pumpAndSettle();
    expect(editor.inkLocked.value, isTrue);
    await openEraserAdvanced(tester);
    final clear = find.byKey(const ValueKey('eraser-clear-page'));
    expect(semanticsEnabled(tester, _bulk), isFalse);
    expect(semanticsEnabled(tester, clear), isFalse);
    await tester.tap(_bulk, warnIfMissed: false);
    await tester.tap(clear, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('eraser-clear-page-confirm')),
      findsNothing,
    );
    expect(page.strokes, sameAs(strokes));
    expect(page.images, hasLength(2));
    expect(page.textBoxes, hasLength(3));
    handle.dispose();
    await closeEraserEditor(tester, editor);
  });
}
