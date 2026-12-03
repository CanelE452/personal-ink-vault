import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_quill/flutter_quill.dart'
    show FlutterQuillLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_vault_core/ink_vault_core.dart';
import 'package:saber/components/canvas/canvas_gesture_detector.dart';
import 'package:saber/components/canvas/interactive_canvas.dart';
import 'package:saber/components/canvas/pencil_shader.dart';
import 'package:saber/components/kit/kit_pen_art.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/ink/ink_timing.dart';
import 'package:saber/data/planner/handwriting_recognizer.dart';
import 'package:saber/data/planner/planner_models.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/eraser.dart';
import 'package:saber/data/tools/highlighter.dart';
import 'package:saber/data/tools/pen.dart';
import 'package:saber/data/tools/pencil.dart';
import 'package:saber/data/tools/select.dart';
import 'package:saber/data/vault/library_store.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/editor/editor.dart';
import 'package:saber/pages/editor/ink_timing_replay.dart';
import 'package:sbn/tool_id.dart';

import '../utils/test_mock_channel_handlers.dart';

/// The pen and finger settings the replay may touch while it plays.
Object _settings() => (
  tool: stows.lastTool.value,
  family: stows.lastPenFamily.value,
  highlighter: stows.lastHighlighterKind.value,
  finger: stows.editorFingerDrawing.value,
  line: stows.finePenLineStyle.value,
  straight: stows.straightLineByPen.value,
  axis: stows.axisLockByPen.value,
);

/// The measurement replay in a real editor, on the test's clock: the stylus
/// events reach the page through the editor's input, the page pans, the
/// replay stays in the measurement note's editor, and it leaves the pen and
/// finger settings as they were. Frame times are not reported in tests, so
/// the results count no frames; their names and order are checked.
void main() {
  setUpAll(PencilShader.init);

  late Directory temp;
  late NoteRepository repository;
  late String folderId;
  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('ink-timing-editor-');
    repository = await NoteRepository.open(
      Directory('${temp.path}/vault'),
      createFormatVersion: 2,
    );
  });
  tearDownAll(() async {
    await repository.close().timeout(const Duration(seconds: 30));
    await temp.delete(recursive: true);
  });

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    setupMockPathProvider();
    setupMockPrinting();
    setupMockWindowManager();
    FlavorConfig.setup();
    await FileManager.init();
  });

  /// A replay that hands each result's name to [write]; it knows the 측정
  /// folder of [repository] (the first one makes it).
  Future<InkTimingReplay> replayFor(
    WidgetTester tester,
    Future<void> Function(String name) write, {
    void Function(InkStepResult result)? onStep,
    void Function(InkTimingResult result)? onFrames,
  }) async {
    final replay = InkTimingReplay(
      enabled: true,
      write: (result) {
        onFrames?.call(result);
        return write(result.name);
      },
      writeSteps: (result) async {
        onStep?.call(result);
        await write(result.name);
      },
    );
    addTearDown(replay.cancel);
    await tester.runAsync(() async {
      await replay.seedNotes(repository, directory: temp);
      folderId = (await LibraryStore(repository).listFolders()).single.id;
    });
    return replay;
  }

  const size = Size(1000, 1600);

  Widget app(
    InkTimingNote note, {
    Key? key,
    HandwritingRecognizer? recognizer,
  }) {
    final path = '/ink-timing-${note.name}-$key';
    final editor = Editor(
      key: key,
      path: path,
      loadSnapshot: () async => buildTimingNote(note, filePath: path),
      onSaveSnapshot: (_, _) async {},
    );
    return MediaQuery(
      data: const MediaQueryData(size: size),
      child: TranslationProvider(
        child: MaterialApp(
          localizationsDelegates: const [FlutterQuillLocalizations.delegate],
          home: recognizer == null
              ? editor
              : HandwritingRecognizerScope(
                  recognizer: recognizer,
                  child: editor,
                ),
        ),
      ),
    );
  }

  /// The settings the test itself sets up go back to their defaults after
  /// it, once its own checks have run.
  void setUpSettings() {
    stows.pageToolbarLayout.value = const [];
    stows.lastTool.value = stows.lastTool.defaultValue;
    addTearDown(() {
      stows.pageToolbarLayout.value = stows.pageToolbarLayout.defaultValue;
      stows.lastTool.value = stows.lastTool.defaultValue;
      stows.lastPenFamily.value = stows.lastPenFamily.defaultValue;
      stows.lastHighlighterKind.value = stows.lastHighlighterKind.defaultValue;
      stows.editorFingerDrawing.value = stows.editorFingerDrawing.defaultValue;
      stows.autoDisableFingerDrawingWhenStylusDetected.value =
          stows.autoDisableFingerDrawingWhenStylusDetected.defaultValue;
      stows.hideFingerDrawingToggle.value =
          stows.hideFingerDrawingToggle.defaultValue;
      stows.finePenLineStyle.value = stows.finePenLineStyle.defaultValue;
      stows.straightLineByPen.value = stows.straightLineByPen.defaultValue;
      Pen.currentPen = Pen.fountainPen();
      Pencil.currentPencil = Pencil();
      Highlighter.currentHighlighter = Highlighter();
    });
  }

  Future<EditorState> mountEditor(
    WidgetTester tester,
    InkTimingNote note, {
    HandwritingRecognizer? recognizer,
  }) async {
    setUpSettings();
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      app(note, key: const ValueKey('a'), recognizer: recognizer),
    );
    await tester.pumpAndSettle();
    return tester.state<EditorState>(find.byType(Editor));
  }

  /// The editor on screen, found without the tester (the replay asks from
  /// its timers, inside a pump).
  EditorState? editorOnScreen(WidgetTester tester) {
    final element = find.byType(Editor).evaluate().singleOrNull;
    return (element as StatefulElement?)?.state as EditorState?;
  }

  /// Starts the replay of [note] with [editor] as the editor on screen, and
  /// moves the test's clock on until it logs its end; gives its
  /// `PIV_REPLAY` lines. [after] runs once, [at] into the replay.
  Future<List<String>> play(
    WidgetTester tester,
    InkTimingReplay replay,
    InkTimingNote note,
    EditorState? Function() editor, {
    Duration? at,
    Future<void> Function()? after,
    void Function()? eachPump,
  }) async {
    final lines = <String>[];
    final print = debugPrint;
    debugPrint = (message, {wrapWidth}) {
      if (message != null && message.startsWith('PIV_REPLAY')) {
        lines.add(message);
      }
    };
    try {
      expect(
        replay.noteLoaded(
          title: note.title,
          folderId: folderId,
          editor: editor,
        ),
        isTrue,
      );
      const step = Duration(milliseconds: 100);
      for (var i = 0; i < 3000; i++) {
        await tester.pump(step);
        eachPump?.call();
        if (at != null && after != null && step * (i + 1) == at) {
          await after();
        }
        if (lines.any(
          (line) =>
              line.startsWith('PIV_REPLAY ${note.name} ') &&
              !line.endsWith(' start'),
        )) {
          return lines;
        }
      }
      fail('the replay did not end: $lines');
    } finally {
      debugPrint = print;
    }
  }

  testWidgets('on the empty note each pen draws one long stroke, undone after; '
      'the pen in hand and every setting come back', (tester) async {
    late EditorState editor;
    final drawn = <(String, ToolId, KitPenDash, int)>[];
    // what a start after a kill would put back, read while it plays
    final restore = File('${temp.path}/ink-timing/restore.json');
    final kept = <Object?>[];
    final replay = await replayFor(tester, (name) async {
      kept.add(jsonDecode(restore.readAsStringSync()));
      final stroke = editor.coreInfo.pages.first.strokes.single;
      drawn.add((
        name,
        stroke.toolId,
        stroke.style.lineStyle,
        stroke.points.length,
      ));
    });
    editor = await mountEditor(tester, InkTimingNote.empty);
    // the eraser in hand, settings that are not the defaults, and a stylus
    // that switches finger drawing off when it lands
    editor.currentTool = Eraser();
    stows.lastPenFamily.value = ToolId.ballpointPen;
    stows.lastHighlighterKind.value = KitPenKind.highlighterRound.previewId;
    stows.finePenLineStyle.value = KitPenDash.dot;
    stows.straightLineByPen.value = {'pen': true, 'hlchisel': true};
    stows.editorFingerDrawing.value = true;
    stows.autoDisableFingerDrawingWhenStylusDetected.value = true;
    stows.hideFingerDrawingToggle.value = false;
    final inHand = editor.currentTool;
    final beforeEraser = editor.lastNonEraserTool;
    final before = _settings();
    var lineWrites = 0, straightWrites = 0;
    void lineWritten() => lineWrites++;
    void straightWritten() => straightWrites++;
    stows.finePenLineStyle.addListener(lineWritten);
    stows.straightLineByPen.addListener(straightWritten);
    addTearDown(() {
      stows.finePenLineStyle.removeListener(lineWritten);
      stows.straightLineByPen.removeListener(straightWritten);
    });
    // the replay's stylus events, in the order they came
    final times = <Duration>[];
    void route(PointerEvent event) {
      if (event.kind == PointerDeviceKind.stylus) times.add(event.timeStamp);
    }

    GestureBinding.instance.pointerRouter.addGlobalRoute(route);
    addTearDown(
      () => GestureBinding.instance.pointerRouter.removeGlobalRoute(route),
    );

    final lines = await play(tester, replay, InkTimingNote.empty, () => editor);

    expect(lines, ['PIV_REPLAY empty start', 'PIV_REPLAY empty done']);
    expect(
      [for (final (name, tool, line, _) in drawn) (name, tool, line)],
      [
        ('draw-fountain', ToolId.fountainPen, KitPenDash.solid),
        ('draw-calli', ToolId.calligraphyPen, KitPenDash.solid),
        ('draw-brush', ToolId.brush, KitPenDash.solid),
        ('draw-pen-dash', ToolId.ballpointPen, KitPenDash.dash),
        ('draw-hlchisel', ToolId.highlighter, KitPenDash.solid),
      ],
    );
    // the whole stroke, not a line from 「멈추면 직선」 or the straight line
    for (final (name, _, _, points) in drawn) {
      expect(points, greaterThan(2900), reason: name);
    }
    expect(editor.coreInfo.pages.first.strokes, isEmpty);
    expect(identical(editor.currentTool, inHand), isTrue);
    // the eraser gives back the tool before it, not a replay pen
    expect(identical(editor.lastNonEraserTool, beforeEraser), isTrue);
    expect(_settings(), before);
    // at each of the five pens, the settings from before the first
    expect(
      kept,
      List.filled(5, {
        'lastTool': 'eraser',
        'lastPenFamily': 'ballpointPen',
        'lastHighlighterKind': 'hlround',
        'editorFingerDrawing': true,
      }),
    );
    expect(restore.existsSync(), isFalse);
    // the dashed line and the freehand highlighter are the replay's own
    // pens: the fine pen's line and the straight lines are never written
    expect(lineWrites, 0);
    expect(straightWrites, 0);
    // the event times only go forward, from one stroke to the next too
    expect(times.length, greaterThan(5 * 2900));
    for (var i = 1; i < times.length; i++) {
      expect(times[i], greaterThan(times[i - 1]), reason: 'event $i');
    }
  });

  testWidgets('after the replay the calligraphy pen and the brush picked in '
      'that editor are the user\'s own', (tester) async {
    final replay = await replayFor(tester, (_) async {});
    stows.floatingBarPosition.value = 'top';
    stows.lastCalligraphyPenOptions.value = Pen.calligraphyPenOptions.copyWith(
      size: 12,
    );
    stows.lastBrushOptions.value = Pen.brushPenOptions.copyWith(size: 22);
    addTearDown(() {
      for (final stow in [
        stows.floatingBarPosition,
        stows.lastCalligraphyPenOptions,
        stows.lastBrushOptions,
      ]) {
        stow.value = stow.defaultValue;
      }
    });
    final editor = await mountEditor(tester, InkTimingNote.empty);
    Finder key(String k) => find.byKey(ValueKey(k));

    await play(tester, replay, InkTimingNote.empty, () => editor);
    await tester.pumpAndSettle();

    // the brush from the pen window the bar's pen slot opens
    await tester.tap(key('floating-bar-slot-pen'));
    await tester.pumpAndSettle();
    await tester.tap(key('pen-panel-pen-${KitPenKind.brush.previewId}'));
    await tester.pumpAndSettle();
    await tester.tap(key('pen-panel-close'));
    await tester.pumpAndSettle();
    expect((editor.currentTool as Pen).options.size, 22);
    expect(identical(Pen.currentPen, editor.currentTool), isTrue);
    // the calligraphy pen from the pen panel (the slot in hand opens it)
    await tester.tap(key('floating-bar-slot-pen'));
    await tester.pumpAndSettle();
    await tester.tap(key('pen-panel-pen-${KitPenKind.calligraphy.previewId}'));
    await tester.pumpAndSettle();
    expect(editor.currentTool.toolId, ToolId.calligraphyPen);
    expect((editor.currentTool as Pen).options.size, 12);
    expect(identical(Pen.currentPen, editor.currentTool), isTrue);
    editor.cancelAutosaveAndMarkSaved();
  });

  for (final at in const [Duration(seconds: 1), Duration(seconds: 5)]) {
    testWidgets('another note opened ${at.inSeconds} s into the replay stops '
        'it and gets no stroke', (tester) async {
      final replay = await replayFor(tester, (_) async {});
      await mountEditor(tester, InkTimingNote.empty);
      final before = _settings();
      late EditorState other;
      late Object otherInHand;
      final lines = await play(
        tester,
        replay,
        InkTimingNote.empty,
        () => editorOnScreen(tester),
        at: at,
        after: () async {
          // the workspace puts another note's editor where this one was
          await tester.pumpWidget(
            app(InkTimingNote.empty, key: const ValueKey('b')),
          );
          await tester.pump();
          other = editorOnScreen(tester)!;
          otherInHand = other.currentTool;
        },
      );

      printOnFailure('$lines');
      expect(lines.first, 'PIV_REPLAY empty start');
      expect(lines.last, startsWith('PIV_REPLAY empty stopped: '));
      // nothing of the replay in the other note, also after more time
      await tester.pump(const Duration(seconds: 30));
      expect(other.coreInfo.pages.first.strokes, isEmpty);
      expect(identical(other.currentTool, otherInHand), isTrue);
      expect(
        tester
            .widget<InteractiveCanvasViewer>(
              find.byType(InteractiveCanvasViewer),
            )
            .transformationController!
            .value,
        Matrix4.identity(),
      );
      expect(_settings(), before);
    });
  }

  testWidgets('a replay stops once the editor on screen is another, also while '
      'its own is still there', (tester) async {
    final replay = await replayFor(tester, (_) async {});
    final editor = await mountEditor(tester, InkTimingNote.empty);
    final before = _settings();
    final inHand = editor.currentTool;
    // the host now gives an editor that is not the one the replay started in
    final another = Editor(path: '/another').createState() as EditorState;
    EditorState? onScreen = editor;
    final lines = await play(
      tester,
      replay,
      InkTimingNote.empty,
      () => onScreen,
      at: const Duration(seconds: 5),
      after: () async => onScreen = another,
    );

    expect(lines, [
      'PIV_REPLAY empty start',
      'PIV_REPLAY empty stopped: the note closed during draw-fountain',
    ]);
    await tester.pump(const Duration(seconds: 30));
    // the stroke under way was cut short and taken away, the pen is back
    expect(editor.coreInfo.pages.first.strokes, isEmpty);
    expect(identical(editor.currentTool, inHand), isTrue);
    expect(_settings(), before);
  });

  testWidgets('the strokes note pans down and back at 100% and 300%', (
    tester,
  ) async {
    final written = <String>[];
    final replay = await replayFor(tester, (name) async => written.add(name));
    final editor = await mountEditor(tester, InkTimingNote.strokes);
    final transform = tester
        .widget<InteractiveCanvasViewer>(find.byType(InteractiveCanvasViewer))
        .transformationController!;
    var deepest = 0.0;
    var largest = 0.0;
    void track() {
      deepest = min(deepest, transform.value.getTranslation().y);
      largest = max(largest, transform.value.getMaxScaleOnAxis());
    }

    transform.addListener(track);
    addTearDown(() => transform.removeListener(track));
    final lines = await play(
      tester,
      replay,
      InkTimingNote.strokes,
      () => editor,
    );

    expect(lines, ['PIV_REPLAY strokes start', 'PIV_REPLAY strokes done']);
    expect(written, ['pan-strokes-100', 'pan-strokes-300']);
    // three pages of about 1,400 each, three times as tall at 300%
    expect(deepest, lessThan(-3 * 3 * 1400 + 1600 + 100));
    expect(largest, 3);
    expect(transform.value, Matrix4.identity());
  });

  testWidgets('in single page view the replay stops and measures nothing', (
    tester,
  ) async {
    final written = <String>[];
    final replay = await replayFor(tester, (name) async => written.add(name));
    final editor = await mountEditor(tester, InkTimingNote.strokes);
    expect(
      tester
          .state<CanvasGestureDetectorState>(find.byType(CanvasGestureDetector))
          .setSinglePageMode(true),
      isTrue,
    );
    await tester.pump();
    final lines = await play(
      tester,
      replay,
      InkTimingNote.strokes,
      () => editor,
    );

    expect(lines, [
      'PIV_REPLAY strokes start',
      'PIV_REPLAY strokes stopped: single page view',
    ]);
    expect(written, isEmpty);
  });

  var routed = false, upSeen = false;
  // each test adds the route again (its tear-down removes it)
  setUp(() => routed = upSeen = false);
  void noteUp(PointerEvent event) {
    if (event is PointerUpEvent) upSeen = true;
  }

  /// The engine reports three frames with their numbers, as it does on a
  /// device (tests get no frame times of their own): the frame already
  /// begun (50 ms), the next one (5 ms build, 3 ms raster) and the one
  /// after (70 ms). A recording that began at this frame and was marked
  /// ended there counts only the next one.
  void reportFrame() {
    // frames come once after each lift of the stylus, as a device reports
    // the one frame that follows it
    if (!routed) {
      routed = true;
      GestureBinding.instance.pointerRouter.addGlobalRoute(noteUp);
      addTearDown(
        () => GestureBinding.instance.pointerRouter.removeGlobalRoute(noteUp),
      );
    }
    if (!upSeen) return;
    upSeen = false;
    final now =
        SchedulerBinding.instance.platformDispatcher.frameData.frameNumber;
    FrameTiming frame(int number, int buildMs, int rasterMs) => FrameTiming(
      vsyncStart: 0,
      buildStart: 1000,
      buildFinish: 1000 + buildMs * 1000,
      rasterStart: 1000 + buildMs * 1000,
      rasterFinish: 1000 + (buildMs + rasterMs) * 1000,
      rasterFinishWallTime: 1000 + (buildMs + rasterMs) * 1000,
      frameNumber: number,
    );
    SchedulerBinding.instance.platformDispatcher.onReportTimings?.call([
      frame(now, 50, 50),
      frame(now + 1, 5, 3),
      frame(now + 2, 70, 70),
    ]);
  }

  testWidgets('the 2,000-stroke note: the eraser, the lasso and the resize '
      'drag are measured, and the page, the tool and the eraser kind come '
      'back', (tester) async {
    late EditorState editor;
    final steps = <InkStepResult>[];
    final written = <String>[];
    final restore = File('${temp.path}/ink-timing/restore.json');
    final kept = <Object?>[];
    final lifted = <InkTimingResult>[];
    final replay = await replayFor(
      tester,
      (name) async {
        written.add(name);
        kept.add(jsonDecode(restore.readAsStringSync()));
      },
      onStep: steps.add,
      onFrames: (result) {
        if (result.name == 'erase-lift-2000') lifted.add(result);
      },
    );
    editor = await mountEditor(tester, InkTimingNote.page2000);
    final page = editor.coreInfo.pages.first;
    final before = [...page.strokes];
    expect(before, hasLength(2000));
    stows.eraserMode.value = EraserMode.lasso;
    final inHand = editor.currentTool;
    final settings = _settings();

    final lines = await play(
      tester,
      replay,
      InkTimingNote.page2000,
      () => editor,
      eachPump: reportFrame,
    );

    expect(lines, ['PIV_REPLAY page2000 start', 'PIV_REPLAY page2000 done']);
    expect(written, replay.stepNames(InkTimingNote.page2000));
    // every result is written while the settings are kept for a restart
    expect(kept, everyElement(containsPair('eraserMode', 'lasso')));
    final byName = {for (final step in steps) step.name: step};
    // about one pointer move for each of the 1,200 points
    expect(byName['erase-partial-move-2000']!.count, greaterThan(1100));
    // the lift: the handler alone, and the delay the user sees, which is
    // the handler plus the frame after it (5 ms build, 3 ms raster here)
    final handler = byName['lasso-select-handler-2000']!;
    final visible = byName['lasso-select-visible-2000']!;
    expect((handler.count, handler.picked), (5, 2000));
    expect((visible.count, visible.picked), (5, 2000));
    expect(visible.p50, closeTo(handler.p50 + 8, 1e-9));
    expect(visible.max, closeTo(handler.max + 8, 1e-9));
    expect(byName['erase-lift-handler-2000']!.count, 1);
    // the one frame after the eraser lifts
    expect(lifted.single.frames, 1);
    expect(lifted.single.buildP95, 5);
    expect(lifted.single.rasterP95, 3);
    expect(byName['resize-end-500']!.count, 1);
    expect(byName['resize-end-500']!.picked, 500);
    expect(editor.coreInfo.pages.first.strokes, before);
    expect(identical(editor.currentTool, inHand), isTrue);
    expect(Select.currentSelect.doneSelecting, isFalse);
    expect(stows.eraserMode.value, EraserMode.lasso);
    expect(_settings(), settings);
    expect(restore.existsSync(), isFalse);
    expect(
      tester
          .widget<InteractiveCanvasViewer>(find.byType(InteractiveCanvasViewer))
          .transformationController!
          .value,
      Matrix4.identity(),
    );
  });

  testWidgets('a resize drag that resizes nothing writes no resize rows', (
    tester,
  ) async {
    final steps = <InkStepResult>[];
    final written = <String>[];
    final replay = await replayFor(
      tester,
      (name) async => written.add(name),
      onStep: steps.add,
    );
    final editor = await mountEditor(tester, InkTimingNote.page2000);
    final page = editor.coreInfo.pages.first;
    final before = [...page.strokes];
    var taken = false;
    // once the handles show, a lassoed stroke leaves the page: the swap
    // finds it gone and changes nothing (as a drag that missed the handle)
    void takeOne() {
      final select = Select.currentSelect;
      if (!taken &&
          select.doneSelecting &&
          select.selectResult.framed &&
          select.selectResult.strokes.length == 500) {
        taken = true;
        page.strokes.remove(select.selectResult.strokes.first);
      }
    }

    final lines = await play(
      tester,
      replay,
      InkTimingNote.page2000,
      () => editor,
      eachPump: () {
        reportFrame();
        takeOne();
      },
    );

    expect(taken, isTrue);
    expect(lines, [
      'PIV_REPLAY page2000 start',
      'PIV_REPLAY page2000 stopped: the resize changed nothing',
    ]);
    // the frame reports reach this test too (the lift frame is written)
    expect(written, contains('erase-lift-2000'));
    expect(written, isNot(contains('resize-500')));
    expect(written, isNot(contains('resize-end-500')));
    // what came before it is written
    expect(
      written,
      containsAll(['erase-partial-2000', 'lasso-select-visible-2000']),
    );
    expect(page.strokes, hasLength(before.length - 1));
  });

  testWidgets('a page that is not 2,000 strokes stops the steps and leaves '
      'the page as it was shown', (tester) async {
    final written = <String>[];
    final replay = await replayFor(tester, (name) async => written.add(name));
    final editor = await mountEditor(tester, InkTimingNote.page2000);
    editor.coreInfo.pages.first.strokes.removeLast();
    final lines = await play(
      tester,
      replay,
      InkTimingNote.page2000,
      () => editor,
    );
    expect(
      lines.last,
      'PIV_REPLAY page2000 stopped: the page has 1999 '
      'strokes, not 2000',
    );
    expect(written, isEmpty);
    expect(
      tester
          .widget<InteractiveCanvasViewer>(find.byType(InteractiveCanvasViewer))
          .transformationController!
          .value,
      Matrix4.identity(),
    );
  });

  testWidgets('a replay stopped in the 2,000-stroke note puts the eraser '
      'kind back', (tester) async {
    final replay = await replayFor(tester, (name) async {});
    final editor = await mountEditor(tester, InkTimingNote.page2000);
    stows.eraserMode.value = EraserMode.stroke;
    addTearDown(() => stows.eraserMode.value = EraserMode.stroke);
    EditorState? onScreen = editor;
    final lines = await play(
      tester,
      replay,
      InkTimingNote.page2000,
      () => onScreen,
      at: const Duration(seconds: 6),
      after: () async => onScreen = null,
    );
    expect(lines.last, startsWith('PIV_REPLAY page2000 stopped'));
    expect(stows.eraserMode.value, EraserMode.stroke);
    expect(File('${temp.path}/ink-timing/restore.json').existsSync(), isFalse);
    expect(editor.coreInfo.pages.first.strokes, hasLength(2000));
  });

  group('the writing note', () {
    testWidgets('with the model on the device the time to the readings window '
        'is measured; nothing is replaced', (tester) async {
      final steps = <InkStepResult>[];
      final replay = await replayFor(
        tester,
        (name) async {},
        onStep: steps.add,
      );
      final recognizer = _Recognizer(HandwritingModelState.ready);
      final editor = await mountEditor(
        tester,
        InkTimingNote.writing,
        recognizer: recognizer,
      );
      final lines = await play(
        tester,
        replay,
        InkTimingNote.writing,
        () => editor,
      );
      expect(lines, ['PIV_REPLAY writing start', 'PIV_REPLAY writing done']);
      final step = steps.single;
      expect(step.name, 'to-text-30');
      expect((step.count, step.picked, step.skipped), (1, 30, null));
      expect(recognizer.asked, 30);
      expect(find.byKey(const ValueKey('kit-to-text-window')), findsNothing);
      expect(editor.coreInfo.pages.first.strokes, hasLength(30));
      expect(editor.coreInfo.pages.first.textBoxes, isEmpty);
    });

    for (final (state, why) in [
      (HandwritingModelState.missing, 'no model'),
      (HandwritingModelState.unavailable, 'no engine'),
    ]) {
      testWidgets('with $why it is skipped and nothing is downloaded', (
        tester,
      ) async {
        final steps = <InkStepResult>[];
        final replay = await replayFor(
          tester,
          (name) async {},
          onStep: steps.add,
        );
        final recognizer = _Recognizer(state);
        final editor = await mountEditor(
          tester,
          InkTimingNote.writing,
          recognizer: recognizer,
        );
        final lines = await play(
          tester,
          replay,
          InkTimingNote.writing,
          () => editor,
        );
        expect(lines.last, 'PIV_REPLAY writing done');
        expect((steps.single.count, steps.single.skipped), (0, why));
        expect(recognizer.asked, 0);
        expect(recognizer.downloads, 0);
        expect(find.byType(AlertDialog), findsNothing);
      });
    }
  });
}

/// A recognizer that answers one reading and counts what it was asked.
class _Recognizer implements HandwritingRecognizer {
  new(this.state);

  final HandwritingModelState state;
  var asked = 0;
  var downloads = 0;

  @override
  late final models = HandwritingModels((_) async => downloads++);

  @override
  Future<HandwritingModelState> modelState(String language) async => state;

  @override
  Future<void> downloadModel(String language) async => downloads++;

  @override
  Future<List<String>> recognize(
    List<InkStroke> strokes, {
    String language = 'ko',
    required Size area,
  }) async {
    asked = strokes.length;
    return const ['안녕'];
  }
}
