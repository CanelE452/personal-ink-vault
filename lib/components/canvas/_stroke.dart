import 'dart:math';

import 'package:collection/collection.dart';
import 'package:fixnum/fixnum.dart';
import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:one_dollar_unistroke_recognizer/one_dollar_unistroke_recognizer.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:saber/components/canvas/_circle_stroke.dart';
import 'package:saber/components/canvas/_rectangle_stroke.dart';
import 'package:saber/components/canvas/stroke_stabiliser.dart';
import 'package:saber/components/kit/kit_pen_art.dart';
import 'package:saber/data/extensions/list_extensions.dart';
import 'package:saber/data/extensions/point_extensions.dart';
import 'package:saber/data/ink/partial_erase.dart';
import 'package:saber/data/ink/stroke_outline.dart';
import 'package:saber/data/ink/stroke_style.dart';
import 'package:sbn/has_size.dart';
import 'package:sbn/tool_id.dart';

class Stroke {
  static final log = Logger('Stroke');

  @visibleForTesting
  @protected
  final List<PointVector> points = [];

  bool get isEmpty => points.isEmpty;
  int get length => points.length;

  int pageIndex;
  HasSize page;
  final ToolId toolId;

  static const defaultColor = Colors.black;
  static const defaultPressureEnabled = true;

  Color color;
  bool pressureEnabled;
  final StrokeOptions options;

  /// Opacity, line style and nib of this stroke. The default is what every
  /// stroke of an older note looks like.
  StrokeStyle style;

  /// Whether a note holding this stroke must be written as version 21: a pen
  /// engine tool, or a style value an older app would drop.
  bool get needsV21 =>
      toolId == .calligraphyPen ||
      toolId == .brush ||
      style.needsV21(tool: toolId);

  /// The opacity 0 to 255 this stroke is drawn with.
  int get alpha => style.alpha ?? defaultAlphaOf(toolId);

  /// Whether the pen is a flat chisel: the calligraphy pen, or a stroke whose
  /// style says so (the flat highlighter).
  bool get usesChisel => toolId == .calligraphyPen || style.nib == .chisel;

  /// Whether the line is cut into dashes or dots.
  bool get isDashed =>
      style.lineStyle == KitPenDash.dash || style.lineStyle == KitPenDash.dot;

  /// The angle of the chisel in degrees (0 is right, 90 is up).
  ///
  /// The flat highlighter's nib (60) is steeper than the calligraphy pen's
  /// (45), so a line written left to right is nearly as thick as the nib is
  /// long.
  double get nibAngle =>
      style.nibAngle ?? (toolId == .highlighter ? 60.0 : 45.0);

  /// A chisel stroke is never thinner than this fraction of its width, nor
  /// than one pixel.
  double get chiselMinThickness => max(1.0, options.size * 0.2);

  /// The centre line of a chisel stroke, to be stroked at
  /// [chiselMinThickness] under the filled outline: a nib that lies exactly
  /// along the travel makes a zero-area outline, and this keeps the line.
  /// Null for any other stroke.
  Path? get chiselSpine {
    if (!usesChisel || points.isEmpty) return null;
    return _chiselSpine ??= Path()..addPolygon(points.toList(), false);
  }

  Path? _chiselSpine;

  /// The outline of a stroke that is not drawn as one filled perfect_freehand
  /// polygon: chisel or dashed. Null for every other stroke.
  InkOutline? _outlineOf(StrokeQuality quality) {
    if (!usesChisel && !isDashed) return null;
    return switch (quality) {
      .low => _lowOutline ??= _buildOutline(quality),
      .high => _highOutline ??= _buildOutline(quality),
    };
  }

  InkOutline? _lowOutline, _highOutline;

  InkOutline _buildOutline(StrokeQuality quality) {
    final used = skipPoints(points, quality.N);
    final centre = <Offset>[for (final p in used) p];
    if (usesChisel) {
      // pressure is 0.4 (light) to 1 (full) of the nib length
      final pressure = pressureEnabled
          ? [for (final p in used) 0.4 + 0.6 * (p.pressure ?? 1.0)]
          : null;
      return chiselOutline(
        centre,
        width: options.size,
        angleDegrees: nibAngle,
        minThickness: chiselMinThickness,
        pressure: pressure,
      );
    }
    return dashedOutline(
      centre,
      width: options.size,
      style: style.lineStyle,
    );
  }

  List<Offset>? _lowQualityPolygon, _highQualityPolygon;
  List<Offset> get lowQualityPolygon =>
      _lowQualityPolygon ??=
          _outlineOf(.low)?.hitPolygon ?? getPolygon(quality: .low);
  List<Offset> get highQualityPolygon =>
      _highQualityPolygon ??=
          _outlineOf(.high)?.hitPolygon ?? getPolygon(quality: .high);

  Path? _lowQualityPath, _highQualityPath;
  Path get lowQualityPath =>
      _lowQualityPath ??= (isDashed && !usesChisel)
          // the dashes are pieces of the centre line; selecting and bounds
          // need the whole stroke, so this path is the solid hit outline
          ? (Path()..addPolygon(lowQualityPolygon, true))
          : _outlineOf(.low)?.path ??
                getPath(lowQualityPolygon, smooth: false);
  Path get highQualityPath =>
      _highQualityPath ??=
          _outlineOf(.high)?.path ?? getPath(highQualityPolygon);

  void shift(Offset offset) {
    if (offset == .zero) return;

    points.shift(offset);
    if (usesChisel || isDashed) {
      // built from the points, so build again from the moved points
      markPolygonNeedsUpdating();
      return;
    }
    _lowQualityPolygon?.shift(offset);
    _highQualityPolygon?.shift(offset);
    _lowQualityPath = _lowQualityPath?.shift(offset);
    _highQualityPath = _highQualityPath?.shift(offset);
  }

  void markPolygonNeedsUpdating() {
    _lowQualityPolygon = null;
    _highQualityPolygon = null;
    _lowQualityPath = null;
    _highQualityPath = null;
    _lowOutline = null;
    _highOutline = null;
    _chiselSpine = null;
  }

  new({
    required this.color,
    required this.pressureEnabled,
    required this.options,
    required this.pageIndex,
    required this.page,
    required this.toolId,
    this.style = const StrokeStyle(),
  });

  factory fromJson(
    Map<String, dynamic> json, {
    required int fileVersion,
    required int pageIndex,
    required HasSize page,
  }) {
    assert(json['i'] == pageIndex || json['i'] == null);
    switch (json['shape'] as String?) {
      case null:
        break;
      case 'circle':
        return CircleStroke.fromJson(
          json,
          fileVersion: fileVersion,
          pageIndex: pageIndex,
          page: page,
        );
      case 'rect':
        return RectangleStroke.fromJson(
          json,
          fileVersion: fileVersion,
          pageIndex: pageIndex,
          page: page,
        );
      default:
        log.severe('Unknown shape: ${json['shape']}');
    }

    final ToolId toolId = .parsePenType(json['ty'], fallback: .fountainPen);

    final options = StrokeOptions.fromJson(json);
    final pressureEnabled = json['pe'] ?? defaultPressureEnabled;
    if (toolId == .shapePen) {
      // Set smoothing and streamline to 0 for ShapePen
      // to mitigate https://github.com/saber-notes/saber/issues/1587
      options.smoothing = 0;
      options.streamline = 0;
    }

    final Color color;
    switch (json['c']) {
      case (final int value):
        color = Color(value);
      case (final Int64 value):
        color = Color(value.toInt());
      case null:
        color = defaultColor;
      default:
        throw Exception(
          'Invalid color value: (${json['c'].runtimeType}) ${json['c']}',
        );
    }

    final offset = Offset(json['ox'] ?? 0, json['oy'] ?? 0);
    final pointsJson = json['p'] as List<dynamic>;
    final Iterable<PointVector> points;
    if (fileVersion >= 13) {
      points = pointsJson.map(
        (point) => PointExtensions.fromBsonBinary(json: point, offset: offset),
      );
    } else {
      points = pointsJson.map(
        // ignore: deprecated_member_use_from_same_package
        (point) => PointExtensions.fromJson(
          json: Map<String, dynamic>.from(point),
          offset: offset,
        ),
      );
    }

    return Stroke(
      color: color,
      pressureEnabled: pressureEnabled,
      options: options,
      pageIndex: pageIndex,
      page: page,
      toolId: toolId,
      style: StrokeStyle.fromJson(json),
    )..points.addAll(points);
  }
  Map<String, dynamic> toJson() {
    // these json keys should not be the same as the ones in [StrokeOptions.toJson]
    final json = <String, dynamic>{
      'shape': null,
      'p': points
          .where((point) => point.isFinite)
          .map((PointVector point) => point.toBsonBinary())
          .toList(),
      'i': pageIndex,
      'ty': toolId.id,
      'pe': pressureEnabled,
      'c': color.toARGB32(),
    }..addAll(options.toJson());
    style.writeTo(json, tool: toolId);
    return json;
  }

  void addPoint(Offset point, [double? pressure]) {
    if (!pressureEnabled) {
      pressure = null;
    } else if (pressure != null) {
      options.simulatePressure = false;
    }

    final vector = PointVector(point.dx, point.dy, pressure);
    if (_stabiliser case final stabiliser?) {
      stabiliser.add(vector, points);
    } else {
      points.add(vector);
    }
    markPolygonNeedsUpdating();
  }

  StrokeStabiliser? _stabiliser;

  /// Smooths the points added from now on along the stroke, over [sigma]
  /// page units (see [StrokeStabiliser]). Zero adds points as they come.
  void stabilise(double sigma) {
    _stabiliser = sigma > 0 ? StrokeStabiliser(sigma) : null;
  }

  void addPoints(List<Offset> points) {
    for (final point in points) {
      addPoint(point);
    }
  }

  void popFirstPoint() {
    points.removeAt(0);
    markPolygonNeedsUpdating();
  }

  /// Points that are closer than this
  /// threshold multiplied by the stroke's size
  /// will be counted as duplicates.
  static const _optimisePointsThreshold = 0.1;

  /// Removes points that are too close together. See [_optimisePointsThreshold].
  ///
  /// This function is idempotent, so running it multiple times
  /// will not change the result.
  ///
  /// This function does not change [_polygonNeedsUpdating].
  void optimisePoints({double thresholdMultiplier = _optimisePointsThreshold}) {
    if (points.length <= 3) return;

    final minDistance = options.size * thresholdMultiplier;

    // Remove points with null pressure because they were duplicates
    points.removeWhere((point) => point.pressure == null);

    for (int i = 1; i < points.length - 1; i++) {
      final point = points[i];
      final prev = points[i - 1];
      final next = points[i + 1];

      if (prev.distanceSquaredTo(point) < minDistance * minDistance &&
          point.distanceSquaredTo(next) < minDistance * minDistance) {
        points.removeAt(i);
        i--;
      }
    }
  }

  @protected
  List<Offset> getPolygon({required StrokeQuality quality}) {
    if (!pressureEnabled) {
      options.simulatePressure = false;
    }
    final rememberSimulatedPressure =
        quality == .high && options.simulatePressure && options.isComplete;

    var drawn = switch (quality) {
      .low => options.copyWith(
        simulatePressure: false,
        smoothing: 0,
        streamline: 0,
      ),
      .high => options,
    };
    if (toolId == .brush) {
      // Intended for the low quality polygon too: it is the brush's own
      // shape, so selecting and erasing match what is drawn. With pressure
      // off, simulatePressure is already false, so there is no speed taper.
      drawn = brushOptions(drawn, hasPressure: !options.simulatePressure);
    }
    if (style.lineStyle == KitPenDash.thin) {
      drawn = drawn.copyWith(size: drawn.size * 0.5);
    }

    final polygon = getStroke(
      skipPoints(points, quality.N),
      options: drawn,
      rememberSimulatedPressure: rememberSimulatedPressure,
    );

    if (rememberSimulatedPressure) {
      // Ensure we don't simulate pressure again
      options.simulatePressure = false;
      // Remove points that are too close together
      optimisePoints();
    }

    return polygon;
  }

  /// Returns a [Path] that represents the stroke.
  ///
  /// If [smooth] is true, and the stroke is complete,
  /// the path will be a smooth curve between the points in [polygon].
  ///
  /// Otherwise, the path will use straight lines between each point
  /// in [polygon] for performance.
  @protected
  Path getPath(List<Offset> polygon, {bool smooth = true}) {
    if (smooth && options.isComplete) {
      return smoothPathFromPolygon(polygon);
    }

    return Path()..addPolygon(polygon, true);
  }

  /// Returns a list with every Nth point in [points].
  static List<PointVector> skipPoints(List<PointVector> points, int N) {
    // Nothing is being skipped, just return [points].
    if (N <= 1) return points;

    // If we have too few points, skip less points
    final divided = points.length / N;
    const minDivided = 8;
    if (divided < minDivided) {
      N = (N * divided / minDivided).floor();
      if (N <= 1) return points;
    }

    return [
      for (int i = 0; i < points.length - 1; i += N) points[i],
      points.last,
    ];
  }

  static Path smoothPathFromPolygon(List<Offset> polygon) {
    final path = Path();
    path.moveTo(polygon.first.dx, polygon.first.dy);
    for (int i = 1; i < polygon.length - 1; i++) {
      final p1 = polygon[i];
      final p2 = polygon[i + 1];
      final mid = (p1 + p2) / 2;
      path.quadraticBezierTo(p1.dx, p1.dy, mid.dx, mid.dy);
    }
    return path..close();
  }

  String toSvgPath() {
    String toSvgPoint(Offset point) {
      return '${point.dx} '
          '${page.size.height - point.dy}';
    }

    // Remove NaN points, and convert to SVG coordinates
    final svgPoints = highQualityPolygon
        .where((offset) => offset.isFinite)
        .map(toSvgPoint);

    return svgPoints.isNotEmpty ? 'M${svgPoints.join('L')}' : '';
  }

  double get maxY {
    return points.isEmpty ? 0 : points.map((point) => point.y).reduce(max);
  }

  RecognizedUnistroke? detectShape() {
    if (points.length < 3) return null;
    return recognizeUnistroke(points);
  }

  /// Uses the one_dollar_unistroke_recognizer package
  /// only to recognize straight lines.
  ///
  /// In addition, the line must be sufficiently long
  /// relative to [options.size].
  bool isStraightLine([int minLength = 5]) {
    if (points.length < 3) return false;

    final recognized = recognizeUnistroke(
      points,
      overrideReferenceUnistrokes: default$1Unistrokes
          .where((unistroke) => unistroke.name == DefaultUnistrokeNames.line)
          .toList(),
    );
    if (recognized == null) return false;
    assert(recognized.name == DefaultUnistrokeNames.line);
    if (recognized.score < 0.7) return false;

    final sqrLength = points.first.distanceSquaredTo(points.last);
    final sqrMinLength = minLength * minLength * options.size * options.size;
    return sqrLength >= sqrMinLength;
  }

  /// Replaces the points in this stroke with a straight line.
  ///
  /// If the resulting line is close to horizontal or vertical,
  /// it will be snapped to be exactly horizontal or vertical.
  void convertToLine() {
    assert(points.length >= 2);

    // Use the average pressure
    final pressure = points.map((point) => point.pressure ?? 0.5).average;
    var firstPoint = PointVector.fromOffset(
      offset: points.first,
      pressure: pressure,
    );
    var lastPoint = PointVector.fromOffset(
      offset: points.last,
      pressure: pressure,
    );

    // Snap to the horizontal or vertical axis
    (firstPoint, lastPoint) = snapLine(firstPoint, lastPoint);

    points.clear();
    points.add(firstPoint);
    points.add(lastPoint);
    points.add(lastPoint);
    options.isComplete = true;
    // New end options: the stroke shares its pen's (and so the pen's other
    // strokes'), which keep their taper.
    options.start = options.start.copyWith(
      taperEnabled: false,
      customTaper: null,
    );
    options.end = options.end.copyWith(taperEnabled: false, customTaper: null);
  }

  /// Keeps only the first and the latest point while the stroke is drawn,
  /// for a tool that always draws straight lines. The points have the same
  /// shape as [convertToLine] makes, but the stroke is not marked complete.
  ///
  /// With [axisLock] the line is always horizontal or vertical, whichever is
  /// closer to the pen's direction.
  void straightenWhileDrawing({bool axisLock = false}) {
    if (points.length < 2) return;
    var (firstPoint, lastPoint) = snapLine(points.first, points.last);
    if (axisLock) {
      final dx = (lastPoint.dx - firstPoint.dx).abs();
      final dy = (lastPoint.dy - firstPoint.dy).abs();
      lastPoint = dx >= dy
          ? PointVector(lastPoint.dx, firstPoint.dy, lastPoint.pressure)
          : PointVector(firstPoint.dx, lastPoint.dy, lastPoint.pressure);
    }
    points
      ..clear()
      ..add(firstPoint)
      ..add(lastPoint)
      ..add(lastPoint);
    // Smoothing pulls an unfinished stroke's end back toward its start
    // (perfect_freehand's streamline), so the line would trail the pen.
    options.streamline = 0;
    markPolygonNeedsUpdating();
  }

  /// Snaps a line to either horizontal or vertical
  /// if the angle is close enough.
  static (PointVector firstPoint, PointVector lastPoint) snapLine(
    PointVector firstPoint,
    PointVector lastPoint,
  ) {
    final dx = (lastPoint.dx - firstPoint.dx).abs();
    final dy = (lastPoint.dy - firstPoint.dy).abs();
    final angle = atan2(dy, dx);

    const snapAngle = 5 * pi / 180; // 5 degrees
    if (angle < snapAngle) {
      // snap to horizontal
      return (
        firstPoint,
        PointVector(lastPoint.dx, firstPoint.dy, lastPoint.pressure),
      );
    } else if (angle > pi / 2 - snapAngle) {
      // snap to vertical
      return (
        firstPoint,
        PointVector(firstPoint.dx, lastPoint.dy, lastPoint.pressure),
      );
    } else {
      return (firstPoint, lastPoint);
    }
  }

  Stroke copy() => Stroke(
    color: color,
    pressureEnabled: pressureEnabled,
    options: options.copyWith(),
    pageIndex: pageIndex,
    page: page,
    toolId: toolId,
    style: style,
  )..points.addAll(points);

  /// A copy [scale] times as large about [anchor] (the lasso's resize
  /// handles): its points and its width scale alike.
  Stroke scaledCopy(double scale, Offset anchor) => Stroke(
    color: color,
    pressureEnabled: pressureEnabled,
    options: options.copyWith(size: options.size * scale),
    pageIndex: pageIndex,
    page: page,
    toolId: toolId,
    style: style,
  )..points.addAll([
    for (final point in points)
      PointVector(
        anchor.dx + (point.dx - anchor.dx) * scale,
        anchor.dy + (point.dy - anchor.dy) * scale,
        point.pressure,
      ),
  ]);

  /// The centre points, not to be changed: the partial eraser's bounds.
  List<Offset> get centrePoints => points;

  /// The points as a read-only copy: what 'write as text' reads.
  List<Offset> get pointsForReading => List.unmodifiable(points);

  /// The centre line the partial eraser cuts ([cutByEraser]): the points and
  /// their pressures, null when a point has none. [highQualityPolygon] is
  /// read first, so a finished stroke's simulated pressure is in its points.
  ({List<Offset> points, List<double>? pressures}) get centreLine {
    highQualityPolygon;
    final pressures = <double>[];
    for (final point in points) {
      final pressure = point.pressure;
      if (pressure == null) return (points: points, pressures: null);
      pressures.add(pressure);
    }
    return (points: points, pressures: pressures);
  }

  /// A stroke like this one (colour, tool, style, settings, page) along each
  /// of [pieces]. A cut end is not tapered; an end this stroke had keeps its
  /// options. A cut end gets new options: this stroke's are shared with its
  /// pen and the pen's other strokes, and are never changed here.
  List<Stroke> piecesOf(List<InkPiece> pieces) => [
    for (final piece in pieces)
      Stroke(
        color: color,
        pressureEnabled: pressureEnabled,
        options: options.copyWith(
          start: piece.cutStart
              ? options.start.copyWith(taperEnabled: false, customTaper: null)
              : options.start,
          end: piece.cutEnd
              ? options.end.copyWith(taperEnabled: false, customTaper: null)
              : options.end,
        ),
        pageIndex: pageIndex,
        page: page,
        toolId: toolId,
        style: style,
      )..points.addAll([
        for (final (i, point) in piece.points.indexed)
          PointVector(point.dx, point.dy, piece.pressures?[i]),
      ]),
  ];
}

enum StrokeQuality(
  /// We use every Nth point for this quality level.
  final int N,
) {
  low(4),
  high(1),
}
