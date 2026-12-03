part of 'editor.dart';

/// The lasso's 「크기 바꾸기」 (stage 2 Task 21): the scaled copies swapped in
/// when a resize handle is let go, and the handles' layer over the page area.
extension _EditorResize on EditorState {
  /// Shows the resize handles around what the lasso holds (lasso ⋯ 「크기
  /// 바꾸기」): the page then draws only their frame, not the lasso's loop.
  /// A new selection has none.
  void _showResizeHandles() {
    final selection = Select.currentSelect.selectResult;
    selection.framed = true;
    coreInfo.pages.elementAtOrNull(selection.pageIndex)?.redrawStrokes();
    _setState();
  }

  /// Scales the lassoed strokes, pictures and text boxes [scale] times about
  /// the corner of their area across from [corner] (the resize handle let
  /// go), as one undo step: each is swapped at its place for a scaled copy,
  /// and the lasso and its handles hold the copies. A stroke's width scales
  /// with it; a text box only moves and changes its width
  /// ([_scaledBoxRect]). Nothing changes if any of them is no longer on its
  /// page.
  void _resizeSelection(double scale, Alignment corner) {
    final select = currentTool;
    if (select is! Select || !select.doneSelecting || _noteLocked) return;
    final selection = select.selectResult;
    final area = selectionArea(selection);
    if (area == null || scale == 1) return;

    final anchor = Alignment(-corner.x, -corner.y).withinRect(area);
    final page = coreInfo.pages[selection.pageIndex];
    final strokeAt = [
      for (final stroke in selection.strokes) page.strokes.indexOf(stroke),
    ];
    final imageAt = [
      for (final image in selection.images) page.images.indexOf(image),
    ];
    final boxAt = [
      for (final box in selection.textBoxes) page.textBoxes.indexOf(box),
    ];
    if ([...strokeAt, ...imageAt, ...boxAt].contains(-1)) return;

    final before = pageInkOf(page);
    T swap<T>(List<T> list, int at, T copy) => list[at] = copy;
    final strokes = [
      for (final (i, stroke) in selection.strokes.indexed)
        swap(page.strokes, strokeAt[i], stroke.scaledCopy(scale, anchor)),
    ];
    final images = [
      for (final (i, image) in selection.images.indexed)
        swap(
          page.images,
          imageAt[i],
          image.copy()
            ..newImage = false
            ..dstRect = scaleRect(image.dstRect, anchor: anchor, scale: scale),
        ),
    ];
    final narrowest = page.size.width * KitTokens.textBoxMinWidthShare;
    final boxes = [
      for (final (i, box) in selection.textBoxes.indexed)
        swap(
          page.textBoxes,
          boxAt[i],
          box.copyWith()
            ..rect = _scaledBoxRect(box, anchor, scale, narrowest),
        ),
    ];

    select.selectResult = selection.copyWith(
      strokes: strokes,
      images: images,
      textBoxes: boxes,
      path: selection.path.transform(_scaledAbout(anchor, scale).storage),
    )..framed = true;

    // a swap, so the new boxes are heard (PageList.onTextBoxAdded)
    pageList.recordReplace([(page: page, swap: InkSwap.since(before, page))]);
    autosaveAfterDelay();
    _setState();
  }
}

/// Where [box] goes when what the lasso holds is made [scale] times as large
/// about [anchor]: it moves and changes its width, its letters keeping their
/// size, and keeps its height. It is never made narrower than [narrowest]
/// (the text box frame's own least width, 120 of the preview's page), though
/// a box already narrower may stay so.
Rect _scaledBoxRect(
  TextBox box,
  Offset anchor,
  double scale,
  double narrowest,
) {
  final scaled = scaleRect(box.rect, anchor: anchor, scale: scale);
  return Rect.fromLTWH(
    scaled.left,
    scaled.top,
    max(scaled.width, min(box.rect.width, narrowest)),
    box.rect.height,
  );
}

/// [scale] times as large about [anchor].
Matrix4 _scaledAbout(Offset anchor, double scale) =>
    Matrix4.diagonal3Values(scale, scale, 1)
      ..setTranslationRaw(anchor.dx * (1 - scale), anchor.dy * (1 - scale), 0);

/// The lasso's resize handles (Task 21, preview 12th draft 1-f 「크기 ·
/// 정렬」) around what the lasso holds after ⋯ 「크기 바꾸기」, in screen
/// coordinates over the page area; where is read after each frame, as the
/// bars do. As a corner is taken the page is drawn once without the lassoed
/// things (SelectResult.lifted); while it is dragged the page is not drawn
/// again and no stroke is made: this layer draws them, the strokes from a
/// picture recorded as the drag began, all through one transform. The
/// scaled copies replace them once, when the hand lifts
/// ([_EditorResize._resizeSelection]). A corner grows them no further than
/// their page's edge. None in a locked note, nor while a stroke or a move of
/// the lassoed things goes on.
class _ResizeLayer extends StatefulWidget {
  const new({required this.editor});

  final EditorState editor;

  @override
  State<_ResizeLayer> createState() => _ResizeLayerState();
}

class _ResizeLayerState extends State<_ResizeLayer> {
  /// What the lasso holds on this layer, where its page's origin is there
  /// and the screen pixels per unit of the page; null: no handles.
  ({Rect rect, Offset origin, double pageScale})? _shown;

  /// The selection lifted off its page, its strokes as the drag began, the
  /// corner that stays (on the page) and the corner taken; null: no drag.
  SelectResult? _lifted;
  ui.Picture? _strokes;
  var _anchor = Offset.zero;
  Alignment? _corner;
  final _scale = ValueNotifier(1.0);

  EditorState get _editor => widget.editor;

  /// The lasso's selection while its handles may show.
  SelectResult? get _selection {
    final select = Select.currentSelect;
    if (_editor._noteLocked ||
        _editor.currentTool is! Select ||
        !select.doneSelecting ||
        !select.selectResult.framed) {
      return null;
    }
    return select.selectResult;
  }

  ({Rect rect, Offset origin, double pageScale})? _read() {
    final layer = context.findRenderObject() as RenderBox?;
    final selection = _selection;
    if (layer == null || !layer.attached || !layer.hasSize) return null;
    if (selection == null) return null;
    final page = _editor.coreInfo.pages.elementAtOrNull(selection.pageIndex);
    final canvas = page?.renderBox;
    final area = selectionArea(selection);
    if (canvas == null || !canvas.attached || area == null) return null;
    Offset onLayer(Offset point) =>
        layer.globalToLocal(canvas.localToGlobal(point));
    final origin = onLayer(Offset.zero);
    return (
      rect: Rect.fromPoints(onLayer(area.topLeft), onLayer(area.bottomRight)),
      origin: origin,
      pageScale: onLayer(const Offset(1, 0)).dx - origin.dx,
    );
  }

  void _measure() {
    if (!mounted) return;
    // the note locked or the lasso let go during a drag: nothing changes
    if (_corner != null && _selection == null) _stopDrag();
    if (_corner != null) return;
    final shown = _read();
    if (shown != _shown) setState(() => _shown = shown);
  }

  /// The most [corner] may scale what the lasso holds before it goes past
  /// its page's edge (the preview's `lim`, lines 5477-5480): never less than
  /// as it is (a pick already past the edge stays as large), and no limit
  /// but [resizeMax] when the corner that stays is off the page.
  double _mostFor(Alignment corner) {
    final selection = _selection;
    final area = selection == null
        ? null
        : selectionArea(selection);
    final page = selection == null
        ? null
        : _editor.coreInfo.pages.elementAtOrNull(selection.pageIndex);
    if (area == null || page == null) return resizeMax;
    final anchor = Alignment(-corner.x, -corner.y).withinRect(area);
    if (!(Offset.zero & page.size).contains(anchor)) return resizeMax;
    return [
      if (area.width > 0)
        (corner.x > 0 ? page.size.width - anchor.dx : anchor.dx) / area.width,
      if (area.height > 0)
        (corner.y > 0 ? page.size.height - anchor.dy : anchor.dy) /
            area.height,
    ].fold(resizeMax, (most, room) => min(most, max(1.0, room)));
  }

  void _start(Alignment corner) {
    final selection = _selection;
    final shown = _shown;
    final area = selection == null
        ? null
        : selectionArea(selection);
    if (selection == null || shown == null || area == null) return;
    final page = _editor.coreInfo.pages[selection.pageIndex];
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    StrokeInk(
        invert: inkInverted(context),
        currentScale: _editor._transformationController.value.approxScale,
        primaryColor: ColorScheme.of(context).primary,
        page: page,
        selection: selection,
      )
      ..drawHighlighters(canvas, Offset.zero & page.size, selection.strokes)
      ..drawOthers(canvas, selection.strokes);
    _strokes = recorder.endRecording();
    _anchor = Alignment(-corner.x, -corner.y).withinRect(area);
    _scale.value = 1;
    setState(() => _corner = corner);
    // the page once more, without them
    _lifted = selection..lifted = true;
    page.redrawStrokes();
    _editor._setState();
    // the lasso bar stands out of the way
    final layer = context.findRenderObject()! as RenderBox;
    _editor._strokeAt.value = layer.localToGlobal(shown.rect.center);
  }

  void _stopDrag() {
    _strokes?.dispose();
    _strokes = null;
    if (_lifted case final lifted?) {
      lifted.lifted = false;
      _editor.coreInfo.pages.elementAtOrNull(lifted.pageIndex)?.redrawStrokes();
      _editor._setState();
    }
    _lifted = null;
    setState(() => _corner = null);
    _editor._strokeAt.value = null;
  }

  void _end(double scale) {
    final corner = _corner;
    if (corner == null) return;
    _stopDrag();
    _editor._resizeSelection(scale, corner);
  }

  @override
  void dispose() {
    // gone mid-drag (the note closed): the page draws them again
    if (_lifted case final lifted?) {
      lifted.lifted = false;
      _editor.coreInfo.pages.elementAtOrNull(lifted.pageIndex)?.redrawStrokes();
    }
    _strokes?.dispose();
    _scale.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      _editor._transformationController,
      _editor._strokeAt,
      _editor.inkLocked,
      _editor._capture,
    ]),
    builder: (context, _) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
      final shown = _shown;
      // out of the way of a stroke or a move of the lassoed things, and of
      // 화면 캡처
      if (shown == null ||
          _selection == null ||
          _editor._capture.value != null ||
          _corner == null && _editor._strokeAt.value != null) {
        return const SizedBox.expand();
      }
      return RepaintBoundary(
        child: Stack(
          children: [
            if ((_lifted, _strokes) case (final lifted?, final strokes?))
              _liftedThings(lifted, strokes, shown),
            // kept as the lifted things come in over it
            Positioned.fill(
              key: const ValueKey('resize-handles'),
              child: KitResizeHandles(
                rect: shown.rect,
                maxScale: _mostFor,
                onStart: _start,
                onScale: (scale) => _scale.value = scale,
                onEnd: _end,
              ),
            ),
          ],
        ),
      );
    },
  );

  /// What the lasso lifted off its page, over where the page is, at the
  /// scale the handle has: the strokes as [strokes] and the pictures scaled
  /// about the corner that stays, each text box at its scaled place with its
  /// letters at their own size.
  Widget _liftedThings(
    SelectResult lifted,
    ui.Picture strokes,
    ({Rect rect, Offset origin, double pageScale}) shown,
  ) {
    final page = _editor.coreInfo.pages[lifted.pageIndex];
    final invert = inkInverted(context);
    final styles = SaberQuillStyles.get(
      invert: invert,
      secondary: ColorScheme.of(context).secondary,
      lineHeight: _editor.coreInfo.lineHeight,
    );
    final narrowest = page.size.width * KitTokens.textBoxMinWidthShare;
    Widget boxAt(TextBox box, double scale) {
      final rect = _scaledBoxRect(box, _anchor, scale, narrowest);
      return Positioned(
        left: rect.left,
        top: rect.top,
        width: rect.width,
        // as the page has it
        height: box.fixedHeight ? rect.height : null,
        child: TextBoxPicture(
          document: box.quill.controller.document,
          styles: styles,
          padding: KitTokens.textBoxPadding,
          highlight: invert ? InnerCanvas.invertedHighlight : null,
        ),
      );
    }

    return Positioned(
      key: const ValueKey('resize-lifted'),
      left: shown.origin.dx,
      top: shown.origin.dy,
      width: page.size.width,
      height: page.size.height,
      child: IgnorePointer(
        child: Transform.scale(
          scale: shown.pageScale,
          alignment: Alignment.topLeft,
          child: ValueListenableBuilder(
            valueListenable: _scale,
            builder: (context, scale, scaled) => Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: Transform(
                    transform: _scaledAbout(_anchor, scale),
                    child: scaled,
                  ),
                ),
                for (final box in lifted.textBoxes) boxAt(box, scale),
              ],
            ),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: CustomPaint(painter: _InkPicture(strokes)),
                ),
                for (final image in lifted.images)
                  CanvasImage(
                    filePath: _editor.coreInfo.filePath,
                    image: image,
                    pageSize: page.size,
                    setAsBackground: null,
                    readOnly: true,
                    selected: true,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// [picture], strokes in page units, as it is.
class _InkPicture extends CustomPainter {
  new(this.picture);

  final ui.Picture picture;

  @override
  void paint(ui.Canvas canvas, Size size) => canvas.drawPicture(picture);

  @override
  bool shouldRepaint(_InkPicture old) => old.picture != picture;
}
