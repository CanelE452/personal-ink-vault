import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:saber/components/canvas/_circle_stroke.dart';
import 'package:saber/components/canvas/_rectangle_stroke.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/components/ink_ui/selection_bars/kit_capture_window.dart';
import 'package:saber/components/ink_ui/selection_bars/kit_lasso_bar.dart';
import 'package:saber/components/kit/kit_motion.dart';
import 'package:saber/components/kit/kit_pen_art.dart' show KitPenDash;
import 'package:saber/components/kit/kit_tokens.dart';
import 'package:saber/data/actions/app_action_ids.dart';
import 'package:saber/data/ink/ink_clipboard.dart';
import 'package:saber/data/ink/ink_fragment.dart';
import 'package:saber/data/ink/stroke_style.dart' show defaultAlphaOf;
import 'package:saber/data/tools/highlighter.dart';
import 'package:saber/data/tools/select.dart';
import 'package:saber/data/vault/infinite_document.dart';
import 'package:saber/pages/workspace/infinite_canvas.dart';
import 'package:saber/pages/workspace/infinite_clipboard.dart';
import 'package:saber/pages/workspace/infinite_painters.dart';
import 'package:sbn/has_size.dart';
import 'package:sbn/tool_id.dart';

import '../editor/lasso_clipboard_harness.dart' as ed;
import 'infinite_canvas_harness.dart';
import 'infinite_lasso_harness.dart';

/// The infinite note's lasso (stage 2 Task 28): 자르기 · 복사하기 ·
/// 붙여넣기 on the editor's clipboard (strokes only, each way), 크기
/// 바꾸기, 맨 앞으로 · 맨 뒤로 and 화면 캡처, each change one undo step.
/// The bar's other buttons, its frame and its pictures:
/// infinite_lasso_bar_test.dart.
void main() {
  ed.setUpLassoClipboard();

  const notice = '사진·글상자는 빼고 필기만 붙였습니다';
  final se = find.byKey(const ValueKey('resize-handle-se'));
  final frame = find.byKey(const ValueKey('infinite-lasso-frame'));
  const cannotPaste = '사진·글상자는 무한 노트에 붙일 수 없습니다';

  testWidgets(
    'strokes copied in the editor paste into the infinite note with the '
    'same points, width and colour',
    (tester) async {
      final clipboard = InkClipboard(bridge: ed.FakeBridge());
      addTearDown(clipboard.dispose);
      final editor = await ed.mount(tester, clipboard, 'to-infinite');
      final page = editor.coreInfo.pages.first;
      final fine = ed.line(
        page,
        const Offset(140, 220),
        const Offset(420, 280),
      );
      final fountain = editorStroke(page, ToolId.fountainPen, const [
        (160, 300, .3),
        (220, 330, .7),
        (300, 310, .9),
      ], colour: 0xffd83a1e);
      await ed.put(tester, editor, strokes: [fine, fountain]);
      await ed.pick(tester, editor, strokes: [fine, fountain]);
      await ed.runAndSettle(tester, AppActionIds.copySelection);
      final fragment = clipboard.fragment!;
      editor.cancelAutosaveAndMarkSaved();

      final key = await openInfinite(tester, clipboard);
      await runInfinite(tester, AppActionIds.paste);
      final pasted = key.currentState!.document.strokes;
      expect(pasted, hasLength(2));
      expect(pasted.map((s) => s.tool), [
        InfiniteInkTool.finePen,
        InfiniteInkTool.pen,
      ]);
      expect(pasted.map((s) => s.color), [0xff1e5bd8, 0xffd83a1e]);
      expect(pasted.map((s) => s.width), [9, 4]);

      // the middle of their own rectangle in the middle of the view
      final centre = key.currentState!.viewport.screenToWorld(
        tester.getSize(surface).center(Offset.zero),
      );
      expect(boxOf(pasted).center, near(centre));
      expect(fragment.strokes, hasLength(2));
      final shift =
          pasted[0].points.first.offset -
          Offset(fine.points.first.x, fine.points.first.y);
      for (final (i, original) in [fine, fountain].indexed) {
        final points = pasted[i].points;
        expect(points, hasLength(original.points.length));
        for (final (j, point) in original.points.indexed) {
          expect(points[j].offset, near(Offset(point.x, point.y) + shift));
        }
      }
      for (final (j, point) in fountain.points.indexed) {
        expect(pasted[1].points[j].pressure, closeTo(point.pressure!, 1e-6));
      }

      // the lasso holds them; one undo takes them away
      expect(checked(tester, AppActionIds.toolLasso), isTrue);
      expect(find.byType(KitLassoBar), findsOneWidget);
      await runInfinite(tester, AppActionIds.undo);
      expect(key.currentState!.document.strokes, isEmpty);
      expect(canUndo(tester), isFalse, reason: 'one undo step');
      await tester.pumpWidget(const SizedBox());
    },
  );

  test('a default highlighter pasted either way keeps the default opacity of '
      'the note it lands in', () {
    const page = HasSize(Size(1000, 1400));
    const line = [(10.0, 10.0, 1.0), (90.0, 10.0, 1.0)];
    // the editor's flat (its default) and round highlighters at their
    // own opacity, and a flat one at 60 of its 100
    final fromEditor = InkFragment(
      strokes: [
        for (final style in const [
          StrokeStyle(nib: InkNib.chisel),
          StrokeStyle(),
          StrokeStyle(alpha: 60, nib: InkNib.chisel),
        ])
          editorStroke(
            page,
            ToolId.highlighter,
            line,
            size: 20,
            pressure: false,
            style: style,
          ).toJson(),
      ],
      images: const [],
      imageBytes: const [],
      textBoxes: const [],
      bounds: const Rect.fromLTRB(0, 0, 100, 20),
    );
    final inInfinite = infiniteStrokesOf(fromEditor, Offset.zero);
    expect(inInfinite.map((s) => s.tool), [
      InfiniteInkTool.highlighterChisel,
      InfiniteInkTool.highlighter,
      InfiniteInkTool.highlighterChisel,
    ]);
    expect(inInfinite.map((s) => s.style.alpha ?? s.tool.defaultAlpha), [
      infiniteHighlighterAlpha,
      infiniteHighlighterAlpha,
      46, // 60 of 100 is 46 of 77
    ]);
    expect(inInfinite.map((s) => s.style.alpha), [null, null, 46]);
    expect(
      InfiniteDocument(strokes: [inInfinite[1]]).version,
      1,
      reason: 'a round one at its own opacity keeps a version 1 note',
    );

    // and back: the infinite note's 77 is the editor's 100
    final toEditor = fragmentOfInfinite([
      for (final (i, (tool, alpha)) in const [
        (InfiniteInkTool.highlighterChisel, null),
        (InfiniteInkTool.highlighter, null),
        (InfiniteInkTool.highlighterChisel, 46),
      ].indexed)
        InfiniteStroke(
          id: 'h$i',
          tool: tool,
          color: 0xffffd400,
          width: 20,
          style: StrokeStyle(alpha: alpha),
          points: const [InfinitePoint(10, 10), InfinitePoint(90, 10)],
        ),
    ]);
    expect(toEditor.strokes.map((json) => json.containsKey('op')), [
      false,
      false,
      true,
    ], reason: 'the editor writes no opacity at its own');
    final inEditor = [
      for (final json in toEditor.strokes)
        Stroke.fromJson(
          json,
          fileVersion: InkFragment.version,
          pageIndex: 0,
          page: page,
        ),
    ];
    expect(inEditor.map((s) => s.toolId), everyElement(ToolId.highlighter));
    expect(inEditor.map((s) => s.style.nib), [
      InkNib.chisel,
      InkNib.round,
      InkNib.chisel,
    ]);
    expect(inEditor.map((s) => s.style.alpha ?? defaultAlphaOf(s.toolId)), [
      Highlighter.alpha,
      Highlighter.alpha,
      60,
    ]);
  });

  testWidgets('photos and boxes are dropped with one notice line', (
    tester,
  ) async {
    final clipboard = InkClipboard(bridge: ed.FakeBridge());
    addTearDown(clipboard.dispose);
    final ink = editorStroke(const HasSize(Size(1000, 1400)), ToolId.pencil, [
      (20, 20, .5),
      (80, 40, .5),
    ]).toJson();
    const bounds = Rect.fromLTRB(10, 10, 90, 50);
    final key = await openInfinite(tester, clipboard);

    // strokes alone: nothing to tell
    await clipboard.copy(
      InkFragment(
        strokes: [ink],
        images: const [],
        imageBytes: const [],
        textBoxes: const [],
        bounds: bounds,
      ),
    );
    await runInfinite(tester, AppActionIds.paste);
    expect(key.currentState!.document.strokes, hasLength(1));
    expect(find.text(notice), findsNothing);

    // with a photo and a box: only the stroke comes, and one line says so
    await clipboard.copy(
      InkFragment(
        strokes: [ink],
        images: const [
          {'id': 0, 'a': 0},
        ],
        imageBytes: [ed.photoBytes],
        textBoxes: const [
          {'id': 'box'},
        ],
        bounds: bounds,
      ),
    );
    await runInfinite(tester, AppActionIds.paste);
    final strokes = key.currentState!.document.strokes;
    expect(strokes, hasLength(2));
    expect(strokes.last.tool, InfiniteInkTool.pencil);
    expect(find.text(notice), findsOneWidget);
    expect(
      find.text(KitTokens.undoNoticeAction),
      findsNothing,
      reason: 'a line alone, nothing to press',
    );
    // it goes by itself
    await tester.pump(KitMotion.undoNoticeShowSolo);
    await tester.pumpAndSettle();
    expect(find.text(notice), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('infinite strokes paste into the editor', (tester) async {
    final bridge = ed.FakeBridge(available: true);
    final clipboard = InkClipboard(bridge: bridge);
    addTearDown(clipboard.dispose);
    final strokes = [
      InfiniteStroke(
        id: 'pen',
        tool: InfiniteInkTool.pen,
        color: 0xff1f2329,
        width: 3,
        points: const [
          InfinitePoint(100, 100, pressure: .4),
          InfinitePoint(140, 120, pressure: .8),
          InfinitePoint(180, 110, pressure: .6),
        ],
      ),
      InfiniteStroke(
        id: 'flat',
        tool: InfiniteInkTool.highlighterChisel,
        color: 0xffffd400,
        width: 20,
        style: const StrokeStyle(alpha: 46),
        points: const [InfinitePoint(110, 150), InfinitePoint(190, 150)],
      ),
    ];
    final key = await openInfinite(
      tester,
      clipboard,
      initial: InfiniteDocument(strokes: strokes),
    );
    await lassoAround(tester, const Rect.fromLTRB(60, 60, 240, 190));

    await runAndPut(tester, bridge, AppActionIds.copySelection);
    expect(clipboard.fragment!.strokes, hasLength(2));
    // other apps get a picture of them, two pixels a unit, a frame's gap
    // round them
    final put = bridge.puts.single;
    expect(put.label, InkClipboard.label);
    expect(put.png.sublist(0, 4), ed.pngMagic);
    final box = strokes[0].bounds.expandToInclude(strokes[1].bounds);
    expect(await sizeOf(tester, put.png), (
      ((box.width + 2 * KitTokens.selectionGap) * 2).ceil(),
      ((box.height + 2 * KitTokens.selectionGap) * 2).ceil(),
    ));
    expect(
      key.currentState!.document.strokes,
      strokes,
      reason: 'a copy leaves them',
    );
    // a cut takes them off, one undo puts them back
    await runAndPut(tester, bridge, AppActionIds.cutSelection);
    expect(key.currentState!.document.strokes, isEmpty);
    expect(clipboard.fragment!.strokes, hasLength(2));
    await runInfinite(tester, AppActionIds.undo);
    expect(key.currentState!.document.strokes, strokes);
    expect(canUndo(tester), isFalse, reason: 'one undo step');
    await tester.pumpWidget(const SizedBox());

    final editor = await ed.mount(tester, clipboard, 'from-infinite');
    await ed.runAndSettle(tester, AppActionIds.paste);
    final page = editor.coreInfo.pages.first;
    expect(page.strokes, hasLength(2));
    expect(page.strokes.map((s) => s.toolId), [
      ToolId.fountainPen,
      ToolId.highlighter,
    ]);
    expect(page.strokes.map((s) => s.color.toARGB32()), [
      0xff1f2329,
      0xffffd400,
    ]);
    expect(page.strokes.map((s) => s.options.size), [3, 20]);
    expect(page.strokes[1].style.nib, InkNib.chisel);
    expect(page.strokes[1].style.alpha, 60, reason: '46 of 77 is 60 of 100');
    final first = page.strokes[0].points.first;
    final shift = Offset(first.x, first.y) - strokes[0].points.first.offset;
    for (final (i, original) in strokes.indexed) {
      final points = page.strokes[i].points;
      expect(points, hasLength(original.points.length));
      for (final (j, point) in original.points.indexed) {
        expect(Offset(points[j].x, points[j].y), near(point.offset + shift));
      }
    }
    for (final (j, point) in strokes[0].points.indexed) {
      expect(page.strokes[0].points[j].pressure, closeTo(point.pressure, 1e-6));
    }
    expect(Select.currentSelect.selectResult.strokes, page.strokes);

    await ed.runAndSettle(tester, AppActionIds.undo);
    expect(page.strokes, isEmpty);
    editor.cancelAutosaveAndMarkSaved();
  });

  testWidgets('resize and bring to front work in the infinite note and undo '
      'once', (tester) async {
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
    // the handles wait for 「크기 바꾸기」
    expect(se, findsNothing);
    await runInfinite(tester, AppActionIds.resizeSelection);
    expect(se, findsOneWidget);
    final area = a.bounds;
    final gesture = await tester.startGesture(tester.getCenter(se));
    await gesture.moveBy(Offset(area.width / 2, area.height / 2));
    await tester.pump();
    final half =
        painterOf(tester, 'infinite-strokes') as InfiniteStrokesPainter;
    await gesture.moveBy(Offset(area.width / 2, area.height / 2));
    await tester.pump();
    expect(find.text('200%'), findsOneWidget);
    // the strokes follow the handle at once; the note changes as it lifts
    final live =
        painterOf(tester, 'infinite-strokes') as InfiniteStrokesPainter;
    expect(live.selectionScale, 2);
    expect(live.scaleAnchor, near(area.topLeft));
    expect(half.selectionScale, 1.5);
    expect(live.shouldRepaint(half), isTrue, reason: 'the scale alone moved');
    expect(
      (Canvas canvas) => live.paint(canvas, tester.getSize(surface)),
      paints
        ..save()
        ..scale(x: 2),
    );
    expect(strokes(), [a, b]);
    expect(canUndo(tester), isFalse);
    expect(frame, findsNothing, reason: 'the handles draw their own frame');
    await gesture.up();
    await tester.pumpAndSettle();
    expect(
      (painterOf(tester, 'infinite-strokes') as InfiniteStrokesPainter)
          .selectionScale,
      1,
    );

    final grown = strokes().first;
    expect(strokes().map((s) => s.id), ['a', 'b']);
    expect(grown.width, 8);
    // about the corner across from the one dragged
    for (final (j, point) in a.points.indexed) {
      expect(
        grown.points[j].offset,
        near(area.topLeft + (point.offset - area.topLeft) * 2),
      );
    }
    expect(strokes().last, same(b));
    expect(se, findsOneWidget, reason: 'its handles stay');
    // a new loop round the same strokes (clear of the handles): the
    // handles wait for 「크기 바꾸기」 again
    await lassoAround(tester, const Rect.fromLTRB(40, 40, 260, 200));
    expect(find.byType(KitLassoBar), findsOneWidget);
    expect(se, findsNothing);
    await runInfinite(tester, AppActionIds.undo);
    expect(strokes(), [a, b]);
    expect(canUndo(tester), isFalse, reason: 'one undo step');
    expect(se, findsNothing, reason: 'undo lets the lasso go');

    await lassoAround(tester, const Rect.fromLTRB(80, 80, 180, 150));
    expect(se, findsNothing, reason: 'a new loop does not bring them back');
    await runInfinite(tester, AppActionIds.bringToFront);
    expect(strokes(), [b, a]);
    await runInfinite(tester, AppActionIds.undo);
    expect(strokes(), [a, b]);
    expect(canUndo(tester), isFalse, reason: 'one undo step');

    await lassoAround(tester, const Rect.fromLTRB(280, 80, 380, 150));
    await runInfinite(tester, AppActionIds.sendToBack);
    expect(strokes(), [b, a]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets("captureInfiniteRegion is the region's size times the pixel "
      'ratio', (tester) async {
    final clipboard = InkClipboard(bridge: ed.FakeBridge());
    addTearDown(clipboard.dispose);
    // a line along y 20 from x 10 to 50, 6 wide
    final line = InfiniteStroke(
      id: 'line',
      tool: InfiniteInkTool.pen,
      color: 0xff1f2329,
      width: 6,
      points: const [InfinitePoint(10, 20), InfinitePoint(50, 20)],
    );
    final key = await openInfinite(
      tester,
      clipboard,
      initial: InfiniteDocument(strokes: [line]),
      viewport: const InfiniteViewport(scale: 3),
    );
    const region = Rect.fromLTWH(0, 0, 60, 40);

    /// The picture's width and height, and the sum of its red, green and
    /// blue at [at] (in the region's units).
    Future<(int, int, int)> capture(double scale, Offset at) async =>
        (await tester.runAsync(() async {
          final png = await key.currentState!.captureInfiniteRegion(
            InfiniteViewport(scale: scale),
            region,
          );
          final codec = await ui.instantiateImageCodec(png);
          final image = (await codec.getNextFrame()).image;
          final ratio = image.width / region.width;
          final data = (await image.toByteData())!;
          final i =
              4 *
              ((at.dy * ratio).floor() * image.width + (at.dx * ratio).floor());
          final rgb =
              data.getUint8(i) + data.getUint8(i + 1) + data.getUint8(i + 2);
          final size = (image.width, image.height, rgb);
          image.dispose();
          codec.dispose();
          return size;
        }))!;

    // three screen pixels a unit at 300 % (device pixel ratio 1)
    final (width, height, ink) = await capture(3, const Offset(30, 20));
    expect((width, height), (180, 120));
    expect(ink, lessThan(200), reason: 'the line is in it');
    final (_, _, paper) = await capture(3, const Offset(30, 34));
    expect(paper, greaterThan(600), reason: 'the paper round it');
    // never under two pixels a unit, nor over four
    final (smallW, smallH, _) = await capture(1, const Offset(30, 20));
    expect((smallW, smallH), (120, 80));
    final (largeW, largeH, _) = await capture(6, const Offset(30, 20));
    expect((largeW, largeH), (240, 160));

    // lasso ⋯ 「화면 캡처」 opens its window over the note
    await lassoAround(tester, const Rect.fromLTRB(15, 40, 170, 80));
    expect(find.byType(KitLassoBar), findsOneWidget);
    await runInfinite(tester, AppActionIds.captureSelection);
    expect(find.byType(KitCaptureWindow), findsOneWidget);
    expect(find.byType(KitLassoBar), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('strokes copied with a photo far away land in the middle of '
      'the view; a clip with no strokes pastes nothing and says so', (
    tester,
  ) async {
    final clipboard = InkClipboard(bridge: ed.FakeBridge());
    addTearDown(clipboard.dispose);
    final ink = editorStroke(const HasSize(Size(1000, 1400)), ToolId.pencil, [
      (20, 20, .5),
      (80, 40, .5),
    ]).toJson();
    const photo = [
      {'id': 0, 'a': 0},
    ];
    final key = await openInfinite(tester, clipboard);
    final centre = key.currentState!.viewport.screenToWorld(
      tester.getSize(surface).center(Offset.zero),
    );

    // the photo 2000 down and to the right: the fragment's rectangle
    // reaches it, the stroke alone comes
    await clipboard.copy(
      InkFragment(
        strokes: [ink],
        images: photo,
        imageBytes: [ed.photoBytes],
        textBoxes: const [],
        bounds: const Rect.fromLTRB(10, 10, 2100, 2100),
      ),
    );
    await runInfinite(tester, AppActionIds.paste);
    final pasted = key.currentState!.document.strokes.single;
    expect(pasted.bounds.center, near(centre));
    expect(find.text(notice), findsOneWidget);
    await tester.pump(KitMotion.undoNoticeShowSolo);
    await tester.pumpAndSettle();

    // photos and boxes alone: nothing comes, and one line says why
    await clipboard.copy(
      InkFragment(
        strokes: const [],
        images: photo,
        imageBytes: [ed.photoBytes],
        textBoxes: const [
          {'id': 'box'},
        ],
        bounds: const Rect.fromLTRB(0, 0, 300, 200),
      ),
    );
    await runInfinite(tester, AppActionIds.paste);
    expect(key.currentState!.document.strokes, [pasted]);
    expect(find.text(cannotPaste), findsOneWidget);
    expect(find.text(notice), findsNothing);
    await runInfinite(tester, AppActionIds.undo);
    expect(key.currentState!.document.strokes, isEmpty);
    expect(canUndo(tester), isFalse, reason: 'it added no undo step');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the same strokes pasted again go (25, -25) further, past '
      'their original too', (tester) async {
    final clipboard = InkClipboard(bridge: ed.FakeBridge());
    addTearDown(clipboard.dispose);
    final ink = editorStroke(const HasSize(Size(1000, 1400)), ToolId.pencil, [
      (20, 20, .5),
      (80, 40, .5),
    ]).toJson();
    final key = await openInfinite(tester, clipboard);
    List<InfiniteStroke> strokes() => key.currentState!.document.strokes;

    await clipboard.copy(
      InkFragment(
        strokes: [ink],
        images: const [],
        imageBytes: const [],
        textBoxes: const [],
        bounds: const Rect.fromLTRB(10, 10, 90, 50),
      ),
    );
    for (var i = 0; i < 3; i++) {
      await runInfinite(tester, AppActionIds.paste);
    }
    final first = strokes()[0].bounds.topLeft;
    expect(strokes()[1].bounds.topLeft, near(first + KitTokens.copyNudge));
    expect(strokes()[2].bounds.topLeft, near(first + KitTokens.copyNudge * 2));

    // the lasso holds the third: copied, its paste starts in the middle
    // again, and steps past it where it is
    await runInfinite(tester, AppActionIds.copySelection);
    for (var i = 0; i < 3; i++) {
      await runInfinite(tester, AppActionIds.paste);
    }
    expect(strokes(), hasLength(6));
    expect(strokes()[3].bounds.topLeft, near(first, 1e-2));
    expect(strokes()[4].bounds.topLeft, near(first + KitTokens.copyNudge, 1e-2));
    expect(
      strokes()[5].bounds.topLeft,
      near(first + KitTokens.copyNudge * 3, 1e-2),
    );
    await tester.pumpWidget(const SizedBox());
  });

  test('editor circles and rectangles come as closed outlines, a dashed '
      'line keeps its dashes, a stroke with no points is left out', () {
    const page = HasSize(Size(1000, 1400));
    final circle = CircleStroke(
      color: const Color(0xff1f2329),
      pressureEnabled: false,
      options: StrokeOptions(size: 3),
      pageIndex: 0,
      page: page,
      toolId: ToolId.shapePen,
      center: const Offset(50, 50),
      radius: 20,
    );
    final rectangle = RectangleStroke(
      color: const Color(0xffd83a1e),
      pressureEnabled: false,
      options: StrokeOptions(size: 2),
      pageIndex: 0,
      page: page,
      toolId: ToolId.shapePen,
      rect: const Rect.fromLTRB(100, 10, 180, 60),
    );
    final dashed = editorStroke(page, ToolId.fountainPen, const [
      (10, 90, .5),
      (60, 95, .5),
    ], style: const StrokeStyle(lineStyle: KitPenDash.dash));
    final empty = editorStroke(page, ToolId.fountainPen, const []);
    final strokes = infiniteStrokesOf(
      InkFragment(
        strokes: [
          circle.toJson(),
          empty.toJson(),
          rectangle.toJson(),
          dashed.toJson(),
        ],
        images: const [],
        imageBytes: const [],
        textBoxes: const [],
        bounds: const Rect.fromLTRB(0, 0, 200, 100),
      ),
      const Offset(500, 500),
    );
    expect(strokes, hasLength(3));
    final [round, box, line] = strokes;
    expect(boxOf(strokes).center, near(const Offset(500, 500)));
    expect([round.color, box.color], [0xff1f2329, 0xffd83a1e]);
    expect([round.width, box.width], [3, 2]);

    // each closed, the circle's points 20 from its middle
    for (final shape in [round, box]) {
      expect(shape.points.first.offset, near(shape.points.last.offset));
    }
    final ring = round.points.skip(1).map((p) => p.offset).toList();
    final middle =
        ring.reduce((a, b) => a + b) / ring.length.toDouble();
    for (final point in ring) {
      expect((point - middle).distance, closeTo(20, 1e-3));
    }
    final corners = Rect.fromPoints(
      box.points.map((p) => p.offset).reduce(
        (a, b) => Offset(a.dx < b.dx ? a.dx : b.dx, a.dy < b.dy ? a.dy : b.dy),
      ),
      box.points.map((p) => p.offset).reduce(
        (a, b) => Offset(a.dx > b.dx ? a.dx : b.dx, a.dy > b.dy ? a.dy : b.dy),
      ),
    );
    expect(corners.size, const Size(80, 50));
    expect(corners.topLeft - middle, near(const Offset(50, -40), 1e-3));
    expect(line.style.lineStyle, KitPenDash.dash);
  });

  testWidgets('a clip it cannot read pastes nothing and says so', (
    tester,
  ) async {
    final clipboard = InkClipboard(bridge: ed.FakeBridge());
    addTearDown(clipboard.dispose);
    final key = await openInfinite(tester, clipboard);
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
    await runInfinite(tester, AppActionIds.paste);
    expect(tester.takeException(), isNull);
    expect(key.currentState!.document.strokes, isEmpty);
    expect(find.text('붙여넣지 못했습니다'), findsOneWidget);
    expect(canUndo(tester), isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets("another app's clip after an editor copy: the infinite note "
      'still pastes the strokes copied in the app, without reading it', (
    tester,
  ) async {
    final bridge = ed.FakeBridge();
    final clipboard = InkClipboard(bridge: bridge);
    addTearDown(clipboard.dispose);
    final editor = await ed.mount(tester, clipboard, 'then-other-app');
    final page = editor.coreInfo.pages.first;
    final stroke = ed.line(
      page,
      const Offset(140, 220),
      const Offset(420, 280),
    );
    await ed.put(tester, editor, strokes: [stroke]);
    await ed.pick(tester, editor, strokes: [stroke]);
    await ed.runAndSettle(tester, AppActionIds.copySelection);
    editor.cancelAutosaveAndMarkSaved();
    // text another app copied later
    bridge.hold(
      time: DateTime.now().add(const Duration(minutes: 1)),
      text: 'from another app',
    );

    final key = await openInfinite(tester, clipboard);
    await runInfinite(tester, AppActionIds.paste);
    final pasted = key.currentState!.document.strokes;
    expect(pasted, hasLength(1));
    expect(pasted.single.tool, InfiniteInkTool.finePen);
    expect(bridge.reads, 0, reason: 'the system clipboard is not read');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('with nothing copied in the app a paste says it could not', (
    tester,
  ) async {
    final bridge = ed.FakeBridge()..hold(time: DateTime.now(), text: 'text');
    final clipboard = InkClipboard(bridge: bridge);
    addTearDown(clipboard.dispose);
    final key = await openInfinite(tester, clipboard);
    await runInfinite(tester, AppActionIds.paste);
    expect(key.currentState!.document.strokes, isEmpty);
    expect(find.text('붙여넣지 못했습니다'), findsOneWidget);
    expect(bridge.reads, 0);
    expect(canUndo(tester), isFalse);
    await tester.pumpWidget(const SizedBox());
  });
}
