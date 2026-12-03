import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saber/components/ink_ui/selection_bars/kit_lasso_bar.dart';
import 'package:saber/components/kit/kit_icon.dart';
import 'package:saber/components/kit/kit_selection_bar.dart';
import 'package:saber/components/kit/kit_tokens.dart';
import 'package:saber/data/actions/app_action.dart';
import 'package:saber/data/actions/app_action_ids.dart';
import 'package:saber/data/actions/app_action_registry.dart';

/// The lasso ⋯ menu's top row (stage 2 Tasks 22 and 23, preview 1-2
/// `.kmenu .top`): 자르기, 맨 앞으로 and 맨 뒤로 as large cells over the
/// first group (복사하기 · 복제 · 붙여넣기), each running its action after
/// the menu closed.
void main() {
  /// The lasso bar under a registry that publishes [ids] (stand-ins that
  /// note the id they ran into [ran]), its ⋯ menu open.
  Future<void> openMenu(
    WidgetTester tester,
    List<String> ran, {
    List<String> ids = const [
      AppActionIds.cutSelection,
      AppActionIds.bringToFront,
      AppActionIds.sendToBack,
      AppActionIds.copySelection,
      AppActionIds.duplicateSelection,
      AppActionIds.paste,
      AppActionIds.deleteSelection,
    ],
    Set<String> off = const {},
  }) async {
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final actions = AppActionRegistry()
      ..publish(Object(), [
        for (final id in ids)
          AppAction(
            id: id,
            label: id,
            icon: KitIconName.dup,
            enabled: !off.contains(id),
            run: (_) => ran.add(id),
          ),
      ]);
    addTearDown(actions.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: AppActionScope(
            actions: actions,
            child: SizedBox.expand(
              child: KitLassoBar(
                recolorSelection: (_) {},
                selectionRect: const Rect.fromLTWH(200, 200, 300, 120),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('lasso-bar-more')));
    await tester.pumpAndSettle();
  }

  const cut = ValueKey('lasso-menu-cut');
  const front = ValueKey('lasso-menu-front');
  const back = ValueKey('lasso-menu-back');

  testWidgets('자르기, 맨 앞으로 and 맨 뒤로 sit on top, in the design order', (
    tester,
  ) async {
    await openMenu(tester, []);
    for (final (key, label, icon) in const [
      (cut, '자르기', KitIconName.scissors),
      (front, '맨 앞으로', KitIconName.layerUp),
      (back, '맨 뒤로', KitIconName.layerDown),
    ]) {
      expect(
        find.descendant(of: find.byKey(key), matching: find.text(label)),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(key),
          matching: find.byWidgetPredicate(
            (w) =>
                w is KitIcon &&
                w.name == icon &&
                w.size == KitTokens.objMenuIconSize,
          ),
        ),
        findsOneWidget,
      );
    }
    final cutCell = tester.getRect(find.byKey(cut));
    final frontCell = tester.getRect(find.byKey(front));
    final backCell = tester.getRect(find.byKey(back));
    // side by side, a third of the menu's width each
    // (`.kmenu .top` repeat(3,1fr)), over the first group with no gap
    // (`.kmenu .top` + `.grp`, measured in Edge)
    expect(frontCell.left, closeTo(cutCell.right, 1e-6));
    expect(backCell.left, closeTo(frontCell.right, 1e-6));
    for (final cell in [cutCell, frontCell, backCell]) {
      expect(cell.width, closeTo(KitTokens.objMenuLassoWidth / 3, 1e-6));
      expect(cell.top, cutCell.top);
    }
    expect(
      backCell.right - cutCell.left,
      closeTo(KitTokens.objMenuLassoWidth, 1e-6),
    );
    // the first group: 복사하기 · 복제 · 붙여넣기
    final copyRow = tester.getRect(
      find.byKey(const ValueKey('lasso-menu-copy')),
    );
    final duplicateRow = tester.getRect(
      find.byKey(const ValueKey('lasso-menu-duplicate')),
    );
    final pasteRow = tester.getRect(
      find.byKey(const ValueKey('lasso-menu-paste')),
    );
    expect(copyRow.top, closeTo(frontCell.bottom, 1e-6));
    expect(duplicateRow.top, closeTo(copyRow.bottom, 1e-6));
    expect(pasteRow.top, closeTo(duplicateRow.bottom, 1e-6));
    for (final (key, label, icon) in const [
      ('lasso-menu-copy', '복사하기', KitIconName.copy2),
      ('lasso-menu-paste', '붙여넣기', KitIconName.paste),
    ]) {
      expect(
        find.descendant(
          of: find.byKey(ValueKey(key)),
          matching: find.text(label),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(ValueKey(key)),
          matching: find.byWidgetPredicate(
            (w) => w is KitIcon && w.name == icon,
          ),
        ),
        findsOneWidget,
      );
    }
    // the icon 20 down, the 11 px name 11 under it
    final icon = tester.getRect(
      find.descendant(of: find.byKey(front), matching: find.byType(KitIcon)),
    );
    expect(icon.top - frontCell.top, KitTokens.objMenuTopIconTop);
    expect(icon.center.dx, closeTo(frontCell.center.dx, 1e-6));
    final name = tester.getRect(
      find.descendant(of: find.byKey(front), matching: find.text('맨 앞으로')),
    );
    expect(name.top - icon.bottom, KitTokens.objMenuTopNameGap);
    expect(
      tester.widget<Text>(find.text('맨 앞으로')).style?.fontSize,
      KitTokens.objMenuTopFontSize,
    );
    expect(
      frontCell.bottom - name.bottom,
      KitTokens.objMenuTopBottom,
    );
  });

  testWidgets('each cell closes the menu, then runs its action', (
    tester,
  ) async {
    final ran = <String>[];
    await openMenu(tester, ran);
    await tester.tap(find.byKey(cut));
    await tester.pumpAndSettle();
    expect(ran, [AppActionIds.cutSelection]);
    expect(find.byKey(cut), findsNothing, reason: 'closed');

    await tester.tap(find.byKey(const ValueKey('lasso-bar-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(front));
    await tester.pumpAndSettle();
    expect(ran, [AppActionIds.cutSelection, AppActionIds.bringToFront]);
    expect(find.byKey(front), findsNothing, reason: 'closed');

    await tester.tap(find.byKey(const ValueKey('lasso-bar-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(back));
    await tester.pumpAndSettle();
    expect(ran, [
      AppActionIds.cutSelection,
      AppActionIds.bringToFront,
      AppActionIds.sendToBack,
    ]);
    expect(find.byKey(back), findsNothing, reason: 'closed');
  });

  testWidgets('no top row without the three actions', (tester) async {
    await openMenu(
      tester,
      [],
      ids: const [AppActionIds.duplicateSelection],
    );
    expect(find.byKey(cut), findsNothing);
    expect(find.byKey(front), findsNothing);
    expect(find.byKey(back), findsNothing);
    expect(find.byKey(const ValueKey('lasso-menu-duplicate')), findsOneWidget);
  });

  testWidgets('a row or bar button whose action is off is dimmed and runs '
      'nothing (a locked note)', (tester) async {
    final ran = <String>[];
    // what changes the page is off in a locked note; copying is not
    const changes = {
      AppActionIds.cutSelection,
      AppActionIds.bringToFront,
      AppActionIds.sendToBack,
      AppActionIds.duplicateSelection,
      AppActionIds.paste,
      AppActionIds.resizeSelection,
      AppActionIds.linkSelection,
      AppActionIds.deleteSelection,
    };
    await openMenu(
      tester,
      ran,
      ids: const [
        ...changes,
        AppActionIds.copySelection,
        AppActionIds.captureSelection,
      ],
      off: changes,
    );
    bool rowOn(String key) =>
        tester.widget<Semantics>(find.byKey(ValueKey(key))).properties.enabled!;
    for (final key in const [
      'lasso-menu-cut',
      'lasso-menu-front',
      'lasso-menu-back',
      'lasso-menu-duplicate',
      'lasso-menu-paste',
      'lasso-menu-resize',
      'selection-link',
      'lasso-menu-delete',
    ]) {
      expect(rowOn(key), isFalse, reason: key);
    }
    expect(rowOn('lasso-menu-copy'), isTrue);
    expect(rowOn('lasso-menu-capture'), isTrue);
    for (final key in const ['lasso-bar-duplicate', 'lasso-bar-delete']) {
      expect(
        tester
            .widget<KitSelectionBarButton>(find.byKey(ValueKey(key)))
            .onPressed,
        isNull,
        reason: key,
      );
    }
    await tester.tap(find.byKey(cut), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(ran, isEmpty);
  });
}
