import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saber/components/ink_ui/selection_bars/kit_lasso_bar.dart';
import 'package:saber/components/ink_ui/selection_bars/selection_frame_parts.dart';
import 'package:saber/components/kit/kit_tokens.dart';
import 'package:saber/data/actions/app_action_ids.dart';
import 'package:saber/data/ink/ink_clipboard.dart';
import 'package:saber/data/vault/infinite_document.dart';
import 'package:saber/pages/workspace/infinite_canvas.dart';

import '../editor/lasso_clipboard_harness.dart' as ed;
import 'infinite_canvas_harness.dart';
import 'infinite_lasso_harness.dart';

/// The infinite note's lasso bar (stage 2 Task 28, fix round 1): the
/// colour chip, 복제 and 삭제, the editor's dashed frame, and its
/// pictures (the cap at a far zoom, 화면 캡처's file name).
void main() {
  ed.setUpLassoClipboard();

  final frame = find.byKey(const ValueKey('infinite-lasso-frame'));

  testWidgets('zoomed out to 5 %, 화면 캡처 and the copy for other apps stay '
      'within the picture cap', (tester) async {
    final bridge = ed.FakeBridge(available: true);
    final clipboard = InkClipboard(bridge: bridge);
    addTearDown(clipboard.dispose);
    // a line 14000 long: at 5 % the screen shows it whole
    final long = InfiniteStroke(
      id: 'long',
      tool: InfiniteInkTool.pen,
      color: 0xff1f2329,
      width: 4,
      points: const [InfinitePoint(1000, 5000), InfinitePoint(15000, 5000)],
    );
    const zoomedOut = InfiniteViewport(scale: .05);
    final key = await openInfinite(
      tester,
      clipboard,
      initial: InfiniteDocument(strokes: [long]),
      viewport: zoomedOut,
    );
    const cap = KitTokens.infinitePictureMaxSide;

    const region = Rect.fromLTWH(0, 4980, 15000, 40);
    final capture = await tester.runAsync(
      () => key.currentState!.captureInfiniteRegion(zoomedOut, region),
    );
    final (width, height) = await sizeOf(tester, capture!);
    expect(width, cap, reason: 'the longer side at the cap');
    expect(height, closeTo(region.height * cap / region.width, 1));

    await lassoAround(tester, const Rect.fromLTRB(20, 200, 780, 300));
    await runAndPut(tester, bridge, AppActionIds.copySelection);
    final (copyWidth, copyHeight) = await sizeOf(tester, bridge.puts.single.png);
    expect(copyWidth, cap);
    final picked = long.bounds.inflate(KitTokens.selectionGap);
    expect(copyHeight, closeTo(picked.height * cap / picked.width, 1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the colour chip recolours what the lasso holds in one undo '
      'step', (tester) async {
    final clipboard = InkClipboard(bridge: ed.FakeBridge());
    addTearDown(clipboard.dispose);
    final a = InfiniteStroke(
      id: 'a',
      tool: InfiniteInkTool.pen,
      color: 0xff1e5bd8,
      width: 4,
      points: const [
        InfinitePoint(100, 100),
        InfinitePoint(130, 110),
        InfinitePoint(160, 130),
      ],
    );
    final b = InfiniteStroke(
      id: 'b',
      tool: InfiniteInkTool.highlighterChisel,
      color: 0xffd83a1e,
      width: 20,
      style: const StrokeStyle(alpha: 46),
      points: const [InfinitePoint(100, 160), InfinitePoint(160, 160)],
    );
    final key = await openInfinite(
      tester,
      clipboard,
      initial: InfiniteDocument(strokes: [a, b]),
    );
    await lassoAround(tester, const Rect.fromLTRB(70, 70, 200, 200));
    // the chip shows the colour most of the ink has
    expect(
      tester.widget<KitLassoBar>(find.byType(KitLassoBar)).selectionColor,
      const Color(0xff1e5bd8),
    );
    await tester.tap(find.byKey(const ValueKey('lasso-bar-colour')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('kit-swatch-ffe5323e')));
    await tester.pumpAndSettle();
    final recoloured = key.currentState!.document.strokes;
    expect(recoloured.map((s) => s.id), ['a', 'b']);
    expect(recoloured.map((s) => s.color), everyElement(0xffe5323e));
    expect(recoloured.map((s) => s.style.alpha), [null, 46]);
    expect(recoloured.map((s) => s.points), [a.points, b.points]);
    expect(find.byType(KitLassoBar), findsOneWidget, reason: 'still held');

    await runInfinite(tester, AppActionIds.undo);
    expect(key.currentState!.document.strokes, [a, b]);
    expect(canUndo(tester), isFalse, reason: 'one undo step');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('복제 and 삭제 on the bar and in ⋯, one undo step each', (
    tester,
  ) async {
    final clipboard = InkClipboard(bridge: ed.FakeBridge());
    addTearDown(clipboard.dispose);
    final a = InfiniteStroke(
      id: 'a',
      tool: InfiniteInkTool.pen,
      color: 0xff1f2329,
      width: 4,
      points: const [InfinitePoint(100, 100), InfinitePoint(160, 130)],
    );
    final b = InfiniteStroke(
      id: 'b',
      tool: InfiniteInkTool.pen,
      color: 0xffd83a1e,
      width: 4,
      points: const [InfinitePoint(300, 100), InfinitePoint(360, 130)],
    );
    final key = await openInfinite(
      tester,
      clipboard,
      initial: InfiniteDocument(strokes: [a, b]),
    );
    List<InfiniteStroke> strokes() => key.currentState!.document.strokes;
    await lassoAround(tester, const Rect.fromLTRB(80, 80, 180, 150));
    expect(byKey('lasso-bar-duplicate'), findsOneWidget);
    expect(byKey('lasso-bar-delete'), findsOneWidget);

    // ⋯ 복제: a copy 25 right and 25 up, the lasso holding it
    await tester.tap(byKey('lasso-bar-more'));
    await tester.pumpAndSettle();
    expect(byKey('lasso-menu-delete'), findsOneWidget);
    await tester.tap(byKey('lasso-menu-duplicate'));
    await tester.pumpAndSettle();
    expect(strokes(), hasLength(3));
    expect(strokes().take(2), [a, b]);
    final copy = strokes().last;
    expect(copy.id, isNot(anyOf('a', 'b')));
    expect([copy.tool, copy.color, copy.width], [a.tool, a.color, a.width]);
    for (final (j, point) in a.points.indexed) {
      expect(copy.points[j].offset, near(point.offset + KitTokens.copyNudge));
    }

    // the bar's 삭제 takes the copy (what the lasso holds now) away
    await tester.tap(byKey('lasso-bar-delete'));
    await tester.pumpAndSettle();
    expect(strokes(), [a, b]);
    expect(find.byType(KitLassoBar), findsNothing, reason: 'nothing held');

    await runInfinite(tester, AppActionIds.undo);
    expect(strokes(), [a, b, copy]);
    await runInfinite(tester, AppActionIds.undo);
    expect(strokes(), [a, b]);
    expect(canUndo(tester), isFalse, reason: 'one undo step each');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets("what the lasso holds shows the editor's dashed frame, the "
      'gap round it', (tester) async {
    final clipboard = InkClipboard(bridge: ed.FakeBridge());
    addTearDown(clipboard.dispose);
    final a = InfiniteStroke(
      id: 'a',
      tool: InfiniteInkTool.pen,
      color: 0xff1f2329,
      width: 4,
      points: const [InfinitePoint(100, 100), InfinitePoint(160, 130)],
    );
    await openInfinite(
      tester,
      clipboard,
      initial: InfiniteDocument(strokes: [a]),
      viewport: const InfiniteViewport(offset: Offset(10, 20), scale: 2),
    );
    await lassoAround(tester, const Rect.fromLTRB(150, 150, 400, 330));
    expect(frame, findsOneWidget);
    final painter = tester.widget<CustomPaint>(frame).painter!;
    expect(painter, isA<SelectionFramePainter>());
    expect(
      (painter as SelectionFramePainter).radius,
      KitTokens.selectionFrameRadius,
    );
    final onScreen = Rect.fromPoints(
      a.bounds.topLeft * 2 + const Offset(10, 20),
      a.bounds.bottomRight * 2 + const Offset(10, 20),
    ).inflate(KitTokens.selectionGap);
    final origin = tester.getTopLeft(surface);
    expect(tester.getRect(frame).topLeft - origin, near(onScreen.topLeft));
    expect(tester.getRect(frame).size, onScreen.size);
    expect(
      (Canvas canvas) => painterOf(
        tester,
        'infinite-active',
      ).paint(canvas, tester.getSize(surface)),
      paintsNothing,
      reason: 'no other box round it',
    );
    // 크기 바꾸기 and 화면 캡처 draw their own
    await runInfinite(tester, AppActionIds.resizeSelection);
    expect(frame, findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets("화면 캡처 names its pictures after the note's name, or 「무한 "
      '노트」', (tester) async {
    final clipboard = InkClipboard(bridge: ed.FakeBridge());
    addTearDown(clipboard.dispose);
    final line = InfiniteStroke(
      id: 'line',
      tool: InfiniteInkTool.pen,
      color: 0xff1f2329,
      width: 6,
      points: const [InfinitePoint(100, 120), InfinitePoint(200, 120)],
    );
    for (final (title, name) in [('Physics 2', 'Physics 2'), (null, '무한 노트')]) {
      final key = await openInfinite(
        tester,
        clipboard,
        initial: InfiniteDocument(strokes: [line]),
        title: title,
      );
      final names = <String>[];
      late Completer<void> saved;
      key.currentState!.savePicture = (png, name) async {
        names.add(name);
        saved.complete();
        return true;
      };
      await lassoAround(tester, const Rect.fromLTRB(80, 90, 230, 150));
      await runInfinite(tester, AppActionIds.captureSelection);
      await tester.runAsync(() async {
        saved = Completer<void>();
        final waiting = saved.future;
        await tester.tap(find.byKey(const ValueKey('capture-save')));
        await waiting.timeout(const Duration(seconds: 30));
      });
      await tester.pump();
      expect(
        names.single,
        matches(RegExp('^${RegExp.escape(name)} \\d{8}-\\d{6}\\.png\$')),
      );
      expect(find.text('기기 사진 보관함에 저장했습니다'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    }
  });
}
