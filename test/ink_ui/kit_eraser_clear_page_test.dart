import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saber/components/ink_ui/tool_panels/kit_eraser_panel.dart';
import 'package:saber/components/ink_ui/tool_panels/tool_panel_common.dart';
import 'package:saber/components/kit/kit_icon.dart';
import 'package:saber/components/kit/kit_text.dart';
import 'package:saber/components/kit/kit_tokens.dart';
import 'package:saber/data/actions/app_action.dart';
import 'package:saber/data/actions/app_action_ids.dart';
import 'package:saber/data/tools/eraser.dart';
import 'package:saber/data/tools/eraser_targets.dart';
import 'package:saber/data/vault/infinite_document.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/editor/editor.dart';

import '../editor/eraser_window_harness.dart';
import '../workspace/infinite_canvas_harness.dart' as infinite;
import 'floating_bar_harness.dart';

final _panel = eraserAdvancedPanel;
final _clear = find.byKey(const ValueKey('eraser-clear-page'));
final _confirm = find.byKey(const ValueKey('eraser-clear-page-confirm'));
final _cancel = find.byKey(const ValueKey('eraser-clear-page-cancel'));
final _bulk = find.byKey(const ValueKey('eraser-erase-targets'));

/// A page with one thing of each kind (the eraser window's counts).
Map<StrokeKind, int> _oneOfEach() => {for (final k in StrokeKind.values) k: 1};

/// The eraser's 「쪽 비우기」 at the pen engine stage (preview 12th draft
/// 1-f): next to 「켠 대상 지우기」, white with red letters; the editor's
/// `clearPage` asks first, then says 「쪽을 비웠습니다 · 되돌리기」. Dim on
/// an empty page. The infinite note has no page: no counts, no buttons.
/// The confirm window's shape (12th draft `#penfig12`) is here too.
/// (Apart from kit_eraser_bar_test.dart, which is near 800 lines.)
void main() {
  setUp(setUpEditorFiles);

  var mounts = 0;

  Future<EditorState> mountEditor(WidgetTester tester) =>
      mountEraserEditor(tester, '/eraser-clear-page-${mounts++}');

  testWidgets('쪽 비우기 asks first, then shows 쪽을 비웠습니다 · 되돌리기', (tester) async {
    final editor = await mountEditor(tester);
    final page = editor.coreInfo.pages.first;
    final strokes = [inkLine(editor, 200), inkLine(editor, 400)];
    page.strokes.addAll(strokes);
    // ignore: invalid_use_of_protected_member
    editor.setState(() {});
    await tester.pumpAndSettle();
    await openEraserAdvanced(tester);
    // to the right of 「켠 대상 지우기」, on its line
    expect(
      tester.getTopLeft(_clear).dx,
      greaterThan(tester.getTopRight(_bulk).dx),
    );
    expect(tester.getTopLeft(_clear).dy, tester.getTopLeft(_bulk).dy);

    // the window closes and the question comes; 「취소」 leaves the page
    await tester.tap(_clear);
    await tester.pumpAndSettle();
    expect(_panel, findsNothing);
    expect(_confirm, findsOneWidget);
    expect(page.strokes, hasLength(2));
    await tester.tap(_cancel);
    await tester.pumpAndSettle();
    expect(_confirm, findsNothing);
    expect(page.strokes, hasLength(2), reason: 'cancelled');
    expect(find.text('쪽을 비웠습니다'), findsNothing);

    // 「지우기」 clears it and says so, with its undo
    await openEraserAdvanced(tester);
    await tester.tap(_clear);
    await tester.pumpAndSettle();
    await tester.tap(_confirm);
    await tester.pumpAndSettle();
    expect(page.strokes, isEmpty);
    final notice = editor.side.notice.notice;
    expect(notice?.text, '쪽을 비웠습니다');
    expect(notice?.action, '되돌리기');
    expect(find.text('쪽을 비웠습니다'), findsOneWidget);
    await tester.tap(find.text('되돌리기'));
    await tester.pumpAndSettle();
    expect(page.strokes, pairwiseCompare(strokes, identical, 'the same'));
    await closeEraserEditor(tester, editor);
  });

  testWidgets('the 템플릿 바꾸기 sheet\'s Clear page asks the same question, '
      'then shows 쪽을 비웠습니다 · 되돌리기', (tester) async {
    final editor = await mountEditor(tester);
    final page = editor.coreInfo.pages.first;
    final strokes = [inkLine(editor, 200), inkLine(editor, 400)];
    page.strokes.addAll(strokes);
    // ignore: invalid_use_of_protected_member
    editor.setState(() {});
    await tester.pumpAndSettle();
    final inSheet = find.text(t.editor.menu.clearPage(page: 1, totalPages: 1));
    Future<void> openSheet() async {
      editor.actions.run(
        AppActionIds.templateChange,
        tester.element(find.byType(Editor)),
      );
      await tester.pumpAndSettle();
      expect(inSheet, findsOneWidget);
    }

    // the sheet closes and the question comes; 「취소」 leaves the page
    await openSheet();
    await tester.tap(inSheet);
    await tester.pumpAndSettle();
    expect(inSheet, findsNothing);
    expect(_confirm, findsOneWidget);
    expect(page.strokes, hasLength(2));
    await tester.tap(_cancel);
    await tester.pumpAndSettle();
    expect(_confirm, findsNothing);
    expect(page.strokes, hasLength(2), reason: 'cancelled');
    expect(find.text('쪽을 비웠습니다'), findsNothing);

    // 「지우기」 clears it and says so, with its undo
    await openSheet();
    await tester.tap(inSheet);
    await tester.pumpAndSettle();
    await tester.tap(_confirm);
    await tester.pumpAndSettle();
    expect(page.strokes, isEmpty);
    expect(editor.side.notice.notice?.text, '쪽을 비웠습니다');
    expect(editor.side.notice.notice?.action, '되돌리기');
    await tester.tap(find.text('되돌리기'));
    await tester.pumpAndSettle();
    expect(page.strokes, pairwiseCompare(strokes, identical, 'the same'));
    await closeEraserEditor(tester, editor);
  });

  testWidgets('쪽 비우기 is dim on an empty page', (tester) async {
    final handle = tester.ensureSemantics();
    final editor = await mountEditor(tester);
    await openEraserAdvanced(tester);
    expect(semanticsEnabled(tester, _clear), isFalse);
    await tester.tap(_clear, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(_confirm, findsNothing, reason: 'nothing to ask about');
    expect(_panel, findsOneWidget);
    // a stroke on it: not dim the next time the window opens
    await closeEraserAdvanced(tester);
    editor.coreInfo.pages.first.strokes.add(inkLine(editor, 200));
    // ignore: invalid_use_of_protected_member
    editor.setState(() {});
    await tester.pumpAndSettle();
    await openEraserAdvanced(tester);
    expect(semanticsEnabled(tester, _clear), isTrue);
    handle.dispose();
    await closeEraserEditor(tester, editor);
  });

  testWidgets('the infinite note shows no counts and no bulk button', (
    tester,
  ) async {
    infinite.resetInkSettings();
    await infinite.mount(
      tester,
      initial: InfiniteDocument(strokes: [infinite.stroke(x: 100, y: 100)]),
    );
    await infinite.press(tester, infinite.byKey('editor-tool-eraser'));
    await infinite.press(
      tester,
      infinite.byKey('floating-bar-eraser-advanced'),
    );
    expect(_panel, findsOneWidget);
    expect(infinite.byKey('eraser-target-pen'), findsOneWidget);
    expect(
      find.descendant(of: _panel, matching: find.textContaining('개')),
      findsNothing,
    );
    expect(_bulk, findsNothing);
    expect(_clear, findsNothing);
    // no buttons under it: the help of a window without them (10th draft
    // 1-d, as the preview words it without the later stage)
    expect(
      find.descendant(
        of: _panel,
        matching: find.text(keepWords('꺼 둔 대상의 흔적은 지우지 않습니다.')),
      ),
      findsOneWidget,
    );
  });

  testWidgets('쪽 비우기 asks in a kit window, not a Material dialog', (
    tester,
  ) async {
    addTearDown(resetBarState);
    final host = await pumpBar(tester, Eraser(), counts: _oneOfEach);
    host.actions.publish(host, [
      AppAction(
        id: AppActionIds.clearPage,
        label: '쪽 비우기',
        icon: KitIconName.eraser,
        // as the editor's: it asks
        run: (context) => unawaited(confirmClearPage(context)),
      ),
    ]);
    await tester.pump();
    await tester.tap(barKey('floating-bar-eraser-advanced'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('eraser-clear-page')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    final window = find.ancestor(
      of: find.byKey(const ValueKey('eraser-clear-page-confirm')),
      matching: find.byType(ToolWindow),
    );
    expect(window, findsOneWidget);
    expect(tester.widget<ToolWindow>(window).title, '쪽 비우기');
    expect(
      inside(
        window,
        find.text(keepWords('이 쪽의 필기와 사진을 모두 지웁니다. 실행 취소로 되돌릴 수 있습니다.')),
      ),
      findsOneWidget,
    );
    // the kit window's surface: the tool windows' colour and corner
    final surface = tester.widget<DecoratedBox>(
      find.ancestor(of: window, matching: find.byType(DecoratedBox)).first,
    );
    final decoration = surface.decoration as BoxDecoration;
    expect(decoration.color, KitTokens.menuBg);
    expect(
      decoration.borderRadius,
      BorderRadius.circular(KitTokens.penPanelRadius),
    );
    // as the floating bar's tool windows: the menu shadow, no outline
    expect(decoration.boxShadow, KitTokens.menuShadow);
    expect(decoration.border, isNull);
    // a dangerous step keeps a dim behind it, 12th draft `.r2dim`
    expect(
      tester.widgetList<ModalBarrier>(find.byType(ModalBarrier)).last.color,
      KitTokens.clearPageScrim,
    );
    expect(tester.getSize(window).width, 300);
    expect(
      tester
          .widget<Text>(
            inside(
              find.byKey(const ValueKey('eraser-clear-page-confirm')),
              find.text('지우기'),
            ),
          )
          .style
          ?.color,
      KitTokens.danger,
    );
    // final review design call 1: the safe 「취소」 stands out (600, ink),
    // 「지우기」 stays 400 red, a 1 px line in the window's line colour
    // between the two 44 rows
    TextStyle? styleOf(String key, String text) => tester
        .widget<Text>(inside(find.byKey(ValueKey(key)), find.text(text)))
        .style;
    expect(
      styleOf('eraser-clear-page-confirm', '지우기')?.fontWeight,
      FontWeight.w400,
    );
    expect(
      styleOf('eraser-clear-page-cancel', '취소')?.fontWeight,
      FontWeight.w600,
    );
    expect(styleOf('eraser-clear-page-cancel', '취소')?.color, KitTokens.menuInk);
    final confirm = tester.getRect(
      find.byKey(const ValueKey('eraser-clear-page-confirm')),
    );
    final cancel = tester.getRect(
      find.byKey(const ValueKey('eraser-clear-page-cancel')),
    );
    final divider = find.byKey(const ValueKey('eraser-clear-page-divider'));
    final over = find.byKey(const ValueKey('eraser-clear-page-line'));
    expect(divider, findsOneWidget);
    expect(over, findsOneWidget);
    final line = tester.getRect(divider);
    final first = tester.getRect(over);
    final box = tester.getRect(window);
    // 12th draft `.r2cfrow`: 44 high with its 1 line on top (line to line
    // 44), the last one ending the window (`.r1in` padding-bottom 0)
    for (final l in [first, line]) {
      expect(l.height, 1);
      expect(l.width, box.width);
    }
    expect(first.bottom, confirm.top);
    expect(line.top, confirm.bottom);
    expect(line.bottom, cancel.top);
    expect(line.top - first.top, 44);
    expect(box.bottom - line.top, 44);
    expect(cancel.bottom, box.bottom);
    for (final l in [divider, over]) {
      expect(
        tester
            .widget<ColoredBox>(
              find.descendant(of: l, matching: find.byType(ColoredBox)),
            )
            .color,
        KitTokens.toolLineColor,
      );
    }
    // above the first line: the title (`.r1o .ttl` padding 16 16 4), then
    // the note (`.r2cf .r2help` 12 on 1.45, padding 2 16 12)
    final note = find.byKey(const ValueKey('eraser-clear-page-note'));
    expect(tester.getRect(note).top, box.top + 16 + 15 * 1.3 + 4);
    expect(tester.getRect(note).bottom, first.top);
    expect(
      tester.widget<Padding>(note).padding,
      const EdgeInsets.fromLTRB(16, 2, 16, 12),
    );
    final noteStyle = tester
        .widget<Text>(find.descendant(of: note, matching: find.byType(Text)))
        .style;
    expect(noteStyle?.fontSize, 12);
    expect(noteStyle?.height, 1.45);
    await tester.tap(find.byKey(const ValueKey('eraser-clear-page-cancel')));
    await tester.pumpAndSettle();
    expect(find.byType(ToolWindow), findsNothing);
  });
}
