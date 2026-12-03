import 'dart:math' as math;
import 'dart:ui';

/// A piece of a stroke's centre line left by the partial eraser: its points,
/// their pressures (null when the stroke had none) and whether each end is
/// where the eraser cut (else it is an end the stroke had).
typedef InkPiece = ({
  List<Offset> points,
  List<double>? pressures,
  bool cutStart,
  bool cutEnd,
});

/// Cuts out of the centre line [points] what the eraser at [centre] of
/// [radius] covers, for a line [halfWidth] thick on each side: each segment
/// between two neighbouring points is cut where it meets the circle of
/// `radius + halfWidth`, so the line is cut even where its points are
/// further apart than the eraser. A new point is put at each cut, its
/// pressure taken along the segment.
///
/// Null when the eraser does not touch the line; empty when nothing is
/// left. A piece has two points or more. A single point is left (null) or
/// gone (empty) whole.
List<InkPiece>? cutByEraser({
  required List<Offset> points,
  List<double>? pressures,
  required double halfWidth,
  required Offset centre,
  required double radius,
}) {
  if (points.isEmpty) return null;
  final reach = radius + halfWidth;
  final sqrReach = reach * reach;
  bool inside(Offset point) => (point - centre).distanceSquared < sqrReach;
  if (points.length == 1) return inside(points.first) ? const [] : null;

  final pieces = <InkPiece>[];
  var touched = false;
  List<Offset>? piece;
  List<double>? piecePressures;
  var cutStart = false;

  void begin(Offset point, double? pressure, {required bool cut}) {
    piece = [point];
    piecePressures = pressures == null ? null : [pressure!];
    cutStart = cut;
  }

  void add(Offset point, double? pressure) {
    piece!.add(point);
    piecePressures?.add(pressure!);
  }

  void finish({required bool cut}) {
    final points = piece;
    if (points != null && points.length >= 2) {
      pieces.add((
        points: points,
        pressures: piecePressures,
        cutStart: cutStart,
        cutEnd: cut,
      ));
    }
    piece = null;
    piecePressures = null;
  }

  if (inside(points.first)) {
    touched = true;
  } else {
    begin(points.first, pressures?.first, cut: false);
  }
  for (var i = 0; i + 1 < points.length; i++) {
    final a = points[i], b = points[i + 1];
    final pa = pressures?[i], pb = pressures?[i + 1];
    Offset at(double t) => Offset.lerp(a, b, t)!;
    double? pressureAt(double t) => pa == null ? null : pa + (pb! - pa) * t;

    final span = _coveredSpan(a, b, centre, sqrReach);
    if (span == null) {
      // [a] lay on the circle's edge, so no piece was going on
      if (piece == null) begin(a, pa, cut: true);
      add(b, pb);
      continue;
    }
    touched = true;
    final (from, to) = span;
    if (from > 0) {
      if (piece == null) begin(a, pa, cut: true);
      add(at(from), pressureAt(from));
    }
    finish(cut: true);
    if (to < 1) {
      begin(at(to), pressureAt(to), cut: true);
      add(b, pb);
    }
  }
  finish(cut: false);
  return touched ? pieces : null;
}

/// The part (from, to) of the segment [a] to [b], as fractions 0 to 1 of
/// it, inside the circle at [centre] whose radius squared is [sqrReach];
/// null when no part is.
(double, double)? _coveredSpan(
  Offset a,
  Offset b,
  Offset centre,
  double sqrReach,
) {
  final d = b - a;
  final fromCentre = a - centre;
  final c = fromCentre.distanceSquared - sqrReach;
  final lengthSquared = d.distanceSquared;
  if (lengthSquared == 0) return c < 0 ? (0, 1) : null;
  // |a + t d - centre|^2 = reach^2
  final halfB = d.dx * fromCentre.dx + d.dy * fromCentre.dy;
  final discriminant = halfB * halfB - lengthSquared * c;
  if (discriminant <= 0) return null;
  final root = math.sqrt(discriminant);
  final from = math.max((-halfB - root) / lengthSquared, 0.0);
  final to = math.min((-halfB + root) / lengthSquared, 1.0);
  return from < to ? (from, to) : null;
}
