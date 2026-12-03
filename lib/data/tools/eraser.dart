import 'dart:ui';

import 'package:saber/components/canvas/_circle_stroke.dart';
import 'package:saber/components/canvas/_rectangle_stroke.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/components/kit/kit_pen_art.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/ink/ink_hit_test.dart';
import 'package:saber/data/ink/partial_erase.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/_tool.dart';
import 'package:saber/data/tools/eraser_targets.dart';
import 'package:saber/data/tools/select.dart';
import 'package:sbn/tool_id.dart';

double square(double x) => x * x;
double sqrDistanceBetween(Offset p1, Offset p2) =>
    square(p1.dx - p2.dx) + square(p1.dy - p2.dy);

/// How the eraser picks strokes: the ones it touches, or (StarNote's
/// circle-select erase) the ones inside a loop drawn around them; or
/// (「일반 지우개」, [partial]) it rubs out only the parts it touches.
///
/// Saved by position (stows.eraserMode): add new modes at the end.
enum EraserMode { stroke, lasso, partial }

class Eraser extends Tool {
  /// Without an explicit size the eraser follows the eraser panel, so a change
  /// there applies to the eraser already in hand.
  double get size => _size ?? stows.eraserSize.value;
  final double? _size;
  double get sqrSize => square(size);

  List<Stroke> _erased = [];

  new({this._size});

  @override
  ToolId get toolId => .eraser;

  /// Returns any [strokes] that are close to the given [eraserPos], of the
  /// kinds the eraser rubs out ([EraserTargets]).
  List<Stroke> checkForOverlappingStrokes(
    Offset eraserPos,
    List<Stroke> strokes,
  ) {
    final List<Stroke> overlapping = [];
    final sqrSize = this.sqrSize;
    final targets = EraserTargets.value;
    for (int i = 0; i < strokes.length; i++) {
      final stroke = strokes[i];
      if (!targets.contains(StrokeKind.of(stroke))) continue;
      if (_shouldStrokeBeErased(eraserPos, stroke, sqrSize)) {
        overlapping.add(stroke);
        _erased.add(stroke);
      }
    }
    return overlapping;
  }

  /// The loop drawn in [EraserMode.lasso], on page [lassoPageIndex]; null
  /// when no loop is being drawn.
  Path? lassoPath;
  int? lassoPageIndex;

  void startLasso(Offset position, int pageIndex) {
    lassoPageIndex = pageIndex;
    lassoPath = Path()..moveTo(position.dx, position.dy);
  }

  void extendLasso(Offset position) =>
      lassoPath?.lineTo(position.dx, position.dy);

  /// Forgets the loop without erasing anything.
  void cancelLasso() {
    lassoPath = null;
    lassoPageIndex = null;
  }

  /// Closes the loop and returns the [strokes] mostly inside it, by the
  /// lasso's own rule ([Select.minPercentInside]), of the kinds the eraser
  /// rubs out ([EraserTargets]). The caller removes them; [onDragEnd]
  /// reports them like rubbed-out strokes. With [page], the pictures and
  /// text boxes mostly inside it, of the kinds it rubs out, are taken off
  /// that page here ([eraseObjectsAt]'s kinds and rule for blank boxes).
  List<Stroke> finishLasso(List<Stroke> strokes, {EditorPage? page}) {
    final path = lassoPath?..close();
    lassoPath = null;
    lassoPageIndex = null;
    if (path == null) return const [];
    final targets = EraserTargets.value;
    if (page != null) {
      _eraseObjects(
        page,
        targets,
        (rect) =>
            Select.rectPercentInside(path, rect) >= Select.minPercentInside,
      );
    }
    final inside = [
      for (final stroke in strokes)
        if (targets.contains(StrokeKind.of(stroke)) &&
            fractionInside(path, stroke.lowQualityPolygon) >
                Select.minPercentInside)
          stroke,
    ];
    _erased.addAll(inside);
    return inside;
  }

  /// The places between two pointer events rubbed are at most this part of
  /// the eraser's size apart: the edge left between two of its circles is
  /// then less than 3% of its radius deep.
  static const _rubStep = 0.48;

  /// [EraserMode.partial] at [position] on [page]: cuts what the eraser
  /// touches out of the strokes of the kinds it rubs out ([EraserTargets]),
  /// each stroke's pieces taking its place in the list ([Stroke.piecesOf]);
  /// a circle or rectangle it touches goes whole. With [from] (where the
  /// eraser was at the last pointer event) the way between is rubbed too.
  /// True when the page's strokes changed.
  bool partialEraseAt(Offset position, EditorPage page, {Offset? from}) {
    final radius = size;
    final centres = _rubbed(position, from);
    final targets = EraserTargets.value;
    final strokes = page.strokes;
    var changed = false;
    for (var i = strokes.length - 1; i >= 0; i--) {
      final stroke = strokes[i];
      if (!targets.contains(StrokeKind.of(stroke))) continue;
      final halfWidth =
          stroke.options.size /
          (stroke.style.lineStyle == KitPenDash.thin ? 4 : 2);
      final reach = radius + halfWidth;
      if (stroke is CircleStroke || stroke is RectangleStroke) {
        // the 24-point line: the 6-point one of a big circle lies well
        // inside the line drawn between its corners
        final polygon = stroke.highQualityPolygon;
        final bounds = inkBounds(polygon);
        if (centres.any((c) => circleTouches(c, reach, polygon, bounds))) {
          strokes.removeAt(i);
          changed = true;
        }
        continue;
      }
      final box = inkBounds(stroke.centrePoints).inflate(reach);
      final near = [
        for (final centre in centres)
          if (holdsPoint(box, centre)) centre,
      ];
      if (near.isEmpty) continue;
      final pieces = _cut(stroke, near, halfWidth: halfWidth, radius: radius);
      if (pieces == null) continue;
      strokes.replaceRange(i, i + 1, stroke.piecesOf(pieces));
      changed = true;
    }
    return changed;
  }

  /// Where the eraser rubs at [position]: there alone, or with [from]
  /// (where it was at the last pointer event) at most [_rubStep] of its
  /// size apart along the way, ending at [position].
  List<Offset> _rubbed(Offset position, Offset? from) {
    final radius = size;
    final steps = from == null || radius <= 0
        ? 1
        : ((position - from).distance / (radius * _rubStep)).ceil();
    return [
      if (steps <= 1)
        position
      else
        for (var i = 1; i <= steps; i++)
          Offset.lerp(from, position, i / steps)!,
    ];
  }

  /// Takes off [page], each whole, the pictures and text boxes the eraser
  /// at [position] touches, of the kinds it rubs out ([EraserTargets]:
  /// 사진, 글상자); with [from], on the way between too, as
  /// [partialEraseAt]. A box with no text is left: it is never saved, and
  /// it goes by itself when it loses the focus. True when something went.
  bool eraseObjectsAt(Offset position, EditorPage page, {Offset? from}) {
    final centres = _rubbed(position, from);
    final sqrSize = this.sqrSize;
    bool touches(Rect rect) => centres.any((centre) {
      final nearest = Offset(
        clampDouble(centre.dx, rect.left, rect.right),
        clampDouble(centre.dy, rect.top, rect.bottom),
      );
      return sqrDistanceBetween(centre, nearest) <= sqrSize;
    });
    return _eraseObjects(page, EraserTargets.value, touches);
  }

  /// Takes the pictures and text boxes (not blank ones) of [targets]'
  /// kinds whose rect [hits] off [page]. True when something went.
  static bool _eraseObjects(
    EditorPage page,
    Set<StrokeKind> targets,
    bool Function(Rect rect) hits,
  ) {
    final images = page.images.length;
    final boxes = page.textBoxes.length;
    if (targets.contains(StrokeKind.image)) {
      page.images.removeWhere((image) => hits(image.dstRect));
    }
    if (targets.contains(StrokeKind.textBox)) {
      page.textBoxes.removeWhere((box) => !box.isBlank && hits(box.rect));
    }
    return page.images.length != images || page.textBoxes.length != boxes;
  }

  /// [stroke]'s pieces left by the eraser at each of [centres] in turn;
  /// null when none touches it.
  static List<InkPiece>? _cut(
    Stroke stroke,
    List<Offset> centres, {
    required double halfWidth,
    required double radius,
  }) {
    final line = stroke.centreLine;
    List<InkPiece> pieces = [
      (
        points: line.points,
        pressures: line.pressures,
        cutStart: false,
        cutEnd: false,
      ),
    ];
    var touched = false;
    for (final centre in centres) {
      final next = <InkPiece>[];
      for (final piece in pieces) {
        final cut = cutByEraser(
          points: piece.points,
          pressures: piece.pressures,
          halfWidth: halfWidth,
          centre: centre,
          radius: radius,
        );
        if (cut == null) {
          next.add(piece);
          continue;
        }
        touched = true;
        // A piece that begins (ends) where [piece] did keeps its end.
        for (final part in cut) {
          next.add((
            points: part.points,
            pressures: part.pressures,
            cutStart: part.cutStart || piece.cutStart,
            cutEnd: part.cutEnd || piece.cutEnd,
          ));
        }
      }
      pieces = next;
    }
    return touched ? pieces : null;
  }

  /// Returns the strokes that have been erased during this drag.
  List<Stroke> onDragEnd() {
    final List<Stroke> erased = _erased;
    _erased = [];
    return erased;
  }

  static bool _shouldStrokeBeErased(
    Offset eraserPos,
    Stroke stroke,
    double sqrSize,
  ) {
    if (stroke.length <= 3) {
      if (stroke.lowQualityPath.contains(eraserPos)) return true;
    }

    /// skip checking every few vertices for performance
    final int verticesToSkip = switch (stroke.lowQualityPolygon.length) {
      < 100 => 0,
      < 1000 => 1,
      _ => 2,
    };

    for (
      int i = 0;
      i < stroke.lowQualityPolygon.length;
      i += verticesToSkip + 1
    ) {
      final Offset strokeVertex = stroke.lowQualityPolygon[i];
      if (sqrDistanceBetween(strokeVertex, eraserPos) <= sqrSize) return true;
    }
    return false;
  }
}
