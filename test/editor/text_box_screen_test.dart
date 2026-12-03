import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart'
    show FlutterQuillLocalizations, QuillEditor, RenderEditor;
// ignore: implementation_imports, the line widget that draws the caret
import 'package:flutter_quill/src/editor/widgets/text/text_line.dart'
    show EditableTextLine;
import 'package:flutter_test/flutter_test.dart';
import 'package:saber/components/canvas/canvas_preview.dart';
import 'package:saber/components/canvas/inner_canvas.dart';
import 'package:saber/components/kit/kit_tokens.dart';
import 'package:saber/data/actions/app_action_ids.dart';
import 'package:saber/data/actions/app_action_registry.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/editor/saving_state.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/_tool.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/editor/editor.dart';

import '../ink/legacy_notes.dart' show legacyPageSize;
import '../utils/test_mock_channel_handlers.dart';

/// Text boxes on screen (task 17): the old page text drawn as before, the
/// text tool's tap making a box or editing the page text, each box with its
/// own focus and keyboard, the thumbnails drawing boxes as pictures, and the
/// text keys Ctrl+Z / Ctrl+Y as the editor's undo and redo.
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

  testWidgets('old page text draws where the legacy golden has it', (
    tester,
  ) async {
    // the page text layer under the text tool, with the tap that makes boxes
    final core = (await tester.runAsync(
      () => EditorCoreInfo.loadFromFileContents(
        bsonBytes: Uint8List.fromList(
          File('test/ink/legacy/page_text.sbn2').readAsBytesSync(),
        ),
        path: '/legacy/page_text',
        onlyFirstPage: false,
      ),
    ))!;
    tester.view.physicalSize = legacyPageSize;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        localizationsDelegates: const [FlutterQuillLocalizations.delegate],
        home: Center(
          child: RepaintBoundary(
            key: const ValueKey('render-under-test'),
            child: SizedBox.fromSize(
              size: legacyPageSize,
              child: InnerCanvas(
                pageIndex: 0,
                width: legacyPageSize.width,
                height: legacyPageSize.height,
                showPageIndicator: false,
                textEditing: true,
                onTextTap: (_) {},
                coreInfo: core,
                currentStroke: null,
                currentStrokeDetectedShape: null,
                currentSelection: null,
                currentToolIsSelect: false,
                currentScale: 1,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await expectLater(
      find.byKey(const ValueKey('render-under-test')),
      matchesGoldenFile('../ink/goldens/legacy/page_text.png'),
    );
    await tester.pumpWidget(const SizedBox());
    core.dispose();
  }, skip: !Platform.isWindows);

  group('in the editor', () {
    Future<EditorState> mountEditor(
      WidgetTester tester,
      String path, {
      Future<void> Function(EditorCoreInfo, int)? onSave,
    }) async {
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
                onSaveSnapshot: onSave ?? (_, _) async {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return tester.state<EditorState>(find.byType(Editor));
    }

    Future<void> pickTextTool(WidgetTester tester) async {
      final actions = tester
          .widget<AppActionScope>(find.byType(AppActionScope))
          .notifier!;
      if (tester.state<EditorState>(find.byType(Editor)).currentTool !=
          Tool.textEditing) {
        actions.run(AppActionIds.toolText, tester.element(find.byType(Editor)));
      }
      await tester.pump();
    }

    Offset onScreen(EditorPage page, Offset point) =>
        page.renderBox!.localToGlobal(point);

    String textOf(QuillStruct quill) =>
        quill.controller.document.toPlainText();

    /// Whether [quill]'s lines are drawn as having the focus (with a caret).
    bool drawnFocused(WidgetTester tester, QuillStruct quill) => tester
        .widgetList<EditableTextLine>(
          find.descendant(
            of: find.byWidgetPredicate(
              (w) => w is QuillEditor && w.controller == quill.controller,
            ),
            matching: find.byType(EditableTextLine),
          ),
        )
        .any((line) => line.hasFocus);

    /// Types [text] at the cursor through the keyboard connection, as the
    /// on-screen keyboard does: it reaches whichever text has the focus.
    Future<void> typeKeys(WidgetTester tester, QuillStruct shown, String text) async {
      final now = shown.controller.document.toPlainText();
      final at = shown.controller.selection;
      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: now.replaceRange(at.start, at.end, text),
          selection: TextSelection.collapsed(offset: at.start + text.length),
        ),
      );
      await tester.pump();
    }

    /// The Quill editor drawn for [quill] on [page].
    RenderEditor editorOf(EditorPage page, QuillStruct quill) {
      RenderEditor? found;
      void visit(Element element) {
        if (found != null) return;
        final object = element.renderObject;
        if (element is RenderObjectElement &&
            object is RenderEditor &&
            identical(object.document, quill.controller.document)) {
          found = object;
          return;
        }
        element.visitChildren(visit);
      }

      page.innerCanvasKey.currentContext!.visitChildElements(visit);
      return found!;
    }

    testWidgets('tapping empty space with the text tool makes a box at that '
        'point', (tester) async {
      final editor = await mountEditor(tester, '/text-box-screen-tap');
      final page = editor.coreInfo.pages.first;
      await pickTextTool(tester);
      expect(page.hasPageText, isFalse);
      // a tap on the empty page makes a box: no prompt to write on the page
      final pageText = tester
          .widgetList<QuillEditor>(find.byType(QuillEditor))
          .singleWhere((e) => e.controller == page.quill.controller);
      expect(pageText.config.placeholder, isNull);

      const at = Offset(300, 700);
      await tester.tapAt(onScreen(page, at));
      await tester.pump();
      await tester.pump();
      final box = page.textBoxes.single;
      expect(box.rect.left, closeTo(at.dx, 1e-6));
      expect(box.rect.top, closeTo(at.dy, 1e-6));
      expect(box.rect.width, greaterThan(0));
      expect(box.quill.focusNode.hasFocus, isTrue);
      expect(page.quill.focusNode.hasFocus, isFalse);

      // one undo step takes it away
      editor.undo();
      await tester.pump();
      expect(page.textBoxes, isEmpty);
      editor.cancelAutosaveAndMarkSaved();
    });

    testWidgets('tap empty space twice leaves no empty box and the note stays '
        'v19', (tester) async {
      final editor = await mountEditor(tester, '/text-box-screen-twice');
      final page = editor.coreInfo.pages.first;
      await pickTextTool(tester);
      final pagesBefore = editor.coreInfo.pages.length;

      await tester.tapAt(onScreen(page, const Offset(300, 700)));
      await tester.pump();
      final box = page.textBoxes.single;
      expect(box.quill.focusNode.hasFocus, isTrue);

      // the second tap puts the box down: no new box, and the empty one goes
      await tester.tapAt(onScreen(page, const Offset(300, 1000)));
      await tester.pump();
      await tester.pump();
      expect(page.textBoxes, isEmpty);
      expect(page.needsV21, isFalse);
      expect(editor.coreInfo.versionToWrite(), EditorCoreInfo.sbnVersion);
      expect(editor.history.canUndo, isFalse, reason: 'its record went too');
      expect(editor.coreInfo.pages, hasLength(pagesBefore));
      expect(editor.savingState.value, SavingState.saved, reason: 'no save');
    });

    testWidgets('leaving the editor with a focused empty box saves no box', (
      tester,
    ) async {
      Uint8List? saved;
      final editor = await mountEditor(
        tester,
        '/text-box-screen-leave',
        onSave: (core, _) async {
          saved = core.saveToBinary(currentPageIndex: null).$1;
        },
      );
      final page = editor.coreInfo.pages.first;
      await pickTextTool(tester);
      await tester.tapAt(onScreen(page, const Offset(300, 700)));
      await tester.pump();
      final box = page.textBoxes.single;
      expect(box.quill.focusNode.hasFocus, isTrue);

      // as the workspace saves on the way out, the box still in hand
      await editor.saveToFile();
      expect(saved, isNotNull);
      expect(page.textBoxes.single, same(box), reason: 'not put down');

      final reopened = (await tester.runAsync(
        () => EditorCoreInfo.loadFromFileContents(
          bsonBytes: saved,
          path: '/text-box-screen-leave-reopened',
          onlyFirstPage: false,
        ),
      ))!;
      expect(reopened.pages.first.textBoxes, isEmpty);
      reopened.dispose();
      editor.cancelAutosaveAndMarkSaved();
    });

    testWidgets('a tap on empty space while a box with text has the focus '
        'only puts the box down', (tester) async {
      final editor = await mountEditor(tester, '/text-box-screen-down');
      final page = editor.coreInfo.pages.first;
      await pickTextTool(tester);
      await tester.tapAt(onScreen(page, const Offset(300, 700)));
      await tester.pump();
      final box = page.textBoxes.single;
      await typeKeys(tester, box.quill, 'Kept');

      await tester.tapAt(onScreen(page, const Offset(300, 1000)));
      await tester.pump();
      await tester.pump();
      expect(page.textBoxes.single, same(box));
      expect(box.quill.focusNode.hasFocus, isFalse);
      expect(textOf(box.quill), 'Kept\n');
      editor.cancelAutosaveAndMarkSaved();
    });

    testWidgets('a new box near the right edge moves left to keep its width', (
      tester,
    ) async {
      final editor = await mountEditor(tester, '/text-box-screen-edge');
      final page = editor.coreInfo.pages.first;
      await pickTextTool(tester);
      final width = page.size.width * KitTokens.textBoxNewWidthShare;
      await tester.tapAt(onScreen(page, Offset(page.size.width - 40, 700)));
      await tester.pump();
      final box = page.textBoxes.single;
      expect(box.rect.width, closeTo(width, 1e-6));
      expect(box.rect.right, closeTo(page.size.width, 1e-6));
      expect(box.rect.top, closeTo(700, 1e-6));
      editor.cancelAutosaveAndMarkSaved();
    });

    testWidgets('tapping a line of page text edits the page text and makes '
        'no box', (tester) async {
      final editor = await mountEditor(tester, '/text-box-screen-line');
      final page = editor.coreInfo.pages.first;
      page.quill.controller.replaceText(0, 0, 'Old page text line', null);
      await tester.pump();
      await pickTextTool(tester);
      // a box with text has the focus first (an empty one would go)
      final box = editor.addTextBox(page, const Rect.fromLTWH(300, 900, 300, 0))!;
      box.quill.controller.replaceText(0, 0, 'Box', null);
      await tester.pump();
      box.quill.focusNode.requestFocus();
      await tester.pump();
      expect(box.quill.focusNode.hasFocus, isTrue);

      final text = editorOf(page, page.quill);
      final caret = text.getLocalRectForCaret(const TextPosition(offset: 4));
      await tester.tapAt(text.localToGlobal(caret.center));
      await tester.pump();
      await tester.pump();
      expect(page.quill.focusNode.hasFocus, isTrue);
      expect(box.quill.focusNode.hasFocus, isFalse);
      expect(page.textBoxes.single, same(box), reason: 'no new box');
      expect(page.quill.controller.selection.baseOffset, closeTo(4, 1));
      editor.cancelAutosaveAndMarkSaved();
    });

    testWidgets('two boxes keep their own focus and keyboard', (tester) async {
      final editor = await mountEditor(tester, '/text-box-screen-two');
      final page = editor.coreInfo.pages.first;
      await pickTextTool(tester);
      final a = editor.addTextBox(page, const Rect.fromLTWH(100, 300, 300, 0))!;
      final b = editor.addTextBox(page, const Rect.fromLTWH(100, 700, 300, 0))!;
      await tester.pump();

      expect(drawnFocused(tester, page.quill), isTrue, reason: 'text tool');
      await tester.tapAt(onScreen(page, const Offset(150, 310)));
      await tester.pump();
      expect(a.quill.focusNode.hasFocus, isTrue);
      expect(editor.quillFocus.value, same(a.quill));
      await typeKeys(tester, a.quill, 'Alpha');
      await tester.pump();
      // one caret: the text left keeps none
      expect(drawnFocused(tester, a.quill), isTrue);
      expect(drawnFocused(tester, page.quill), isFalse);

      await tester.tapAt(onScreen(page, const Offset(150, 710)));
      await tester.pump();
      expect(b.quill.focusNode.hasFocus, isTrue);
      expect(a.quill.focusNode.hasFocus, isFalse);
      expect(editor.quillFocus.value, same(b.quill));
      await tester.pump();
      expect(drawnFocused(tester, b.quill), isTrue);
      expect(drawnFocused(tester, a.quill), isFalse);
      await typeKeys(tester, b.quill, 'Beta');

      expect(textOf(a.quill), 'Alpha\n');
      expect(textOf(b.quill), 'Beta\n');
      expect(page.textBoxes, [a, b], reason: 'taps on boxes make none');
      expect(page.hasPageText, isFalse);
      editor.cancelAutosaveAndMarkSaved();
    });

    testWidgets('thumbnails draw boxes with no focus nodes', (tester) async {
      final editor = await mountEditor(tester, '/text-box-screen-thumbs');
      final page = editor.coreInfo.pages.first;
      for (final (y, text) in const [(200.0, 'Box one'), (600.0, 'Box two')]) {
        final box = editor.addTextBox(page, Rect.fromLTWH(100, y, 400, 0))!;
        box.quill.controller.replaceText(0, 0, text, null);
        await tester.pump();
      }
      expect(editor.coreInfo.pages, hasLength(2), reason: 'and an empty end');

      await tester.tap(find.byKey(const ValueKey('editor-page-list')));
      await tester.pumpAndSettle();
      final panel = find.byKey(const ValueKey('kit-side-panel'));
      Finder thumb(int index) => find.descendant(
        of: panel,
        matching: find.byWidgetPredicate(
          (w) => w is CanvasPreview && w.pageIndex == index,
        ),
      );
      expect(thumb(0), findsOneWidget);
      expect(thumb(1), findsOneWidget);
      for (final text in ['Box one', 'Box two']) {
        expect(
          find.descendant(
            of: thumb(0),
            matching: find.textContaining(text, findRichText: true),
          ),
          findsOneWidget,
          reason: 'the thumbnail draws "$text"',
        );
      }
      int focusesIn(Finder thumbnail) =>
          find.descendant(of: thumbnail, matching: find.byType(Focus)).evaluate().length;
      expect(
        focusesIn(thumb(0)),
        focusesIn(thumb(1)),
        reason: 'the page with two boxes has no more focus than an empty one',
      );
      editor.cancelAutosaveAndMarkSaved();
    });

    testWidgets("Ctrl+Z and Ctrl+Y in a box are the editor's undo and redo", (
      tester,
    ) async {
      final editor = await mountEditor(tester, '/text-box-screen-keys');
      final page = editor.coreInfo.pages.first;
      await pickTextTool(tester);
      final box = editor.addTextBox(page, const Rect.fromLTWH(100, 300, 300, 0))!;
      await tester.pump();
      await tester.tapAt(onScreen(page, const Offset(150, 310)));
      await tester.pump();
      expect(box.quill.focusNode.hasFocus, isTrue);
      box.quill.controller.replaceText(0, 0, 'a', null);
      await tester.pump();
      box.quill.controller.replaceText(1, 0, 'b', null);
      await tester.pump();

      Future<void> press(LogicalKeyboardKey key) async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(key);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();
      }

      await press(LogicalKeyboardKey.keyZ);
      expect(textOf(box.quill), 'a\n');
      await press(LogicalKeyboardKey.keyZ);
      expect(textOf(box.quill), '\n');
      await press(LogicalKeyboardKey.keyY);
      expect(textOf(box.quill), 'a\n');
      expect(editor.history.canRedo, isTrue, reason: '"b" is still to redo');
      editor.redo();
      await tester.pump();
      expect(textOf(box.quill), 'ab\n');
      expect(editor.history.canRedo, isFalse);
      expect(box.quill.focusNode.hasFocus, isTrue, reason: 'still typing');
      editor.cancelAutosaveAndMarkSaved();
    });
  });
}
