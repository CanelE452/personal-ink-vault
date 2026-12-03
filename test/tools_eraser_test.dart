import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:saber/components/canvas/_circle_stroke.dart';
import 'package:saber/components/canvas/_rectangle_stroke.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/eraser.dart';
import 'package:saber/data/tools/eraser_targets.dart';
import 'package:sbn/has_size.dart';

final _options = StrokeOptions(
  size: 1, // small size so we have more precision in test
);
const _eraserPos = Offset(50, 50);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  FlavorConfig.setup();

  group('the eraser targets with 사진 and 글상자', () {
    const strokeKinds = {
      StrokeKind.pen,
      StrokeKind.pencil,
      StrokeKind.highlighter,
      StrokeKind.shape,
    };
    void reset() {
      stows.eraserTargets.value = stows.eraserTargets.defaultValue;
      stows.eraserObjectTargets.value =
          stows.eraserObjectTargets.defaultValue;
      stows.eraseHighlighterOnly.value =
          stows.eraseHighlighterOnly.defaultValue;
    }

    setUp(reset);
    tearDown(reset);

    test('old stored targets read as before', () {
      stows.eraserTargets.value = ['pen', 'pencil', 'highlighter', 'shape'];
      expect(EraserTargets.value, strokeKinds);
      stows.eraserTargets.value = ['pen', 'shape'];
      expect(EraserTargets.value, {StrokeKind.pen, StrokeKind.shape});
      // never set: the old highlighter-only switch, the new two off
      stows.eraserTargets.value = [];
      expect(EraserTargets.value, strokeKinds);
      stows.eraseHighlighterOnly.value = true;
      expect(EraserTargets.value, {StrokeKind.highlighter});
    });

    test('photos and boxes are off until turned on', () {
      expect(stows.eraserObjectTargets.defaultValue, isEmpty);
      expect(StrokeKind.values.sublist(4), [
        StrokeKind.image,
        StrokeKind.textBox,
      ]);
      expect(EraserTargets.value, strokeKinds);
      expect(EraserTargets.set(StrokeKind.image, true), isTrue);
      expect(EraserTargets.value, {...strokeKinds, StrokeKind.image});
      expect(stows.eraserObjectTargets.value, ['image']);
      expect(EraserTargets.set(StrokeKind.textBox, true), isTrue);
      expect(stows.eraserObjectTargets.value, ['image', 'textBox']);
      expect(EraserTargets.set(StrokeKind.image, false), isTrue);
      expect(EraserTargets.value, {...strokeKinds, StrokeKind.textBox});
      // the stroke list holds stroke names only
      expect(stows.eraserTargets.value, everyElement(isNot('textBox')));
    });

    test('an unreadable stored target turns on the four stroke kinds only', () {
      for (final stored in [
        ['pen', 'tape'],
        ['pen', 'nonsense'],
        // an object's name is no stroke name
        ['pen', 'image'],
      ]) {
        stows.eraserTargets.value = stored;
        expect(EraserTargets.value, strokeKinds, reason: '$stored');
      }
    });

    test('an unknown object target name is skipped', () {
      stows.eraserTargets.value = ['pen'];
      stows.eraserObjectTargets.value = ['tape', 'image', 'pencil'];
      expect(EraserTargets.value, {StrokeKind.pen, StrokeKind.image});
      stows.eraserObjectTargets.value = ['nonsense'];
      expect(EraserTargets.value, {StrokeKind.pen});
    });

    test('the last target on stays on across both lists', () {
      stows.eraserTargets.value = ['pen'];
      stows.eraserObjectTargets.value = ['image'];
      expect(EraserTargets.isLocked(StrokeKind.pen), isFalse);
      expect(EraserTargets.isLocked(StrokeKind.image), isFalse);
      // the last stroke kind goes off: 사진 alone is left, not the fallback
      expect(EraserTargets.set(StrokeKind.pen, false), isTrue);
      expect(EraserTargets.value, {StrokeKind.image});
      expect(EraserTargets.isLocked(StrokeKind.image), isTrue);
      expect(EraserTargets.set(StrokeKind.image, false), isFalse);
      expect(EraserTargets.value, {StrokeKind.image});
      expect(EraserTargets.set(StrokeKind.textBox, true), isTrue);
      expect(EraserTargets.isLocked(StrokeKind.image), isFalse);
      expect(EraserTargets.set(StrokeKind.image, false), isTrue);
      expect(EraserTargets.value, {StrokeKind.textBox});
      expect(EraserTargets.isLocked(StrokeKind.textBox), isTrue);
    });
  });

  test('partial is the last eraser mode', () {
    // stows.eraserMode is saved by position: the older modes keep theirs.
    expect(EraserMode.values.last, EraserMode.partial);
    expect(EraserMode.stroke.index, 0);
    expect(EraserMode.lasso.index, 1);
  });

  test('a circle or rectangle is erased whole', () {
    final page = EditorPage();
    addTearDown(page.dispose);
    final rectangle = RectangleStroke(
      color: Stroke.defaultColor,
      pressureEnabled: false,
      options: StrokeOptions(size: 4),
      pageIndex: 0,
      page: page,
      toolId: .shapePen,
      rect: const Rect.fromLTRB(100, 100, 300, 300),
    );
    final circle = CircleStroke(
      color: Stroke.defaultColor,
      pressureEnabled: false,
      options: StrokeOptions(size: 4),
      pageIndex: 0,
      page: page,
      toolId: .shapePen,
      center: const Offset(600, 200),
      radius: 80,
    );
    page.strokes.addAll([rectangle, circle]);
    final eraser = Eraser(size: 10);

    // Inside, far from the lines: nothing is touched.
    expect(eraser.partialEraseAt(const Offset(200, 200), page), isFalse);
    expect(
      eraser.partialEraseAt(
        const Offset(560, 200),
        page,
        from: const Offset(640, 200),
      ),
      isFalse,
    );
    expect(page.strokes, [rectangle, circle]);

    // On the rectangle's left side: all of it goes, no pieces.
    expect(eraser.partialEraseAt(const Offset(100, 200), page), isTrue);
    expect(page.strokes, [circle]);
    // On the circle's line.
    expect(eraser.partialEraseAt(const Offset(680, 200), page), isTrue);
    expect(page.strokes, isEmpty);
  });

  test('a rub on a big circle between polygon corners erases it', () {
    final page = EditorPage();
    addTearDown(page.dispose);
    Stroke circle() => CircleStroke(
      color: Stroke.defaultColor,
      pressureEnabled: false,
      options: StrokeOptions(size: 4),
      pageIndex: 0,
      page: page,
      toolId: .shapePen,
      center: const Offset(300, 300),
      radius: 100,
    );
    Stroke rectangle() => RectangleStroke(
      color: Stroke.defaultColor,
      pressureEnabled: false,
      options: StrokeOptions(size: 4),
      pageIndex: 0,
      page: page,
      toolId: .shapePen,
      rect: const Rect.fromLTRB(500, 100, 900, 500),
    );
    // the eraser (4) and half the line (2) reach 6
    final eraser = Eraser(size: 4);

    // On the circle's line at 30 degrees, halfway between two corners of
    // its 6-point low quality polygon (13.4 inside the line there).
    page.strokes.add(circle());
    final between = const Offset(300, 300) + Offset.fromDirection(pi / 6, 100);
    expect(eraser.partialEraseAt(between, page), isTrue);
    expect(page.strokes, isEmpty);

    // On the middle of each side of a rectangle.
    for (final middle in const [
      Offset(500, 300),
      Offset(700, 500),
      Offset(900, 300),
      Offset(700, 100),
    ]) {
      page.strokes.add(rectangle());
      expect(eraser.partialEraseAt(middle, page), isTrue, reason: '$middle');
      expect(page.strokes, isEmpty, reason: '$middle');
    }
  });

  test('Test that the eraser tool erases the correct strokes', () {
    final eraser = Eraser(size: 10);

    final List<Stroke> strokesToErase = [
      // center
      _strokeWithPoint(_eraserPos),

      // 1 size downwards from center
      _strokeWithPoint(_eraserPos + const Offset(0, 1) * eraser.size),

      // 1 size right from center
      _strokeWithPoint(_eraserPos + const Offset(1, 0) * eraser.size),

      // 1 size diagonally from center
      _strokeWithPoint(_eraserPos + const Offset(1, 1) * sqrt(eraser.size)),

      // 0.5 sizes right from center
      _strokeWithPoint(_eraserPos + const Offset(0.5, 0) * eraser.size),

      // straight line that passes through center
      _strokeWithPoint(_eraserPos + const Offset(-20, -20) * eraser.size)
        ..addPoint(_eraserPos + const Offset(20, 20) * eraser.size)
        ..addPoint(_eraserPos + const Offset(20, 20) * eraser.size),
    ];

    final List<Stroke> strokesToKeep = [
      // > 1 size downwards from center
      _strokeWithPoint(_eraserPos + const Offset(0, 1.1) * eraser.size),

      // > 1 size right from center
      _strokeWithPoint(_eraserPos + const Offset(1.1, 0) * eraser.size),

      // > 1 size diagonally from center
      _strokeWithPoint(_eraserPos + const Offset(1, 1) * eraser.size),

      // 2 sizes right from center
      _strokeWithPoint(_eraserPos + const Offset(2, 0) * eraser.size),
    ];

    final strokes = <Stroke>[...strokesToErase, ...strokesToKeep];
    final List<Stroke> erased = eraser.checkForOverlappingStrokes(
      _eraserPos,
      strokes,
    );

    for (final stroke in strokesToErase) {
      expect(
        erased,
        contains(stroke),
        reason: 'Stroke should be erased: $stroke',
      );
    }

    for (final stroke in strokesToKeep) {
      expect(
        erased,
        isNot(contains(stroke)),
        reason: 'Stroke should not be erased: $stroke',
      );
    }

    final List<Stroke> erasedStrokes = eraser.onDragEnd();
    expect(
      erasedStrokes.length,
      strokesToErase.length,
      reason: 'The correct number of strokes should have been erased',
    );
    expect(
      erasedStrokes,
      everyElement(strokesToErase.contains),
      reason: 'The correct strokes should have been erased',
    );
  });
}

Stroke _strokeWithPoint(Offset point) => Stroke(
  color: Stroke.defaultColor,
  pressureEnabled: Stroke.defaultPressureEnabled,
  options: _options,
  pageIndex: 0,
  page: const HasSize(Size(100, 100)),
  toolId: .fountainPen,
)..addPoint(point);
