import 'dart:ui';

import 'package:ink_vault_core/ink_vault_core.dart' show newId;
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/components/kit/kit_pen_art.dart';
import 'package:saber/data/editor/page_clipboard.dart' show copyJson;
import 'package:saber/data/ink/ink_fragment.dart';
import 'package:saber/data/ink/pen_kind.dart';
import 'package:saber/data/ink/stroke_style.dart' show defaultAlphaOf;
import 'package:saber/data/vault/infinite_document.dart';
import 'package:saber/pages/workspace/infinite_painters.dart';
import 'package:sbn/has_size.dart';

// The lasso's clipboard between the editor and the infinite note (stage 2
// Task 28): strokes only, each to the pen of the same kind
// ([infiniteToolOf], [penKindOfInfinite]), with its points, width, colour,
// line and nib angle. An opacity goes over as the same share of the pen's
// own: a highlighter at the editor's 100 is one at the infinite note's 77
// (both say none), one at 60 of 100 one at 46 of 77 ([_alphaFor]). The
// editor's shapes (a circle, a rectangle), which the infinite note lacks,
// come as pen strokes round their outline (they keep no line or nib to
// carry); any stroke whose tool is not a pen of the pen window comes as the
// pen (`kindOfStroke`). A stroke with no points is left out.

/// The fragment's strokes as new infinite strokes, the middle of the
/// rectangle round them at [centre] (in the world); its pictures and text
/// boxes are left out, and the fragment's rectangle, which holds them too,
/// is not used. Throws when a stroke cannot be read.
List<InfiniteStroke> infiniteStrokesOf(InkFragment fragment, Offset centre) {
  final strokes = [
    for (final json in fragment.strokes) ?_infiniteStrokeOf(json),
  ];
  if (strokes.isEmpty) return strokes;
  final shift =
      centre -
      strokes
          .map((stroke) => stroke.bounds)
          .reduce((a, b) => a.expandToInclude(b))
          .center;
  return [for (final stroke in strokes) stroke.translated(shift)];
}

/// [strokes] as a fragment the editor pastes, in the units of the
/// rectangle round them: its top left is (0, 0), so a stroke far out in the
/// world keeps its points exact in the format's 32-bit numbers.
InkFragment fragmentOfInfinite(List<InfiniteStroke> strokes) {
  final bounds = strokes
      .map((stroke) => stroke.bounds)
      .reduce((a, b) => a.expandToInclude(b));
  final origin = bounds.topLeft;
  return InkFragment(
    strokes: [for (final stroke in strokes) _editorJsonOf(stroke, origin)],
    images: const [],
    imageBytes: const [],
    textBoxes: const [],
    bounds: bounds.shift(-origin),
  );
}

/// The pen window's pen that wrote [stroke].
KitPenKind penKindOfInfinite(InfiniteStroke stroke) => stroke.tool.penKind;

/// [alpha] (0 to 255; null: the pen's own) of a pen whose own is [from] as
/// the same share of [to]; still null at the pen's own.
int? _alphaFor(int? alpha, {required int from, required int to}) =>
    alpha == null ? null : (alpha * to / from).round().clamp(0, 255);

InfiniteStroke? _infiniteStrokeOf(Map<String, dynamic> json) {
  final stroke = Stroke.fromJson(
    copyJson(json) as Map<String, dynamic>,
    fileVersion: InkFragment.version,
    pageIndex: json['i'] as int? ?? 0,
    page: const HasSize(Size.zero),
  );
  final tool = infiniteToolOf(kindOfStroke(stroke.toolId, stroke.style));
  final line = stroke.centreLine;
  final outline = json['shape'] == null ? null : stroke.highQualityPolygon;
  final points = outline == null
      ? [
          for (final (i, point) in line.points.indexed)
            InfinitePoint(
              point.dx,
              point.dy,
              pressure: (line.pressures?[i] ?? 1).clamp(0.0, 1.0).toDouble(),
            ),
        ]
      : [
          for (final point in [...outline, ...outline.take(1)])
            InfinitePoint(point.dx, point.dy),
        ];
  if (points.isEmpty) return null;
  return InfiniteStroke(
    id: newId(),
    tool: tool,
    color: stroke.color.toARGB32(),
    width: stroke.options.size,
    style: StrokeStyle(
      alpha: _alphaFor(
        stroke.style.alpha,
        from: defaultAlphaOf(stroke.toolId),
        to: tool.defaultAlpha,
      ),
      lineStyle: stroke.style.lineStyle,
      nibAngle: stroke.style.nibAngle,
    ),
    points: points,
  );
}

/// [stroke]'s editor JSON, [origin] taken off its points.
Map<String, dynamic> _editorJsonOf(InfiniteStroke stroke, Offset origin) {
  final tool = stroke.tool;
  return editorStrokeOf(
    tool,
    stroke.style,
    stroke.color,
    stroke.width,
    [
      for (final point in stroke.points)
        InfinitePoint(
          point.x - origin.dx,
          point.y - origin.dy,
          pressure: point.pressure,
        ),
    ],
    complete: true,
    alpha: _alphaFor(
      stroke.style.alpha,
      from: tool.defaultAlpha,
      to: defaultAlphaOf(penKindOfInfinite(stroke).toolId!),
    ),
  ).toJson();
}
