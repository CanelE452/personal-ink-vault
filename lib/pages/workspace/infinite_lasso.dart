part of 'infinite_canvas.dart';

/// The infinite note's lasso actions (stage 2 Task 28): ⋯ 자르기 · 복사하기
/// · 붙여넣기 on the editor's clipboard (strokes only, through
/// infinite_clipboard.dart), 복제 and 삭제, the colour chip, 크기 바꾸기
/// with the editor's handles, 맨 앞으로 · 맨 뒤로 by the editor's order rule
/// ([frontOrder], [backOrder]) and 화면 캡처 in the editor's window. Each
/// change is one undo step. Its [layer] over the note holds the editor's
/// dashed frame round what the lasso holds, the lasso bar, the handles, the
/// capture window and the notice line.
class _InfiniteLasso {
  new(this._canvas);

  final InfiniteCanvasState _canvas;

  /// The note's notice line, as the editor's.
  final notice = KitUndoNoticeController();

  /// The clipboard of a note with no [InkClipboardScope] above it (tests).
  InkClipboard? _ownClipboard;

  /// Whether the resize handles show (after 「크기 바꾸기」); the corner
  /// being dragged (null: none) and the scale it gives so far.
  var _framed = false;
  Alignment? _corner;
  var _liveScale = 1.0;

  /// 화면 캡처's region in the world while it is open (it follows the view).
  Rect? _capture;

  /// Where a fragment's original is and where it was pasted (the top left
  /// of its strokes, in the world): a paste there goes
  /// [KitTokens.copyNudge] further.
  final _taken = <({InkFragment fragment, Offset at})>[];

  /// A picture is being made: 저장, 공유 and 복사 do nothing meanwhile.
  var _busy = false;

  InkClipboard get _clipboard =>
      InkClipboardScope.maybeOf(_canvas.context) ??
      (_ownClipboard ??= InkClipboard(bridge: const NoSystemClipboard()));

  /// Whether the lasso holds strokes, its loop finished.
  bool get _holding =>
      _canvas._tool == _Tool.lasso &&
      _canvas._selected.isNotEmpty &&
      _canvas._lasso.isEmpty;

  bool get _framedNow => _holding && _framed;

  Rect? get _captureNow => _holding ? _capture : null;

  List<InfiniteStroke> get _picked => [
    for (final stroke in _canvas._document.strokes)
      if (_canvas._selected.contains(stroke.id)) stroke,
  ];

  /// While a handle is dragged: the scale it gives and the point it scales
  /// about, the corner across from it (in the world).
  ({double scale, Offset anchor})? get resizing {
    final corner = _corner;
    final area = _canvas._selectionBounds;
    if (corner == null || area == null || !_framedNow) return null;
    return (
      scale: _liveScale,
      anchor: Alignment(-corner.x, -corner.y).withinRect(area),
    );
  }

  /// The lasso picks again (a new loop, a paste, a copy, undo): the
  /// handles and 화면 캡처 go.
  void letGo() {
    _framed = false;
    _corner = null;
    _liveScale = 1;
    _capture = null;
  }

  /// Closes the capture window if it shows, and says whether it did.
  bool closeCapture() {
    if (_captureNow == null) return false;
    _canvas._update(() => _capture = null);
    return true;
  }

  /// The lasso holds [strokes] now.
  void _pick(Iterable<InfiniteStroke> strokes) {
    letGo();
    _canvas._selected
      ..clear()
      ..addAll([for (final stroke in strokes) stroke.id]);
  }

  /// Its actions, published with the note's. 붙여넣기 is always on (Ctrl+V
  /// too); the others while the lasso holds strokes. None runs while a
  /// stroke goes on.
  List<AppAction> actions() {
    final holding = _holding;
    AppAction action(
      String id,
      String label,
      KitIconName icon,
      VoidCallback run, {
      bool enabled = true,
    }) => AppAction(
      id: id,
      label: label,
      icon: icon,
      enabled: enabled,
      run: (_) {
        if (!_canvas._interacting) run();
      },
    );

    return [
      action(
        AppActionIds.paste,
        '붙여넣기',
        KitIconName.paste,
        _paste,
      ),
      action(
        AppActionIds.cutSelection,
        '자르기',
        KitIconName.scissors,
        () => unawaited(_copy(cut: true)),
        enabled: holding,
      ),
      action(
        AppActionIds.copySelection,
        '복사하기',
        KitIconName.copy2,
        () => unawaited(_copy()),
        enabled: holding,
      ),
      action(
        AppActionIds.duplicateSelection,
        '복제',
        KitIconName.dup,
        _duplicate,
        enabled: holding,
      ),
      action(
        AppActionIds.deleteSelection,
        '삭제',
        KitIconName.trash,
        _delete,
        enabled: holding,
      ),
      action(
        AppActionIds.resizeSelection,
        '크기 바꾸기',
        KitIconName.resize,
        () => _canvas._update(() => _framed = true),
        enabled: holding,
      ),
      action(
        AppActionIds.captureSelection,
        '화면 캡처',
        KitIconName.screenshot,
        _startCapture,
        enabled: holding,
      ),
      action(
        AppActionIds.bringToFront,
        '맨 앞으로',
        KitIconName.layerUp,
        () => _restack(frontOrder),
        enabled: holding,
      ),
      action(
        AppActionIds.sendToBack,
        '맨 뒤로',
        KitIconName.layerDown,
        () => _restack(backOrder),
        enabled: holding,
      ),
    ];
  }

  /// Copies what the lasso holds, and a picture of it on the note's paper
  /// (two pixels a unit, the lasso frame's gap round it, no side over the
  /// cap) to the system clipboard for other apps, as the editor's copy;
  /// with [cut], takes it off the note then, unless the lasso let go or
  /// holds something else by then, or a later copy overtook this one. A
  /// failure is logged and the notice line says so.
  Future<void> _copy({bool cut = false}) async {
    final picked = _picked;
    final area = _canvas._selectionBounds;
    if (picked.isEmpty || area == null) return;
    final ids = Set.of(_canvas._selected);
    final InkFragment? fragment;
    try {
      fragment = await _clipboard.hold(
        () async => fragmentOfInfinite(picked),
        png: (_) => _pngOf(
          InfiniteDocument(strokes: picked),
          area.inflate(KitTokens.selectionGap),
          KitTokens.infiniteCopyRatio,
        ),
      );
    } catch (error, stackTrace) {
      logUserError(error, stackTrace);
      if (_canvas.mounted) notice.show('복사하지 못했습니다');
      return;
    }
    if (fragment == null || !_canvas.mounted) return;
    _taken.removeWhere((spot) => !identical(spot.fragment, fragment));
    if (!cut) {
      // the original stays: a paste where it is goes beside it
      _taken.add((fragment: fragment, at: area.topLeft));
      return;
    }
    if (_canvas._interacting || !_holding) return;
    if (!setEquals(ids, _canvas._selected)) return;
    _canvas._update(() {
      _canvas._commit(
        InfiniteDocument(
          strokes: [
            for (final stroke in _canvas._document.strokes)
              if (!ids.contains(stroke.id)) stroke,
          ],
        ),
      );
      _canvas._selected.clear();
    });
  }

  /// Pastes the strokes of the fragment copied last in the app (in either
  /// note), the middle of the rectangle round them in the middle of the
  /// view ([KitTokens.copyNudge] further while its original or an earlier
  /// paste of it is there), the lasso holding them. Its pictures and text
  /// boxes stay out, and the notice line says so; a fragment of nothing
  /// else pastes nothing. The system clipboard is not read: another app's
  /// picture or text is not pasted here, and with no fragment the notice
  /// line says the paste could not be made. A stroke that cannot be read
  /// stops it (logged, the notice line says so).
  void _paste() {
    if (_canvas._interacting) return;
    final fragment = _clipboard.fragment;
    if (fragment == null) {
      notice.show('붙여넣지 못했습니다');
      return;
    }
    final centre = _canvas._viewport.screenToWorld(
      _canvas._surfaceSize.center(Offset.zero),
    );
    final List<InfiniteStroke> strokes;
    try {
      strokes = infiniteStrokesOf(fragment, centre);
    } catch (error, stackTrace) {
      logUserError(error, stackTrace);
      notice.show('붙여넣지 못했습니다');
      return;
    }
    final others = fragment.images.isNotEmpty || fragment.textBoxes.isNotEmpty;
    if (strokes.isEmpty) {
      if (others) notice.show('사진·글상자는 무한 노트에 붙일 수 없습니다');
      return;
    }
    // spots of a fragment copied before are no use now
    _taken.removeWhere((spot) => !identical(spot.fragment, fragment));
    final start = _boundsOf(strokes).topLeft;
    var at = start;
    while (_taken.any((spot) => (spot.at - at).distance <= 1)) {
      at += KitTokens.copyNudge;
    }
    _taken.add((fragment: fragment, at: at));
    final placed = [for (final stroke in strokes) stroke.translated(at - start)];
    _canvas._update(() {
      _canvas._commit(
        InfiniteDocument(strokes: [..._canvas._document.strokes, ...placed]),
      );
      _canvas._pickTool(_Tool.lasso);
      _pick(placed);
    });
    if (others) notice.show('사진·글상자는 빼고 필기만 붙였습니다');
  }

  /// 복제: a copy of what the lasso holds [KitTokens.copyNudge] away, on
  /// top, the lasso holding it, as the editor's.
  void _duplicate() {
    final copies = [
      for (final stroke in _picked)
        _changed(stroke.translated(KitTokens.copyNudge), id: newId()),
    ];
    if (copies.isEmpty) return;
    _canvas._update(() {
      _canvas._commit(
        InfiniteDocument(strokes: [..._canvas._document.strokes, ...copies]),
      );
      _pick(copies);
    });
  }

  /// 삭제: what the lasso holds off the note.
  void _delete() {
    if (_picked.isEmpty) return;
    _canvas._update(() {
      _canvas._commit(
        InfiniteDocument(
          strokes: [
            for (final stroke in _canvas._document.strokes)
              if (!_canvas._selected.contains(stroke.id)) stroke,
          ],
        ),
      );
      _canvas._selected.clear();
      letGo();
    });
  }

  /// The colour chip's colour: the one most of the held ink has (by
  /// points, as the editor's `Select.getDominantStrokeColor`).
  Color? get _colour {
    final ink = <int, int>{};
    for (final stroke in _picked) {
      ink.update(
        stroke.color,
        (points) => points + stroke.points.length,
        ifAbsent: () => stroke.points.length,
      );
    }
    if (ink.isEmpty) return null;
    return Color(ink.entries.reduce((a, b) => a.value > b.value ? a : b).key);
  }

  /// The colour chip: what the lasso holds in [colour]; its opacity stays.
  void _recolor(Color colour) {
    final value = colour.toARGB32();
    if (!_holding || _canvas._interacting) return;
    if (_picked.every((stroke) => stroke.color == value)) return;
    _changePicked((stroke) => _changed(stroke, color: value));
  }

  /// The handle let go at [scale]: what the lasso holds [scale] times as
  /// large about the corner across from the one dragged, its widths too.
  void _resize(double scale) {
    final anchor = resizing?.anchor;
    _canvas._update(() {
      _corner = null;
      _liveScale = 1;
    });
    if (anchor == null || scale == 1) return;
    Offset scaled(Offset point) => anchor + (point - anchor) * scale;
    _changePicked(
      (stroke) => _changed(
        stroke,
        width: stroke.width * scale,
        points: [
          for (final point in stroke.points)
            InfinitePoint(
              scaled(point.offset).dx,
              scaled(point.offset).dy,
              pressure: point.pressure,
            ),
        ],
      ),
    );
  }

  /// What the lasso holds through [change], in its place, as one step.
  void _changePicked(InfiniteStroke Function(InfiniteStroke) change) {
    _canvas._update(
      () => _canvas._commit(
        InfiniteDocument(
          strokes: [
            for (final stroke in _canvas._document.strokes)
              if (_canvas._selected.contains(stroke.id))
                change(stroke)
              else
                stroke,
          ],
        ),
      ),
    );
  }

  /// 맨 앞으로 or 맨 뒤로 by [order]: a highlighter keeps to the run of its
  /// colour and opacity. Nothing when the order stays.
  void _restack(List<int> Function(List<StackItem>, Set<int>) order) {
    final strokes = _canvas._document.strokes;
    final next = order(
      [
        for (final stroke in strokes)
          (
            highlighter: stroke.tool.isHighlighter,
            colour: stroke.color,
            alpha: stroke.style.alpha ?? stroke.tool.defaultAlpha,
          ),
      ],
      {
        for (final (i, stroke) in strokes.indexed)
          if (_canvas._selected.contains(stroke.id)) i,
      },
    );
    if (next.indexed.every((place) => place.$1 == place.$2)) return;
    _canvas._update(
      () => _canvas._commit(
        InfiniteDocument(strokes: [for (final i in next) strokes[i]]),
      ),
    );
  }

  /// Opens 화면 캡처 on what the lasso holds: its box,
  /// [KitTokens.captureGap] further round on the screen, kept on what the
  /// note shows.
  void _startCapture() {
    final area = _canvas._selectionBounds;
    final view = _canvas._viewport;
    if (area == null) return;
    final region = area
        .inflate(KitTokens.captureGap / view.scale)
        .intersect(
          Rect.fromPoints(
            view.screenToWorld(Offset.zero),
            view.screenToWorld(_canvas._surfaceSize.bottomRight(Offset.zero)),
          ),
        );
    if (region.width <= 0 || region.height <= 0) return;
    _canvas._update(() => _capture = region);
  }

  /// Makes 화면 캡처's picture and gives it to [use] with a file name (the
  /// note's name, or 「무한 노트」, and the time); nothing while another is
  /// being made. A failure shows in a snack bar.
  Future<void> _picture(
    Future<void> Function(Uint8List png, String name) use,
  ) async {
    final area = _captureNow;
    if (area == null || _busy) return;
    _busy = true;
    try {
      final png = await _canvas.captureInfiniteRegion(_canvas._viewport, area);
      if (!_canvas.mounted) return;
      // a name with no character a file name cannot have
      final title = (_canvas.widget.title ?? '')
          .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')
          .trim();
      await use(png, pictureName(title.isEmpty ? '무한 노트' : title));
    } catch (error, stackTrace) {
      if (_canvas.mounted) {
        showUserErrorSnackBar(_canvas.context, error);
      } else {
        logUserError(error, stackTrace);
      }
    } finally {
      _busy = false;
    }
  }

  /// Over the note, in its coordinates: the editor's dashed frame round
  /// what the lasso holds (following it as it moves), the lasso bar under
  /// it (none while a stroke, a move or a handle goes on), the resize
  /// handles after 「크기 바꾸기」 (their own frame), 화면 캡처's window, the
  /// notice line.
  Widget layer() {
    final canvas = _canvas;
    final view = canvas._viewport;
    Rect onScreen(Rect rect) => Rect.fromPoints(
      view.worldToScreen(rect.topLeft),
      view.worldToScreen(rect.bottomRight),
    );
    final area = canvas._selectionBounds;
    final capture = _captureNow;
    final moving = canvas._strokeAt.value != null;
    final framed = _framedNow;
    return Stack(
      children: [
        if (_holding && area != null && capture == null) ...[
          if (!framed || moving)
            Positioned.fromRect(
              rect: onScreen(
                area.shift(canvas._selectionDelta),
              ).inflate(KitTokens.selectionGap),
              child: const IgnorePointer(
                child: CustomPaint(
                  key: ValueKey('infinite-lasso-frame'),
                  painter: SelectionFramePainter(
                    radius: KitTokens.selectionFrameRadius,
                  ),
                ),
              ),
            ),
          if (framed && !moving)
            Positioned.fill(
              key: const ValueKey('infinite-resize'),
              child: KitResizeHandles(
                rect: onScreen(area),
                onStart: (corner) => canvas._update(() {
                  _corner = corner;
                  _liveScale = 1;
                }),
                onScale: (scale) => canvas._update(() => _liveScale = scale),
                onEnd: _resize,
              ),
            ),
          if (_corner == null && !moving)
            Positioned.fill(
              child: KitLassoBar(
                recolorSelection: _recolor,
                selectionColor: _colour,
                selectionRect: onScreen(
                  area,
                ).inflate(KitTokens.selectionGap),
              ),
            ),
        ],
        if (capture != null)
          Positioned.fill(
            child: KitCaptureWindow(
              region: onScreen(capture),
              onRegion: (rect) => canvas._update(
                () => _capture = Rect.fromPoints(
                  view.screenToWorld(rect.topLeft),
                  view.screenToWorld(rect.bottomRight),
                ),
              ),
              onSave: () => unawaited(
                _picture((png, name) async {
                  final saved = await canvas.savePicture(png, name);
                  if (saved) notice.show('기기 사진 보관함에 저장했습니다');
                }),
              ),
              onShare: () => unawaited(
                _picture(
                  (png, name) => FileManager.exportFile(
                    name,
                    png,
                    context: canvas.context,
                  ),
                ),
              ),
              onCopy: () => unawaited(
                _picture((png, _) async {
                  await _clipboard.copyImage(png);
                  notice.show('그림을 복사했습니다');
                }),
              ),
              onClose: () => canvas._update(() => _capture = null),
            ),
          ),
        Positioned.fill(child: KitUndoNotice(controller: notice)),
      ],
    );
  }

  void dispose() {
    notice.dispose();
    _ownClipboard?.dispose();
  }
}

/// [stroke] with a new [id], [color], [width] or [points].
InfiniteStroke _changed(
  InfiniteStroke stroke, {
  String? id,
  int? color,
  double? width,
  List<InfinitePoint>? points,
}) => InfiniteStroke(
  id: id ?? stroke.id,
  tool: stroke.tool,
  color: color ?? stroke.color,
  width: width ?? stroke.width,
  style: stroke.style,
  points: points ?? stroke.points,
);

Rect _boundsOf(List<InfiniteStroke> strokes) =>
    strokes.map((stroke) => stroke.bounds).reduce((a, b) => a.expandToInclude(b));

/// 무한 노트 화면 캡처's picture.
extension InfiniteCapture on InfiniteCanvasState {
  /// A PNG of the note's [region] (in the world): its paper and strokes, at
  /// the screen's pixels for [viewport]'s scale or finer, 2 to 4 pixels a
  /// unit (the editor's 화면 캡처 makes its pictures so), fewer when a side
  /// would pass [KitTokens.infinitePictureMaxSide]. The picture is
  /// [region]'s size times that ratio.
  Future<Uint8List> captureInfiniteRegion(
    InfiniteViewport viewport,
    Rect region,
  ) async {
    final ratio = (viewport.scale * MediaQuery.devicePixelRatioOf(context))
        .clamp(
          KitTokens.infiniteCaptureRatioMin,
          KitTokens.infiniteCaptureRatioMax,
        );
    return _pngOf(_document, region, ratio);
  }
}

/// A PNG of [document]'s [region] (in the world) as the note draws it, its
/// paper and strokes, [ratio] pixels a unit, or fewer: its longer side at
/// most [KitTokens.infinitePictureMaxSide] pixels.
Future<Uint8List> _pngOf(
  InfiniteDocument document,
  Rect region,
  double ratio,
) async {
  const most = KitTokens.infinitePictureMaxSide;
  final fit = math.min(
    ratio,
    most / math.max(region.width, region.height),
  );
  final width = math.min((region.width * fit).ceil(), most);
  final height = math.min((region.height * fit).ceil(), most);
  final recorder = ui.PictureRecorder();
  final ink = InfiniteInk();
  try {
    InfiniteStrokesPainter(
      document: document,
      viewport: InfiniteViewport(offset: -region.topLeft * fit, scale: fit),
      erased: const {},
      selected: const {},
      selectionDelta: Offset.zero,
      ink: ink,
    ).paint(Canvas(recorder), Size(width.toDouble(), height.toDouble()));
    final picture = recorder.endRecording();
    final image = await picture.toImage(width, height);
    picture.dispose();
    try {
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      return png!.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  } finally {
    ink.dispose();
  }
}

/// What the lasso picks and holds (moved here from the canvas, Task 28).
extension _LassoPicking on InfiniteCanvasState {
  /// The rectangle lasso (`stows.selectRectangle`): the box from where the
  /// loop started to [corner], closed.
  void _lassoBox(Offset corner) {
    final start = _lasso.first;
    _lasso
      ..clear()
      ..addAll([
        start,
        Offset(corner.dx, start.dy),
        corner,
        Offset(start.dx, corner.dy),
        start,
      ]);
  }

  /// Whether the lasso picks [stroke] up (「선택 대상」 손글씨, 형광펜). With
  /// both off (the editor left only others on) it takes handwriting, the
  /// first row its window shows and keeps on.
  bool _lassoPicks(InfiniteStroke stroke) {
    final ink = stows.selectInk.value;
    final marker = stows.selectHighlighter.value;
    if (stroke.tool.isHighlighter) return marker;
    return ink || !marker;
  }

  bool _crossesLasso(InfiniteStroke stroke) {
    for (var i = 1; i < stroke.points.length; i++) {
      for (var j = 0; j < _lasso.length; j++) {
        if (_intersects(
          stroke.points[i - 1].offset,
          stroke.points[i].offset,
          _lasso[j],
          _lasso[(j + 1) % _lasso.length],
        ))
          return true;
      }
    }
    return false;
  }

  Rect? get _selectionBounds {
    Rect? result;
    for (final stroke in _document.strokes.where(
      (stroke) => _selected.contains(stroke.id),
    )) {
      result = result == null
          ? stroke.bounds
          : result.expandToInclude(stroke.bounds);
    }
    return result;
  }
}

bool _intersects(Offset a, Offset b, Offset c, Offset d) {
  double cross(Offset u, Offset v) => u.dx * v.dy - u.dy * v.dx;
  final ab = b - a;
  final cd = d - c;
  final denominator = cross(ab, cd);
  if (denominator.abs() < 1e-10) return false;
  final t = cross(c - a, cd) / denominator;
  final u = cross(c - a, ab) / denominator;
  return t >= 0 && t <= 1 && u >= 0 && u <= 1;
}
