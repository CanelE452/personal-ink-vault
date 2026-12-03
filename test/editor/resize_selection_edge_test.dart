import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saber/components/kit/kit_text.dart';
import 'package:saber/data/actions/app_action_ids.dart';
import 'package:saber/data/ink/ink_clipboard.dart';
import 'package:saber/data/tools/select.dart';

import 'lasso_clipboard_harness.dart';

final _se = find.byKey(const ValueKey('resize-handle-se'));

/// 「크기 바꾸기」 at the page's edge and cut off mid-drag (stage 2 final
/// review): a pick hanging past the page's edge still starts at 100%, and
/// an editor that goes while a handle or a move is held leaves nothing
/// lifted off its page.
void main() {
  setUpLassoClipboard();

  testWidgets('a pick hanging past the page edge, grown with the right '
      'handle, never drops below 100%', (tester) async {
    final clipboard = InkClipboard(bridge: FakeBridge());
    addTearDown(clipboard.dispose);
    final editor = await mount(tester, clipboard, 'resize-past-edge');
    final page = editor.coreInfo.pages.first;
    // from 1340 to 1460 down a page 1400 high
    final hanging = line(
      page,
      const Offset(300, 1340),
      const Offset(600, 1460),
    );
    await put(tester, editor, strokes: [hanging]);
    await pick(tester, editor, strokes: [hanging]);
    await runAndSettle(tester, AppActionIds.resizeSelection);
    expect(_se, findsOneWidget);

    // a little further out: it may not grow past the page, nor shrink
    final gesture = await tester.startGesture(tester.getCenter(_se));
    await gesture.moveBy(const Offset(20, 5));
    await tester.pump();
    await gesture.moveBy(const Offset(20, 5));
    await tester.pump();
    final pill = find.descendant(
      of: find.byKey(const ValueKey('resize-pill')),
      matching: find.byType(KitText),
    );
    expect(tester.widget<KitText>(pill).data, '100%');
    await gesture.up();
    await tester.pumpAndSettle();
    expect(page.strokes, hasLength(1));
    expect(
      identical(page.strokes.single, hanging),
      isTrue,
      reason: 'as it was',
    );
    await finish(tester, editor);
  });

  testWidgets('the editor gone mid-drag leaves nothing lifted or moving', (
    tester,
  ) async {
    final clipboard = InkClipboard(bridge: FakeBridge());
    addTearDown(clipboard.dispose);

    // a resize handle held
    var editor = await mount(tester, clipboard, 'resize-gone');
    var page = editor.coreInfo.pages.first;
    var stroke = line(page, const Offset(300, 300), const Offset(600, 340));
    await put(tester, editor, strokes: [stroke]);
    await pick(tester, editor, strokes: [stroke]);
    await runAndSettle(tester, AppActionIds.resizeSelection);
    final resize = await tester.startGesture(tester.getCenter(_se));
    await resize.moveBy(const Offset(30, 10));
    await tester.pump();
    final held = Select.currentSelect.selectResult;
    expect(held.lifted, isTrue, reason: 'the handle took them off the page');
    editor.cancelAutosaveAndMarkSaved();
    await tester.pumpWidget(const SizedBox());
    expect(held.lifted, isFalse);
    await resize.up();
    await tester.pump(const Duration(seconds: 6));

    // what the lasso holds being moved
    editor = await mount(tester, clipboard, 'move-gone');
    page = editor.coreInfo.pages.first;
    stroke = line(page, const Offset(300, 300), const Offset(600, 340));
    await put(tester, editor, strokes: [stroke]);
    await pick(tester, editor, strokes: [stroke]);
    final move = await tester.startGesture(
      page.renderBox!.localToGlobal(const Offset(450, 320)),
      kind: PointerDeviceKind.stylus,
    );
    for (var i = 1; i <= 2; i++) {
      await move.moveBy(
        const Offset(40, 0),
        timeStamp: Duration(milliseconds: 16 * i),
      );
      await tester.pump();
    }
    final moved = Select.currentSelect.selectResult;
    expect(moved.moving, isTrue, reason: 'the move is under way');
    editor.cancelAutosaveAndMarkSaved();
    await tester.pumpWidget(const SizedBox());
    expect(moved.moving, isFalse);
    // the stylus stays down: its lift would reach the gone canvas's
    // listener, whose notifiers are disposed
    await tester.pump(const Duration(seconds: 6));
  });
}
