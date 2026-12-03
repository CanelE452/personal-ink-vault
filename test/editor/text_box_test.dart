import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bson/bson.dart';
import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart'
    show Document, FlutterQuillLocalizations, QuillController;
import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:saber/components/canvas/_asset_cache.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/editor_history.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/editor/page_clipboard.dart';
import 'package:saber/data/editor/text_box.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/ink/stroke_style.dart' show v20PageKeys;
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/editor/editor.dart';
import 'package:saber/pages/editor/editor_page_actions.dart';
import 'package:saber/pages/editor/editor_side_host.dart'
    show EditorSidePanelLayer;
import 'package:sbn/canvas_background_pattern.dart';
import 'package:sbn/tool_id.dart';

import '../utils/test_mock_channel_handlers.dart';

/// Text boxes on a page (task 16): saved under `tb` (a note with one is
/// version 21), the old page text `q` kept as it was, and typing, making,
/// moving and clearing them as undo steps that find the page by its object
/// and the box by its id.
void main() {
  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    setupMockPathProvider();
    setupMockPrinting();
    setupMockWindowManager();
    FlavorConfig.setup();
    await FileManager.init();
    PageClipboard.current.value = null;
  });
  tearDown(() => PageClipboard.current.value = null);

  Uint8List fixture(String file) =>
      Uint8List.fromList(File('test/ink/legacy/$file').readAsBytesSync());

  Future<EditorCoreInfo> open(Uint8List bytes, String name) =>
      EditorCoreInfo.loadFromFileContents(
        bsonBytes: bytes,
        path: '/text-box/$name',
        onlyFirstPage: false,
      );

  Map<String, dynamic> firstPage(Map<String, dynamic> json) =>
      (json['z'] as List).first as Map<String, dynamic>;

  QuillStruct quillOf(String text) => QuillStruct(
    controller: QuillController(
      document: Document.fromJson([
        {'insert': text},
      ]),
      selection: const TextSelection.collapsed(offset: 0),
    ),
    focusNode: FocusNode(debugLabel: 'test box'),
  );

  String textOf(QuillStruct quill) => quill.controller.document.toPlainText();

  EditorCoreInfo noteWith(EditorPage page) =>
      EditorCoreInfo(filePath: '/text-box/note')
        ..backgroundPattern = CanvasBackgroundPattern.lined
        ..pages.add(page);

  group('saving', () {
    test(
      "a v19 note with page text, edited, saves with 'q' and stays v19",
      () async {
        final core = await open(fixture('page_text.sbn2'), 'page_text');
        final page = core.pages.first;
        expect(page.hasPageText, isTrue);
        expect(page.textBoxes, isEmpty);
        page.quill.controller.replaceText(0, 0, 'Edited ', null);

        final (json, _) = core.toJson();
        expect(json['v'], 19);
        final saved = firstPage(json);
        expect(saved.containsKey('tb'), isFalse);
        expect(jsonEncode(saved['q']), contains('Edited Legacy note text'));
        core.dispose();
      },
    );

    test("one new box writes 'tb' and makes the note v21", () {
      final page = EditorPage();
      final core = noteWith(page);
      expect(core.versionToWrite(), 19);

      page.textBoxes.add(
        TextBox(
          id: 'box-one',
          rect: const Rect.fromLTWH(40, 60, 200, 0),
          quill: quillOf('Box\n'),
        ),
      );
      expect(page.needsV21, isTrue);
      expect(core.versionToWrite(), 21);
      final (json, _) = core.toJson();
      expect(json['v'], 21);
      expect(firstPage(json).keys.toSet().difference(v20PageKeys), {'tb'});
      expect(v20PageKeys, isNot(contains('tb')));
      core.dispose();
    });

    test('a blank box is not written and the page stays v19', () {
      final page = EditorPage();
      final core = noteWith(page);
      final blank = TextBox(
        id: 'box-blank',
        rect: const Rect.fromLTWH(40, 60, 200, 0),
      );
      page.textBoxes.add(blank);
      expect(blank.isBlank, isTrue);

      expect(page.needsV21, isFalse);
      expect(page.isEmpty, isTrue, reason: 'nothing on the page to keep');
      expect(core.versionToWrite(), 19);
      final (json, _) = core.toJson();
      expect(json['v'], 19);
      expect(firstPage(json).containsKey('tb'), isFalse);

      // with a box that has text beside it, only that one is written
      page.textBoxes.add(
        TextBox(
          id: 'box-text',
          rect: const Rect.fromLTWH(40, 300, 200, 0),
          quill: quillOf('Kept\n'),
        ),
      );
      final (withText, _) = core.toJson();
      expect(withText['v'], 21);
      expect([
        for (final box in firstPage(withText)['tb'] as List) box['id'],
      ], ['box-text']);
      core.dispose();
    });

    test(
      "'tb' round-trips id, x, y, w and text, and h only when fixed",
      () async {
        final auto = TextBox(
          id: 'box-auto',
          rect: const Rect.fromLTWH(40, 60, 200, 77),
          quill: quillOf('Auto\n'),
        );
        final fixed = TextBox(
          id: 'box-fixed',
          rect: const Rect.fromLTWH(10.5, 300, 250, 120),
          fixedHeight: true,
          quill: quillOf('Fixed\nTwo\n'),
        );
        // the drawn height of a box that grows with its text is not saved
        expect(
          jsonEncode(auto.toJson()),
          jsonEncode({
            'id': 'box-auto',
            'x': 40.0,
            'y': 60.0,
            'w': 200.0,
            'q': [
              {'insert': 'Auto\n'},
            ],
          }),
        );
        expect(
          jsonEncode(fixed.toJson()),
          jsonEncode({
            'id': 'box-fixed',
            'x': 10.5,
            'y': 300.0,
            'w': 250.0,
            'h': 120.0,
            'q': [
              {'insert': 'Fixed\nTwo\n'},
            ],
          }),
        );

        final core = noteWith(EditorPage(textBoxes: [auto, fixed]));
        final (bson, _) = core.saveToBinary(currentPageIndex: null);
        final raw = BsonCodec.deserialize(BsonBinary.from(bson));
        final stored = ((raw['z'] as List).first as Map)['tb'] as List;
        expect((stored[0] as Map).keys.toList(), ['id', 'x', 'y', 'w', 'q']);
        expect((stored[1] as Map).keys.toList(), [
          'id',
          'x',
          'y',
          'w',
          'h',
          'q',
        ]);
        expect((stored[1] as Map)['y'], isA<double>());

        final reopened = await open(bson, 'round-trip');
        final boxes = reopened.pages.first.textBoxes;
        expect(boxes.map((box) => box.id), ['box-auto', 'box-fixed']);
        expect(boxes[0].rect, const Rect.fromLTWH(40, 60, 200, 0));
        expect(boxes[0].fixedHeight, isFalse);
        expect(boxes[1].rect, const Rect.fromLTWH(10.5, 300, 250, 120));
        expect(boxes[1].fixedHeight, isTrue);
        expect(textOf(boxes[0].quill), 'Auto\n');
        expect(textOf(boxes[1].quill), 'Fixed\nTwo\n');
        core.dispose();
        reopened.dispose();
      },
    );

    test('a broken box entry is dropped and the note opens', () async {
      final core = noteWith(
        EditorPage(
          textBoxes: [
            TextBox(
              id: 'box-good',
              rect: const Rect.fromLTWH(1, 2, 3, 0),
              quill: quillOf('Good\n'),
            ),
          ],
        ),
      );
      final (json, _) = core.toJson();
      firstPage(json)['tb'] = <Object?>[
        'not a box',
        {'id': 7, 'x': 1.0, 'y': 1.0, 'w': 1.0},
        {'id': 'no-x', 'y': 1.0, 'w': 1.0},
        {'id': 'text-x', 'x': 'a', 'y': 1.0, 'w': 1.0},
        ...firstPage(json)['tb'] as List,
      ];
      final reopened = await open(BsonCodec.serialize(json).byteList, 'broken');
      final boxes = reopened.pages.first.textBoxes;
      expect(boxes.map((box) => box.id), ['box-good']);
      expect(textOf(boxes.single.quill), 'Good\n');
      expect(TextBox.fromJson(null), isNull);
      core.dispose();
      reopened.dispose();
    });

    test('a box whose text is broken is dropped and the note opens', () async {
      final core = noteWith(
        EditorPage(
          textBoxes: [
            TextBox(
              id: 'box-good',
              rect: const Rect.fromLTWH(1, 2, 3, 0),
              quill: quillOf('Good\n'),
            ),
          ],
        ),
      );
      final (json, _) = core.toJson();
      firstPage(json)['tb'] = <Object?>[
        // a document holds only inserts
        {
          'id': 'retain-q',
          'x': 1.0,
          'y': 1.0,
          'w': 1.0,
          'q': [
            {'retain': 3},
          ],
        },
        {
          'id': 'text-q',
          'x': 1.0,
          'y': 1.0,
          'w': 1.0,
          'q': ['not an operation'],
        },
        ...firstPage(json)['tb'] as List,
      ];
      final reopened = await open(
        BsonCodec.serialize(json).byteList,
        'broken-text',
      );
      final boxes = reopened.pages.first.textBoxes;
      expect(boxes.map((box) => box.id), ['box-good']);
      expect(textOf(boxes.single.quill), 'Good\n');
      core.dispose();
      reopened.dispose();
    });

    test("an empty 'q' counts as no page text", () {
      EditorPage read(List<Object> q) => EditorPage.fromJson(
        {'q': q},
        inlineAssets: null,
        readOnly: false,
        fileVersion: 19,
        sbnPath: '/text-box/q',
        assetCache: AssetCache(),
      );
      final empty = read([
        {'insert': '\n'},
      ]);
      expect(empty.hasPageText, isFalse);
      expect(empty.isEmpty, isTrue);
      final spaces = read([
        {'insert': '  \n'},
      ]);
      expect(spaces.hasPageText, isTrue);
      expect(EditorPage().hasPageText, isFalse);
      empty.dispose();
      spaces.dispose();
    });

    test('a page cloned for rasterization has its boxes and disposing it closes their controllers', () {
      final box = TextBox(
        id: 'box-raster',
        rect: const Rect.fromLTWH(5, 6, 70, 0),
        quill: quillOf('Raster\n'),
      );
      final page = EditorPage(textBoxes: [box]);
      final clone = page.cloneForRasterization();
      final copied = clone.textBoxes.single;
      expect(copied, isNot(same(box)));
      expect(copied.id, 'box-raster');
      expect(copied.rect, box.rect);
      expect(copied.quill.controller, isNot(same(box.quill.controller)));
      expect(textOf(copied.quill), 'Raster\n');

      clone.disposeClonedData();
      expect(
        () => ChangeNotifier.debugAssertNotDisposed(copied.quill.controller),
        throwsFlutterError,
      );
      expect(
        ChangeNotifier.debugAssertNotDisposed(box.quill.controller),
        isTrue,
      );

      // disposing the page closes the boxes it holds
      page.dispose();
      expect(
        () => ChangeNotifier.debugAssertNotDisposed(box.quill.controller),
        throwsFlutterError,
      );
    });

    test('page_text_and_box opens and saves the same bytes at v21', () async {
      final bytes = fixture('page_text_and_box.sbn2');
      final core = await open(bytes, 'page_text_and_box');
      final (json, _) = core.toJson();
      expect(json['v'], 21);
      final keys = firstPage(json).keys.toList();
      expect(keys.indexOf('tb'), keys.indexOf('q') + 1);
      final saved = BsonCodec.serialize(json).byteList;
      expect(saved, bytes);
      expect(saved, fixture('page_text_and_box.saved.sbn2'));
      final page = core.pages.first;
      expect(page.hasPageText, isTrue);
      expect(page.textBoxes.map((box) => box.fixedHeight), [false, true]);
      core.dispose();
    });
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

    EditorPageActions pageActions(WidgetTester tester) => tester
        .widget<EditorSidePanelLayer>(find.byType(EditorSidePanelLayer))
        .pageActions;

    /// Types [text] at [at] and lets the change reach the undo history.
    Future<void> type(
      WidgetTester tester,
      QuillStruct quill,
      String text, {
      int at = 0,
    }) async {
      quill.controller.replaceText(at, 0, text, null);
      await tester.pump();
    }

    Future<void> undo(WidgetTester tester, EditorState editor) async {
      editor.undo();
      await tester.pump();
    }

    Future<void> redo(WidgetTester tester, EditorState editor) async {
      editor.redo();
      await tester.pump();
    }

    Stroke strokeOn(EditorPage page) => Stroke(
      color: const Color(0xFF1E88E5),
      pressureEnabled: false,
      options: StrokeOptions(size: 10),
      pageIndex: 0,
      page: page,
      toolId: ToolId.ballpointPen,
    )..addPoints([for (var x = 0.0; x < 5; x++) Offset(100 + x, 300)]);

    for (final inBox in [true, false]) {
      testWidgets(
        'typing ${inBox ? 'in a box' : 'in the page text'}, then a stroke: '
        'undo both, redo both, and both are back',
        (tester) async {
          final editor = await mountEditor(tester, '/text-box-redo-$inBox');
          final page = editor.coreInfo.pages.first;
          final quill = inBox
              ? editor
                    .addTextBox(page, const Rect.fromLTWH(50, 60, 200, 0))!
                    .quill
              : page.quill;
          await type(tester, quill, 'typed');
          // as the pen does
          final stroke = strokeOn(page);
          page.insertStroke(stroke);
          editor.history.recordChange(
            EditorHistoryItem(
              type: EditorHistoryItemType.draw,
              pageIndex: 0,
              strokes: [stroke],
              images: const [],
              page: page,
            ),
          );

          await undo(tester, editor);
          await undo(tester, editor);
          expect(page.strokes, isEmpty);
          expect(textOf(quill), '\n');
          await redo(tester, editor);
          expect(textOf(quill), 'typed\n');
          expect(editor.history.canRedo, isTrue, reason: 'the stroke is left');
          await redo(tester, editor);
          expect(page.strokes.single, same(stroke));
          expect(textOf(quill), 'typed\n');
          expect(editor.history.canRedo, isFalse);

          // the redone typing is one step, as before
          await undo(tester, editor);
          await undo(tester, editor);
          expect(page.strokes, isEmpty);
          expect(textOf(quill), '\n');
          if (inBox) {
            await undo(tester, editor);
            expect(page.textBoxes, isEmpty);
          }
          expect(editor.history.canUndo, isFalse);

          // typing once more in the same field is recorded: no undo owed to
          // the editor is left over to swallow it (task 16 carried)
          if (inBox) await redo(tester, editor); // the box, still empty
          await type(tester, quill, 'again');
          expect(editor.history.canUndo, isTrue);
          expect(
            editor.history.peekUndo().type,
            EditorHistoryItemType.quillChange,
          );
          expect(editor.history.peekUndo().textBoxId, inBox ? isNotNull : isNull);
          expect(textOf(quill), 'again\n');
          editor.cancelAutosaveAndMarkSaved();
        },
      );
    }

    testWidgets('making a box is one undo step', (tester) async {
      final editor = await mountEditor(tester, '/text-box-make');
      final page = editor.coreInfo.pages.first;
      expect(editor.history.canUndo, isFalse);

      final box = editor.addTextBox(page, const Rect.fromLTWH(50, 60, 200, 0));
      expect(box, isNotNull);
      expect(page.textBoxes.single, same(box));
      expect(box!.rect, const Rect.fromLTWH(50, 60, 200, 0));

      await undo(tester, editor);
      expect(page.textBoxes, isEmpty);
      expect(editor.history.canUndo, isFalse);
      await redo(tester, editor);
      expect(page.textBoxes.single, same(box));

      // still heard after redo: typing in it is an undo step of its own
      await type(tester, box.quill, 'after redo');
      expect(editor.history.peekUndo().textBoxId, box.id);

      // a locked note gets none
      editor.inkLocked.value = true;
      addTearDown(() => editor.inkLocked.value = false);
      expect(editor.addTextBox(page, const Rect.fromLTWH(0, 0, 50, 0)), isNull);
      expect(page.textBoxes.single, same(box));
      editor.inkLocked.value = false;
      editor.cancelAutosaveAndMarkSaved();
    });

    testWidgets('a box emptied by undo is not saved', (tester) async {
      final editor = await mountEditor(tester, '/text-box-undo-empty');
      final page = editor.coreInfo.pages.first;
      final box = editor.addTextBox(page, const Rect.fromLTWH(50, 60, 200, 0))!;
      await type(tester, box.quill, 'gone');
      expect(editor.coreInfo.versionToWrite(), 21);

      // the typing undone: the box stays for redo, with no text
      await undo(tester, editor);
      expect(page.textBoxes.single, same(box));
      expect(textOf(box.quill), '\n');
      expect(editor.coreInfo.versionToWrite(), 19);
      final (json, _) = editor.coreInfo.toJson();
      expect(json['v'], 19);
      expect(firstPage(json).containsKey('tb'), isFalse);

      // redone, it is written again
      await redo(tester, editor);
      final (again, _) = editor.coreInfo.toJson();
      expect(again['v'], 21);
      expect((firstPage(again)['tb'] as List).single['id'], box.id);
      editor.cancelAutosaveAndMarkSaved();
    });

    testWidgets('moving a box is one undo step and redo moves it again', (
      tester,
    ) async {
      final editor = await mountEditor(tester, '/text-box-move');
      final page = editor.coreInfo.pages.first;
      final box = editor.addTextBox(page, const Rect.fromLTWH(50, 60, 200, 0))!;
      // drawn: its height becomes the drawn one (task 17), not a move
      await tester.pump();
      expect(box.rect.height, greaterThan(0));

      var before = box.rect;
      box.rect = before.shift(const Offset(30, 40));
      editor.recordTextBoxMove(page, box, before);
      final item = editor.history.peekUndo();
      expect(item.type, EditorHistoryItemType.moveTextBox);
      expect(item.page, same(page));
      expect(item.textBoxId, box.id);
      await undo(tester, editor);
      expect(box.rect, before);
      expect(page.textBoxes.single, same(box), reason: 'one step: the move');
      await redo(tester, editor);
      expect(box.rect, before.shift(const Offset(30, 40)));

      // a wider box: only its right edge moves
      before = box.rect;
      box.rect = Rect.fromLTWH(
        before.left,
        before.top,
        before.width + 50,
        before.height,
      );
      editor.recordTextBoxMove(page, box, before);
      await undo(tester, editor);
      expect(box.rect, before);
      await redo(tester, editor);
      expect(box.rect.topLeft, before.topLeft);
      expect(box.rect.width, before.width + 50);

      // no change, no step
      final last = editor.history.peekUndo();
      editor.recordTextBoxMove(page, box, box.rect);
      expect(editor.history.peekUndo(), same(last));
      editor.cancelAutosaveAndMarkSaved();
    });

    testWidgets('undoing typing in one box leaves the other box', (
      tester,
    ) async {
      final editor = await mountEditor(tester, '/text-box-two');
      final page = editor.coreInfo.pages.first;
      final a = editor.addTextBox(page, const Rect.fromLTWH(50, 60, 200, 0))!;
      final b = editor.addTextBox(page, const Rect.fromLTWH(50, 400, 200, 0))!;
      await type(tester, a.quill, 'A text');
      await type(tester, b.quill, 'B text');

      await undo(tester, editor);
      expect(textOf(b.quill), '\n');
      expect(textOf(a.quill), 'A text\n');
      expect(page.textBoxes, [a, b]);
      expect(page.hasPageText, isFalse);
      editor.cancelAutosaveAndMarkSaved();
    });

    testWidgets('two quick typings in one box undo one at a time', (
      tester,
    ) async {
      final editor = await mountEditor(tester, '/text-box-quick');
      final page = editor.coreInfo.pages.first;
      final box = editor.addTextBox(page, const Rect.fromLTWH(50, 60, 200, 0))!;
      await type(tester, box.quill, 'one ');
      await type(tester, box.quill, 'two', at: 4);
      expect(textOf(box.quill), 'one two\n');

      await undo(tester, editor);
      expect(textOf(box.quill), 'one \n');
      await undo(tester, editor);
      expect(textOf(box.quill), '\n');
      expect(page.textBoxes.single, same(box));
      await redo(tester, editor);
      expect(textOf(box.quill), 'one \n');
      await redo(tester, editor);
      expect(textOf(box.quill), 'one two\n');
      editor.cancelAutosaveAndMarkSaved();
    });

    testWidgets('undoing typing after the page moved changes only that box', (
      tester,
    ) async {
      final editor = await mountEditor(tester, '/text-box-page-moved');
      final pages = editor.coreInfo.pages;
      while (pages.length < 3) {
        editor.insertPageAfter(pages.length - 1);
      }
      final [p0, p1, p2, ...] = pages;
      await type(tester, p0.quill, 'page zero');
      await type(tester, p1.quill, 'page one');
      await type(tester, p2.quill, 'page two');
      final a = editor.addTextBox(p1, const Rect.fromLTWH(50, 60, 200, 0))!;
      final b = editor.addTextBox(p1, const Rect.fromLTWH(50, 400, 200, 0))!;
      await type(tester, a.quill, 'alpha');
      await type(tester, b.quill, 'beta');
      editor.history = EditorHistory();

      await type(tester, a.quill, 'X');
      expect(textOf(a.quill), 'Xalpha\n');
      // a page put in without an undo step (as the PDF background import
      // does): the box's page is no longer where the typing was
      editor.pageList.put(0, EditorPage(), record: false);
      editor.movePage(pages.indexOf(p1), pages.length - 1);
      editor.insertPageBefore(0);
      await tester.pump();

      for (var i = 0; i < 3; i++) {
        await undo(tester, editor);
      }
      expect(textOf(a.quill), 'alpha\n');
      expect(textOf(b.quill), 'beta\n');
      expect(textOf(p0.quill), 'page zero\n');
      expect(textOf(p1.quill), 'page one\n');
      expect(textOf(p2.quill), 'page two\n');
      editor.cancelAutosaveAndMarkSaved();
    });

    testWidgets('a typed page stays when the empty end pages are tidied', (
      tester,
    ) async {
      final editor = await mountEditor(tester, '/text-box-tidy');
      final pages = editor.coreInfo.pages;
      while (pages.length < 4) {
        editor.insertPageAfter(pages.length - 1);
      }
      // putting the pages in held them: only the typing may hold one here
      editor.history = EditorHistory();
      final first = pages.first;
      first.insertStroke(
        Stroke(
          color: const Color(0xFF1E88E5),
          pressureEnabled: false,
          options: StrokeOptions(size: 10),
          pageIndex: 0,
          page: first,
          toolId: ToolId.ballpointPen,
        )..addPoints([for (var x = 0.0; x < 5; x++) Offset(100 + x, 300)]),
      );
      final typed = pages[2];
      await type(tester, typed.quill, 'x');
      // deleted again: the page is empty, but its undo steps hold it
      typed.quill.controller.replaceText(0, 1, '', null);
      await tester.pump();
      expect(typed.isEmpty, isTrue);

      editor.clearPage(0);
      await tester.pump();
      expect(pages, contains(typed));

      await undo(tester, editor);
      await undo(tester, editor);
      expect(textOf(typed.quill), 'x\n');
      await undo(tester, editor);
      expect(textOf(typed.quill), '\n');
      expect(first.strokes, hasLength(1));
      editor.cancelAutosaveAndMarkSaved();
    });

    testWidgets('a page with only a box is not empty and can be cleared', (
      tester,
    ) async {
      final editor = await mountEditor(tester, '/text-box-clear');
      final page = editor.coreInfo.pages.first;
      expect(pageActions(tester).canClear(0), isFalse);
      final a = editor.addTextBox(page, const Rect.fromLTWH(50, 60, 200, 0))!;
      final b = editor.addTextBox(page, const Rect.fromLTWH(50, 400, 200, 0))!;
      // a box with no text is nothing on the page: nothing to clear either
      // (as the eraser window's counts, which leave it out)
      expect(page.isEmpty, isTrue);
      expect(page.hasClearable, isFalse);
      expect(pageActions(tester).canClear(0), isFalse);
      await type(tester, a.quill, 'a');
      expect(page.isEmpty, isFalse);
      expect(page.hasClearable, isTrue);
      expect(pageActions(tester).canClear(0), isTrue);

      editor.clearPage(0);
      await tester.pump();
      expect(page.textBoxes, isEmpty);
      // taken off, not closed: the undo puts these very boxes back
      expect(ChangeNotifier.debugAssertNotDisposed(a.quill.controller), isTrue);

      await undo(tester, editor);
      expect(page.textBoxes, hasLength(2));
      expect(page.textBoxes[0], same(a));
      expect(page.textBoxes[1], same(b));
      editor.cancelAutosaveAndMarkSaved();
    });

    testWidgets('duplicating a page gives its boxes new ids and deep copies', (
      tester,
    ) async {
      final editor = await mountEditor(tester, '/text-box-duplicate');
      final page = editor.coreInfo.pages.first;
      final box = editor.addTextBox(page, const Rect.fromLTWH(50, 60, 200, 0))!;
      await type(tester, box.quill, 'Box text');

      pageActions(tester).run(KitPageAction.duplicate, 0);
      await tester.pumpAndSettle();
      final copy = editor.coreInfo.pages[1];
      expect(copy, isNot(same(page)));
      final copied = copy.textBoxes.single;
      expect(copied.id, isNot(box.id));
      expect(copied.rect, box.rect);
      expect(textOf(copied.quill), 'Box text\n');
      expect(copied.quill.controller, isNot(same(box.quill.controller)));

      // the copy is heard, and typing in it leaves the original
      await type(tester, copied.quill, 'Copy ');
      expect(editor.history.peekUndo().textBoxId, copied.id);
      expect(editor.history.peekUndo().page, same(copy));
      expect(textOf(box.quill), 'Box text\n');
      editor.cancelAutosaveAndMarkSaved();
    });

    testWidgets('pasting a page gives its boxes new ids', (tester) async {
      final editor = await mountEditor(tester, '/text-box-paste');
      final page = editor.coreInfo.pages.first;
      final box = editor.addTextBox(
        page,
        const Rect.fromLTWH(50, 60, 200, 120),
      )!..fixedHeight = true;
      await type(tester, box.quill, 'Pasted text');

      await tester.runAsync(() => editor.copyPage(0));
      editor.pastePageAfter(0);
      await tester.pump();
      final pasted = editor.coreInfo.pages[1];
      final copied = pasted.textBoxes.single;
      expect(copied.id, isNot(box.id));
      expect(copied.rect, box.rect);
      expect(copied.fixedHeight, isTrue);
      expect(textOf(copied.quill), 'Pasted text\n');

      await type(tester, copied.quill, 'P');
      expect(editor.history.peekUndo().textBoxId, copied.id);
      expect(editor.history.peekUndo().page, same(pasted));
      expect(textOf(box.quill), 'Pasted text\n');
      editor.cancelAutosaveAndMarkSaved();
    });
  });
}
