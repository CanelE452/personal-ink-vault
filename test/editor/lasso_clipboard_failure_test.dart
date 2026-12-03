import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saber/data/actions/app_action_ids.dart';
import 'package:saber/data/ink/ink_clipboard.dart';
import 'package:saber/data/ink/ink_fragment.dart';

import 'lasso_clipboard_harness.dart';

/// The editor's lasso copy and paste when they fail (stage 2 final review):
/// the notice line says so, with the infinite note's words, and nothing
/// changes.
void main() {
  setUpLassoClipboard();

  testWidgets('a copy that cannot read a photo says so and keeps the clip '
      'it had', (tester) async {
    final clipboard = InkClipboard(bridge: FakeBridge());
    addTearDown(clipboard.dispose);
    final editor = await mount(tester, clipboard, 'copy-fails');
    final page = editor.coreInfo.pages.first;
    final stroke = line(page, const Offset(100, 150), const Offset(300, 200));
    await put(tester, editor, strokes: [stroke]);
    await pick(tester, editor, strokes: [stroke]);
    await runAndSettle(tester, AppActionIds.copySelection);
    final before = clipboard.fragment;
    expect(before, isNotNull);
    expect(find.text('복사하지 못했습니다'), findsNothing);

    // a photo whose bytes the copy cannot read (neither in memory nor a
    // file)
    final unreadable = photo(
      editor.coreInfo,
      const Rect.fromLTWH(100, 300, 120, 80),
      provider: ResizeImage(MemoryImage(photoBytes), width: 1),
    );
    await pick(tester, editor, strokes: [stroke], images: [unreadable]);
    await runAndSettle(tester, AppActionIds.copySelection);
    expect(tester.takeException(), isNull);
    expect(find.text('복사하지 못했습니다'), findsOneWidget);
    expect(clipboard.fragment, same(before), reason: 'not the new pick');
    expect(page.strokes, [stroke]);
    await finish(tester, editor);
  });

  testWidgets('a paste that cannot be read puts nothing in and says so', (
    tester,
  ) async {
    final clipboard = InkClipboard(bridge: FakeBridge());
    addTearDown(clipboard.dispose);
    final editor = await mount(tester, clipboard, 'paste-fails');
    final page = editor.coreInfo.pages.first;
    final canUndo = editor.history.canUndo;
    await clipboard.copy(
      const InkFragment(
        strokes: [
          {'c': 'not a colour', 'p': <Object>[]},
        ],
        images: [],
        imageBytes: [],
        textBoxes: [],
        bounds: Rect.fromLTRB(0, 0, 10, 10),
      ),
    );
    await runAndSettle(tester, AppActionIds.paste);
    expect(tester.takeException(), isNull);
    expect(find.text('붙여넣지 못했습니다'), findsOneWidget);
    expect(page.strokes, isEmpty);
    expect(editor.history.canUndo, canUndo);
    await finish(tester, editor);
  });
}
