part of 'ink_timing_replay.dart';

/// The steps of tablet measurement 3 (stage 2 Task 26): the partial eraser,
/// the lasso, the resize handles and 글자로 바꾸기, each in the note made
/// for it ([InkTimingNote.page2000], [InkTimingNote.writing]).

/// The names the steps write their results under, in the order written.
const _eraseFrames = 'erase-partial-2000';
const _eraseMoves = 'erase-partial-move-2000';
const _eraseLiftHandler = 'erase-lift-handler-2000';
const _eraseLift = 'erase-lift-2000';
const _lassoHandler = 'lasso-select-handler-2000';
const _lassoVisible = 'lasso-select-visible-2000';
const _resizeFrames = 'resize-500';
const _resizeEnd = 'resize-end-500';
const _toTextName = 'to-text-30';

/// The page of 2,000 strokes: 50 columns by 40 rows inside [_gridInset],
/// so that the first [_resizeRows] rows hold 500.
const _gridColumns = 50, _gridRows = 40, _gridInset = 40.0, _resizeRows = 10;

/// How many strokes the writing note has: six letters of five strokes.
const _writingStrokes = 30;

Stroke _inkStroke(
  EditorPage page,
  List<Offset> points, {
  required bool fountain,
}) {
  final stroke = Stroke(
    color: fountain ? const Color(0xff1a1a1a) : const Color(0xff1f3a8a),
    pressureEnabled: fountain,
    options: (fountain ? Pen.fountainPenOptions : Pen.ballpointPenOptions)
        .copyWith(size: 2.5, streamline: 0, isComplete: false),
    pageIndex: 0,
    page: page,
    toolId: fountain ? ToolId.fountainPen : ToolId.ballpointPen,
  );
  for (final (i, point) in points.indexed) {
    stroke.addPoint(point, fountain ? 0.4 + 0.3 * sin(i * 0.3) : null);
  }
  return _finished(stroke);
}

/// One page of 2,000 short strokes in rows, none touching the rows beside it.
EditorPage _gridPage() {
  final page = EditorPage();
  final random = Random(7);
  final cell = _gridCell(page.size);
  for (var row = 0; row < _gridRows; row++) {
    for (var column = 0; column < _gridColumns; column++) {
      final start = Offset(
        _gridInset + column * cell.width + 1.5,
        _gridInset + row * cell.height + cell.height / 2,
      );
      final phase = random.nextDouble() * pi * 2;
      page.strokes.add(
        _inkStroke(page, [
          for (var i = 0; i < 14; i++)
            start + Offset(i * 1.2, sin(phase + i * 0.6) * cell.height * 0.3),
        ], fountain: (row + column).isEven),
      );
    }
  }
  return page;
}

Size _gridCell(Size page) => Size(
  (page.width - 2 * _gridInset) / _gridColumns,
  (page.height - 2 * _gridInset) / _gridRows,
);

/// One page with six letters written as bars, a ring and a stem: 30 strokes
/// in one line, apart from the page's edges.
EditorPage _writingPage() {
  final page = EditorPage();
  List<Offset> line(Offset a, Offset b) => [
    for (var i = 0; i <= 10; i++) Offset.lerp(a, b, i / 10)!,
  ];
  for (var letter = 0; letter < 6; letter++) {
    final x = 160.0 + letter * 130, y = 200.0;
    for (final points in [
      line(Offset(x, y + 10), Offset(x + 60, y + 10)),
      line(Offset(x + 30, y + 10), Offset(x + 30, y + 60)),
      [
        for (var i = 0; i <= 20; i++)
          Offset(x + 30, y + 85) + Offset.fromDirection(i / 20 * pi * 2, 18),
      ],
      line(Offset(x + 75, y + 20), Offset(x + 75, y + 100)),
      line(Offset(x + 75, y + 60), Offset(x + 95, y + 60)),
    ]) {
      page.strokes.add(_inkStroke(page, points, fountain: false));
    }
  }
  return page;
}

/// The part of the writing page the lasso goes round (page units).
const _writingArea = Rect.fromLTRB(120, 150, 960, 350);

/// The first page of an open editor shown whole on screen: [toBox] gives
/// where a rectangle of the page (page units) lies in the page area's box.
typedef _Fit = ({_PageArea area, Rect Function(Rect page) toBox});

/// The lasso's loop round [rect]: its four sides, or (a rectangle lasso, the
/// setting [Select] follows) the diagonal. [step] apart.
List<Offset> _loopPoints(
  Rect rect, {
  required bool rectangle,
  double step = 4,
}) {
  List<Offset> along(Offset a, Offset b) {
    final count = max(1, ((b - a).distance / step).ceil());
    return [for (var i = 1; i <= count; i++) Offset.lerp(a, b, i / count)!];
  }

  if (rectangle)
    return [rect.topLeft, ...along(rect.topLeft, rect.bottomRight)];
  return [
    rect.topLeft,
    ...along(rect.topLeft, rect.topRight),
    ...along(rect.topRight, rect.bottomRight),
    ...along(rect.bottomRight, rect.bottomLeft),
    // one step short of where it began: a drag that comes back to its
    // start has not moved, and the lasso takes no strokes
    ...along(rect.bottomLeft, rect.topLeft + Offset(0, step)),
  ];
}

/// How far the resize drag takes the scale: three times from 100% down to
/// 40% and back, then down to 55%, so that the hand lifts at a scale that
/// changes the strokes. One value for each 120 Hz step.
List<double> _resizeScales({int half = 90}) => [
  for (var cycle = 0; cycle < 3; cycle++) ...[
    for (var i = 0; i < half; i++) 1 - 0.6 * i / half,
    for (var i = 0; i < half; i++) 0.4 + 0.6 * i / half,
  ],
  for (var i = 0; i <= half; i++) 1 - 0.45 * i / half,
];

extension _ReplaySteps on InkTimingReplay {
  /// The first page whole on screen, or why not.
  (_Fit?, String?) _fitPage(EditorState editor) {
    if (editor.inkBlocked) return (null, 'the note takes no ink');
    final area = InkTimingReplay._pageAreaOf(editor);
    if (area == null) return (null, 'no page area');
    if (area.singlePage) return (null, 'single page view');
    final size = area.box.size;
    final pages = editor.coreInfo.pages;
    final page = pages.first.size;
    final width = min(page.width, size.width);
    final share = width / page.width;
    final top = CanvasGestureDetector.getTopOfPage(
      pageIndex: 0,
      pages: pages,
      screenWidth: size.width,
    );
    final zoom = min(1.0, (size.height - 24) / (top + page.height * share));
    final matrix = Matrix4.diagonal3Values(zoom, zoom, 1)
      ..setTranslationRaw(size.width * (1 - zoom) / 2, 0, 0);
    area.transform.value = matrix;
    final left = (size.width - width) / 2;
    return (
      (
        area: area,
        toBox: (rect) => MatrixUtils.transformRect(
          matrix,
          Rect.fromLTWH(
            left + rect.left * share,
            top + rect.top * share,
            rect.width * share,
            rect.height * share,
          ),
        ),
      ),
      null,
    );
  }

  /// Runs [body] with the page shown whole and the replay's tool in hand,
  /// and puts back after it the tool, the settings the editor changes with
  /// it and the eraser's kind, which a killed replay's next start puts back
  /// too ([InkTimingReplay._keepSettings]).
  Future<String?> _keeping(
    EditorState editor,
    _Fit fit,
    Future<String?> Function() body,
  ) async {
    final inHand = editor.currentTool;
    final beforeEraser = editor.lastNonEraserTool;
    final lastTool = stows.lastTool.value;
    final penFamily = stows.lastPenFamily.value;
    final highlighter = stows.lastHighlighterKind.value;
    final fingerDrawing = stows.editorFingerDrawing.value;
    final eraserMode = stows.eraserMode.value;
    final root = _directory;
    if (root != null) {
      InkTimingReplay._keepSettings(root, eraserMode: eraserMode);
    }
    try {
      return await body();
    } finally {
      if (editor.mounted) {
        Select.currentSelect.unselect();
        editor.currentTool = beforeEraser;
        editor.currentTool = inHand;
        fit.area.transform.value = Matrix4.identity();
        editor.coreInfo.pages.firstOrNull?.redrawStrokes();
        editor.rebuild(() {});
      }
      stows.lastTool.value = lastTool;
      stows.lastPenFamily.value = penFamily;
      stows.lastHighlighterKind.value = highlighter;
      stows.editorFingerDrawing.value = fingerDrawing;
      stows.eraserMode.value = eraserMode;
      if (root != null) {
        final kept = InkTimingReplay._restoreFile(root);
        if (kept.existsSync()) kept.deleteSync();
      }
    }
  }

  /// The 2,000-stroke note: the partial eraser, the lasso, then the resize
  /// handles.
  Future<String?> _pageSteps(EditorState? Function() open) async {
    final editor = open()!;
    final (fit, why) = _fitPage(editor);
    if (fit == null) return why;
    final page = editor.coreInfo.pages.first;
    if (page.strokes.length != _gridColumns * _gridRows) {
      fit.area.transform.value = Matrix4.identity();
      return 'the page has ${page.strokes.length} strokes, not 2000';
    }
    return _keeping(
      editor,
      fit,
      () async =>
          await _eraseStep(editor, fit, open) ??
          await _lassoStep(editor, fit, open) ??
          await _resizeStep(editor, fit, open),
    );
  }

  /// The points of a drag in [rect] (page units), from a corner where the
  /// stylus lands on the canvas; null when every corner is covered.
  List<Offset>? _onCanvas(
    EditorState editor,
    _Fit fit,
    Rect rect,
    List<Offset> Function(Rect box) points,
  ) {
    final box = fit.toBox(rect);
    return InkTimingReplay._startOnCanvas(
      points(box),
      box,
      fit.area,
      View.of(editor.context).viewId,
    );
  }

  /// A stylus drag through the page with the partial eraser, 1,200 pointer
  /// moves: each one's cost (the eraser's judging and cutting, in the
  /// editor's own input) and the frames drawn meanwhile. The page is put
  /// back (one undo).
  Future<String?> _eraseStep(
    EditorState editor,
    _Fit fit,
    EditorState? Function() open,
  ) async {
    final page = editor.coreInfo.pages.first;
    final points = _onCanvas(
      editor,
      fit,
      Rect.fromLTRB(20, 20, page.size.width - 20, page.size.height - 20),
      (box) => longStrokePoints(box, count: 1200),
    );
    if (points == null) return 'the stroke start is covered';
    stows.eraserMode.value = EraserMode.partial;
    editor.currentTool = Eraser();
    final before = [...page.strokes];
    final moves = StepTimer(enabled: enabled);
    final lift = StepTimer(enabled: enabled);
    final liftFrame = FrameTimingRecorder(enabled: enabled);
    bool? changed;
    // the page as it was (one undo), once
    bool putBack() {
      return changed ??= () {
        final did =
            editor.mounted &&
            !const IterableEquality().equals(before, page.strokes);
        if (did) editor.undo();
        return did;
      }();
    }

    final measured = await _measure(
      _eraseFrames,
      open,
      () => _stroke(
        points,
        editor,
        open,
        moveMs: moves.add,
        upMs: lift.add,
        beforeUp: () => liftFrame.start(_eraseLift),
        afterUp: liftFrame.markEnd,
      ),
      confirm: () async =>
          putBack() ? null : 'the eraser took nothing off the page',
    );
    final liftResult = liftFrame.stop();
    putBack();
    if (measured != null) return measured;
    await writeSteps(moves.result(_eraseMoves));
    await writeSteps(lift.result(_eraseLiftHandler));
    // no frame came after the lift (not reported in time): no line
    if (liftResult.frames > 0) await write(liftResult);
    return null;
  }

  /// The lasso round the whole page, five times: each time the hand lifts,
  /// the cost of the lift ([_lassoHandler]) and what the user waits for, that
  /// cost and the first frame after it ([_lassoVisible]; a run whose frame
  /// never came is not counted).
  Future<String?> _lassoStep(
    EditorState editor,
    _Fit fit,
    EditorState? Function() open,
  ) async {
    final page = editor.coreInfo.pages.first;
    final rectangle = stows.selectRectangle.value;
    final points = _onCanvas(
      editor,
      fit,
      Rect.fromLTRB(20, 20, page.size.width - 20, page.size.height - 20),
      (box) => _loopPoints(box, rectangle: rectangle),
    );
    if (points == null) return 'the lasso start is covered';
    editor.currentTool = Select.currentSelect;
    final handler = StepTimer(enabled: enabled);
    final visible = StepTimer(enabled: enabled);
    var fewest = 1 << 30;
    for (var run = 0; run < 5; run++) {
      final liftFrame = FrameTimingRecorder(enabled: enabled);
      double? lifted;
      if (!await _stroke(
        points,
        editor,
        open,
        upMs: (ms) => lifted = ms,
        beforeUp: () => liftFrame.start(_lassoVisible),
        afterUp: liftFrame.markEnd,
      )) {
        liftFrame.stop();
        return 'the note closed during $_lassoVisible';
      }
      fewest = min(fewest, Select.currentSelect.selectResult.strokes.length);
      // the frames of the lift come in; the first is the one that draws
      // the picked strokes
      final inTime = await _wait(InkTimingReplay._flush) && open() != null;
      final delay = liftDelayMs(lifted!, liftFrame.stop());
      handler.add(lifted!);
      if (delay != null) visible.add(delay);
      if (!inTime) return 'the note closed';
      _letGo(editor, page);
      if (!await _wait(InkTimingReplay._flush) || open() == null) {
        return 'the note closed';
      }
    }
    if (fewest == 0) return 'the lasso picked nothing';
    await writeSteps(handler.result(_lassoHandler, picked: fewest));
    await writeSteps(visible.result(_lassoVisible, picked: fewest));
    return null;
  }

  /// Takes the lasso off the page.
  void _letGo(EditorState editor, EditorPage page) {
    Select.currentSelect.unselect();
    page.redrawStrokes();
    editor.rebuild(() {});
  }

  /// The lasso round the first 500 strokes, ⋯ 「크기 바꾸기」, then a drag of
  /// the handle in the bottom right corner to and fro: the frames drawn
  /// meanwhile, and the cost of the swap when the hand lifts. The page is
  /// put back (one undo).
  Future<String?> _resizeStep(
    EditorState editor,
    _Fit fit,
    EditorState? Function() open,
  ) async {
    final page = editor.coreInfo.pages.first;
    final bottom = _gridInset + _resizeRows * _gridCell(page.size).height;
    final rectangle = stows.selectRectangle.value;
    final loop = _onCanvas(
      editor,
      fit,
      Rect.fromLTRB(20, 20, page.size.width - 20, bottom),
      (box) => _loopPoints(box, rectangle: rectangle),
    );
    if (loop == null) return 'the lasso start is covered';
    editor.currentTool = Select.currentSelect;
    if (!await _stroke(loop, editor, open)) return 'the note closed';
    // the editor's actions follow the selection once it is drawn again
    if (!await _wait(InkTimingReplay._flush) || open() == null) {
      return 'the note closed';
    }
    final picked = Select.currentSelect.selectResult.strokes.length;
    if (picked != _gridColumns * _resizeRows) {
      _letGo(editor, page);
      return 'the lasso picked $picked strokes, not 500';
    }
    try {
      if (!_runAction(editor, AppActionIds.resizeSelection)) {
        return 'the resize handles are not available';
      }
      if (!await _wait(InkTimingReplay._flush) || open() == null)
        return 'the note closed';
      final corner = _handleCentre(editor, 'se');
      final opposite = _handleCentre(editor, 'nw');
      if (corner == null || opposite == null) return 'no resize handles';
      final reach = corner - opposite;
      final path = [
        for (final scale in _resizeScales()) corner + reach * (scale - 1),
      ];
      final before = [...page.strokes];
      final ends = StepTimer(enabled: enabled);
      bool? changed;
      // a drag that took no handle moves the strokes in place (the same
      // Stroke objects): that is no resize and its frames are not kept
      bool putBack() {
        return changed ??= () {
          final did =
              editor.mounted &&
              !const IterableEquality().equals(before, page.strokes);
          if (editor.mounted) {
            Select.currentSelect.unselect();
            if (did) editor.undo();
          }
          return did;
        }();
      }

      final measured = await _measure(
        _resizeFrames,
        open,
        () => _stroke(path, editor, open, upMs: ends.add),
        confirm: () async => putBack() ? null : 'the resize changed nothing',
      );
      putBack();
      if (measured != null) return measured;
      await writeSteps(ends.result(_resizeEnd, picked: picked));
      return null;
    } finally {
      if (editor.mounted) _letGo(editor, page);
    }
  }

  /// Runs the editor's action [id] as its own buttons do (the registry the
  /// page area reads); false when there is none or it is dimmed.
  bool _runAction(EditorState editor, String id) {
    Element? canvas;
    void visit(Element element) {
      if (canvas != null) return;
      if (element.widget is InteractiveCanvasViewer) {
        canvas = element;
        return;
      }
      element.visitChildren(visit);
    }

    editor.context.visitChildElements(visit);
    final at = canvas;
    if (at == null) return false;
    return AppActionScope.read(at)?.run(id, at) ?? false;
  }

  /// The centre of the resize handle [name] on screen; null when there is
  /// none.
  Offset? _handleCentre(EditorState editor, String name) {
    Offset? found;
    void visit(Element element) {
      if (found != null) return;
      if (element.widget.key == ValueKey('resize-handle-$name')) {
        final box = element.renderObject;
        if (box is RenderBox && box.hasSize) {
          found = box.localToGlobal(box.size.center(Offset.zero));
        }
        return;
      }
      element.visitChildren(visit);
    }

    editor.context.visitChildElements(visit);
    return found;
  }

  /// The writing note: the lasso round all 30 strokes, ⋯ 「글자로 바꾸기」,
  /// and the time until the readings window shows (a reference value). Where
  /// the device has no model or no engine nothing is downloaded: the result
  /// says it was skipped. The window is closed with no reading taken.
  Future<String?> _toTextStep(EditorState? Function() open) async {
    final editor = open()!;
    final (fit, why) = _fitPage(editor);
    if (fit == null) return why;
    final page = editor.coreInfo.pages.first;
    final recognizer =
        HandwritingRecognizerScope.maybeOf(editor.context) ??
        PlatformHandwritingRecognizer.shared;
    final state = await recognizer.modelState('ko');
    if (open() == null) return 'the note closed';
    if (state != HandwritingModelState.ready) {
      fit.area.transform.value = Matrix4.identity();
      await writeSteps(
        StepTimer(enabled: enabled).result(
          _toTextName,
          skipped: state == HandwritingModelState.missing
              ? 'no model'
              : 'no engine',
        ),
      );
      return null;
    }
    final rectangle = stows.selectRectangle.value;
    final loop = _onCanvas(
      editor,
      fit,
      _writingArea,
      (box) => _loopPoints(box, rectangle: rectangle),
    );
    if (loop == null) return 'the lasso start is covered';
    return _keeping(editor, fit, () async {
      editor.currentTool = Select.currentSelect;
      if (!await _stroke(loop, editor, open)) return 'the note closed';
      if (!await _wait(InkTimingReplay._flush) || open() == null) {
        return 'the note closed';
      }
      final picked = Select.currentSelect.selectResult.strokes.length;
      if (picked != _writingStrokes) {
        return 'the lasso picked $picked strokes, not $_writingStrokes';
      }
      final watch = Stopwatch()..start();
      if (!_runAction(editor, AppActionIds.selectionToText)) {
        return 'the text button is not available';
      }
      Element? window;
      while (window == null && watch.elapsed < const Duration(seconds: 30)) {
        if (!await _wait(const Duration(milliseconds: 25)) || open() == null) {
          return 'the note closed';
        }
        window = _findKey(const ValueKey('kit-to-text-window'));
      }
      final took = watch.elapsedMicroseconds / 1000;
      if (window == null) return 'no readings window in 30 s';
      Navigator.of(window).pop();
      if (!await _wait(InkTimingReplay._flush) || open() == null)
        return 'the note closed';
      if (page.strokes.length != _writingStrokes) {
        return 'the strokes changed';
      }
      final timer = StepTimer(enabled: enabled)..add(took);
      await writeSteps(timer.result(_toTextName, picked: picked));
      return null;
    });
  }

  /// The element in the whole app that has [key], if any.
  static Element? _findKey(Key key) {
    Element? found;
    void visit(Element element) {
      if (found != null) return;
      if (element.widget.key == key) {
        found = element;
        return;
      }
      element.visitChildren(visit);
    }

    WidgetsBinding.instance.rootElement?.visitChildren(visit);
    return found;
  }
}
