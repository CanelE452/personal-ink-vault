import 'dart:ui';

/// The smallest box holding [points] (zero size for one point, [Rect.zero]
/// for none).
Rect inkBounds(List<Offset> points) {
  if (points.isEmpty) return Rect.zero;
  var left = points.first.dx, right = left;
  var top = points.first.dy, bottom = top;
  for (final point in points) {
    if (point.dx < left) left = point.dx;
    if (point.dx > right) right = point.dx;
    if (point.dy < top) top = point.dy;
    if (point.dy > bottom) bottom = point.dy;
  }
  return Rect.fromLTRB(left, top, right, bottom);
}

/// Whether the circle at [centre] of [radius] meets one of the sides of
/// [polygon], read as a closed line (its [bounds] being [inkBounds]). Inside
/// the polygon but away from its sides is not touching: the polygon of a
/// circle or rectangle stroke is the line drawn, not an area.
bool circleTouches(
  Offset centre,
  double radius,
  List<Offset> polygon,
  Rect bounds,
) {
  if (polygon.isEmpty || !holdsPoint(bounds.inflate(radius), centre)) {
    return false;
  }
  final sqrRadius = radius * radius;
  for (var i = 0; i < polygon.length; i++) {
    final a = polygon[i];
    final b = polygon[(i + 1) % polygon.length];
    if (_sqrDistanceToSegment(centre, a, b) <= sqrRadius) return true;
  }
  return false;
}

/// The share of [polygon]'s points inside [lasso], 0 to 1 (NaN for no
/// points): how the lasso judges a stroke.
double fractionInside(Path lasso, List<Offset> polygon) {
  var inside = 0;
  for (final point in polygon) {
    if (lasso.contains(point)) inside++;
  }
  return inside / polygon.length;
}

/// Whether [box] holds [point], its edges included.
bool holdsPoint(Rect box, Offset point) =>
    point.dx >= box.left &&
    point.dx <= box.right &&
    point.dy >= box.top &&
    point.dy <= box.bottom;

/// The squared distance from [point] to the segment from [a] to [b].
double _sqrDistanceToSegment(Offset point, Offset a, Offset b) {
  final d = b - a;
  final length = d.distanceSquared;
  if (length == 0) return (point - a).distanceSquared;
  final t = (((point - a).dx * d.dx + (point - a).dy * d.dy) / length).clamp(
    0.0,
    1.0,
  );
  return (point - (a + d * t)).distanceSquared;
}
