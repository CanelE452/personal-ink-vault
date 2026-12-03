// Quill's clipboard service is marked experimental; the test swaps it for
// one without the HTML plugin.
// ignore_for_file: experimental_member_use

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart' show ChangeSource;
import 'package:flutter_quill/internal.dart'
    show ClipboardService, ClipboardServiceProvider;
import 'package:flutter_test/flutter_test.dart';
import 'package:saber/components/canvas/_asset_cache.dart';
import 'package:saber/data/actions/app_action_ids.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/ink/ink_clipboard.dart';
import 'package:saber/data/tools/select.dart';
import 'package:saber/pages/editor/editor.dart';
import 'package:saber/pages/editor/editor_clipboard.dart';
import 'package:saber/pages/editor/editor_ink_input.dart' show selectionArea;

import 'lasso_clipboard_harness.dart';

/// Quill's clipboard with plain text only (its default asks a plugin the
/// tests do not have for HTML first).
class _PlainTextOnly extends ClipboardService {
  @override
  Future<String?> getHtmlText() async => null;
  @override
  Future<String?> getHtmlFile() async => null;
  @override
  Future<String?> getMarkdownFile() async => null;
  @override
  Future<Uint8List?> getImageFile() async => null;
  @override
  Future<Uint8List?> getGifFile() async => null;
  @override
  Future<void> copyImage(Uint8List imageBytes) async {}
}

/// 자르기 · 복사하기 · 붙여넣기 of what the lasso holds (stage 2 Task 23):
/// the app keeps the strokes, photos and text boxes as they are and puts a
/// picture of them, labelled, on the system clipboard; a paste puts the
/// fragment in, or what another app copied later (a photo, a new box;
/// lasso_clipboard_system_test.dart).
void main() {
  setUpLassoClipboard();

  testWidgets(
    'cut and paste into another note keeps strokes, photos and boxes the '
    'same size, centred in view, and one undo removes them',
    (tester) async {
      final bridge = FakeBridge();
      final clipboard = InkClipboard(bridge: bridge);
      addTearDown(clipboard.dispose);

      final a = await mount(tester, clipboard, 'cut-a');
      final pageA = a.coreInfo.pages.first;
      final stroke = line(
        pageA,
        const Offset(140, 220),
        const Offset(420, 280),
      );
      final picture = photo(a.coreInfo, const Rect.fromLTWH(160, 320, 160, 90));
      final growing = box(
        'cut-box',
        const Rect.fromLTWH(150, 440, 260, 0),
        'note',
      );
      await put(
        tester,
        a,
        strokes: [stroke],
        images: [picture],
        boxes: [growing],
      );
      final drawnHeight = growing.rect.height;
      expect(drawnHeight, greaterThan(0), reason: 'the screen drew it');
      final strokeSize = stroke.lowQualityPath.getBounds().size;
      await pick(
        tester,
        a,
        strokes: [stroke],
        images: [picture],
        boxes: [growing],
      );

      await runAndSettle(tester, AppActionIds.cutSelection);
      expect(pageA.strokes, isEmpty);
      expect(pageA.images, isEmpty);
      expect(pageA.textBoxes, isEmpty);
      expect(clipboard.fragment, isNotNull);
      a.cancelAutosaveAndMarkSaved();

      final b = await mount(tester, clipboard, 'cut-b');
      final pageB = b.coreInfo.pages.first;
      await runAndSettle(tester, AppActionIds.paste);
      expect(pageB.strokes, hasLength(1));
      expect(pageB.images, hasLength(1));
      expect(pageB.textBoxes, hasLength(1));

      final strokeCopy = pageB.strokes.single;
      expect(strokeCopy.options.size, 9);
      final copySize = strokeCopy.lowQualityPath.getBounds().size;
      expect(copySize.width, closeTo(strokeSize.width, 1e-3));
      expect(copySize.height, closeTo(strokeSize.height, 1e-3));
      expect(pageB.images.single.dstRect.size, const Size(160, 90));
      expect(bytesOf(pageB.images.single), photoBytes);
      final boxCopy = pageB.textBoxes.single;
      expect(boxCopy.rect.width, 260);
      expect(boxCopy.rect.height, closeTo(drawnHeight, 1e-6));
      expect(textOf(boxCopy), 'note\n');

      // the lasso holds them, in the middle of the view
      expect(b.currentTool, same(Select.currentSelect));
      final held = Select.currentSelect.selectResult;
      expect(Select.currentSelect.doneSelecting, isTrue);
      expect(held.strokes, pageB.strokes);
      expect(held.images, pageB.images);
      expect(held.textBoxes, pageB.textBoxes);
      final centre = viewCentre(tester, pageB);
      expect(selectionArea(held)!.center, near(centre));
      expect(held.path.getBounds().center, near(centre));

      await runAndSettle(tester, AppActionIds.undo);
      expect(pageB.strokes, isEmpty);
      expect(pageB.images, isEmpty);
      expect(pageB.textBoxes, isEmpty);
      await finish(tester, b);
    },
  );

  test('a pasted photo survives save and reopen in another note', () async {
    // note A on disk: two photos read from its asset files
    const pathA = '/lasso-clipboard-reopen-a';
    final first = Uint8List.fromList([...photoBytes, 1]);
    final second = Uint8List.fromList([...photoBytes, 2]);
    await FileManager.writeFile(
      '$pathA${Editor.extension}.0',
      first,
      awaitWrite: true,
    );
    await FileManager.writeFile(
      '$pathA${Editor.extension}.1',
      second,
      awaitWrite: true,
    );
    final a = EditorCoreInfo(filePath: pathA);
    final pageA = EditorPage();
    a.pages.add(pageA);
    FileImage asset(int i) =>
        FileImage(FileManager.getFile('$pathA${Editor.extension}.$i'));
    final cut = photo(
      a,
      const Rect.fromLTWH(100, 100, 120, 80),
      provider: asset(0),
    );
    final kept = photo(
      a,
      const Rect.fromLTWH(400, 100, 120, 80),
      provider: asset(1),
    );
    pageA.images.addAll([cut, kept]);

    final fragment = await fragmentOf(
      SelectResult(
        pageIndex: 0,
        strokes: const [],
        images: [cut],
        path: Path()..addRect(const Rect.fromLTWH(90, 90, 140, 100)),
      ),
    );
    // A saved without it: the photo kept is its asset 0 now
    pageA.images.remove(cut);
    await FileManager.writeFile(
      '$pathA${Editor.extension}.0',
      second,
      awaitWrite: true,
    );
    await FileManager.deleteFile('$pathA${Editor.extension}.1');

    final b = EditorCoreInfo(filePath: '/lasso-clipboard-reopen-b');
    final pageB = EditorPage();
    b.pages.add(pageB);
    placeFragment(
      fragment,
      pageB,
      const Offset(500, 700),
      pageIndex: 0,
      sbnPath: b.filePath,
      assets: b.assetCache,
      nextImageId: () => b.nextImageId++,
    );
    final (json, assets) = b.toJson();
    final reread = EditorPage.fromJson(
      (json['z'] as List).first as Map<String, dynamic>,
      inlineAssets: [
        for (var i = 0; i < assets.length; i++)
          Uint8List.fromList(await assets.getBytes(i)),
      ],
      readOnly: false,
      fileVersion: EditorCoreInfo.newestSbnVersion,
      sbnPath: b.filePath,
      assetCache: b.assetCache,
    );
    expect(bytesOf(reread.images.single), first);
    expect(reread.images.single.dstRect.size, const Size(120, 80));
  });

  testWidgets('pasting twice offsets the second', (tester) async {
    final clipboard = InkClipboard(bridge: FakeBridge());
    addTearDown(clipboard.dispose);
    final editor = await mount(tester, clipboard, 'twice');
    final page = editor.coreInfo.pages.first;
    final stroke = line(page, const Offset(100, 150), const Offset(300, 200));
    await put(tester, editor, strokes: [stroke]);
    await pick(tester, editor, strokes: [stroke]);
    await runAndSettle(tester, AppActionIds.copySelection);
    expect(page.strokes, [stroke], reason: 'a copy leaves it');

    await runAndSettle(tester, AppActionIds.paste);
    final firstSpot = Select.currentSelect.selectResult.path.getBounds();
    expect(firstSpot.center, near(viewCentre(tester, page)));
    await runAndSettle(tester, AppActionIds.paste);
    final secondSpot = Select.currentSelect.selectResult.path.getBounds();
    expect(page.strokes, hasLength(3));
    expect(secondSpot.topLeft - firstSpot.topLeft, near(copyNudge));
    expect(
      page.strokes.last.lowQualityPath.getBounds().topLeft -
          page.strokes[1].lowQualityPath.getBounds().topLeft,
      near(copyNudge),
    );
    await finish(tester, editor);
  });

  testWidgets(
    "copy sends a PNG and the boxes' text to the bridge with our label",
    (tester) async {
      final bridge = FakeBridge(available: true);
      final clipboard = InkClipboard(bridge: bridge);
      addTearDown(clipboard.dispose);
      final editor = await mount(tester, clipboard, 'png');
      final page = editor.coreInfo.pages.first;
      final stroke = line(page, const Offset(100, 150), const Offset(300, 200));
      // the lower one first: the text goes from the top down
      final lower = box(
        'lower',
        const Rect.fromLTWH(100, 400, 200, 0),
        'second',
      );
      final upper = box(
        'upper',
        const Rect.fromLTWH(100, 260, 200, 0),
        'first',
      );
      // a photo too: it is loaded for the picture
      final picture = photo(
        editor.coreInfo,
        const Rect.fromLTWH(320, 150, 80, 50),
      );
      await put(
        tester,
        editor,
        strokes: [stroke],
        images: [picture],
        boxes: [lower, upper],
      );
      await pick(
        tester,
        editor,
        strokes: [stroke],
        images: [picture],
        boxes: [lower, upper],
      );

      await tester.runAsync(() async {
        final put = bridge.nextPut();
        expect(run(tester, AppActionIds.copySelection), isTrue);
        await put.timeout(const Duration(seconds: 30));
      });
      final sent = bridge.puts.single;
      expect(sent.label, InkClipboard.label);
      expect(sent.label, 'piv-ink-fragment');
      expect(sent.text, 'first\nsecond');
      expect(sent.png.take(4), pngMagic);
      final bounds = clipboard.fragment!.bounds;
      late ui.Image image;
      await tester.runAsync(() async {
        final codec = await ui.instantiateImageCodec(sent.png);
        image = (await codec.getNextFrame()).image;
      });
      expect(image.width, greaterThanOrEqualTo(bounds.width.floor()));
      expect(image.height, greaterThanOrEqualTo(bounds.height.floor()));
      image.dispose();
      await finish(tester, editor);
    },
  );

  testWidgets('opening the lasso menu does not read the system clipboard', (
    tester,
  ) async {
    final bridge = FakeBridge()..hold(time: DateTime.now(), image: otherBytes);
    final clipboard = InkClipboard(bridge: bridge);
    addTearDown(clipboard.dispose);
    final editor = await mount(tester, clipboard, 'menu');
    final page = editor.coreInfo.pages.first;
    final stroke = line(page, const Offset(100, 150), const Offset(300, 200));
    await put(tester, editor, strokes: [stroke]);
    await pick(tester, editor, strokes: [stroke]);

    await tester.tap(find.byKey(const ValueKey('lasso-bar-more')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('lasso-menu-cut')), findsOneWidget);
    expect(find.byKey(const ValueKey('lasso-menu-copy')), findsOneWidget);
    final pasteRow = find.byKey(const ValueKey('lasso-menu-paste'));
    expect(pasteRow, findsOneWidget);
    expect(bridge.describes, 0);
    expect(bridge.reads, 0);

    // pressed, it reads
    await tester.tap(pasteRow);
    await tester.pumpAndSettle();
    expect(bridge.describes, 1);
    expect(page.images, hasLength(1));
    await finish(tester, editor);
  });

  test('placing gives fresh image and box ids', () async {
    final a = EditorCoreInfo(filePath: '/lasso-clipboard-ids-a');
    final pageA = EditorPage();
    a.pages.add(pageA);
    a.nextImageId = 7;
    final picture = photo(a, const Rect.fromLTWH(100, 100, 120, 80));
    final note = box('box-a', const Rect.fromLTWH(100, 300, 200, 40), 'note');
    final stroke = line(pageA, const Offset(100, 150), const Offset(300, 200));
    pageA.strokes.add(stroke);
    pageA.images.add(picture);
    pageA.textBoxes.add(note);
    final fragment = await fragmentOf(
      SelectResult(
        pageIndex: 0,
        strokes: [stroke],
        images: [picture],
        textBoxes: [note],
        path: Path()..addRect(const Rect.fromLTWH(0, 0, 600, 600)),
      ),
    );

    final pageB = EditorPage();
    var nextId = 30;
    SelectResult place(Offset at) => placeFragment(
      fragment,
      pageB,
      at,
      pageIndex: 3,
      sbnPath: '/lasso-clipboard-ids-b',
      assets: AssetCache(),
      nextImageId: () => nextId++,
    );
    final once = place(const Offset(400, 400));
    final twice = place(const Offset(600, 600));
    expect(once.images.single.id, 30);
    expect(twice.images.single.id, 31);
    expect(once.textBoxes.single.id, isNot('box-a'));
    expect(twice.textBoxes.single.id, isNot(once.textBoxes.single.id));
    expect(pageB.textBoxes.map((b) => b.id).toSet(), hasLength(2));
    expect(once.strokes.single.pageIndex, 3);
    expect(once.images.single.pageIndex, 3);
    // the fragment itself stays as it was, for the next paste
    expect(fragment.images.single['id'], 7);
    expect(fragment.images.single['i'], 0);
    expect(fragment.strokes.single['i'], 0);
    expect(fragment.textBoxes.single['id'], 'box-a');
    expect(picture.id, 7);
    expect(note.id, 'box-a');
  });

  testWidgets('paste while editing a box goes to the box', (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      switch (call.method) {
        case 'Clipboard.getData':
          return {'text': 'typed'};
        case 'Clipboard.hasStrings':
          return {'value': true};
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    ClipboardServiceProvider.setInstance(_PlainTextOnly());
    addTearDown(ClipboardServiceProvider.setInstanceToDefault);
    final bridge = FakeBridge();
    final clipboard = InkClipboard(bridge: bridge);
    addTearDown(clipboard.dispose);
    final editor = await mount(tester, clipboard, 'box-paste');
    final page = editor.coreInfo.pages.first;
    final stroke = line(page, const Offset(100, 150), const Offset(300, 200));
    await put(tester, editor, strokes: [stroke]);
    await pick(tester, editor, strokes: [stroke]);
    await runAndSettle(tester, AppActionIds.copySelection);
    expect(clipboard.fragment, isNotNull, reason: 'something to paste');

    expect(run(tester, AppActionIds.toolText), isTrue);
    await tester.pump();
    final editing = editor.addTextBox(
      page,
      const Rect.fromLTWH(300, 600, 300, 0),
    )!;
    editing.quill.controller.replaceText(0, 0, 'Box ', null);
    await tester.pump();
    editing.quill.focusNode.requestFocus();
    editing.quill.controller.updateSelection(
      const TextSelection.collapsed(offset: 4),
      ChangeSource.local,
    );
    await tester.pump();
    expect(editing.quill.focusNode.hasFocus, isTrue);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(textOf(editing), contains('typed'));
    expect(page.strokes, [stroke]);
    expect(page.images, isEmpty);
    expect(page.textBoxes, [editing]);
    expect(bridge.describes, 0);
    await finish(tester, editor);
  });

  testWidgets('cut then one undo restores strokes, photos and boxes', (
    tester,
  ) async {
    final clipboard = InkClipboard(bridge: FakeBridge());
    addTearDown(clipboard.dispose);
    final editor = await mount(tester, clipboard, 'cut-undo');
    final page = editor.coreInfo.pages.first;
    final stroke = line(page, const Offset(100, 150), const Offset(300, 200));
    final picture = photo(
      editor.coreInfo,
      const Rect.fromLTWH(120, 240, 100, 60),
    );
    final note = box('cut-undo', const Rect.fromLTWH(100, 330, 200, 0), 'n');
    await put(
      tester,
      editor,
      strokes: [stroke],
      images: [picture],
      boxes: [note],
    );
    await pick(
      tester,
      editor,
      strokes: [stroke],
      images: [picture],
      boxes: [note],
    );
    await runAndSettle(tester, AppActionIds.cutSelection);
    expect(page.strokes, isEmpty);
    expect(page.images, isEmpty);
    expect(page.textBoxes, isEmpty);

    await runAndSettle(tester, AppActionIds.undo);
    expect(page.strokes, [stroke]);
    expect(page.images, [picture]);
    expect(page.textBoxes, [note]);
    expect(editor.history.canUndo, isFalse, reason: 'the cut was one step');
    await finish(tester, editor);
  });

  testWidgets('a lasso changed while the cut waits deletes nothing', (
    tester,
  ) async {
    final clipboard = InkClipboard(bridge: FakeBridge());
    addTearDown(clipboard.dispose);
    final editor = await mount(tester, clipboard, 'cut-changed');
    final page = editor.coreInfo.pages.first;
    final first = line(page, const Offset(100, 150), const Offset(300, 200));
    final second = line(page, const Offset(100, 500), const Offset(300, 550));
    await put(tester, editor, strokes: [first, second]);
    await pick(tester, editor, strokes: [first]);

    // the cut waits for the fragment; meanwhile the lasso takes the other
    expect(run(tester, AppActionIds.cutSelection), isTrue);
    Select.currentSelect.selectResult = SelectResult(
      pageIndex: 0,
      strokes: [second],
      images: const [],
      path: Path()..addRect(const Rect.fromLTRB(0, 0, 1000, 1400)),
    );
    await tester.pumpAndSettle();
    expect(page.strokes, [first, second]);
    expect(clipboard.fragment!.strokes, hasLength(1), reason: 'still copied');
    await finish(tester, editor);
  });

  testWidgets('a cut whose photo cannot be read logs it and keeps the page', (
    tester,
  ) async {
    final clipboard = InkClipboard(bridge: FakeBridge());
    addTearDown(clipboard.dispose);
    final editor = await mount(tester, clipboard, 'unreadable');
    final page = editor.coreInfo.pages.first;
    final stroke = line(page, const Offset(100, 150), const Offset(300, 200));
    await put(tester, editor, strokes: [stroke]);
    // a picture the asset cache cannot take (held, not drawn)
    final unreadable = photo(
      editor.coreInfo,
      const Rect.fromLTWH(120, 240, 100, 60),
      provider: const AssetImage('missing.png'),
    );
    await pick(tester, editor, strokes: [stroke], images: [unreadable]);

    await runAndSettle(tester, AppActionIds.cutSelection);
    expect(page.strokes, [stroke]);
    expect(clipboard.fragment, isNull);
    await finish(tester, editor);
  });

  testWidgets('a second paste at the page top stays on the page', (
    tester,
  ) async {
    final clipboard = InkClipboard(bridge: FakeBridge());
    addTearDown(clipboard.dispose);
    final editor = await mount(tester, clipboard, 'page-top');
    final page = editor.coreInfo.pages.first;
    // nearly as tall as the page: the first paste sits at its top
    final tall = line(
      page,
      const Offset(100, 10),
      Offset(300, page.size.height - 10),
    );
    await put(tester, editor, strokes: [tall]);
    await pick(tester, editor, strokes: [tall]);
    await runAndSettle(tester, AppActionIds.copySelection);

    await runAndSettle(tester, AppActionIds.paste);
    final firstSpot = Select.currentSelect.selectResult.path.getBounds();
    expect(firstSpot.top, lessThan(-copyNudge.dy), reason: 'at the top');
    await runAndSettle(tester, AppActionIds.paste);
    final secondSpot = Select.currentSelect.selectResult.path.getBounds();
    expect(secondSpot.top, greaterThanOrEqualTo(0));
    expect(secondSpot.bottom, lessThanOrEqualTo(page.size.height + 1e-6));
    expect(secondSpot.left - firstSpot.left, closeTo(copyNudge.dx, 1e-6));
    await finish(tester, editor);
  });

  testWidgets(
    'duplicate moves the photo copy by the same offset as the strokes',
    (tester) async {
      final clipboard = InkClipboard(bridge: FakeBridge());
      addTearDown(clipboard.dispose);
      final editor = await mount(tester, clipboard, 'duplicate');
      final page = editor.coreInfo.pages.first;
      final stroke = line(page, const Offset(100, 150), const Offset(300, 200));
      final picture = photo(
        editor.coreInfo,
        const Rect.fromLTWH(120, 240, 100, 60),
      );
      await put(tester, editor, strokes: [stroke], images: [picture]);
      await pick(tester, editor, strokes: [stroke], images: [picture]);

      await runAndSettle(tester, AppActionIds.duplicateSelection);
      expect(page.strokes, hasLength(2));
      expect(page.images, hasLength(2));
      final strokeMoved =
          page.strokes.last.lowQualityPath.getBounds().topLeft -
          stroke.lowQualityPath.getBounds().topLeft;
      expect(strokeMoved, near(copyNudge));
      expect(picture.dstRect, const Rect.fromLTWH(120, 240, 100, 60));
      expect(
        page.images.last.dstRect,
        const Rect.fromLTWH(120, 240, 100, 60).shift(copyNudge),
      );
      await finish(tester, editor);
    },
  );
}
