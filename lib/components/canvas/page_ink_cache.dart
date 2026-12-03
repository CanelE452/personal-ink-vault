import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:saber/components/canvas/_circle_stroke.dart';
import 'package:saber/components/canvas/_rectangle_stroke.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/components/canvas/stroke_ink.dart';
import 'package:saber/data/ink/stroke_style.dart';

/// What a stroke's pixels depend on, besides the zoom and the inversion: the
/// stroke, its colour and style, and where it is. That is the path the
/// painter draws (moving or changing a stroke makes a new one), or the circle
/// or rectangle of a shape.
typedef _InkKey = (Stroke stroke, Color color, StrokeStyle style, Object where);

/// One picture of finished strokes, at the cache's pixel scale.
class _Layer {
  new(this.keys, this.image, this.pixels, {this.color, this.alpha = 255});

  final List<_InkKey> keys;
  final ui.Image image;

  /// Where [image] goes, in pixels of the page at the cache's pixel scale.
  final Rect pixels;

  /// A run of highlighters' colour and opacity; null for the other strokes.
  final Color? color;
  final int alpha;
}

/// A page's finished strokes kept as pictures, so that a pan draws a few
/// pictures instead of every stroke's path at each frame (stage 2, pan fix
/// 2). The canvas painter asks it to draw them ([paint]) and draws the
/// paths itself when it says no.
///
/// The pictures are made at the scale the page is on screen (the zoom, the
/// page fitted to the canvas and the device pixel ratio), so a page at rest
/// shows the same pixels as the paths would. The other strokes make one
/// picture. Each run of highlighters of one colour and opacity makes its
/// own, drawn in its own layer with the same blend as the paths, so the
/// highlighters still mix with the text, pictures and background under
/// them.
///
/// It makes them again when the strokes change: only the new strokes are
/// added when strokes were only added at the end of a picture's. While the
/// zoom changes, the pictures of the last zoom are stretched; they are made
/// again once a frame is drawn at the same zoom as the one before. Above
/// [maxPixels] in all the page's pictures or [maxSide] on one side of one,
/// or while lassoed strokes show or the eraser is cutting strokes, the painter draws the paths.
class PageInkCache extends ChangeNotifier {
  new({required this.viewScale});

  /// The page's scale on screen in logical pixels (the zoom times the page
  /// fitted to the canvas).
  final double Function() viewScale;

  double devicePixelRatio = 1;

  /// About 32 MB, for all a page's pictures together.
  static const maxPixels = 8000000;

  /// The longest side of a picture: textures longer than this may fail on
  /// some GPUs.
  static const maxSide = 8192;

  bool? _invert;
  double? _currentScale;
  double? _pixelScale;
  var _highlighters = <_Layer>[];
  _Layer? _others;
  List<_InkKey>? _keys;

  /// The scales of the last paint.
  (double, double)? _lastPainted;

  /// The strokes and scales refused last time.
  (bool, double, double)? _refusedAt;
  List<_InkKey>? _refusedKeys;

  var _checkScheduled = false;
  var _disposed = false;

  /// The pictures made so far.
  @visibleForTesting
  var imagesMade = 0;

  /// Whether the last paint drew the pictures (else the paths).
  @visibleForTesting
  bool? lastPaintFromImages;

  @visibleForTesting
  List<ui.Image> get images => [
    for (final layer in _highlighters) layer.image,
    ?_others?.image,
  ];

  /// The pixels per page unit the pictures were made at.
  @visibleForTesting
  double? get pixelScale => _pixelScale;

  /// Draws [strokes] (highlighters, then the rest) from the pictures, making
  /// them first if needed. False when the painter must draw the paths.
  bool paint(
    Canvas canvas,
    Rect canvasRect,
    List<Stroke> strokes,
    StrokeInk ink,
  ) {
    final pixelScale = viewScale() * devicePixelRatio;
    if ((ink.selection?.strokes.isNotEmpty ?? false) || ink.page.inkChanging || pixelScale <= 0) {
      // the lassoed strokes are tinted, and move at each frame
      return _paths();
    }
    final scales = (ink.currentScale, pixelScale);
    final settled = scales == _lastPainted;
    _lastPainted = scales;

    final keys = _keysOf(strokes, ink);
    final sameKeys = listEquals(keys, _keys);
    final sameScale =
        _currentScale == ink.currentScale && _pixelScale == pixelScale;
    if (sameKeys && _invert == ink.invert) {
      if (sameScale) return _draw(canvas, canvasRect, ink, exact: true);
      if (!settled) {
        // zooming: the last zoom's pictures, until the zoom stops
        scheduleCheck();
        return _draw(canvas, canvasRect, ink, exact: false);
      }
    }
    if (_refusedAt == (ink.invert, ink.currentScale, pixelScale) &&
        listEquals(keys, _refusedKeys)) {
      return _paths();
    }

    final keep = sameScale && _invert == ink.invert;
    if (!_make(strokes, keys, ink, pixelScale, keep: keep)) {
      _refusedAt = (ink.invert, ink.currentScale, pixelScale);
      _refusedKeys = keys;
      return _paths();
    }
    _refusedAt = null;
    _refusedKeys = null;
    return _draw(canvas, canvasRect, ink, exact: true);
  }

  /// After this frame, asks for a paint if the page's scale on screen is no
  /// longer the pictures'. A zoom or a new canvas size changes it without
  /// the strokes changing.
  void scheduleCheck() {
    if (_checkScheduled || _disposed) return;
    _checkScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _checkScheduled = false;
      if (_disposed || _pixelScale == null) return;
      if (viewScale() * devicePixelRatio != _pixelScale) notifyListeners();
    });
  }

  bool _paths() {
    lastPaintFromImages = false;
    return false;
  }

  static List<_InkKey> _keysOf(List<Stroke> strokes, StrokeInk ink) => [
    for (final stroke in strokes)
      if (stroke.toolId == .highlighter) _keyOf(stroke, ink),
    for (final stroke in strokes)
      if (stroke.toolId != .highlighter) _keyOf(stroke, ink),
  ];

  static _InkKey _keyOf(Stroke stroke, StrokeInk ink) => (
    stroke,
    stroke.color,
    stroke.style,
    switch (stroke) {
      CircleStroke() => (stroke.center, stroke.radius),
      RectangleStroke() => stroke.rect,
      _ => ink.selectPath(stroke),
    },
  );

  /// Makes the pictures of [strokes], whose keys are [keys]. With [keep],
  /// the pictures were made at the same scales: one whose strokes come
  /// first in a new picture is kept, and only the strokes after them are
  /// drawn on it. False, with no picture left, when they would be above
  /// [maxPixels] together or one above [maxSide] on a side (known before
  /// any is made), or when making one fails.
  bool _make(
    List<Stroke> strokes,
    List<_InkKey> keys,
    StrokeInk ink,
    double pixelScale, {
    required bool keep,
  }) {
    // the highlighters by runs of one colour and opacity, as they are
    // drawn, then the rest
    final runs = <({Color? color, int alpha, List<Stroke> strokes})>[];
    for (final stroke in strokes) {
      if (stroke.toolId != .highlighter) continue;
      final color = ink.highlighterColor(stroke);
      if (runs.isEmpty ||
          runs.last.color != color ||
          runs.last.alpha != stroke.alpha) {
        runs.add((color: color, alpha: stroke.alpha, strokes: []));
      }
      runs.last.strokes.add(stroke);
    }
    final others = [
      for (final stroke in strokes)
        if (stroke.toolId != .highlighter) stroke,
    ];
    if (others.isNotEmpty) {
      runs.add((color: null, alpha: 255, strokes: others));
    }

    // the picture each run starts from, and where its picture goes
    final old = keep ? [..._highlighters, ?_others] : const <_Layer>[];
    final plans = <(List<_InkKey>, _Layer?, Rect)>[];
    var from = 0, next = 0;
    var total = 0.0;
    for (final run in runs) {
      final runKeys = keys.sublist(next, next + run.strokes.length);
      next += run.strokes.length;
      _Layer? base;
      for (var i = from; i < old.length; i++) {
        final layer = old[i];
        if (layer.color == run.color &&
            layer.alpha == run.alpha &&
            _startsWith(runKeys, layer.keys)) {
          base = layer;
          from = i + 1;
          break;
        }
      }
      var pixels = base?.pixels;
      for (final stroke in run.strokes.skip(base?.keys.length ?? 0)) {
        final rect = _pixelsOf(stroke, ink, pixelScale);
        pixels = pixels?.expandToInclude(rect) ?? rect;
      }
      total += pixels!.width * pixels.height;
      if (total > maxPixels ||
          pixels.width > maxSide ||
          pixels.height > maxSide) {
        _clear();
        return false;
      }
      plans.add((runKeys, base, pixels));
    }

    final highlighters = <_Layer>[];
    _Layer? othersLayer;
    final made = <ui.Image>[];
    try {
      for (final (i, (runKeys, base, pixels)) in plans.indexed) {
        final run = runs[i];
        final _Layer layer;
        if (base != null && base.keys.length == runKeys.length) {
          layer = base;
        } else {
          final added = run.strokes.skip(base?.keys.length ?? 0);
          final image = _picture(pixels, pixelScale, base, (canvas) {
            if (run.color case final color?) {
              for (final stroke in added) {
                ink.drawHighlighter(canvas, stroke, color);
              }
            } else {
              ink.drawOthers(canvas, added);
            }
          });
          made.add(image);
          layer = _Layer(
            runKeys,
            image,
            pixels,
            color: run.color,
            alpha: run.alpha,
          );
        }
        if (run.color == null) {
          othersLayer = layer;
        } else {
          highlighters.add(layer);
        }
      }
    } catch (error, stack) {
      // no picture is left half made: the painter draws the paths
      for (final image in made) {
        image.dispose();
      }
      _clear();
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'page ink cache',
        ),
      );
      return false;
    }

    final kept = {...highlighters, ?othersLayer};
    for (final layer in [..._highlighters, ?_others]) {
      if (!kept.contains(layer)) layer.image.dispose();
    }
    _highlighters = highlighters;
    _others = othersLayer;
    _keys = keys;
    _invert = ink.invert;
    _currentScale = ink.currentScale;
    _pixelScale = pixelScale;
    return true;
  }

  static bool _startsWith(List<_InkKey> keys, List<_InkKey> start) {
    if (start.length > keys.length) return false;
    for (var i = 0; i < start.length; i++) {
      if (keys[i] != start[i]) return false;
    }
    return true;
  }

  /// The pixels [stroke] may cover at [pixelScale]: its outline with its
  /// width (shapes, dashes and their round ends), the pencil's blur (three
  /// sigma) and the edge smoothing.
  static Rect _pixelsOf(Stroke stroke, StrokeInk ink, double pixelScale) {
    final Rect shape = switch (stroke) {
      CircleStroke() => .fromCircle(
        center: stroke.center,
        radius: stroke.radius,
      ),
      RectangleStroke() => stroke.rect,
      _ => ink.selectPath(stroke).getBounds(),
    };
    final size = stroke.options.size;
    final page = shape.inflate(
      size + 3 * StrokeInk.pencilBlur(size) + 2 / pixelScale,
    );
    return .fromLTRB(
      (page.left * pixelScale).floorToDouble(),
      (page.top * pixelScale).floorToDouble(),
      (page.right * pixelScale).ceilToDouble(),
      (page.bottom * pixelScale).ceilToDouble(),
    );
  }

  /// A picture of [pixels]: [base]'s picture, then [draw] in page units.
  ui.Image _picture(
    Rect pixels,
    double pixelScale,
    _Layer? base,
    void Function(Canvas canvas) draw,
  ) {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.translate(-pixels.left, -pixels.top);
    if (base != null)
      canvas.drawImage(base.image, base.pixels.topLeft, Paint());
    canvas.scale(pixelScale);
    draw(canvas);
    final picture = recorder.endRecording();
    final image = picture.toImageSync(
      pixels.width.toInt(),
      pixels.height.toInt(),
    );
    picture.dispose();
    imagesMade++;
    return image;
  }

  /// Draws the pictures in page units. Not [exact] while zooming: the
  /// pictures are stretched, so they are smoothed.
  bool _draw(
    Canvas canvas,
    Rect canvasRect,
    StrokeInk ink, {
    required bool exact,
  }) {
    final paint = Paint()
      ..filterQuality = exact ? FilterQuality.none : FilterQuality.low;
    for (final layer in _highlighters) {
      canvas.saveLayer(canvasRect, ink.highlighterLayer(layer.alpha));
      _drawLayer(canvas, layer, paint);
      canvas.restore();
    }
    if (_others case final others?) _drawLayer(canvas, others, paint);
    lastPaintFromImages = true;
    return true;
  }

  void _drawLayer(Canvas canvas, _Layer layer, Paint paint) {
    final scale = _pixelScale!;
    final image = layer.image;
    final pixels = layer.pixels;
    canvas.drawImageRect(
      image,
      Offset.zero & Size(image.width.toDouble(), image.height.toDouble()),
      Rect.fromLTRB(
        pixels.left / scale,
        pixels.top / scale,
        pixels.right / scale,
        pixels.bottom / scale,
      ),
      paint,
    );
  }

  void _clear() {
    for (final image in images) {
      image.dispose();
    }
    _highlighters = [];
    _others = null;
    _keys = null;
    _invert = null;
    _currentScale = null;
    _pixelScale = null;
  }

  @override
  void dispose() {
    _disposed = true;
    _clear();
    super.dispose();
  }
}
