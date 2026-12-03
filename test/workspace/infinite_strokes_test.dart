import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_test/flutter_test.dart';
import 'package:saber/components/canvas/pencil_shader.dart';
import 'package:saber/components/kit/kit_pen_art.dart';
import 'package:saber/data/actions/app_action_ids.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/eraser.dart';
import 'package:saber/data/vault/infinite_document.dart';
import 'package:saber/pages/workspace/infinite_canvas.dart';
import 'package:saber/pages/workspace/infinite_painters.dart';

import 'infinite_canvas_harness.dart';

/// The infinite note's flat highlighter and partial eraser (stage 2 Task 27
/// fix 1): the flat highlighter is its own pen outside version 1, always
/// drawn with the chisel nib; the partial eraser keeps a version 1 note
/// version 1 and gives everything back when a second finger cancels it.
void main() {
  setUpAll(PencilShader.init);

  Future<GlobalKey<InfiniteCanvasState>> open(
    WidgetTester tester, {
    InfiniteDocument initial = const InfiniteDocument.empty(),
  }) {
    FlavorConfig.setup();
    resetInkSettings();
    return mount(tester, initial: initial);
  }

  InfiniteDocument decode(Map<String, dynamic> json) =>
      InfiniteDocument.fromJson(
        jsonDecode(jsonEncode(json)) as Map<String, dynamic>,
      );

  InfiniteStroke line(
    String id,
    InfiniteInkTool tool,
    Offset from,
    Offset to, {
    StrokeStyle style = const StrokeStyle(),
    double width = 4,
  }) => InfiniteStroke(
    id: id,
    tool: tool,
    color: 0xff1f2329,
    width: width,
    style: style,
    points: [
      for (var i = 0; i <= 10; i++)
        InfinitePoint(
          from.dx + (to.dx - from.dx) * i / 10,
          from.dy + (to.dy - from.dy) * i / 10,
          pressure: .6,
        ),
    ],
  );

  /// The finished strokes' painter as it is now.
  InfiniteStrokesPainter strokesPainter(WidgetTester tester) =>
      tester
              .widget<CustomPaint>(
                find.descendant(
                  of: byKey('infinite-strokes'),
                  matching: find.byType(CustomPaint),
                ),
              )
              .painter!
          as InfiniteStrokesPainter;

  testWidgets(
    'a flat highlighter stroke is drawn with the chisel nib at 100 % and at 50 %',
    (tester) async {
      // a stroke across and one down for each: the flat nib (at 60 degrees)
      // is thicker across than down, the round one the same
      const half = StrokeStyle(alpha: 39); // 50 % of its own 77
      final strokes = [
        for (final (i, (tool, style)) in const [
          (InfiniteInkTool.highlighterChisel, StrokeStyle()),
          (InfiniteInkTool.highlighterChisel, half),
          (InfiniteInkTool.highlighter, StrokeStyle()),
        ].indexed) ...[
          line(
            'across-$i',
            tool,
            Offset(100 + 220.0 * i, 100),
            Offset(260 + 220.0 * i, 100),
            style: style,
            width: 20,
          ),
          line(
            'down-$i',
            tool,
            Offset(180 + 220.0 * i, 230),
            Offset(180 + 220.0 * i, 400),
            style: style,
            width: 20,
          ),
        ],
      ];
      await open(tester, initial: InfiniteDocument(strokes: strokes));
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        byKey('infinite-strokes'),
      );
      final (pixels, width) = (await tester.runAsync(() async {
        final image = await boundary.toImage();
        final data = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        final width = image.width;
        image.dispose();
        return (data.buffer.asUint8List(), width);
      }))!;
      // darker than the paper (sum 743); the rows and columns read stay off
      // the dot grid (every 40)
      bool inked(int x, int y) {
        final i = (y * width + x) * 4;
        return pixels[i] + pixels[i + 1] + pixels[i + 2] < 730;
      }

      for (var i = 0; i < 3; i++) {
        final x = 190 + 220 * i;
        final across = [
          for (var y = 60; y <= 140; y++)
            if (inked(x, y)) y,
        ].length;
        final down = [
          for (var dx = -30; dx <= 30; dx++)
            if (inked(x - 10 + dx, 330)) dx,
        ].length;
        if (i < 2) {
          // the chisel: 20 * sin 60 across, 20 * cos 60 down
          expect(across, inInclusiveRange(15, 20), reason: 'flat $i across');
          expect(down, inInclusiveRange(8, 13), reason: 'flat $i down');
        } else {
          expect(across, inInclusiveRange(18, 23), reason: 'round across');
          expect(down, inInclusiveRange(18, 23), reason: 'round down');
        }
      }
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'a flat highlighter stroke makes version 2 and reads back as flat',
    (tester) async {
      final key = await open(tester);
      await takePen(tester, KitPenKind.highlighterChisel);
      await draw(tester, [const Offset(100, 300), const Offset(200, 300)]);
      final document = key.currentState!.document;
      final marker = document.strokes.single;
      expect(marker.tool, InfiniteInkTool.highlighterChisel);
      expect(marker.tool.penKind, KitPenKind.highlighterChisel);
      // at its own opacity, yet version 2: version 1 has no flat highlighter
      expect(marker.style, const StrokeStyle());
      expect(document.version, 2);
      final json = document.toJson();
      expect(json['version'], 2);
      expect((json['strokes'] as List).single['tool'], 'highlighterChisel');
      final back = decode(json).strokes.single;
      expect(back.tool, InfiniteInkTool.highlighterChisel);
      expect(back.tool.nib, InkNib.chisel);
      expect(back.toJson(), marker.toJson());
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'a second finger during a partial erase brings every cut stroke back',
    (tester) async {
      final strokes = [
        line(
          'a',
          InfiniteInkTool.pen,
          const Offset(100, 200),
          const Offset(300, 200),
        ),
        line(
          'b',
          InfiniteInkTool.highlighter,
          const Offset(100, 260),
          const Offset(300, 260),
        ),
      ];
      final key = await open(
        tester,
        initial: InfiniteDocument(strokes: strokes),
      );
      stows.editorFingerDrawing.value = true;
      stows.eraserMode.value = EraserMode.partial;
      await press(tester, byKey('editor-tool-eraser'));
      final origin = tester.getTopLeft(surface);
      final finger = await tester.createGesture(
        kind: PointerDeviceKind.touch,
        pointer: 1,
      );
      await finger.down(origin + const Offset(150, 160));
      await finger.moveTo(origin + const Offset(150, 300));
      await tester.pump();
      // both cut while the finger goes
      expect(strokesPainter(tester).document.strokes, hasLength(4));

      final second = await tester.createGesture(
        kind: PointerDeviceKind.touch,
        pointer: 2,
      );
      await second.down(origin + const Offset(500, 400));
      await tester.pump();
      // shown whole again at once, and nothing to undo
      expect(
        strokesPainter(tester).document.strokes.map((s) => s.toJson()),
        strokes.map((s) => s.toJson()),
      );
      await finger.up();
      await second.up();
      await tester.pump();
      expect(
        key.currentState!.document.strokes.map((s) => s.toJson()),
        strokes.map((s) => s.toJson()),
      );
      expect(actionsOf(tester).lookup(AppActionIds.undo)!.enabled, isFalse);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('partial erase of a version 1 note keeps version 1', (
    tester,
  ) async {
    final key = await open(
      tester,
      initial: InfiniteDocument(
        strokes: [
          line(
            'pen',
            InfiniteInkTool.pen,
            const Offset(100, 200),
            const Offset(300, 200),
          ),
          line(
            'marker',
            InfiniteInkTool.highlighter,
            const Offset(100, 260),
            const Offset(300, 260),
            width: 12,
          ),
        ],
      ),
    );
    expect(key.currentState!.document.version, 1);
    stows.eraserMode.value = EraserMode.partial;
    await press(tester, byKey('editor-tool-eraser'));
    await draw(tester, const [
      Offset(200, 160),
      Offset(200, 230),
      Offset(200, 300),
    ]);
    final document = key.currentState!.document;
    expect(document.strokes, hasLength(4));
    expect(document.strokes.map((s) => s.tool).toSet(), {
      InfiniteInkTool.pen,
      InfiniteInkTool.highlighter,
    });
    expect(document.version, 1);
    final json = document.toJson();
    expect(json['version'], 1);
    for (final stroke in json['strokes'] as List) {
      expect((stroke as Map).keys.toSet(), {
        'id',
        'tool',
        'color',
        'width',
        'points',
      });
    }
    await tester.pumpWidget(const SizedBox());
  });
}
