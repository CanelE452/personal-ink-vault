import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_vault_core/ink_vault_core.dart';
import 'package:saber/components/canvas/pencil_shader.dart';
import 'package:saber/components/ink_ui/floating_bar/kit_floating_bar.dart';
import 'package:saber/components/kit/kit_icon.dart';
import 'package:saber/components/kit/kit_pen_art.dart';
import 'package:saber/components/kit/kit_pill.dart';
import 'package:saber/components/kit/kit_tokens.dart';
import 'package:saber/data/actions/app_action_ids.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/ink/hold_to_line.dart';
import 'package:saber/data/ink/ink_tool_state.dart';
import 'package:saber/data/ink/pen_kind.dart';
import 'package:saber/data/mcp/vault_mcp_bridge.dart';
import 'package:saber/data/mcp/vault_mcp_service.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/eraser.dart';
import 'package:saber/data/vault/infinite_document.dart';
import 'package:saber/data/vault/thumbnail_cache.dart';
import 'package:saber/data/vault/workspace_store.dart';
import 'package:saber/pages/workspace/infinite_canvas.dart';
import 'package:saber/pages/workspace/workspace_controller.dart';

import '../ink/legacy_notes.dart' show legacyPageSize;
import '../ink_ui/pen_panel_harness.dart' show iconNamed, sliderNumber;
import '../utils/paint_counts.dart';
import '../utils/test_mock_channel_handlers.dart';
import 'infinite_canvas_harness.dart';

/// The infinite note's new pens (stage 2 Task 27): a note whose strokes have
/// none of the new values stays version 1 with its bytes; one stroke with a
/// new pen, opacity or line makes it version 2, which the note, the MCP
/// check and the cover all read.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupMockPathProvider();
  setUpAll(PencilShader.init);

  final v1Bytes = Uint8List.fromList(
    File('test/ink/legacy/infinite_v1.json').readAsBytesSync(),
  );
  InfiniteDocument decode(List<int> bytes) => InfiniteDocument.fromJson(
    jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>,
  );
  Uint8List encode(InfiniteDocument document) =>
      Uint8List.fromList(utf8.encode(jsonEncode(document.toJson())));

  InfiniteStroke line(
    String id,
    InfiniteInkTool tool, {
    StrokeStyle style = const StrokeStyle(),
    int color = 0xffff0000,
  }) => InfiniteStroke(
    id: id,
    tool: tool,
    color: color,
    width: 6,
    style: style,
    points: const [
      InfinitePoint(0, 0, pressure: .5),
      InfinitePoint(120, 40, pressure: .8),
      InfinitePoint(240, 0, pressure: .6),
    ],
  );

  /// A body of [strokes] as the MCP tools take it.
  Map<String, dynamic> bodyOf(List<InfiniteStroke> strokes) =>
      InfiniteDocument(strokes: strokes).toJson();

  late Directory temp;
  late WorkspaceController controller;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('infinite-pens-');
    controller = WorkspaceController(
      await NoteRepository.open(
        Directory('${temp.path}/vault'),
        createFormatVersion: 2,
      ),
    );
  });
  tearDown(() async {
    await controller.flush();
    controller.dispose();
    await controller.repository.close().timeout(const Duration(seconds: 30));
    await temp.delete(recursive: true);
  });

  /// Saves [document] as the note's ink through the workspace and returns the
  /// bytes written and the document read back.
  Future<(Uint8List, InfiniteDocument)> saveAndLoad(
    InfiniteDocument document,
  ) async {
    final note = await controller.createNote(
      'Infinite',
      documentKind: VaultDocumentKind.infinite,
    );
    final session = controller.activeSession!;
    expect(session.note.id, note.id);
    await controller.saveInfinite(document, session: session);
    final head = (await controller.repository.heads(note.inkEntityId)).single;
    final files = await controller.repository.readFiles(head);
    final loaded = await controller.loadInfinite(session: session);
    return (files['infinite.json']!, loaded);
  }

  test(
    'a v1 infinite note opens and saves as version 1 with the same bytes',
    () async {
      final document = decode(v1Bytes);
      expect(document.strokes, hasLength(greaterThan(1)));
      for (final stroke in document.strokes) {
        expect(stroke.style, const StrokeStyle(), reason: stroke.id);
        expect(stroke.tool.inVersion1, isTrue, reason: stroke.id);
      }
      expect(document.version, 1);
      expect(document.toJson()['version'], 1);
      expect(encode(document), v1Bytes);
      // through the workspace's save and open as well
      final (written, loaded) = await saveAndLoad(document);
      expect(written, v1Bytes);
      expect(encode(loaded), v1Bytes);
    },
  );

  // the picture of the same note (the bytes are the test above's): the
  // finished strokes' layer of the split painters draws it as the legacy
  // test's picture (Task 1), which is made on Windows
  testWidgets('a v1 infinite note keeps its picture', (tester) async {
    FlavorConfig.setup();
    resetInkSettings();
    await mount(tester, initial: decode(v1Bytes), size: legacyPageSize);
    await expectLater(
      byKey('infinite-strokes'),
      matchesGoldenFile('../ink/goldens/legacy/infinite_v1.png'),
    );
    await tester.pumpWidget(const SizedBox());
  }, skip: !Platform.isWindows);

  test('one brush stroke makes it version 2 and reads back', () async {
    final v1 = decode(v1Bytes);
    final withBrush = InfiniteDocument(
      strokes: [...v1.strokes, line('brush', InfiniteInkTool.brush)],
    );
    expect(withBrush.version, 2);
    final json = withBrush.toJson();
    expect(json['version'], 2);
    final brush = (json['strokes'] as List).last as Map<String, dynamic>;
    expect(brush['tool'], 'brush');
    // a default brush stroke writes no style keys
    expect(brush.keys.toSet(), {'id', 'tool', 'color', 'width', 'points'});
    // the old strokes are written as before
    expect(
      jsonEncode((json['strokes'] as List).take(v1.strokes.length).toList()),
      jsonEncode(v1.toJson()['strokes']),
    );

    final (written, loaded) = await saveAndLoad(withBrush);
    expect(
      (jsonDecode(utf8.decode(written)) as Map<String, dynamic>)['version'],
      2,
    );
    expect(loaded.version, 2);
    expect(loaded.strokes.last.tool, InfiniteInkTool.brush);
    expect(loaded.strokes.last.style, const StrokeStyle());
    expect(encode(loaded), written);

    // each new value alone makes a v1 note version 2 and reads back
    final cases = <(InfiniteStroke, Map<String, Object>)>[
      (line('calli', InfiniteInkTool.calligraphy), {}),
      (line('pencil', InfiniteInkTool.pencil), {}),
      (line('fine', InfiniteInkTool.finePen), {}),
      (line('flat', InfiniteInkTool.highlighterChisel), {}),
      (
        line(
          'alpha',
          InfiniteInkTool.pen,
          style: const StrokeStyle(alpha: 128),
        ),
        {'op': 128},
      ),
      (
        line(
          'dash',
          InfiniteInkTool.finePen,
          style: const StrokeStyle(lineStyle: KitPenDash.dash),
        ),
        {'ls': 'dash'},
      ),
      (
        line(
          'angle',
          InfiniteInkTool.calligraphy,
          style: const StrokeStyle(nibAngle: 30),
        ),
        {'na': 30.0},
      ),
    ];
    for (final (stroke, keys) in cases) {
      final document = InfiniteDocument(strokes: [...v1.strokes, stroke]);
      final json = document.toJson();
      expect(json['version'], 2, reason: stroke.id);
      final written = (json['strokes'] as List).last as Map<String, dynamic>;
      expect(written['tool'], stroke.tool.name, reason: stroke.id);
      for (final MapEntry(:key, :value) in keys.entries) {
        expect(written[key], value, reason: '${stroke.id} $key');
      }
      final back = decode(encode(document));
      expect(back.version, 2, reason: stroke.id);
      expect(back.strokes.last.tool, stroke.tool, reason: stroke.id);
      expect(back.strokes.last.style, stroke.style, reason: stroke.id);
      expect(encode(back), encode(document), reason: stroke.id);
    }
  });

  test('the MCP check accepts version 2', () async {
    final service = VaultMcpService(controller);
    final context = VaultMcpCallContext(
      isActive: () => true,
      canWrite: () => true,
    );
    Future<Map<String, dynamic>> call(
      String operation,
      Map<String, dynamic> arguments,
    ) async => Map<String, dynamic>.from(
      await service.call(operation, arguments, context: context) as Map,
    );

    final body = bodyOf([
      line('brush', InfiniteInkTool.brush),
      line(
        'dash',
        InfiniteInkTool.finePen,
        style: const StrokeStyle(lineStyle: KitPenDash.dot),
      ),
    ]);
    expect(body['version'], 2);
    final created = await call('create_document', {
      'kind': 'infinite',
      'title': '무한',
      'body': body,
      'requestId': newId(),
    });
    final read = await call('read_document', {'noteId': created['noteId']});
    expect(read['body']['content'], body);

    // an update with version 2 is accepted too, and version 3 is not
    final next = bodyOf([
      line(
        'alpha',
        InfiniteInkTool.highlighter,
        style: const StrokeStyle(alpha: 200),
      ),
    ]);
    await call('update_document', {
      'noteId': created['noteId'],
      'target': 'body',
      'content': next,
      'expectedRevisionId': read['body']['revisionId'],
      'requestId': newId(),
    });
    final reread = await call('read_document', {'noteId': created['noteId']});
    expect(reread['body']['content'], next);
    await expectLater(
      call('update_document', {
        'noteId': created['noteId'],
        'target': 'body',
        'content': {...next, 'version': 3},
        'expectedRevisionId': reread['body']['revisionId'],
        'requestId': newId(),
      }),
      throwsA(
        isA<VaultMcpException>().having(
          (e) => e.code,
          'code',
          'invalid_arguments',
        ),
      ),
    );
  });

  testWidgets('the cover reads version 2', (tester) async {
    await tester.runAsync(() async {
      final store = WorkspaceStore(controller.repository);
      final cache = ThumbnailCache(Directory('${temp.path}/covers'));
      final note = await store.create(
        'Infinite',
        documentKind: VaultDocumentKind.infinite,
      );
      final document = InfiniteDocument(
        strokes: [
          InfiniteStroke(
            id: 'brush',
            tool: InfiniteInkTool.brush,
            color: 0xffff0000,
            width: 20,
            points: const [InfinitePoint(-300, -200), InfinitePoint(400, 300)],
          ),
        ],
      );
      expect(document.version, 2);
      await controller.repository.commit(
        entityId: note.inkEntityId,
        kind: EntityKind.ink,
        ownerNoteId: note.id,
        files: {'infinite.json': encode(document)},
        parentRevisionIds: [],
      );
      final file = await cache.getOrCreate(controller.repository, note);
      expect(file, isNotNull);
      final codec = await ui.instantiateImageCodec(await file!.readAsBytes());
      final image = (await codec.getNextFrame()).image;
      final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!
          .buffer
          .asUint8List();
      var red = 0;
      for (var i = 0; i < data.length; i += 4) {
        if (data[i] > 150 && data[i + 1] < 100 && data[i + 2] < 100) red++;
      }
      image.dispose();
      codec.dispose();
      expect(red, greaterThan(100));
    });
  });

  test(
    'a highlighter at the infinite default opacity keeps version 1',
    () async {
      final v1 = decode(v1Bytes);
      final marker = v1.strokes.firstWhere(
        (stroke) => stroke.tool == InfiniteInkTool.highlighter,
      );
      // a version 1 highlighter is the round one (Task 27 ruling)
      expect(marker.tool.penKind, KitPenKind.highlighterRound);
      final markerJson = jsonEncode(marker.toJson());
      InfiniteStroke withAlpha(InfiniteStroke stroke, int alpha) =>
          InfiniteStroke(
            id: stroke.id,
            tool: stroke.tool,
            color: stroke.color,
            width: stroke.width,
            points: stroke.points,
            style: StrokeStyle(alpha: alpha),
          );
      InfiniteDocument replaced(InfiniteStroke stroke) => InfiniteDocument(
        strokes: [
          for (final s in v1.strokes)
            if (s.id == stroke.id) stroke else s,
        ],
      );

      // 77 of 255 is the 0.3 the infinite note draws its highlighter with
      expect(infiniteHighlighterAlpha, 77);
      final atDefault = withAlpha(marker, infiniteHighlighterAlpha);
      expect(
        atDefault.style.needsNewVersion(infiniteHighlighterAlpha),
        isFalse,
      );
      expect(jsonEncode(atDefault.toJson()), markerJson);
      expect(replaced(atDefault).version, 1);
      expect(encode(replaced(atDefault)), v1Bytes);

      // a pen at full opacity is its default too
      final pen = v1.strokes.firstWhere(
        (stroke) => stroke.tool == InfiniteInkTool.pen,
      );
      expect(encode(replaced(withAlpha(pen, 255))), v1Bytes);

      // the editor's highlighter default (100) is not the infinite one
      final editorDefault = withAlpha(marker, 100);
      final document = replaced(editorDefault);
      expect(document.version, 2);
      final json = document.toJson();
      final written = (json['strokes'] as List).firstWhere(
        (s) => (s as Map)['id'] == marker.id,
      ) as Map<String, dynamic>;
      expect(written['op'], 100);
      expect(
        decode(encode(document)).strokes
            .firstWhere((s) => s.id == marker.id)
            .style
            .alpha,
        100,
      );
    },
  );

  // Part B: the canvas. The infinite note on a screen, its settings back to
  // their defaults first.
  Future<GlobalKey<InfiniteCanvasState>> open(
    WidgetTester tester, {
    InfiniteDocument initial = const InfiniteDocument.empty(),
    InfiniteViewport initialViewport = const InfiniteViewport(),
    Size size = const Size(800, 600),
  }) {
    FlavorConfig.setup();
    resetInkSettings();
    return mount(
      tester,
      initial: initial,
      initialViewport: initialViewport,
      size: size,
    );
  }

  /// The note's ink host as its floating bar and pen window see it.
  InkToolHost hostOf(WidgetTester tester) =>
      tester.widget<KitFloatingBar>(find.byType(KitFloatingBar)).host;

  KitPenKind? inHand(WidgetTester tester) =>
      penKindOf(hostOf(tester).toolState.tool);

  testWidgets('partial erase splits an infinite stroke', (tester) async {
    final long = InfiniteStroke(
      id: 'long',
      tool: InfiniteInkTool.finePen,
      color: 0xff112233,
      width: 4,
      style: const StrokeStyle(lineStyle: KitPenDash.dash),
      points: [
        for (var x = 100.0; x <= 300; x += 20)
          InfinitePoint(x, 200, pressure: .6),
      ],
    );
    final key = await open(tester, initial: InfiniteDocument(strokes: [long]));
    stows.eraserMode.value = EraserMode.partial;
    await press(tester, byKey('editor-tool-eraser'));
    // one drag: down across the stroke at x 150, along under it, back up
    // across it at 250
    await draw(tester, const [
      Offset(150, 160),
      Offset(150, 200),
      Offset(150, 240),
      Offset(250, 240),
      Offset(250, 200),
      Offset(250, 160),
    ]);
    final pieces = key.currentState!.document.strokes;
    expect(pieces, hasLength(3));
    // the eraser's 10 and the stroke's half width 2 cut out at each crossing
    final ends = [
      for (final piece in pieces) (piece.points.first.x, piece.points.last.x),
    ];
    expect(ends[0].$1, 100);
    expect(ends[0].$2, closeTo(138, 1e-6));
    expect(ends[1].$1, closeTo(162, 1e-6));
    expect(ends[1].$2, closeTo(238, 1e-6));
    expect(ends[2].$1, closeTo(262, 1e-6));
    expect(ends[2].$2, 300);
    for (final piece in pieces) {
      expect(
        (piece.tool, piece.color, piece.width, piece.style),
        (long.tool, long.color, long.width, long.style),
      );
      expect(piece.points.map((p) => p.y), everyElement(closeTo(200, 1e-9)));
      expect(
        piece.points.map((p) => p.pressure),
        everyElement(closeTo(.6, 1e-9)),
      );
    }
    expect(pieces.map((p) => p.id).toSet(), hasLength(3));
    expect(pieces.map((p) => p.id), isNot(contains('long')));

    // the whole drag is one step back, as the stroke eraser's
    await tester.tap(byKey('floating-bar-undo'));
    await tester.pump();
    expect(key.currentState!.document.strokes.single.toJson(), long.toJson());
    expect(actionsOf(tester).lookup(AppActionIds.undo)!.enabled, isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('changing the colour repaints only the stroke being drawn', (
    tester,
  ) async {
    final key = await open(
      tester,
      initial: InfiniteDocument(strokes: [stroke(x: 100, y: 300)]),
    );
    RenderRepaintBoundary layer(String name) =>
        tester.renderObject<RenderRepaintBoundary>(byKey(name));
    final finished = layer('infinite-strokes');
    final before = paintCounts(finished);

    await press(tester, byKey('floating-bar-colour-3'));
    expectNotPainted(finished, before);

    final origin = tester.getTopLeft(surface);
    final gesture = await tester.createGesture(
      kind: PointerDeviceKind.stylus,
      pointer: 4,
    );
    await gesture.down(origin + const Offset(100, 200));
    await tester.pump();
    await gesture.moveTo(origin + const Offset(160, 200));
    await tester.pump();
    final drawing = paintCounts(layer('infinite-active'));
    await gesture.moveTo(origin + const Offset(200, 220));
    await tester.pump();
    // each move paints the stroke's own layer again, not the finished ones
    expect(
      identical(
        paintCounts(layer('infinite-active')).layers.first,
        drawing.layers.first,
      ),
      isFalse,
    );
    expectNotPainted(finished, before);
    // in the colour just picked
    final colour = KitTokens.floatingBarDefaultColors[3];
    final active = tester
        .widget<CustomPaint>(
          find.descendant(
            of: byKey('infinite-active'),
            matching: find.byType(CustomPaint),
          ),
        )
        .painter!;
    expect(
      (Canvas canvas) => active.paint(canvas, const Size(800, 500)),
      paints..line(color: colour),
    );

    await gesture.up();
    await tester.pump();
    expect(
      identical(paintCounts(finished).layers.first, before.layers.first),
      isFalse,
      reason: 'the finished strokes painted again for the new one',
    );
    expect(key.currentState!.document.strokes.last.color, colour.toARGB32());
    await tester.pumpWidget(const SizedBox());
  });

  test('infinite_canvas does not import pages/editor', () {
    final import = RegExp(r'''^\s*(?:import|export)\s+['"]([^'"]+)['"]''');
    for (final path in const [
      'lib/pages/workspace/infinite_canvas.dart',
      'lib/pages/workspace/infinite_ink_adapter.dart',
      'lib/pages/workspace/infinite_painters.dart',
    ]) {
      final file = File(path);
      expect(file.existsSync(), isTrue, reason: path);
      final uris = [
        for (final line in file.readAsLinesSync())
          if (import.firstMatch(line) case final m?) m.group(1)!,
      ];
      expect(
        uris.where((uri) => uri.contains('pages/editor/')),
        isEmpty,
        reason: path,
      );
    }
  });

  testWidgets('the infinite note turns a held stroke into a line', (
    tester,
  ) async {
    // at twice the size: the pen may wander 8 px on the screen, 4 in the note
    final key = await open(
      tester,
      initialViewport: const InfiniteViewport(scale: 2),
    );
    final origin = tester.getTopLeft(surface);
    Future<TestGesture> start(Offset at) async {
      final gesture = await tester.createGesture(
        kind: PointerDeviceKind.stylus,
        pointer: 5,
      );
      await gesture.down(origin + at);
      return gesture;
    }

    // moved 12 px just before the wait ends: the wait starts again, and a
    // stroke lifted soon after stays freehand
    var gesture = await start(const Offset(100, 300));
    await gesture.moveTo(origin + const Offset(140, 330));
    await gesture.moveTo(origin + const Offset(180, 290));
    await tester.pump(holdToLineDelay - const Duration(milliseconds: 100));
    await gesture.moveTo(origin + const Offset(192, 290));
    await tester.pump(const Duration(milliseconds: 200));
    await gesture.moveTo(origin + const Offset(230, 300));
    await gesture.up();
    await tester.pump();
    expect(key.currentState!.document.strokes.single.points, hasLength(5));

    // held still for the wait: a line from the first point, its end
    // following the pen
    gesture = await start(const Offset(100, 400));
    await gesture.moveTo(origin + const Offset(140, 430));
    await gesture.moveTo(origin + const Offset(180, 390));
    await tester.pump(holdToLineDelay);
    await gesture.moveTo(origin + const Offset(260, 410));
    await gesture.up();
    await tester.pump();
    expect(
      key.currentState!.document.strokes.last.points.map((p) => p.offset),
      const [Offset(50, 200), Offset(130, 205)],
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the seven pens each draw their own shape and make version 2', (
    tester,
  ) async {
    // four times the size, so the dotted line's gaps are 8 px
    final key = await open(
      tester,
      size: const Size(800, 700),
      initialViewport: const InfiniteViewport(scale: 4),
    );
    const kinds = KitPenKind.values;
    double rowOf(int i) => 150.0 + 70 * i;
    for (final (i, kind) in kinds.indexed) {
      await takePen(tester, kind);
      expect(inHand(tester), kind);
      if (kind == KitPenKind.finePen) {
        hostOf(tester).setLineStyle(KitPenDash.dot);
      }
      await draw(tester, [
        for (var x = 100.0; x <= 400; x += 20) Offset(x, rowOf(i)),
      ]);
    }
    final document = key.currentState!.document;
    expect(document.strokes.map((s) => s.tool), [
      for (final kind in kinds) infiniteToolOf(kind),
    ]);
    expect(document.strokes.first.needsVersion2, isFalse);
    expect(document.version, 2);
    final fine = kinds.indexOf(KitPenKind.finePen);
    expect(document.strokes[fine].style.lineStyle, KitPenDash.dot);

    // the picture: ink along each pen's row; the dotted fine pen leaves
    // gaps along its line, the fine-nib pen none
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
    // darker than the paper (sum 743) and its dots (628)
    bool inked(int x, int y) {
      final i = (y * width + x) * 4;
      return pixels[i] + pixels[i + 1] + pixels[i + 2] < 600;
    }

    for (final (i, kind) in kinds.indexed) {
      final y = rowOf(i).round();
      var ink = 0;
      for (var x = 100; x <= 400; x++) {
        for (var dy = -4; dy <= 4; dy++) {
          if (inked(x, y + dy)) ink++;
        }
      }
      expect(ink, greaterThan(300), reason: kind.name);
    }
    int gaps(int i) {
      final y = rowOf(i).round();
      var gaps = 0;
      var was = true;
      for (var x = 120; x <= 380; x++) {
        final now = inked(x, y);
        if (was && !now) gaps++;
        was = now;
      }
      return gaps;
    }

    expect(gaps(fine), greaterThan(5));
    expect(gaps(kinds.indexOf(KitPenKind.fountain)), 0);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    "a highlighter set back to 100 % in the pen window is the infinite note's own, version 1",
    (tester) async {
      final key = await open(tester);
      // the round highlighter, the one a version 1 note has
      await takePen(tester, KitPenKind.highlighterRound);
      expect(hostOf(tester).toolState.alpha, infiniteHighlighterAlpha);
      // its window: 100 % is the infinite highlighter's 77 of 255
      await press(tester, byKey('floating-bar-slot-highlighter'));
      final opacity = byKey('pen-panel-opacity');
      await tester.ensureVisible(opacity);
      await tester.pumpAndSettle();
      expect(sliderNumber(tester, opacity), '100');
      await tester.tap(
        find.descendant(of: opacity, matching: iconNamed(KitIconName.minus)),
      );
      await tester.pumpAndSettle();
      expect(sliderNumber(tester, opacity), '90');
      expect(hostOf(tester).toolState.alpha, 69);
      await tester.tap(
        find.descendant(of: opacity, matching: iconNamed(KitIconName.plus)),
      );
      await tester.pumpAndSettle();
      expect(sliderNumber(tester, opacity), '100');
      expect(hostOf(tester).toolState.alpha, infiniteHighlighterAlpha);
      await tester.tapAt(const Offset(780, 580));
      await tester.pumpAndSettle();

      await draw(tester, [const Offset(100, 300), const Offset(200, 300)]);
      final marker = key.currentState!.document.strokes.single;
      expect(marker.tool, InfiniteInkTool.highlighter);
      expect(marker.style, const StrokeStyle());
      expect(marker.toJson().containsKey('op'), isFalse);
      expect(key.currentState!.document.version, 1);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('the floating bar rings only the slot of the pen in hand', (
    tester,
  ) async {
    await open(tester);
    (bool, bool) ringed() => (
      tester.widget<KitPillButton>(byKey('floating-bar-slot-pen')).selected,
      tester
          .widget<KitPillButton>(byKey('floating-bar-slot-highlighter'))
          .selected,
    );
    expect(ringed(), (true, false));
    await takePen(tester, KitPenKind.highlighterRound);
    expect(inHand(tester), KitPenKind.highlighterRound);
    expect(ringed(), (false, true));
    // the flat highlighter, chosen in the same slot's window
    await takePen(tester, KitPenKind.highlighterChisel);
    expect(inHand(tester), KitPenKind.highlighterChisel);
    expect(byKey('kit-pen-panel'), findsNothing);
    expect(ringed(), (false, true));
    await takePen(tester, KitPenKind.pencil);
    expect(ringed(), (true, false));
    await tester.pumpWidget(const SizedBox());
  });
}
