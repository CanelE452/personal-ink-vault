import 'dart:math';

import 'package:flutter/material.dart';
import 'package:saber/components/canvas/_circle_stroke.dart';
import 'package:saber/components/canvas/_rectangle_stroke.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/extensions/color_extensions.dart';
import 'package:saber/data/tools/select.dart';

/// How a page's strokes are drawn: the finished ones (highlighters, then the
/// rest) and the ink of any one stroke. The canvas painter draws with it,
/// and so does the page's ink cache (page_ink_cache.dart) when it makes its
/// pictures, so both give the same pixels.
class StrokeInk {
  const new({
    required this.invert,
    required this.currentScale,
    required this.primaryColor,
    required this.page,
    this.selection,
  });

  final bool invert;
  final double currentScale;
  final Color primaryColor;
  final EditorPage page;

  /// Its strokes are drawn tinted with [primaryColor].
  final SelectResult? selection;

  /// The layer a run of highlighters of one colour and opacity is drawn in:
  /// it mixes them with what is under the page's ink (darken, or lighten
  /// when inverted).
  Paint highlighterLayer(int alpha) => Paint()
    ..blendMode = invert ? BlendMode.lighten : BlendMode.darken
    ..color = Colors.white.withAlpha(alpha);

  /// The colour a highlighter is drawn with in its layer.
  Color highlighterColor(Stroke stroke) =>
      stroke.color.withValues(alpha: 1).withInversion(invert);

  void drawHighlighters(Canvas canvas, Rect canvasRect, List<Stroke> strokes) {
    bool needToRestoreCanvasLayer = false;

    Color? lastColor;
    int? lastAlpha;
    for (final stroke in strokes) {
      if (stroke.toolId != .highlighter) continue;

      final color = highlighterColor(stroke);
      final alpha = stroke.alpha;

      if (color != lastColor || alpha != lastAlpha) {
        // new layer for each color and opacity
        if (needToRestoreCanvasLayer) canvas.restore();
        canvas.saveLayer(canvasRect, highlighterLayer(alpha));

        needToRestoreCanvasLayer = true;
        lastColor = color;
        lastAlpha = alpha;
      }

      drawHighlighter(canvas, stroke, color);
    }

    if (needToRestoreCanvasLayer) canvas.restore();
  }

  /// One highlighter, inside its layer.
  void drawHighlighter(Canvas canvas, Stroke stroke, Color color) =>
      drawInk(canvas, stroke, selectPath(stroke), Paint()..color = color);

  void drawOthers(Canvas canvas, Iterable<Stroke> strokes) {
    late final paint = Paint();

    for (final stroke in strokes) {
      if (stroke.toolId == .highlighter) continue;
      drawOther(canvas, stroke, paint);
    }
  }

  /// One stroke that is not a highlighter. [paint] may be shared between
  /// strokes: it is set again for each.
  void drawOther(Canvas canvas, Stroke stroke, Paint paint) {
    var color = stroke.color.withInversion(invert);
    if (selection?.strokes.contains(stroke) ?? false) {
      color = Color.lerp(color, primaryColor, 0.5)!;
    }
    // built when first used: by the layer of a see-through stroke, or by
    // drawing a pen stroke (a circle or rectangle at full opacity has none)
    late final path = selectPath(stroke);
    final faded = stroke.alpha < 255 && beginFade(canvas, stroke, path);

    paint.color = color;
    paint.shader = null;
    paint.maskFilter = null;
    if (stroke.toolId == .pencil) {
      if (shouldUsePencilShader(stroke.options.size)) {
        paint.color = Colors.white;
        paint.shader = page.pencilShader
          ..setFloat(0, color.r)
          ..setFloat(1, color.g)
          ..setFloat(2, color.b);
        paint.maskFilter = pencilMaskFilter(stroke.options.size);
      } else {
        // Fast imitation of pencil when zoomed out
        final background = invert ? Colors.black : Colors.white;
        paint.color = Color.lerp(background, color, 0.6)!;
      }
    }

    late final shapePaint = Paint()
      ..color = paint.color
      ..style = .stroke
      ..strokeWidth = stroke.options.size;

    if (stroke is CircleStroke) {
      canvas.drawCircle(stroke.center, stroke.radius, shapePaint);
    } else if (stroke is RectangleStroke) {
      final strokeSize = stroke.options.size;
      canvas.drawRRect(
        RRect.fromRectAndRadius(stroke.rect, Radius.circular(strokeSize / 4)),
        shapePaint,
      );
    } else {
      drawInk(canvas, stroke, path, paint);
    }
    if (faded) canvas.restore();
  }

  /// Opens a layer that shows the stroke at its own opacity when that is not
  /// full, so that parts of the stroke that overlap (the chisel outline and
  /// its centre line, the pencil's texture) do not add up. Returns whether a
  /// layer was opened; the caller restores it.
  bool beginFade(Canvas canvas, Stroke stroke, Path path) {
    final alpha = stroke.alpha;
    if (alpha >= 255) return false;
    canvas.saveLayer(
      path.getBounds().inflate(stroke.options.size * 2),
      Paint()..color = Colors.white.withAlpha(alpha),
    );
    return true;
  }

  /// Draws the [path] of [stroke] with [paint]. A dashed stroke is stroked
  /// with round caps at its full width (the path holds the dashes along the
  /// centre line); any other is filled. A chisel stroke also gets its centre
  /// line stroked at its minimum thickness, so that a nib lying along the
  /// travel, which fills nothing, still shows a line.
  void drawInk(Canvas canvas, Stroke stroke, Path path, Paint paint) {
    Paint stroked(double width) => Paint()
      ..color = paint.color
      ..shader = paint.shader
      ..maskFilter = paint.maskFilter
      ..style = .stroke
      ..strokeWidth = width
      ..strokeCap = .round
      ..strokeJoin = .round;

    if (stroke.isDashed) {
      canvas.drawPath(path, stroked(stroke.options.size));
      return;
    }
    canvas.drawPath(path, paint);
    final spine = stroke.chiselSpine;
    if (spine != null) {
      canvas.drawPath(spine, stroked(stroke.chiselMinThickness));
    }
  }

  static MaskFilter pencilMaskFilter(double size) =>
      MaskFilter.blur(BlurStyle.normal, pencilBlur(size));

  /// The blur of a pencil stroke of [size] drawn with the shader.
  static double pencilBlur(double size) => min(size * 0.2, 3);

  bool shouldUsePencilShader(double strokeSize) =>
      currentScale >= _zoomThreshold && (strokeSize * currentScale) >= 3;

  static const _zoomThreshold = 0.9;
  Path selectPath(Stroke stroke) => switch (currentScale) {
    // the low quality path of a dashed stroke is solid, for selecting
    < _zoomThreshold when !stroke.isDashed => stroke.lowQualityPath,
    _ => stroke.highQualityPath,
  };
}
