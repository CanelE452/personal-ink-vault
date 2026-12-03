import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saber/components/ink_ui/pen_panel/kit_pen_panel.dart';
import 'package:saber/components/kit/kit_pen_art.dart';
import 'package:saber/components/kit/kit_pill.dart';
import 'package:saber/data/actions/app_action_ids.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/vault/infinite_document.dart';

import 'infinite_canvas_harness.dart';

/// The infinite note's floating bar holds the editor's tool slots, 펜 and
/// 형광펜 (no 도형: the infinite note has no shapes), as the user decided
/// on 2026-12-02 (「펜 종류는 펜 창에서만」): the pen kinds are chosen in the
/// pen window only, and a slot takes up the last pen or highlighter used.
void main() {
  setUp(() {
    FlavorConfig.setup();
    resetInkSettings();
  });

  final panel = find.byType(KitPenPanel);

  testWidgets('the bar shows two tool slots, pen and highlighter, and no pen '
      'kinds', (tester) async {
    await mount(tester);
    expect(byKey('floating-bar-slot-pen'), findsOneWidget);
    expect(byKey('floating-bar-slot-highlighter'), findsOneWidget);
    expect(byKey('floating-bar-slot-shapes'), findsNothing);
    for (final kind in KitPenKind.values) {
      expect(
        byKey('floating-bar-pen-${kind.previewId}'),
        findsNothing,
        reason: kind.name,
      );
    }
    expect(
      find.descendant(
        of: byKey('floating-bar-tool-pill'),
        matching: find.byType(KitPillButton),
      ),
      findsNWidgets(2),
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('연필 chosen in the pen window is what the pen slot takes up '
      'again; pressed again, the slot opens the pen window', (tester) async {
    final key = await mount(tester);
    expect(penInHand(tester), KitPenKind.fountain);
    // the pen in hand: a press opens its window, where 연필 is chosen
    await press(tester, byKey('floating-bar-slot-pen'));
    expect(tester.widget<KitPenPanel>(panel).kind, KitPenPanelKind.pens);
    await press(tester, byKey('pen-panel-pen-pencil'));
    await press(tester, byKey('pen-panel-close'));
    expect(panel, findsNothing);
    expect(penInHand(tester), KitPenKind.pencil);

    // the highlighter slot takes the highlighter up, no window
    await press(tester, byKey('floating-bar-slot-highlighter'));
    expect(panel, findsNothing);
    expect(checked(tester, AppActionIds.toolHighlighter), isTrue);
    expect(penInHand(tester), KitPenKind.highlighterChisel);

    // the pen slot takes 연필 up again, no window, and writes with it
    await press(tester, byKey('floating-bar-slot-pen'));
    expect(panel, findsNothing);
    expect(penInHand(tester), KitPenKind.pencil);
    await draw(tester, [const Offset(100, 300), const Offset(160, 300)]);
    expect(
      key.currentState!.document.strokes.single.tool,
      InfiniteInkTool.pencil,
    );

    // pressed again, the pen window
    await press(tester, byKey('floating-bar-slot-pen'));
    expect(tester.widget<KitPenPanel>(panel).kind, KitPenPanelKind.pens);
    await press(tester, byKey('pen-panel-close'));
    // the highlighter slot pressed twice opens the highlighters' window
    await press(tester, byKey('floating-bar-slot-highlighter'));
    await press(tester, byKey('floating-bar-slot-highlighter'));
    expect(
      tester.widget<KitPenPanel>(panel).kind,
      KitPenPanelKind.highlighters,
    );
    await press(tester, byKey('pen-panel-close'));
    await tester.pumpWidget(const SizedBox());
  });
}
