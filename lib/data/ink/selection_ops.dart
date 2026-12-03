import 'dart:math' as math;

import 'package:flutter/painting.dart';

/// The smallest and largest scale the lasso's resize handles give (preview
/// 12th draft 1-f: 「크기 손잡이는 … 30~300%」).
const resizeMin = 0.3, resizeMax = 3.0;

/// The scale [start] takes when its [corner] is dragged to [dragTo] and the
/// corner across from it stays: one scale for both sides (the side that grew
/// most, as the preview does), within [resizeMin] and [resizeMax]. A side
/// with no length (a straight line) has no say.
double resizeScale({
  required Rect start,
  required Alignment corner,
  required Offset dragTo,
}) {
  final anchor = Alignment(-corner.x, -corner.y).withinRect(start);
  final reach = dragTo - anchor;
  final scales = [
    if (start.width > 0) reach.dx * corner.x.sign / start.width,
    if (start.height > 0) reach.dy * corner.y.sign / start.height,
  ];
  if (scales.isEmpty) return 1;
  return scales.reduce(math.max).clamp(resizeMin, resizeMax);
}

/// [rect] [scale] times as large, [anchor] staying where it is.
Rect scaleRect(Rect rect, {required Offset anchor, required double scale}) =>
    Rect.fromLTRB(
      anchor.dx + (rect.left - anchor.dx) * scale,
      anchor.dy + (rect.top - anchor.dy) * scale,
      anchor.dx + (rect.right - anchor.dx) * scale,
      anchor.dy + (rect.bottom - anchor.dy) * scale,
    );

/// Where 객체 정렬 shifts a moved selection, and the guide lines to draw
/// (each from one point to the other), in page units.
typedef SnapResult = ({Offset delta, List<(Offset, Offset)> guides});

/// 객체 정렬: the shift that puts [moving] (where the moved selection would
/// be) with its left, centre or right on the nearest left, centre or right
/// of the things in [others] or on the centre of [page], if one is within
/// [tolerance]; the same for top, middle and bottom. Each axis that snaps
/// has a guide: through the selection and the thing it met, or across the
/// page for its centre. Page units only: the caller turns 6 screen pixels
/// into [tolerance].
SnapResult snapMove({
  required Rect moving,
  required List<Rect> others,
  required Size page,
  required double tolerance,
}) {
  final x = _snapAxis(
    [moving.left, moving.center.dx, moving.right],
    others,
    (r) => [r.left, r.center.dx, r.right],
    pageCentre: page.width / 2,
    tolerance: tolerance,
  );
  final y = _snapAxis(
    [moving.top, moving.center.dy, moving.bottom],
    others,
    (r) => [r.top, r.center.dy, r.bottom],
    pageCentre: page.height / 2,
    tolerance: tolerance,
  );
  final delta = Offset(x?.shift ?? 0, y?.shift ?? 0);
  final moved = moving.shift(delta);
  return (
    delta: delta,
    guides: [
      if (x case (:final at, :final other, shift: _))
        if (other == null)
          (Offset(at, 0), Offset(at, page.height))
        else
          (
            Offset(at, math.min(moved.top, other.top)),
            Offset(at, math.max(moved.bottom, other.bottom)),
          ),
      if (y case (:final at, :final other, shift: _))
        if (other == null)
          (Offset(0, at), Offset(page.width, at))
        else
          (
            Offset(math.min(moved.left, other.left), at),
            Offset(math.max(moved.right, other.right), at),
          ),
    ],
  );
}

/// The nearest line within [tolerance] of one of [edges] on one axis: the
/// [linesOf] each of [others], then the page centre (a thing's line wins a
/// tie). Its [other] is null for the page centre.
({double shift, double at, Rect? other})? _snapAxis(
  List<double> edges,
  List<Rect> others,
  List<double> Function(Rect) linesOf, {
  required double pageCentre,
  required double tolerance,
}) {
  ({double shift, double at, Rect? other})? best;
  void consider(double line, Rect? other) {
    for (final edge in edges) {
      final shift = line - edge;
      if (shift.abs() > tolerance) continue;
      if (best != null && shift.abs() >= best!.shift.abs()) continue;
      best = (shift: shift, at: line, other: other);
    }
  }

  for (final other in others) {
    for (final line in linesOf(other)) {
      consider(line, other);
    }
  }
  consider(pageCentre, null);
  return best;
}
