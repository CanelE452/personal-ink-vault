import 'dart:ui' as ui show FragmentShader;

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';
import 'package:perfect_freehand/perfect_freehand.dart' show StrokeOptions;
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/components/canvas/pencil_shader.dart';
import 'package:saber/components/canvas/stroke_ink.dart';
import 'package:saber/components/kit/kit_tokens.dart';
import 'package:saber/data/tools/pen.dart';
import 'package:saber/data/vault/infinite_document.dart';
import 'package:sbn/has_size.dart';
import 'package:sbn/tool_id.dart';

/// How the infinite note draws a stroke: one a version 1 note can hold
/// ([InfiniteInkTool.keepsVersion1]) as line segments as before, so a
/// version 1 note keeps its picture; any other with the shape the editor's
/// pens give it (the chisel and dashed outlines of Task 10, perfect_freehand
/// for the rest), drawn by the editor's StrokeInk at its opacity, the pencil
/// with the pencil shader. Its canvas keeps one and disposes of it.
class InfiniteInk {
  /// The editor's stroke for each finished infinite stroke drawn with a
  /// shape, made once (an infinite stroke does not change).
  final _shapes = Expando<Stroke>();
  ui.FragmentShader? _pencil;

  /// Draws [stroke] seen through [viewport], moved by [delta] in the world.
  void paintStroke(
    Canvas canvas,
    InfiniteViewport viewport,
    InfiniteStroke stroke,
    Offset delta,
  ) {
    if (stroke.tool.keepsVersion1(stroke.style)) {
      _paintLines(
        canvas,
        viewport,
        stroke.points,
        stroke.color,
        stroke.width,
        stroke.tool,
        delta,
      );
      return;
    }
    final shape = _shapes[stroke] ??= editorStrokeOf(
      stroke.tool,
      stroke.style,
      stroke.color,
      stroke.width,
      stroke.points,
      complete: true,
      alpha: stroke.style.alpha ?? stroke.tool.defaultAlpha,
    );
    _paintShape(canvas, viewport, shape, delta);
  }

  /// Draws the stroke being drawn: [points] of [tool] with [style].
  void paintDrawing(
    Canvas canvas,
    InfiniteViewport viewport, {
    required InfiniteInkTool tool,
    required StrokeStyle style,
    required int color,
    required double width,
    required List<InfinitePoint> points,
  }) {
    if (tool.keepsVersion1(style)) {
      _paintLines(canvas, viewport, points, color, width, tool, Offset.zero);
      return;
    }
    final shape = editorStrokeOf(
      tool,
      style,
      color,
      width,
      points,
      complete: false,
      alpha: style.alpha ?? tool.defaultAlpha,
    );
    _paintShape(canvas, viewport, shape, Offset.zero);
  }

  void dispose() => _pencil?.dispose();

  /// [shape] (in the world) on [canvas] seen through [viewport], moved by
  /// [delta], as the editor's StrokeInk draws a stroke: in a layer at its
  /// opacity when it has one, the pencil's paint as the editor's.
  void _paintShape(
    Canvas canvas,
    InfiniteViewport viewport,
    Stroke shape,
    Offset delta,
  ) {
    canvas.save();
    canvas.translate(viewport.offset.dx, viewport.offset.dy);
    canvas.scale(viewport.scale);
    canvas.translate(delta.dx, delta.dy);
    final path = shape.highQualityPath;
    final faded = StrokeInk.fade(canvas, shape, path);
    final color = shape.color.withValues(alpha: 1);
    final paint = Paint()..color = color;
    if (shape.toolId == ToolId.pencil) {
      StrokeInk.setPencil(
        paint,
        color,
        size: shape.options.size,
        scale: viewport.scale,
        shader: () => _pencil ??= PencilShader.create(),
        background: Colors.white,
      );
    }
    StrokeInk.paintInk(canvas, shape, path, paint);
    if (faded) canvas.restore();
    canvas.restore();
  }
}

/// The editor's stroke of the pen that writes [tool], through [points] (in
/// the world): its options and pressure, the pen's nib, [style]'s line and
/// nib angle and the opacity [alpha] (0 to 255; null: the editor pen's own).
/// The infinite note draws with it ([InfiniteInk]) and its clipboard gives
/// it to the editor.
Stroke editorStrokeOf(
  InfiniteInkTool tool,
  StrokeStyle style,
  int color,
  double width,
  List<InfinitePoint> points, {
  required bool complete,
  required int? alpha,
}) {
  final options = tool == InfiniteInkTool.pencil
      ? Pen.pencilOptions.copyWith(size: width, isComplete: complete)
      : StrokeOptions(size: width, isComplete: complete);
  final stroke = Stroke(
    color: Color(color),
    // the editor's fine pen and highlighters have none
    pressureEnabled: !tool.isHighlighter && tool != InfiniteInkTool.finePen,
    options: options,
    pageIndex: 0,
    page: const HasSize(Size.zero),
    toolId: tool.penKind.toolId!,
    style: StrokeStyle(
      alpha: alpha,
      lineStyle: style.lineStyle,
      nib: tool.nib,
      nibAngle: style.nibAngle,
    ),
  );
  for (final point in points) {
    stroke.addPoint(point.offset, point.pressure);
  }
  return stroke;
}

/// The paper and the finished strokes (a lassoed group shifted while it is
/// dragged, erased ones left out while the eraser goes): what changes only
/// with the document and the view. Its layer is painted again only then.
class InfiniteStrokesPainter extends CustomPainter {
  final InfiniteDocument document;
  final InfiniteViewport viewport;
  final Set<String> erased;
  final Set<String> selected;
  final Offset selectionDelta;

  /// While a resize handle is dragged: the lassoed group [selectionScale]
  /// times as large about [scaleAnchor] (in the world), its widths too.
  final double selectionScale;
  final Offset scaleAnchor;
  final InfiniteInk ink;
  const new({
    required this.document,
    required this.viewport,
    required this.erased,
    required this.selected,
    required this.selectionDelta,
    required this.ink,
    this.selectionScale = 1,
    this.scaleAnchor = Offset.zero,
  });

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawColor(KitTokens.infinitePaper, BlendMode.src);
    var spacing = KitTokens.infiniteDotSpacing * viewport.scale;
    while (spacing < KitTokens.infiniteDotMinSpacing) {
      spacing *= 2;
    }
    final dots = Paint()..color = KitTokens.infiniteDot;
    for (var x = viewport.offset.dx % spacing; x < size.width; x += spacing) {
      for (
        var y = viewport.offset.dy % spacing;
        y < size.height;
        y += spacing
      ) {
        canvas.drawCircle(Offset(x, y), KitTokens.infiniteDotRadius, dots);
      }
    }
    final worldBounds = Rect.fromPoints(
      viewport.screenToWorld(Offset.zero),
      viewport.screenToWorld(Offset(size.width, size.height)),
    );
    final anchor = viewport.worldToScreen(scaleAnchor);
    for (final stroke in document.strokes) {
      if (erased.contains(stroke.id)) continue;
      final picked = selected.contains(stroke.id);
      if (picked && selectionScale != 1) {
        canvas
          ..save()
          ..translate(anchor.dx, anchor.dy)
          ..scale(selectionScale)
          ..translate(-anchor.dx, -anchor.dy);
        ink.paintStroke(canvas, viewport, stroke, selectionDelta);
        canvas.restore();
        continue;
      }
      final delta = picked ? selectionDelta : Offset.zero;
      if (!stroke.bounds.shift(delta).overlaps(worldBounds)) continue;
      ink.paintStroke(canvas, viewport, stroke, delta);
    }
  }

  @override
  bool shouldRepaint(InfiniteStrokesPainter old) =>
      !identical(document, old.document) ||
      viewport.offset != old.viewport.offset ||
      viewport.scale != old.viewport.scale ||
      !setEquals(erased, old.erased) ||
      !setEquals(selected, old.selected) ||
      selectionDelta != old.selectionDelta ||
      selectionScale != old.selectionScale ||
      scaleAnchor != old.scaleAnchor;
}

/// Over the finished strokes, in a layer of its own: the stroke being drawn
/// ([points] with [tool] and [style]; none when [tool] is null) and the
/// lasso's loop (the lassoed group's frame is the lasso layer's). Little to
/// paint, so it paints with every build of the note.
class InfiniteDrawingPainter extends CustomPainter {
  final InfiniteViewport viewport;
  final List<InfinitePoint> points;
  final InfiniteInkTool? tool;
  final StrokeStyle style;
  final int color;
  final double width;
  final List<Offset> lasso;
  final InfiniteInk ink;
  const new({
    required this.viewport,
    required this.points,
    required this.tool,
    required this.style,
    required this.color,
    required this.width,
    required this.lasso,
    required this.ink,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (tool case final tool? when points.isNotEmpty) {
      ink.paintDrawing(
        canvas,
        viewport,
        tool: tool,
        style: style,
        color: color,
        width: width,
        points: points,
      );
    }
    if (lasso.isNotEmpty)
      canvas.drawPath(
        Path()..addPolygon(lasso.map(viewport.worldToScreen).toList(), false),
        Paint()
          ..color = KitTokens.infiniteSelection
          ..strokeWidth = KitTokens.infiniteSelectionLine
          ..style = PaintingStyle.stroke,
      );
  }

  @override
  bool shouldRepaint(InfiniteDrawingPainter oldDelegate) => true;
}

/// A version 1 stroke of [points] on [canvas] seen through [viewport],
/// moved by [delta] in the world: line segments (the highlighter one
/// polyline at 0.3), as the infinite note has always drawn them.
void _paintLines(
  Canvas canvas,
  InfiniteViewport viewport,
  List<InfinitePoint> points,
  int color,
  double width,
  InfiniteInkTool tool,
  Offset delta,
) {
  final paint = Paint()
    ..color = tool.isHighlighter
        ? Color(color).withValues(alpha: .3)
        : Color(color)
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..style = PaintingStyle.stroke;
  if (tool.isHighlighter) {
    paint.strokeWidth = width * viewport.scale;
    final path = Path()
      ..addPolygon(
        points
            .map((point) => viewport.worldToScreen(point.offset + delta))
            .toList(),
        false,
      );
    if (points.length == 1)
      canvas.drawCircle(
        viewport.worldToScreen(points.first.offset + delta),
        paint.strokeWidth / 2,
        paint..style = PaintingStyle.fill,
      );
    else
      canvas.drawPath(path, paint);
    return;
  }
  if (points.length == 1) {
    canvas.drawCircle(
      viewport.worldToScreen(points.single.offset + delta),
      width * (.2 + .8 * points.single.pressure) * viewport.scale / 2,
      paint..style = PaintingStyle.fill,
    );
    return;
  }
  for (var i = 1; i < points.length; i++) {
    paint.strokeWidth =
        width *
        (.2 + .4 * (points[i - 1].pressure + points[i].pressure)) *
        viewport.scale;
    canvas.drawLine(
      viewport.worldToScreen(points[i - 1].offset + delta),
      viewport.worldToScreen(points[i].offset + delta),
      paint,
    );
  }
}
