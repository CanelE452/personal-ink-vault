import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saber/components/ink_ui/selection_bars/kit_lasso_bar.dart';
import 'package:saber/data/actions/app_action_ids.dart';
import 'package:saber/data/ink/ink_clipboard.dart';
import 'package:saber/data/tools/select.dart';

import 'lasso_clipboard_harness.dart';

/// The lasso is one for the app (`Select.currentSelect`): what it held in
/// one note is let go when another note opens (stage 2 final review).
void main() {
  setUpLassoClipboard();

  testWidgets('a lasso pick in note A is gone when note B opens; delete and '
      'undo cannot move it into B', (tester) async {
    final clipboard = InkClipboard(bridge: FakeBridge());
    addTearDown(clipboard.dispose);

    // note A: the lasso holds a stroke on its second page
    final a = await mount(tester, clipboard, 'across-a');
    a.createPage(1);
    final second = a.coreInfo.pages[1];
    final stroke = line(
      second,
      const Offset(200, 300),
      const Offset(500, 340),
      pageIndex: 1,
    );
    second.strokes.add(stroke);
    a.rebuild(() => a.currentTool = Select.currentSelect);
    Select.currentSelect
      ..selectResult = SelectResult(
        pageIndex: 1,
        strokes: [stroke],
        images: const [],
        path: Path()..addRect(const Rect.fromLTRB(150, 250, 550, 400)),
      )
      ..doneSelecting = true;
    Select.currentSelect.selectResult
      ..framed = true
      ..lifted = true
      ..moving = true;
    a.rebuild(() {});
    await tester.pumpAndSettle();
    await finish(tester, a);

    // note B, the lasso taken up there
    final b = await mount(tester, clipboard, 'across-b');
    b.rebuild(() => b.currentTool = Select.currentSelect);
    await tester.pumpAndSettle();
    final select = Select.currentSelect;
    expect(select.doneSelecting, isFalse, reason: 'nothing picked');
    expect(select.selectResult.framed, isFalse);
    expect(select.selectResult.lifted, isFalse);
    expect(select.selectResult.moving, isFalse);
    expect(find.byType(KitLassoBar), findsNothing);

    expect(run(tester, AppActionIds.deleteSelection), isFalse);
    await tester.pumpAndSettle();
    if (b.history.canUndo) {
      b.undo();
      await tester.pumpAndSettle();
    }
    for (final page in b.coreInfo.pages) {
      expect(page.strokes, isNot(contains(stroke)));
    }
    await finish(tester, b);
  });
}
