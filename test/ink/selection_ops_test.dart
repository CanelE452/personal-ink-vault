import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:saber/components/canvas/_circle_stroke.dart';
import 'package:saber/components/canvas/_rectangle_stroke.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/ink/selection_ops.dart';

/// The lasso's resize handles (preview 12th draft 1-f 「크기 · 정렬」): one
/// scale for both sides, 30 to 300 percent, the corner across from the one
/// dragged staying where it is.
void main() {
  const start = Rect.fromLTWH(100, 200, 200, 100);

  test('the scale keeps the ratio and stays within 30 to 300 percent', () {
    expect(resizeMin, 0.3);
    expect(resizeMax, 3.0);
    // the bottom right corner 20% further out on both sides
    expect(
      resizeScale(
        start: start,
        corner: Alignment.bottomRight,
        dragTo: const Offset(340, 320),
      ),
      closeTo(1.2, 1e-9),
    );
    // the side that grew most sets the scale of both
    final most = resizeScale(
      start: start,
      corner: Alignment.bottomRight,
      dragTo: const Offset(340, 350),
    );
    expect(most, closeTo(1.5, 1e-9));
    final scaled = scaleRect(start, anchor: start.topLeft, scale: most);
    expect(scaled.width / scaled.height, closeTo(2, 1e-9));
    // the top left corner pulled out (the bottom right stays)
    expect(
      resizeScale(
        start: start,
        corner: Alignment.topLeft,
        dragTo: const Offset(60, 180),
      ),
      closeTo(1.2, 1e-9),
    );
    // the top right corner pushed in (the bottom left stays)
    expect(
      resizeScale(
        start: start,
        corner: Alignment.topRight,
        dragTo: const Offset(200, 250),
      ),
      closeTo(0.5, 1e-9),
    );
    // never past 300 percent, never under 30
    expect(
      resizeScale(
        start: start,
        corner: Alignment.bottomRight,
        dragTo: const Offset(5000, 5000),
      ),
      resizeMax,
    );
    expect(
      resizeScale(
        start: start,
        corner: Alignment.bottomRight,
        dragTo: const Offset(110, 210),
      ),
      resizeMin,
    );
    // past the corner that stays
    expect(
      resizeScale(
        start: start,
        corner: Alignment.bottomLeft,
        dragTo: const Offset(900, 0),
      ),
      resizeMin,
    );
    // a straight line has no height: its width alone
    expect(
      resizeScale(
        start: const Rect.fromLTWH(0, 0, 100, 0),
        corner: Alignment.bottomRight,
        dragTo: const Offset(150, 30),
      ),
      closeTo(1.5, 1e-9),
    );
  });

  test('a circle and a rectangle scale their centre, radius and rect', () {
    final page = EditorPage();
    final circle = CircleStroke(
      color: Colors.red,
      pressureEnabled: false,
      options: StrokeOptions(size: 4),
      pageIndex: 0,
      page: page,
      toolId: .shapePen,
      center: const Offset(200, 260),
      radius: 50,
    );
    final bigger = circle.scaledCopy(2, start.topLeft);
    expect(bigger, isA<CircleStroke>());
    expect(bigger.center, const Offset(300, 320));
    expect(bigger.radius, 100);
    expect(bigger.options.size, 8);
    expect(circle.radius, 50, reason: 'the original stays');

    final rectangle = RectangleStroke(
      color: Colors.black,
      pressureEnabled: false,
      options: StrokeOptions(size: 4),
      pageIndex: 0,
      page: page,
      toolId: .shapePen,
      rect: start,
    );
    final smaller = rectangle.scaledCopy(0.5, start.bottomRight);
    expect(smaller, isA<RectangleStroke>());
    expect(smaller.rect, const Rect.fromLTWH(200, 250, 100, 50));
    expect(smaller.options.size, 2);
    expect(rectangle.rect, start);
  });

  test('scaleRect keeps the anchor corner', () {
    final grown = scaleRect(start, anchor: start.bottomRight, scale: 2);
    expect(grown.bottomRight, start.bottomRight);
    expect(grown.size, const Size(400, 200));
    expect(
      scaleRect(start, anchor: start.topLeft, scale: 0.5),
      const Rect.fromLTWH(100, 200, 100, 50),
    );
    // a thing inside the selection keeps its place in it
    expect(
      scaleRect(
        const Rect.fromLTWH(150, 220, 20, 10),
        anchor: start.topLeft,
        scale: 2,
      ),
      const Rect.fromLTWH(200, 240, 40, 20),
    );
  });

  // 객체 정렬 (preview 12th draft 1-f 「크기 · 정렬」): a moved selection
  // snaps to another thing's left, centre or right (top, middle or bottom)
  // and to the page centre, within the tolerance the caller gives in page
  // units (6 screen pixels), and says where to draw the guides.
  const page = Size(1000, 1400);
  const other = Rect.fromLTWH(100, 100, 200, 100);

  test("snapMove snaps to another object's edge within the tolerance and "
      'returns its guide', () {
    // left 104 is 4 from the other's left; nothing near on the other axis
    final snap = snapMove(
      moving: const Rect.fromLTWH(104, 300, 50, 50),
      others: const [other],
      page: page,
      tolerance: 6,
    );
    expect(snap.delta, const Offset(-4, 0));
    // one vertical line through both, at the other's left
    expect(snap.guides, [(const Offset(100, 100), const Offset(100, 350))]);

    // exactly the tolerance away still snaps
    final reach = snapMove(
      moving: const Rect.fromLTWH(106, 300, 50, 50),
      others: const [other],
      page: page,
      tolerance: 6,
    );
    expect(reach.delta, const Offset(-6, 0));

    // two lines in reach: the closest wins (the left 5 from the other's
    // centre, the right 1 past its right)
    final closest = snapMove(
      moving: const Rect.fromLTWH(195, 300, 106, 50),
      others: const [other],
      page: page,
      tolerance: 6,
    );
    expect(closest.delta, const Offset(-1, 0));
    expect(closest.guides, [(const Offset(300, 100), const Offset(300, 350))]);

    // both axes at once: the other's right 2 left of the moving left, its
    // bottom 3 above the moving top
    final both = snapMove(
      moving: const Rect.fromLTWH(302, 203, 40, 40),
      others: const [Rect.fromLTWH(600, 900, 10, 10), other],
      page: page,
      tolerance: 6,
    );
    expect(both.delta, const Offset(-2, -3));
    expect(both.guides, [
      (const Offset(300, 100), const Offset(300, 240)),
      (const Offset(100, 200), const Offset(340, 200)),
    ]);
  });

  test('snapMove snaps to the page centre', () {
    // the moving centre 3 right of the page's and 5 below it
    final snap = snapMove(
      moving: const Rect.fromLTWH(453, 655, 100, 100),
      others: const [],
      page: page,
      tolerance: 6,
    );
    expect(snap.delta, const Offset(-3, -5));
    expect(snap.guides, [
      (const Offset(500, 0), const Offset(500, 1400)),
      (const Offset(0, 700), const Offset(1000, 700)),
    ]);
  });

  test('snapMove leaves a move beyond the tolerance alone', () {
    final snap = snapMove(
      moving: const Rect.fromLTWH(107, 300, 50, 50),
      others: const [other],
      page: page,
      tolerance: 6,
    );
    expect(snap.delta, Offset.zero);
    expect(snap.guides, isEmpty);
    // a smaller tolerance (zoomed in) lets go sooner
    final zoomed = snapMove(
      moving: const Rect.fromLTWH(104, 300, 50, 50),
      others: const [other],
      page: page,
      tolerance: 3,
    );
    expect(zoomed.delta, Offset.zero);
    expect(zoomed.guides, isEmpty);
  });
}
