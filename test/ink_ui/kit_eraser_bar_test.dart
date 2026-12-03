import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saber/components/ink_ui/pen_panel/size_level.dart';
import 'package:saber/components/ink_ui/tool_panels/kit_eraser_panel.dart';
import 'package:saber/components/ink_ui/tool_panels/tool_panel_common.dart';
import 'package:saber/components/kit/kit_controls.dart';
import 'package:saber/components/kit/kit_icon.dart';
import 'package:saber/components/kit/kit_pill.dart';
import 'package:saber/components/kit/kit_text.dart';
import 'package:saber/components/kit/kit_tokens.dart';
import 'package:saber/data/actions/app_action.dart';
import 'package:saber/data/actions/app_action_ids.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/ink/ink_engine.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/eraser.dart';
import 'package:saber/data/tools/eraser_targets.dart';
import 'package:saber/data/tools/select.dart';

import 'floating_bar_harness.dart';

/// The eraser's floating bar and its two windows (preview 10th draft 1-d,
/// spec 「지우개·올가미 창 개정」): [kind chip ▾] · [고급 설정] · [10 · 40 · 80],
/// 「지우개 종류」 with three cards, 「고급 설정」 with the size slider, the four
/// targets, 「자동 해제」 and 「쪽 비우기」.

const _chip = 'floating-bar-eraser-kind';
const _advanced = 'floating-bar-eraser-advanced';
String _size(int level) => 'floating-bar-eraser-size-$level';

final _typePanel = find.byKey(const ValueKey('kit-eraser-type-panel'));
final _advancedPanel = find.byKey(const ValueKey('kit-eraser-advanced-panel'));
final _slider = find.byKey(const ValueKey('eraser-advanced-size'));
final _ring = find.byKey(const ValueKey('floating-bar-eraser-size-ring'));

SemanticsData _semantics(WidgetTester tester, String key) =>
    tester.getSemantics(barKey(key)).getSemanticsData();

/// The presets drawn with the chosen ring.
List<int> _ringed(WidgetTester tester) => [
  for (final level in KitTokens.eraserSizePresets)
    if (inside(barKey(_size(level)), _ring).evaluate().isNotEmpty) level,
];

void _setLevel(int level) => stows.eraserSize.value = levelToSize(
  level,
  min: KitTokens.eraserSizeMin,
  max: KitTokens.eraserSizeMax,
);

int _level() => sizeToLevel(
  stows.eraserSize.value,
  min: KitTokens.eraserSizeMin,
  max: KitTokens.eraserSizeMax,
);

/// A page with one thing of each kind (the eraser window's counts).
Map<StrokeKind, int> _oneOfEach() => {for (final k in StrokeKind.values) k: 1};

Future<void> _open(WidgetTester tester, String key) async {
  await tester.tap(barKey(key));
  await tester.pumpAndSettle();
}

Future<void> _closeWindow(WidgetTester tester) async {
  await tester.tapAt(outside);
  await tester.pumpAndSettle();
}

void main() {
  FlavorConfig.setup();
  tearDown(() {
    resetBarState();
    Select.currentSelect.unselect();
  });

  testWidgets('the bar: kind chip, advanced settings, three sizes', (
    tester,
  ) async {
    _setLevel(40);
    await pumpBar(tester, Eraser());
    // no stroke/circle buttons and no 「형광펜만 지우기」 any more
    for (final old in [
      'floating-bar-eraser-stroke',
      'floating-bar-eraser-lasso',
      'floating-bar-erase-highlighter-only',
    ]) {
      expect(barKey(old), findsNothing, reason: old);
    }
    final chip = tester.getRect(barKey(_chip));
    final adv = tester.getRect(barKey(_advanced));
    final sizes = [
      for (final level in const [10, 40, 80])
        tester.getRect(barKey(_size(level))),
    ];
    final line = tester.getRect(inside(toolPill, find.byType(KitPillDivider)));
    // `.e10chip` 32 high; the buttons 32; the pill's gap 2, the line 3 in
    expect(chip.height, 32);
    expect(chip.width, greaterThanOrEqualTo(64));
    expect(adv.size, const Size(32, 32));
    expect(adv.left, chip.right + 2);
    expect(line.left, adv.right + 2 + 3);
    expect(sizes.first.left, line.right + 3 + 2);
    for (final (i, s) in sizes.indexed) {
      expect(s.size, const Size(32, 32));
      expect(s.top, chip.top);
      if (i > 0) expect(s.left, sizes[i - 1].right + 2);
    }
    // the circles 10, 15, 20 across
    for (final (level, d) in const [(10, 10.0), (40, 15.0), (80, 20.0)]) {
      final circle = inside(
        barKey(_size(level)),
        find.byKey(const ValueKey('floating-bar-eraser-size-circle')),
      );
      expect(tester.getSize(circle), Size(d, d), reason: '$level');
    }
    // the chip: the stroke eraser's icon and its short name, opening a window
    expect(inside(barKey(_chip), find.text('획')), findsOneWidget);
    expect(
      tester.widget<KitIcon>(inside(barKey(_chip), find.byType(KitIcon))).name,
      KitIconName.eraseStroke,
    );
    expect(tooltipOf(tester, _chip), '지우개 종류: 획 지우개');
    expect(tooltipOf(tester, _advanced), '고급 설정');
    expect(
      tester
          .widget<KitIcon>(inside(barKey(_advanced), find.byType(KitIcon)))
          .name,
      KitIconName.toggles,
    );
    expect(tooltipOf(tester, _size(10)), '크기 작게');
    expect(tooltipOf(tester, _size(40)), '크기 중간');
    expect(tooltipOf(tester, _size(80)), '크기 크게');
    // the size in hand is ringed
    expect(_ringed(tester), [40]);
    // a size is taken at once, the slider's number with it
    await tester.tap(barKey(_size(80)));
    await tester.pump();
    expect(_level(), 80);
    expect(_ringed(tester), [80]);
  });

  testWidgets('circle select does not use the size: the sizes are dimmed', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    _setLevel(40);
    stows.eraserMode.value = EraserMode.lasso;
    await pumpBar(tester, Eraser());
    expect(inside(barKey(_chip), find.text('원형')), findsOneWidget);
    expect(tooltipOf(tester, _chip), '지우개 종류: 원형 선택 지우기');
    expect(
      tester.widget<KitIcon>(inside(barKey(_chip), find.byType(KitIcon))).name,
      KitIconName.eraseLasso,
    );
    for (final level in KitTokens.eraserSizePresets) {
      expect(opacityOf(tester, _size(level)), KitTokens.disabledOpacity);
      expect(
        _semantics(tester, _size(level)).flagsCollection.isEnabled,
        Tristate.isFalse,
      );
      expect(
        _semantics(tester, _size(level)).hasAction(SemanticsAction.tap),
        isFalse,
      );
    }
    await tester.tap(barKey(_size(80)), warnIfMissed: false);
    await tester.pump();
    expect(_level(), 40);
    // the slider in 「고급 설정」 is dimmed too
    await _open(tester, _advanced);
    expect(tester.widget<KitSlider>(_slider).enabled, isFalse);
    handle.dispose();
  });

  testWidgets('the sizes are the slider\'s shortcuts: 25 rings none', (
    tester,
  ) async {
    // an old size between the presets stays as it is, ringing none
    await pumpBar(tester, Eraser());
    final before = stows.eraserSize.value;
    expect(_ringed(tester), isEmpty);
    await _open(tester, _advanced);
    expect(tester.widget<KitSlider>(_slider).value, _level());
    await _closeWindow(tester);
    expect(stows.eraserSize.value, before);

    // 40 from the bar, then 25 on the slider (−5 three times)
    await tester.tap(barKey(_size(40)));
    await tester.pump();
    await _open(tester, _advanced);
    expect(tester.widget<KitSlider>(_slider).value, 40);
    final less = inside(_slider, find.byTooltip('작게'));
    for (var i = 0; i < 3; i++) {
      await tester.tap(less);
      await tester.pumpAndSettle();
    }
    expect(_level(), 25);
    await _closeWindow(tester);
    expect(_ringed(tester), isEmpty);
    // a preset sets the slider
    await tester.tap(barKey(_size(10)));
    await tester.pump();
    expect(_ringed(tester), [10]);
    await _open(tester, _advanced);
    expect(tester.widget<KitSlider>(_slider).value, 10);
  });

  testWidgets('the type window offers 일반 지우개 first', (tester) async {
    await pumpBar(tester, Eraser());
    await _open(tester, _chip);
    expect(inside(_typePanel, find.text('지우개 종류')), findsOneWidget);
    // 「일반 지우개」 (partial erase) first, then the stroke eraser and
    // circle select
    final partial = find.byKey(const ValueKey('eraser-kind-partial'));
    final stroke = find.byKey(const ValueKey('eraser-kind-stroke'));
    final circle = find.byKey(const ValueKey('eraser-kind-lasso'));
    expect(inside(_typePanel, find.text('일반 지우개')), findsOneWidget);
    expect(inside(_typePanel, find.text('획 지우개')), findsOneWidget);
    expect(inside(_typePanel, find.text('원형 선택 지우기')), findsOneWidget);
    // the cards are in one row, in this order
    expect(
      tester.getTopLeft(partial).dx,
      lessThan(tester.getTopLeft(stroke).dx),
    );
    expect(
      tester.getTopLeft(stroke).dx,
      lessThan(tester.getTopLeft(circle).dx),
    );
    expect(
      tester.getSemantics(stroke).flagsCollection.isSelected,
      Tristate.isTrue,
    );
    final help = find.byKey(const ValueKey('eraser-kind-help'));
    expect(
      inside(help, find.text(keepWords('닿은 획 하나를 통째로 지웁니다.'))),
      findsOneWidget,
    );
    // 300 wide, its middle under the chip's, 10 under the chip
    final window = tester.getRect(_typePanel);
    final chip = tester.getRect(barKey(_chip));
    expect(window.width, 300);
    expect(window.top, chip.bottom + 10);
    expect(
      tester.getCenter(find.byKey(const ValueKey('kit-popover-nub'))).dx,
      closeTo(chip.center.dx, 0.01),
    );
    await tester.tap(circle);
    await tester.pumpAndSettle();
    expect(stows.eraserMode.value, EraserMode.lasso);
    expect(
      inside(help, find.text(keepWords('둘러 그린 안쪽을 한꺼번에 지웁니다.'))),
      findsOneWidget,
    );
    await _closeWindow(tester);
    expect(inside(barKey(_chip), find.text('원형')), findsOneWidget);

    await _open(tester, _chip);
    await tester.tap(partial);
    await tester.pumpAndSettle();
    expect(stows.eraserMode.value, EraserMode.partial);
    expect(
      inside(help, find.text(keepWords('닿은 부분만 지우고 나머지 획은 남깁니다.'))),
      findsOneWidget,
    );
    await _closeWindow(tester);
    expect(inside(barKey(_chip), find.text('일반')), findsOneWidget);
  });

  testWidgets('고급 설정: size, four targets, auto release, clear page', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final host = await pumpBar(tester, Eraser(), counts: _oneOfEach);
    var cleared = 0;
    host.actions.publish(host, [
      host.undo(),
      host.redo(enabled: false),
      AppAction(
        id: AppActionIds.clearPage,
        label: '쪽 비우기',
        icon: KitIconName.eraser,
        run: (_) => cleared++,
      ),
    ]);
    await tester.pump();
    await _open(tester, _advanced);
    expect(inside(_advancedPanel, find.text('고급 설정')), findsOneWidget);
    // its middle under the button's, 10 under it
    final button = tester.getRect(barKey(_advanced));
    expect(
      tester.getCenter(_advancedPanel).dx,
      closeTo(button.center.dx, 0.01),
    );
    expect(tester.getTopLeft(_advancedPanel).dy, button.bottom + 10);
    expect(tester.widget<KitSlider>(_slider).enabled, isTrue);
    // 크기 above 지울 대상
    expect(
      tester.getTopLeft(_slider).dy,
      lessThan(tester.getTopLeft(find.text('지울 대상')).dy),
    );
    // the four strokes in order, each with its icon; no 테이프 (사진 and
    // 글상자 after them: their own test)
    final rows = [
      for (final kind in StrokeKind.values.take(4))
        find.byKey(ValueKey('eraser-target-${kind.name}')),
    ];
    final names = ['펜', '연필', '형광펜', '도형'];
    final icons = [
      KitIconName.pen,
      KitIconName.pencil,
      KitIconName.marker,
      KitIconName.shapes,
    ];
    for (final (i, row) in rows.indexed) {
      expect(tester.getSemantics(row).label, names[i]);
      expect(
        tester.getSemantics(row).flagsCollection.isToggled,
        Tristate.isTrue,
      );
      expect(
        tester.widget<KitIcon>(inside(row, find.byType(KitIcon))).name,
        icons[i],
      );
      if (i > 0) {
        expect(tester.getTopLeft(row).dy, tester.getBottomLeft(rows[i - 1]).dy);
      }
      expect(tester.getSize(row).height, 44);
    }
    expect(inside(_advancedPanel, find.text('테이프')), findsNothing);
    expect(
      find.text(keepWords('지우개로 문지를 때도, 아래 단추로 한꺼번에 지울 때도 켠 대상만 지웁니다.')),
      findsOneWidget,
    );
    // a target off
    await tester.tap(rows[1]);
    await tester.pump();
    expect(EraserTargets.value, {
      StrokeKind.pen,
      StrokeKind.highlighter,
      StrokeKind.shape,
    });
    expect(
      tester.getSemantics(rows[1]).flagsCollection.isToggled,
      Tristate.isFalse,
    );
    // 자동 해제
    final auto = find.byKey(const ValueKey('eraser-auto-release'));
    expect(tester.getSemantics(auto).label, '자동 해제');
    expect(find.text(keepWords('지우고 나면 전에 쓰던 도구로 돌아갑니다.')), findsOneWidget);
    await tester.tap(auto);
    await tester.pump();
    expect(stows.disableEraserAfterUse.value, isTrue);
    // 쪽 비우기, red letters: closes the window and runs clearPage, which
    // asks its own question (the editor's)
    final clear = find.byKey(const ValueKey('eraser-clear-page'));
    expect(
      tester.widget<Text>(inside(clear, find.text('쪽 비우기'))).style?.color,
      KitTokens.danger,
    );
    await tester.tap(clear);
    await tester.pumpAndSettle();
    expect(cleared, 1);
    expect(_advancedPanel, findsNothing);
    expect(
      find.byKey(const ValueKey('eraser-clear-page-confirm')),
      findsNothing,
    );
    handle.dispose();
  });

  testWidgets('the last target stays on and says why in red', (tester) async {
    final handle = tester.ensureSemantics();
    stows.eraserTargets.value = ['highlighter'];
    await pumpBar(tester, Eraser());
    await _open(tester, _advanced);
    final highlighter = find.byKey(const ValueKey('eraser-target-highlighter'));
    final message = find.byKey(const ValueKey('eraser-target-message'));
    const why = '지울 대상은 하나 이상 있어야 합니다. 다른 대상을 먼저 켜세요.';
    expect(message, findsNothing);
    final data = tester.getSemantics(highlighter).getSemanticsData();
    expect(data.flagsCollection.isToggled, Tristate.isTrue);
    expect(data.flagsCollection.isEnabled, Tristate.isFalse);
    expect(data.hint, why);
    await tester.tap(highlighter);
    await tester.pump();
    expect(EraserTargets.value, {StrokeKind.highlighter});
    // read out as written, without the word joiners that keep words whole
    String spoken(Finder of) => tester
        .getSemantics(find.descendant(of: of, matching: find.byType(KitText)))
        .label;
    expect(spoken(message), why);
    expect(
      spoken(find.byKey(const ValueKey('eraser-target-help'))),
      '꺼 둔 대상의 흔적은 지우지 않습니다.',
    );
    expect(inside(message, find.text(keepWords(why))), findsOneWidget);
    expect(
      tester
          .widget<Text>(inside(message, find.text(keepWords(why))))
          .style
          ?.color,
      KitTokens.danger,
    );
    // another one on: the note goes, the highlighter may go off again
    await tester.tap(find.byKey(const ValueKey('eraser-target-pen')));
    await tester.pump();
    expect(message, findsNothing);
    expect(EraserTargets.value, {StrokeKind.pen, StrokeKind.highlighter});
    expect(
      tester.getSemantics(highlighter).flagsCollection.isEnabled,
      Tristate.isTrue,
    );
    handle.dispose();
  });

  testWidgets('「형광펜만 지우기」 users start with the highlighter alone', (
    tester,
  ) async {
    stows.eraseHighlighterOnly.value = true;
    await pumpBar(tester, Eraser());
    await _open(tester, _advanced);
    for (final kind in StrokeKind.values) {
      expect(
        tester
            .getSemantics(find.byKey(ValueKey('eraser-target-${kind.name}')))
            .flagsCollection
            .isToggled,
        kind == StrokeKind.highlighter ? Tristate.isTrue : Tristate.isFalse,
        reason: kind.name,
      );
    }
  });

  testWidgets('the targets list 사진 and 글상자 after the four strokes', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pumpBar(tester, Eraser());
    await _open(tester, _advanced);
    const targets = [
      ('pen', '펜', KitIconName.pen),
      ('pencil', '연필', KitIconName.pencil),
      ('highlighter', '형광펜', KitIconName.marker),
      ('shape', '도형', KitIconName.shapes),
      ('image', '사진', KitIconName.image),
      ('textBox', '글상자', KitIconName.text),
    ];
    expect([for (final k in StrokeKind.values) k.name], [
      for (final (name, _, _) in targets) name,
    ]);
    final rows = [
      for (final (name, _, _) in targets)
        find.byKey(ValueKey('eraser-target-$name')),
    ];
    for (final (i, (name, label, icon)) in targets.indexed) {
      final row = rows[i];
      expect(row, findsOneWidget, reason: name);
      expect(tester.getSemantics(row).label, label);
      expect(
        tester.widget<KitIcon>(inside(row, find.byType(KitIcon))).name,
        icon,
      );
      expect(tester.getSize(row).height, 44);
      if (i > 0) {
        expect(tester.getTopLeft(row).dy, tester.getBottomLeft(rows[i - 1]).dy);
      }
      // the two new ones start off
      expect(
        tester.getSemantics(row).flagsCollection.isToggled,
        i < 4 ? Tristate.isTrue : Tristate.isFalse,
        reason: name,
      );
    }
    // 사진 on: kept in its own list, the strokes' list left as it was
    await tester.tap(rows[4]);
    await tester.pump();
    expect(EraserTargets.value, contains(StrokeKind.image));
    expect(EraserTargets.value, isNot(contains(StrokeKind.textBox)));
    expect(stows.eraserObjectTargets.value, ['image']);
    expect(
      tester.getSemantics(rows[4]).flagsCollection.isToggled,
      Tristate.isTrue,
    );
    // the strokes off one by one: 사진 is then the last on and stays
    for (final row in rows.take(4)) {
      await tester.tap(row);
      await tester.pump();
    }
    expect(EraserTargets.value, {StrokeKind.image});
    expect(
      tester.getSemantics(rows[4]).flagsCollection.isEnabled,
      Tristate.isFalse,
    );
    await tester.tap(rows[4]);
    await tester.pump();
    expect(EraserTargets.value, {StrokeKind.image});
    expect(
      find.byKey(const ValueKey('eraser-target-message')),
      findsOneWidget,
    );
    handle.dispose();
  });

  testWidgets('with 「형광펜만 지우기」 on, turning 사진 on in the window keeps '
      'the highlighter', (tester) async {
    stows.eraseHighlighterOnly.value = true;
    await pumpBar(tester, Eraser());
    await _open(tester, _advanced);
    final image = find.byKey(const ValueKey('eraser-target-image'));
    await tester.tap(image);
    await tester.pump();
    expect(EraserTargets.value, {StrokeKind.highlighter, StrokeKind.image});

    // never set and no old switch: the four stroke kinds stay on
    stows.eraseHighlighterOnly.value = false;
    stows.eraserTargets.value = const [];
    stows.eraserObjectTargets.value = const [];
    await tester.pump();
    await tester.tap(image);
    await tester.pump();
    expect(EraserTargets.value, {
      StrokeKind.pen,
      StrokeKind.pencil,
      StrokeKind.highlighter,
      StrokeKind.shape,
      StrokeKind.image,
    });
  });

  testWidgets('the quick note shows no 사진 or 글상자 row', (tester) async {
    expect(InkEngineSupport.quickNote.eraserTargets, [
      StrokeKind.pen,
      StrokeKind.pencil,
      StrokeKind.highlighter,
      StrokeKind.shape,
    ]);
    // even with both on in the editor (as its window turns them on)
    EraserTargets.set(StrokeKind.image, true);
    EraserTargets.set(StrokeKind.textBox, true);
    await pumpBar(tester, Eraser(), engine: InkEngineSupport.quickNote);
    await _open(tester, _advanced);
    for (final name in ['pen', 'pencil', 'highlighter', 'shape']) {
      expect(
        find.byKey(ValueKey('eraser-target-$name')),
        findsOneWidget,
        reason: name,
      );
    }
    for (final name in ['image', 'textBox']) {
      expect(
        find.byKey(ValueKey('eraser-target-$name')),
        findsNothing,
        reason: name,
      );
    }
    expect(inside(_advancedPanel, find.text('사진')), findsNothing);
    expect(inside(_advancedPanel, find.text('글상자')), findsNothing);
  });

  testWidgets('a phone: the bar slides, the windows stay on the page and '
      'scroll inside', (tester) async {
    // narrower than the bar: one row, the tools slide inside their pill
    await pumpBar(tester, Eraser(), screen: const Size(300, 600));
    expect(tester.takeException(), isNull);
    expect(tester.getRect(floatingBar).right, lessThanOrEqualTo(300 - 10));
    final scroll = tester.state<ScrollableState>(
      inside(toolPill, find.byType(Scrollable)),
    );
    expect(scroll.position.maxScrollExtent, greaterThan(0));
    // a short phone page: 「고급 설정」 keeps 8 from the page's edges and
    // slides inside
    final host = await pumpBar(
      tester,
      Eraser(),
      screen: const Size(360, 480),
      counts: _oneOfEach,
    );
    host.actions.publish(host, [
      host.undo(),
      AppAction(
        id: AppActionIds.clearPage,
        label: '쪽 비우기',
        icon: KitIconName.eraser,
        run: (_) {},
      ),
    ]);
    await tester.pump();
    await _open(tester, _advanced);
    final view = find.ancestor(
      of: _advancedPanel,
      matching: find.byType(SingleChildScrollView),
    );
    final box = tester.getRect(view.first);
    expect(box.left, greaterThanOrEqualTo(8));
    expect(box.right, lessThanOrEqualTo(360 - 8));
    expect(box.bottom, lessThanOrEqualTo(480 - 8));
    final inner = tester.state<ScrollableState>(
      find.descendant(of: view.first, matching: find.byType(Scrollable)).first,
    );
    expect(inner.position.maxScrollExtent, greaterThan(0));
    // more below: the foot fades (10th draft fix 1, `.e10in.more`)
    final fade = find.byKey(const ValueKey('kit-popover-fade'));
    expect(fade, findsOneWidget);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('eraser-clear-page')),
      40,
      scrollable: find
          .descendant(of: view.first, matching: find.byType(Scrollable))
          .first,
    );
    expect(
      tester.getRect(find.byKey(const ValueKey('eraser-clear-page'))).bottom,
      lessThanOrEqualTo(box.bottom + 0.01),
    );
    // at the end nothing is below: no fade
    await tester.pumpAndSettle();
    expect(fade, findsNothing);
  });

  testWidgets('notes break between words, as the preview (keep-all)', (
    tester,
  ) async {
    // 30 glyphs of the test font (12 each) reach 「먼」: a syllable break
    // would split 「먼저」 there
    await tester.pumpWidget(
      MaterialApp(
        home: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 30 * 12 + 2 * KitTokens.toolWindowPadH,
            child: toolWindowMessage(
              KitEraserAdvancedPanel.keepOne,
              key: const ValueKey('message'),
            ),
          ),
        ),
      ),
    );
    final paragraph = tester.renderObject<RenderParagraph>(
      find.descendant(
        of: find.byKey(const ValueKey('message')),
        matching: find.byType(RichText),
      ),
    );
    final text = paragraph.text.toPlainText();
    final lines = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: 0, extentOffset: text.length),
    );
    final tops = lines.map((b) => b.top).toSet().toList()..sort();
    expect(tops.length, greaterThan(1), reason: 'it wraps at this width');
    // every line after the first starts after a space
    for (final top in tops.skip(1)) {
      final start = paragraph.getPositionForOffset(Offset(0, top + 1)).offset;
      expect(text[start - 1], ' ', reason: 'a line starts inside a word');
    }
  });

  testWidgets('opening and closing the windows does not repaint the page', (
    tester,
  ) async {
    final host = await pumpBar(tester, Eraser());
    final paints = host.paints;
    final builds = host.builds;
    for (final key in [_chip, _advanced]) {
      await _open(tester, key);
      await _closeWindow(tester);
    }
    expect(host.paints, paints);
    expect(host.builds, builds);
  });
}
