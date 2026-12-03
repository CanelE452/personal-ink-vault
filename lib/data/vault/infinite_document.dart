import 'dart:math' as math;
import 'dart:ui';

import 'package:saber/components/kit/kit_pen_art.dart';
import 'package:saber/data/ink/pen_kind.dart';
import 'package:saber/data/ink/stroke_style.dart';

// the style of an infinite stroke, for code that makes one
export 'package:saber/data/ink/stroke_style.dart' show InkNib, StrokeStyle;

/// The opacity (0 to 255) the infinite note draws its highlighters with when
/// nothing sets it: the 0.3 it has always drawn them with. Its pens are
/// opaque (255).
const infiniteHighlighterAlpha = 77;

/// The infinite note's pens, one for each pen of the pen window, written by
/// name. [pen] (the fine-nib pen) and [highlighter] are the two of version
/// 1; a stroke of any other makes the note version 2. A version 1 note draws
/// its highlighter with round ends, so [highlighter] is the round
/// highlighter, and the flat one is [highlighterChisel] (Task 27 ruling).
enum InfiniteInkTool {
  pen,
  highlighter,
  calligraphy,
  finePen,
  pencil,
  brush,
  highlighterChisel;

  /// The pen window's pen that writes it.
  KitPenKind get penKind => switch (this) {
    pen => KitPenKind.fountain,
    highlighter => KitPenKind.highlighterRound,
    calligraphy => KitPenKind.calligraphy,
    finePen => KitPenKind.finePen,
    pencil => KitPenKind.pencil,
    brush => KitPenKind.brush,
    highlighterChisel => KitPenKind.highlighterChisel,
  };

  /// Whether a version 1 note has it.
  bool get inVersion1 => this == pen || this == highlighter;

  /// Whether a stroke of it with [style] has nothing a version 1 note lacks
  /// (a version 1 pen at its own opacity, solid, with no nib angle): it is
  /// written in a version 1 note and drawn as version 1 drew it.
  bool keepsVersion1(StrokeStyle style) =>
      inVersion1 && !style.needsNewVersion(defaultAlpha);

  bool get isHighlighter => this == highlighter || this == highlighterChisel;

  /// Its opacity when nothing sets it, 0 to 255.
  int get defaultAlpha => isHighlighter ? infiniteHighlighterAlpha : 255;

  /// Its nib: the calligraphy pen's and the flat highlighter's are chisels.
  InkNib get nib => specOf(penKind).nib;
}

/// The infinite note's pen for the pen window's [kind].
InfiniteInkTool infiniteToolOf(KitPenKind kind) =>
    InfiniteInkTool.values.firstWhere((tool) => tool.penKind == kind);

class InfinitePoint {
  final double x;
  final double y;
  final double pressure;
  const new(this.x, this.y, {this.pressure = 1});
  Offset get offset => Offset(x, y);

  Map<String, dynamic> toJson() => {'x': x, 'y': y, 'pressure': pressure};

  factory fromJson(Map<String, dynamic> json) {
    final x = _number(json['x']);
    final y = _number(json['y']);
    final pressure = _number(json['pressure']);
    if (pressure < 0 || pressure > 1)
      throw const FormatException('Invalid ink pressure');
    return InfinitePoint(x, y, pressure: pressure);
  }
}

class InfiniteStroke {
  final String id;
  final InfiniteInkTool tool;
  final int color;
  final double width;
  final List<InfinitePoint> points;

  /// Its opacity, line and nib angle: [StrokeStyle.alpha] is null at the
  /// pen's own opacity ([InfiniteInkTool.defaultAlpha]). The nib is the
  /// pen's ([InfiniteInkTool.nib]), so a nib given here is not kept.
  final StrokeStyle style;
  new({
    required this.id,
    required this.tool,
    required this.color,
    required this.width,
    required List<InfinitePoint> points,
    StrokeStyle style = const StrokeStyle(),
  }) : points = List.unmodifiable(points),
       style = StrokeStyle(
         alpha: style.alpha == tool.defaultAlpha ? null : style.alpha,
         lineStyle: style.lineStyle,
         nibAngle: style.nibAngle,
       ) {
    if (id.isEmpty ||
        color < 0 ||
        color > 0xffffffff ||
        !width.isFinite ||
        width <= 0 ||
        points.isEmpty)
      throw const FormatException('Invalid infinite stroke');
    for (final point in points) {
      if (!point.x.isFinite ||
          !point.y.isFinite ||
          !point.pressure.isFinite ||
          point.pressure < 0 ||
          point.pressure > 1)
        throw const FormatException('Invalid infinite point');
    }
  }

  /// Whether it has a pen, an opacity or a line a version 1 note lacks.
  bool get needsVersion2 => !tool.keepsVersion1(style);

  late final Rect bounds = _calculateBounds();

  Rect _calculateBounds() {
    var left = points.first.x;
    var right = left;
    var top = points.first.y;
    var bottom = top;
    for (final point in points.skip(1)) {
      left = math.min(left, point.x);
      right = math.max(right, point.x);
      top = math.min(top, point.y);
      bottom = math.max(bottom, point.y);
    }
    return Rect.fromLTRB(left, top, right, bottom).inflate(width / 2);
  }

  InfiniteStroke translated(Offset delta) => InfiniteStroke(
    id: id,
    tool: tool,
    color: color,
    width: width,
    style: style,
    points: [
      for (final point in points)
        InfinitePoint(
          point.x + delta.dx,
          point.y + delta.dy,
          pressure: point.pressure,
        ),
    ],
  );

  /// The style's values that differ from the pen's go under the keys of an
  /// editor stroke ([StrokeStyle.fromJson]); a stroke without them is
  /// written as version 1 wrote it.
  Map<String, dynamic> toJson() => {
    'id': id,
    'tool': tool.name,
    'color': color,
    'width': width,
    'op': ?style.alpha,
    if (style.lineStyle != KitPenDash.solid) 'ls': style.lineStyle.name,
    'na': ?style.nibAngle,
    'points': [for (final point in points) point.toJson()],
  };

  factory fromJson(Map<String, dynamic> json) {
    if (json['id'] is! String ||
        json['color'] is! int ||
        json['points'] is! List)
      throw const FormatException('Invalid infinite stroke');
    final tools = InfiniteInkTool.values.where(
      (tool) => tool.name == json['tool'],
    );
    if (tools.isEmpty) throw const FormatException('Unknown infinite ink tool');
    return InfiniteStroke(
      id: json['id'] as String,
      tool: tools.single,
      color: json['color'] as int,
      width: _number(json['width']),
      style: StrokeStyle.fromJson(json),
      points: [
        for (final point in json['points'] as List)
          InfinitePoint.fromJson(_object(point)),
      ],
    );
  }
}

class InfiniteDocument {
  final List<InfiniteStroke> strokes;
  const new empty() : strokes = const [];
  new({required List<InfiniteStroke> strokes})
    : strokes = List.unmodifiable(strokes) {
    if (strokes.map((stroke) => stroke.id).toSet().length != strokes.length)
      throw const FormatException('Duplicate infinite stroke ID');
  }

  /// Version 2 when a stroke has a pen, an opacity or a line that version 1
  /// lacks ([InfiniteStroke.needsVersion2]), else 1 (older apps open only 1).
  int get version => strokes.any((stroke) => stroke.needsVersion2) ? 2 : 1;

  factory fromJson(Map<String, dynamic> json) {
    final version = json['version'];
    if ((version != 1 && version != 2) || json['strokes'] is! List)
      throw const FormatException('Unsupported infinite document');
    return InfiniteDocument(
      strokes: [
        for (final stroke in json['strokes'] as List)
          InfiniteStroke.fromJson(_object(stroke)),
      ],
    );
  }
  Map<String, dynamic> toJson() => {
    'version': version,
    'strokes': [for (final stroke in strokes) stroke.toJson()],
  };
  Iterable<InfiniteStroke> visibleStrokes(Rect viewport) =>
      strokes.where((stroke) => stroke.bounds.overlaps(viewport));
}

class InfiniteViewport {
  final Offset offset;
  final double scale;
  const new({this.offset = Offset.zero, this.scale = 1}) : assert(scale > 0);
  factory fromJson(Map<String, dynamic> json) {
    final scale = _number(json['scale']);
    if (scale < .05 || scale > 16)
      throw const FormatException('Invalid view scale');
    return InfiniteViewport(
      offset: Offset(_number(json['x']), _number(json['y'])),
      scale: scale,
    );
  }
  Map<String, double> toJson() => {
    'x': offset.dx,
    'y': offset.dy,
    'scale': scale,
  };
  Offset screenToWorld(Offset point) => (point - offset) / scale;
  Offset worldToScreen(Offset point) => point * scale + offset;
  InfiniteViewport pan(Offset delta) =>
      InfiniteViewport(offset: offset + delta, scale: scale);
  InfiniteViewport zoomAt(Offset focal, double factor) {
    if (!factor.isFinite || factor <= 0)
      throw const FormatException('Invalid zoom factor');
    final nextScale = (scale * factor).clamp(.05, 16.0).toDouble();
    return InfiniteViewport(
      offset: focal - screenToWorld(focal) * nextScale,
      scale: nextScale,
    );
  }
}

double _number(Object? value) {
  if (value is! num || !value.isFinite)
    throw const FormatException('Expected finite ink number');
  return value.toDouble();
}

Map<String, dynamic> _object(Object? value) {
  if (value is! Map<String, dynamic>)
    throw const FormatException('Expected ink object');
  return value;
}
