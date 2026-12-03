import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/ink/ink_hit_test.dart';
import 'package:saber/data/ink/partial_erase.dart';
import 'package:saber/data/tools/eraser.dart';
import 'package:saber/data/tools/pen.dart';
import 'package:sbn/tool_id.dart';

/// A pen with its own options (so a test never changes a pen kept in the
/// settings); [options] defaults to the pencil's, tapered at both ends.
Pen _pen({
  ToolId tool = ToolId.pencil,
  StrokeOptions? options,
  bool pressureEnabled = true,
}) => Pen(
  name: tool.id,
  sizeMin: 1,
  sizeMax: 25,
  sizeStep: 1,
  icon: Pen.ballpointPenIcon,
  options: options ?? Pen.pencilOptions,
  pressureEnabled: pressureEnabled,
  color: Colors.black,
  toolId: tool,
);

Pen _pencil() => _pen();

/// A finished stroke of [pen] along [points].
Stroke _strokeOf(
  Pen pen,
  EditorPage page,
  List<Offset> points, {
  List<double>? pressures,
}) {
  // raw points, not smoothed by the pen's stabiliser
  final stroke = pen.createStroke(page, 0)..stabilise(0);
  for (final (i, point) in points.indexed) {
    stroke.addPoint(point, pressures?[i]);
  }
  stroke.options.isComplete = true;
  return stroke;
}

List<Offset> _row(double y, {double from = 0, double to = 100}) => [
  for (var x = from; x <= to; x += 10) Offset(x, y),
];

/// Whether [box] holds [point], its edges included.
bool _holds(Rect box, Offset point) =>
    point.dx >= box.left &&
    point.dx <= box.right &&
    point.dy >= box.top &&
    point.dy <= box.bottom;

/// The widest the ink of [stroke] is (from y [y]) within 3 page units of
/// its last point, towards its first.
double _widthNearEnd(Stroke stroke, double y) {
  final end = stroke.points.last.dx;
  return stroke.highQualityPolygon
      .where((p) => p.dx >= end - 3)
      .map((p) => (p.dy - y).abs())
      .fold(0.0, max);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  FlavorConfig.setup();

  late EditorPage page;
  setUp(() => page = EditorPage());
  tearDown(() => page.dispose());

  test('rubbing the middle of a stroke leaves two pieces', () {
    final pieces = cutByEraser(
      points: _row(0),
      halfWidth: 1,
      centre: const Offset(50, 0),
      radius: 5,
    )!;
    expect(pieces, hasLength(2));
    final [first, second] = pieces;
    expect(first.points.first, Offset.zero);
    expect(first.points.last.dx, closeTo(44, 1e-9));
    expect((first.cutStart, first.cutEnd), (false, true));
    expect(second.points.first.dx, closeTo(56, 1e-9));
    expect(second.points.last, const Offset(100, 0));
    expect((second.cutStart, second.cutEnd), (true, false));

    // On a page: the pieces take the stroke's place, between its neighbours.
    final pen = _pen(
      tool: ToolId.ballpointPen,
      options: StrokeOptions(size: 2),
    );
    final above = _strokeOf(pen, page, _row(-100));
    final stroke = _strokeOf(pen, page, _row(0));
    final below = _strokeOf(pen, page, _row(100));
    page.strokes.addAll([above, stroke, below]);
    expect(Eraser(size: 5).partialEraseAt(const Offset(50, 0), page), isTrue);
    expect(page.strokes, hasLength(4));
    expect(page.strokes.first, same(above));
    expect(page.strokes.last, same(below));
    expect(page.strokes, isNot(contains(stroke)));
    expect(page.strokes[1].points.last.dx, closeTo(44, 1e-9));
    expect(page.strokes[2].points.first.dx, closeTo(56, 1e-9));
  });

  test('an eraser between two points 40 px apart still cuts the line', () {
    final pieces = cutByEraser(
      points: const [Offset.zero, Offset(40, 0)],
      halfWidth: 1,
      centre: const Offset(20, 0),
      radius: 5,
    )!;
    expect(pieces, hasLength(2));
    expect(pieces.first.points.first, Offset.zero);
    expect(pieces.first.points.last.dx, closeTo(14, 0.5));
    expect(pieces.last.points.first.dx, closeTo(26, 0.5));
    expect(pieces.last.points.last, const Offset(40, 0));
  });

  test('a piece needs at least two points', () {
    // The first point only touches the edge: nothing of the line is left.
    expect(
      cutByEraser(
        points: const [Offset.zero, Offset(20, 0)],
        halfWidth: 0,
        centre: const Offset(10, 0),
        radius: 10,
      ),
      isEmpty,
    );
    // Whatever is cut, every piece has two points or more.
    final random = Random(15);
    var cut = 0;
    for (var i = 0; i < 400; i++) {
      final points = [
        for (var j = 0; j < 2 + random.nextInt(12); j++)
          Offset(random.nextDouble() * 60, random.nextDouble() * 60),
      ];
      final pieces = cutByEraser(
        points: points,
        halfWidth: random.nextDouble() * 3,
        centre: Offset(random.nextDouble() * 60, random.nextDouble() * 60),
        radius: 1 + random.nextDouble() * 10,
      );
      if (pieces == null) continue;
      cut++;
      for (final piece in pieces) {
        expect(piece.points.length, greaterThanOrEqualTo(2));
      }
    }
    expect(cut, greaterThan(100), reason: 'enough cases were cut');
  });

  test('an untouched stroke gives null', () {
    expect(
      cutByEraser(
        points: _row(0),
        halfWidth: 1,
        centre: const Offset(50, 20),
        radius: 5,
      ),
      isNull,
    );
    expect(
      cutByEraser(
        points: const [Offset(10, 10)],
        halfWidth: 1,
        centre: const Offset(20, 10),
        radius: 5,
      ),
      isNull,
    );
    expect(
      cutByEraser(
        points: const [Offset(10, 10)],
        halfWidth: 1,
        centre: const Offset(14, 10),
        radius: 5,
      ),
      isEmpty,
      reason: 'a dot the eraser touches is gone',
    );
    final pen = _pen(
      tool: ToolId.ballpointPen,
      options: StrokeOptions(size: 2),
    );
    final stroke = _strokeOf(pen, page, _row(0));
    page.strokes.add(stroke);
    expect(Eraser(size: 5).partialEraseAt(const Offset(50, 20), page), isFalse);
    expect(page.strokes.single, same(stroke));
  });

  test('cut ends lose their taper and the outer ends keep theirs', () {
    for (final pen in [
      _pencil(),
      _pen(tool: ToolId.fountainPen, options: Pen.fountainPenOptions),
      _pen(
        tool: ToolId.calligraphyPen,
        options: Pen.calligraphyPenOptions.copyWith(
          start: StrokeEndOptions.start(taperEnabled: true),
          end: StrokeEndOptions.end(taperEnabled: true),
        ),
      ),
    ]) {
      final page = EditorPage();
      addTearDown(page.dispose);
      final stroke = _strokeOf(pen, page, _row(0));
      page.strokes.add(stroke);
      Eraser(size: 5).partialEraseAt(const Offset(50, 0), page);
      final [first, second] = page.strokes;
      final name = pen.toolId.id;
      expect(first.options.start, same(stroke.options.start), reason: name);
      expect(second.options.end, same(stroke.options.end), reason: name);
      for (final cut in [first.options.end, second.options.start]) {
        expect(cut.taperEnabled, isFalse, reason: name);
        expect(cut.customTaper, isNull, reason: name);
        expect(cut, isNot(same(stroke.options.start)), reason: name);
        expect(cut, isNot(same(stroke.options.end)), reason: name);
      }
      for (final piece in [first, second]) {
        expect(piece.toolId, stroke.toolId, reason: name);
        expect(piece.color, stroke.color, reason: name);
        expect(piece.style, same(stroke.style), reason: name);
        expect(piece.pressureEnabled, stroke.pressureEnabled, reason: name);
        expect(piece.options.size, stroke.options.size, reason: name);
        expect(
          piece.options.simulatePressure,
          stroke.options.simulatePressure,
          reason: name,
        );
        expect(piece.options.isComplete, isTrue, reason: name);
        expect(piece.page, same(stroke.page), reason: name);
        expect(piece.pageIndex, stroke.pageIndex, reason: name);
      }
      // saved, the cut end has no taper key and the outer end keeps its own
      if (stroke.options.start.taperEnabled) {
        expect(first.toJson().containsKey('ts'), isTrue, reason: name);
        expect(first.toJson().containsKey('te'), isFalse, reason: name);
        expect(second.toJson().containsKey('ts'), isFalse, reason: name);
        expect(second.toJson().containsKey('te'), isTrue, reason: name);
      }
    }
  });

  test('brush pieces keep the brush taper at a cut', () {
    // Known limit of this build: the brush is always drawn with both ends
    // tapered, so the end the eraser cut is tapered too.
    final brush = _strokeOf(
      _pen(
        tool: ToolId.brush,
        options: Pen.brushPenOptions,
        pressureEnabled: false,
      ),
      page,
      _row(0, to: 200),
    );
    final penPage = EditorPage();
    addTearDown(penPage.dispose);
    final pen = _strokeOf(
      _pen(
        tool: ToolId.ballpointPen,
        options: Pen.brushPenOptions,
        pressureEnabled: false,
      ),
      penPage,
      _row(0, to: 200),
    );
    page.strokes.add(brush);
    penPage.strokes.add(pen);
    Eraser(size: 5).partialEraseAt(const Offset(100, 0), page);
    Eraser(size: 5).partialEraseAt(const Offset(100, 0), penPage);
    final brushPiece = page.strokes.first;
    final penPiece = penPage.strokes.first;
    expect(brushPiece.options.end.taperEnabled, isFalse);
    expect(
      _widthNearEnd(brushPiece, 0),
      lessThan(2),
      reason: 'the brush tapers the cut end',
    );
    expect(
      _widthNearEnd(penPiece, 0),
      greaterThan(3),
      reason: 'a pen cut the same way ends full width',
    );
  });

  test("cutting a pencil stroke leaves the original's tapers as they were", () {
    final pen = _pencil();
    final stroke = _strokeOf(pen, page, _row(0));
    final other = _strokeOf(pen, page, _row(50));
    page.strokes.addAll([stroke, other]);
    Eraser(size: 5).partialEraseAt(const Offset(50, 0), page);
    expect(page.strokes, hasLength(3));
    for (final (name, options) in [
      ('the cut stroke', stroke.options),
      ('another stroke of the pen', other.options),
      ('the pen', pen.options),
    ]) {
      expect(options.start.taperEnabled, isTrue, reason: name);
      expect(options.start.customTaper, 1, reason: name);
      expect(options.end.taperEnabled, isTrue, reason: name);
      expect(options.end.customTaper, 1, reason: name);
    }
  });

  test(
    'pieces keep the original pressure values and interpolate at the cut',
    () {
      const pressures = [0.2, 0.4, 0.6, 0.8];
      final points = [for (var i = 0; i < 4; i++) Offset(10.0 * i, 0)];
      final pieces = cutByEraser(
        points: points,
        pressures: pressures,
        halfWidth: 0.5,
        centre: const Offset(15, 0),
        radius: 1.5,
      )!;
      expect(pieces, hasLength(2));
      final [first, second] = pieces;
      expect(first.points, [points[0], points[1], const Offset(13, 0)]);
      expect(first.pressures![0], 0.2);
      expect(first.pressures![1], 0.4);
      expect(first.pressures![2], closeTo(0.46, 1e-9));
      expect(second.points, [const Offset(17, 0), points[2], points[3]]);
      expect(second.pressures![0], closeTo(0.54, 1e-9));
      expect(second.pressures![1], 0.6);
      expect(second.pressures![2], 0.8);
      expect(
        cutByEraser(
          points: points,
          halfWidth: 0.5,
          centre: const Offset(15, 0),
          radius: 1.5,
        )!.first.pressures,
        isNull,
        reason: 'no pressures in, none out',
      );

      // A stroke drawn with pressure: its pieces' points carry it.
      final pen = _pen(
        tool: ToolId.fountainPen,
        options: StrokeOptions(size: 1),
      );
      final stroke = _strokeOf(pen, page, points, pressures: pressures);
      page.strokes.add(stroke);
      Eraser(size: 1.5).partialEraseAt(const Offset(15, 0), page);
      final [a, b] = page.strokes;
      expect(
        [for (final p in a.points) p.pressure],
        [0.2, 0.4, closeTo(0.46, 1e-9)],
      );
      expect(
        [for (final p in b.points) p.pressure],
        [closeTo(0.54, 1e-9), 0.6, 0.8],
      );
    },
  );

  test('the bounds filter never misses a touching stroke', () {
    final random = Random(1500);
    var touching = 0;
    for (var i = 0; i < 600; i++) {
      // a random walk, its steps up to 50 apart
      var at = Offset(random.nextDouble() * 200, random.nextDouble() * 200);
      final points = [at];
      for (var j = random.nextInt(30); j > 0; j--) {
        at += Offset(
          (random.nextDouble() - 0.5) * 100,
          (random.nextDouble() - 0.5) * 100,
        );
        points.add(at);
      }
      final halfWidth = random.nextDouble() * 5;
      final radius = 1 + random.nextDouble() * 20;
      // near a point of the walk, often beside a long step's middle
      final centre =
          points[random.nextInt(points.length)] +
          Offset(
            (random.nextDouble() - 0.5) * 80,
            (random.nextDouble() - 0.5) * 80,
          );
      if (cutByEraser(
            points: points,
            halfWidth: halfWidth,
            centre: centre,
            radius: radius,
          ) ==
          null) {
        continue;
      }
      touching++;
      expect(
        _holds(inkBounds(points).inflate(radius + halfWidth), centre),
        isTrue,
        reason: 'case $i',
      );
    }
    expect(touching, greaterThan(100), reason: 'enough cases touched');
  });

  test('one fast move between two pointer events still erases the line '
      'between', () {
    final pen = _pen(
      tool: ToolId.ballpointPen,
      options: StrokeOptions(size: 5),
    );
    // on the eraser's path, and 12 below it (the eraser 10 and half the
    // line 2.5 reach 12.5)
    final on = _strokeOf(pen, page, _row(500, to: 1000));
    final near = _strokeOf(pen, page, _row(512, to: 1000));
    page.strokes.addAll([on, near]);
    final eraser = Eraser(size: 10);
    eraser.partialEraseAt(const Offset(300, 500), page);
    eraser.partialEraseAt(
      const Offset(800, 500),
      page,
      from: const Offset(300, 500),
    );
    for (final stroke in page.strokes) {
      for (final point in stroke.points) {
        expect(
          point.dx <= 300 || point.dx >= 800,
          isTrue,
          reason: 'ink left at $point',
        );
      }
    }
    expect(page.strokes, hasLength(4), reason: 'each line keeps its two ends');
  });

  test("straightening one stroke leaves the pen's other strokes tapered", () {
    final pen = _pencil();
    final kept = _strokeOf(pen, page, _row(0));
    final straightened = _strokeOf(pen, page, _row(50));

    straightened.convertToLine();

    expect(straightened.options.start.taperEnabled, isFalse);
    expect(straightened.options.end.taperEnabled, isFalse);
    for (final (name, options) in [
      ('the other stroke', kept.options),
      ('the pen', pen.options),
    ]) {
      expect(options.start.taperEnabled, isTrue, reason: name);
      expect(options.start.customTaper, 1, reason: name);
      expect(options.end.taperEnabled, isTrue, reason: name);
      expect(options.end.customTaper, 1, reason: name);
    }
    final json = kept.toJson();
    expect(json['ts'], 1);
    expect(json['te'], 1);
  });
}
