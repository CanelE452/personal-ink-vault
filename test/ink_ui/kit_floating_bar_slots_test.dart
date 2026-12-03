import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saber/components/ink_ui/floating_bar/kit_floating_bar.dart';
import 'package:saber/components/ink_ui/pen_panel/kit_pen_panel.dart';
import 'package:saber/components/ink_ui/pen_panel/size_level.dart';
import 'package:saber/components/kit/kit_icon.dart';
import 'package:saber/components/kit/kit_pen_art.dart';
import 'package:saber/components/kit/kit_pill.dart';
import 'package:saber/components/kit/kit_tokens.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/ink/ink_engine.dart';
import 'package:saber/data/ink/pen_kind.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/highlighter.dart';
import 'package:saber/data/tools/pen.dart';
import 'package:saber/data/tools/shape_pen.dart';

import 'floating_bar_harness.dart';

const _pen = 'floating-bar-slot-pen';
const _highlighter = 'floating-bar-slot-highlighter';
const _shapes = 'floating-bar-slot-shapes';

final _panel = find.byType(KitPenPanel);

KitPenPanelKind _panelKind(WidgetTester tester) =>
    tester.widget<KitPenPanel>(_panel).kind;

/// The icon drawn in the pen slot.
KitIcon _penIcon(WidgetTester tester) =>
    tester.widget<KitIcon>(inside(barKey(_pen), find.byType(KitIcon)));

/// The bar's four colour dots: each one's colour and whether it is ringed.
List<(Color, bool)> _dots(WidgetTester tester) => [
  for (var i = 0; i < 4; i++)
    _dot(tester.widget<KitColorDot>(barKey('floating-bar-colour-$i'))),
];

(Color, bool) _dot(KitColorDot dot) => (dot.color, dot.selected);

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.tap(barKey(key));
  await tester.pumpAndSettle();
}

Future<void> _closePanel(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('pen-panel-close')));
  await tester.pumpAndSettle();
  expect(_panel, findsNothing);
}

/// Task 15b: the editor's floating bar holds three tool slots (pen,
/// highlighter, shapes; preview 1-g `#fbarslots`) where it held five pens;
/// the pen kinds are chosen in the pen window.
void main() {
  FlavorConfig.setup();
  tearDown(resetBarState);

  /// Puts back the last pen kinds the tool state reads.
  void keepLastKinds() {
    final family = stows.lastPenFamily.value;
    final highlighter = stows.lastHighlighterKind.value;
    addTearDown(() {
      stows.lastPenFamily.value = family;
      stows.lastHighlighterKind.value = highlighter;
    });
  }

  testWidgets("the editor's bar shows three tool slots: pen, highlighter, "
      'shapes', (tester) async {
    keepLastKinds();
    Pen.currentPen = Pen.fountainPen();
    await pumpBar(tester, Pen.currentPen);
    final xs = [
      for (final key in const [_pen, _highlighter, _shapes])
        tester.getTopLeft(barKey(key)).dx,
    ];
    expect(xs[0], lessThan(xs[1]));
    expect(xs[1], lessThan(xs[2]));
    expect(inside(toolPill, find.byType(KitPillButton)), findsNWidgets(3));
    for (final gone in const [
      'floating-bar-pen-fountain',
      'floating-bar-pen-pen',
      'floating-bar-pen-brush',
      'floating-bar-pen-pencil',
      'floating-bar-pen-hlchisel',
      'floating-bar-pen-calli',
      'floating-bar-slot-tape',
    ]) {
      expect(barKey(gone), findsNothing, reason: gone);
    }
    expect(tooltipOf(tester, _pen), '펜: ${KitPenKind.fountain.label}');
    expect(tooltipOf(tester, _highlighter), '형광펜');
    expect(tooltipOf(tester, _shapes), '도형');
    expect(isOn(tester, _pen), isTrue);
    expect(isOn(tester, _highlighter), isFalse);
    expect(isOn(tester, _shapes), isFalse);
    expectSheet(tester, 'pen-h');
    stows.floatingBarPosition.value = 'left';
    await tester.pumpAndSettle();
    expectSheet(tester, 'pen-v');
  });

  testWidgets('a first tap on another slot only takes its tool up', (
    tester,
  ) async {
    keepLastKinds();
    final pen = Pen.fountainPen();
    Pen.currentPen = pen;
    final host = await pumpBar(tester, pen);
    await _tap(tester, _highlighter);
    expect(host.tools, hasLength(1));
    expect(penKindOf(host.tools.last), KitPenKind.highlighterChisel);
    expect(_panel, findsNothing);
    expect(isOn(tester, _highlighter), isTrue);
    expect(isOn(tester, _pen), isFalse);
    await _tap(tester, _shapes);
    expect(host.shapeRuns, 1);
    expect(host.tool, isA<ShapePen>());
    expect(_panel, findsNothing);
    expect(toolPill, findsOneWidget);
    expect(isOn(tester, _shapes), isTrue);
    expect(isOn(tester, _pen), isFalse);
    expect(isOn(tester, _highlighter), isFalse);
    await _tap(tester, _pen);
    expect(host.tools.last, same(pen));
    expect(_panel, findsNothing);
    expect(isOn(tester, _pen), isTrue);
  });

  testWidgets('a second tap on the slot in hand opens its window', (
    tester,
  ) async {
    keepLastKinds();
    Pen.currentPen = Pen.fountainPen();
    final host = await pumpBar(tester, Pen.currentPen);
    await _tap(tester, _pen);
    expect(_panelKind(tester), KitPenPanelKind.pens);
    final panel = tester.widget<KitPenPanel>(_panel);
    expect(panel.host, same(host));
    expect(panel.collapsed, same(host.collapsed));
    expect(panel.actions, same(host.actions));
    final window = find.byKey(const ValueKey('kit-pen-panel'));
    expect(tester.getTopLeft(window), windowAt(tester, _pen));
    expect(host.tools, isEmpty);
    await _closePanel(tester);
    await _tap(tester, _highlighter);
    expect(_panel, findsNothing);
    await _tap(tester, _highlighter);
    expect(_panelKind(tester), KitPenPanelKind.highlighters);
    expect(host.tools, hasLength(1));
    await _closePanel(tester);
    // the round highlighter lights the slot too, and opens the same window
    host.pick(host.toolState.penFor(KitPenKind.highlighterRound));
    await tester.pumpAndSettle();
    expect(isOn(tester, _highlighter), isTrue);
    await _tap(tester, _highlighter);
    expect(_panelKind(tester), KitPenPanelKind.highlighters);
    expect(host.tools, hasLength(1));
    await _closePanel(tester);
    // upright, the window opens beside the bar
    stows.floatingBarPosition.value = 'left';
    await tester.pumpAndSettle();
    await _tap(tester, _highlighter);
    expect(_panelKind(tester), KitPenPanelKind.highlighters);
    expect(
      tester.getTopLeft(window),
      windowAt(tester, _highlighter, upright: true),
    );
    expect(host.tools, hasLength(1));
  });

  testWidgets('pressing the shape slot again opens nothing and runs nothing', (
    tester,
  ) async {
    keepLastKinds();
    final host = await pumpBar(tester, ShapePen());
    expect(isOn(tester, _shapes), isTrue);
    final barriers = find.byType(ModalBarrier).evaluate().length;
    final builds = host.builds, paints = host.paints;
    await _tap(tester, _shapes);
    expect(_panel, findsNothing);
    expect(find.byType(ModalBarrier).evaluate().length, barriers);
    expect(host.shapeRuns, 0);
    expect(host.tools, isEmpty);
    expect((host.builds, host.paints), (builds, paints));
    // pressable, not dimmed
    expect(opacityOf(tester, _shapes), 1);
  });

  testWidgets('choosing the calligraphy pen in the pen window changes the pen '
      "slot's drawing", (tester) async {
    keepLastKinds();
    Pen.currentPen = Pen.fountainPen();
    await pumpBar(tester, Pen.currentPen);
    expect(_penIcon(tester).name, KitIconName.fountain);
    expect(_penIcon(tester).drawing, isNull);
    await _tap(tester, _pen);
    await _tap(tester, 'pen-panel-pen-calli');
    await _closePanel(tester);
    expect(_penIcon(tester).name, KitIconName.fountain);
    expect(_penIcon(tester).drawing, kitCalligraphyDrawing(selected: true));
    expect(tooltipOf(tester, _pen), '펜: ${KitPenKind.calligraphy.label}');
    // another tool in hand: the slot shows the last pen, not selected
    await _tap(tester, _highlighter);
    expect(_penIcon(tester).drawing, kitCalligraphyDrawing(selected: false));
    expect(tooltipOf(tester, _pen), '펜: ${KitPenKind.calligraphy.label}');
    // back to the calligraphy pen, then the brush from the window
    await _tap(tester, _pen);
    expect(_penIcon(tester).drawing, kitCalligraphyDrawing(selected: true));
    await _tap(tester, _pen);
    await _tap(tester, 'pen-panel-pen-brush');
    await _closePanel(tester);
    expect(_penIcon(tester).name, KitIconName.brush);
    expect(_penIcon(tester).drawing, isNull);
    expect(tooltipOf(tester, _pen), '펜: ${KitPenKind.brush.label}');
  });

  testWidgets('the bar stays with the shape pen in hand and shows its width '
      'and colours', (tester) async {
    keepLastKinds();
    final shape = ShapePen();
    final host = await pumpBar(tester, shape);
    expect(toolPill, findsOneWidget);
    expect(barScale(tester), 1);
    expect(
      tooltipOf(tester, 'toolbar-quick-ink-widths'),
      '굵기 ${sizeToLevel(shape.options.size, min: shape.sizeMin, max: shape.sizeMax)}',
    );
    await tester.tap(barKey('floating-bar-colour-1'));
    await tester.pumpAndSettle();
    expect(host.colors, hasLength(1));
    expect(shape.color, host.colors.single);
    expect(host.tool, same(shape));
  });

  testWidgets('a host with its own pens has the same slots, not a button per '
      'pen (stage 2 final review)', (tester) async {
    keepLastKinds();
    final pen = Pen.fountainPen();
    final highlighter = Highlighter.currentHighlighter;
    final host = await pumpBar(
      tester,
      pen,
      engine: InkEngineSupport(
        pens: {
          KitPenKind.fountain: pen,
          KitPenKind.highlighterChisel: highlighter,
        },
      ),
      shapesAction: false,
    );
    expect(barKey(_pen), findsOneWidget);
    expect(barKey(_highlighter), findsOneWidget);
    for (final gone in const [
      'floating-bar-pen-fountain',
      'floating-bar-pen-hlchisel',
      _shapes,
    ]) {
      expect(barKey(gone), findsNothing, reason: gone);
    }
    await _tap(tester, _highlighter);
    expect(host.tools.last, same(highlighter));
    expect(_panel, findsNothing);
  });

  testWidgets('with a highlighter in hand the dots are highlighter colours, '
      'the default one ringed', (tester) async {
    keepLastKinds();
    const hl = KitTokens.floatingBarHighlighterColors;
    // the app's default highlighter colour is the first dot, opaque
    expect(
      hl.first,
      Color(stows.lastHighlighterColor.defaultValue).withValues(alpha: 1),
    );
    final highlighter = Highlighter()
      ..color = Color(stows.lastHighlighterColor.defaultValue);
    final host = await pumpBar(tester, highlighter);
    expect(_dots(tester), [for (final c in hl) (c, c == hl.first)]);
    host.pick(Highlighter.round()..color = hl[3].withAlpha(Highlighter.alpha));
    await tester.pumpAndSettle();
    expect(_dots(tester), [for (final c in hl) (c, c == hl[3])]);
    // the pens and the shape pen keep the recent colours
    for (final pen in [Pen.fountainPen(), ShapePen()]) {
      host.pick(pen);
      await tester.pumpAndSettle();
      expect(
        [for (final (c, _) in _dots(tester)) c],
        floatingBarDotColours(),
        reason: '$pen',
      );
    }
  });

  testWidgets('a host with its own pens keeps the recent colours with its '
      'highlighter in hand', (tester) async {
    keepLastKinds();
    final highlighter = Highlighter();
    await pumpBar(
      tester,
      highlighter,
      engine: InkEngineSupport(
        pens: {
          KitPenKind.fountain: Pen.fountainPen(),
          KitPenKind.highlighterChisel: highlighter,
        },
      ),
    );
    expect([for (final (c, _) in _dots(tester)) c], floatingBarDotColours());
  });

  testWidgets('without the shapes action there is no shape slot', (
    tester,
  ) async {
    keepLastKinds();
    await pumpBar(tester, Pen.fountainPen(), shapesAction: false);
    expect(barKey(_shapes), findsNothing);
    expect(barKey(_pen), findsOneWidget);
    expect(barKey(_highlighter), findsOneWidget);
  });
}
