part of 'editor.dart';

/// 화면 캡처 as it opened: its page, its region then (page units), and the
/// lasso's selection and loop it opened on (it closes when they change).
typedef _CaptureRegion = ({
  int pageIndex,
  Rect area,
  SelectResult selection,
  Path loop,
});

/// Lasso ⋯ 「화면 캡처」 (stage 2 Task 24, preview 12th draft 1-f): the box
/// round what the lasso holds becomes the region of a picture, which its
/// corners change and a drag inside moves; 저장 puts the picture in the
/// device's photo library, 공유 hands it to the system's share sheet and 복사
/// puts it on the system clipboard with no label (a paste here takes it as
/// any other app's picture).
extension _EditorCapture on EditorState {
  /// Opens 화면 캡처 on what the lasso holds: its area, [KitTokens.captureGap]
  /// further round on the screen, kept on its page and on what the editor
  /// shows of it. The page leaves out the lasso's loop meanwhile, as the
  /// picture does.
  void _startCapture() {
    final select = currentTool;
    if (select is! Select || !select.doneSelecting) return;
    final selection = select.selectResult;
    final page = coreInfo.pages.elementAtOrNull(selection.pageIndex);
    final area = selectionArea(selection);
    final drawn = page?.renderBox;
    final view = _canvasGestureDetectorKey.currentContext?.findRenderObject();
    if (page == null ||
        area == null ||
        drawn == null ||
        !drawn.attached ||
        view is! RenderBox ||
        !view.hasSize) {
      return;
    }
    Offset onPage(Offset point) =>
        drawn.globalToLocal(view.localToGlobal(point));
    final region = area
        .inflate(KitTokens.captureGap / screenScaleOf(page))
        .intersect(Offset.zero & page.size)
        .intersect(
          Rect.fromPoints(
            onPage(Offset.zero),
            onPage(view.size.bottomRight(.zero)),
          ),
        );
    if (region.width <= 0 || region.height <= 0) return;
    _capture.value = (
      pageIndex: selection.pageIndex,
      area: region,
      selection: selection,
      loop: selection.path,
    );
    _setState();
  }

  /// Closes 화면 캡처: the lasso's loop shows again.
  void _closeCapture() {
    _capture.value = null;
    _setState();
  }
}

/// 화면 캡처 over the page area while it is open, in screen coordinates: the
/// region (kept in page units, so it follows the zoom and the scroll) and
/// its bar ([KitCaptureWindow]). It goes with 닫기, Android's back, or when
/// the lasso lets go or holds something else. The region changes in this
/// layer alone: the editor hears only that 화면 캡처 opened or closed.
class _CaptureLayer extends StatefulWidget {
  const new({required this.editor});

  final EditorState editor;

  @override
  State<_CaptureLayer> createState() => _CaptureLayerState();
}

class _CaptureLayerState extends State<_CaptureLayer> {
  /// A picture is being made: a press of the bar's buttons does nothing
  /// meanwhile.
  var _busy = false;

  /// The 화면 캡처 the region belongs to, and the region now (page units).
  _CaptureRegion? _open;
  Rect? _area;

  EditorState get _editor => widget.editor;

  /// Makes the region's picture, at the screen's pixels or finer (2 to 4 a
  /// page unit), and gives it to [use] with a file name for it; nothing
  /// while another is being made. A failure shows in a snack bar, or goes
  /// to the log once this layer is gone.
  Future<void> _picture(
    Future<void> Function(Uint8List png, String name) use,
  ) async {
    final open = _open;
    final area = _area;
    if (open == null || area == null || _editor._capture.value != open) return;
    if (_busy) return;
    _busy = true;
    try {
      final page = _editor.coreInfo.pages[open.pageIndex];
      final drawn = page.renderBox;
      final zoom = drawn != null && drawn.attached ? screenScaleOf(page) : 1.0;
      final screen = zoom * MediaQuery.devicePixelRatioOf(context);
      final png = await EditorExporter.captureRegion(
        _editor.coreInfo,
        open.pageIndex,
        area,
        pixelRatio: screen.clamp(
          KitTokens.infiniteCaptureRatioMin,
          KitTokens.infiniteCaptureRatioMax,
        ),
      );
      if (!mounted) return;
      await use(png, pictureName(_editor.coreInfo.fileName));
    } catch (error, stackTrace) {
      if (mounted) {
        showUserErrorSnackBar(context, error);
      } else {
        logUserError(error, stackTrace);
      }
    } finally {
      _busy = false;
    }
  }

  /// In the photo library: says so; saved where a computer asked, or not
  /// saved there: nothing; a failure throws to [_picture].
  void _save() => unawaited(
    _picture((png, name) async {
      final saved = await _editor.savePicture(png, name);
      if (saved && mounted) {
        _editor._side.notice.show('기기 사진 보관함에 저장했습니다');
      }
    }),
  );

  void _share() =>
      unawaited(_picture((png, name) => _editor.sharePicture(png, name)));

  void _copy() => unawaited(
    _picture((png, _) async {
      await _editor._inkClipboard.copyImage(png);
      if (mounted) _editor._side.notice.show('그림을 복사했습니다');
    }),
  );

  /// Closes [capture] after this frame, if it is still open.
  void _closeLater(_CaptureRegion capture) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _editor._capture.value == capture) {
          _editor._closeCapture();
        }
      });

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: SizedBox.expand(
      child: ListenableBuilder(
        listenable: Listenable.merge([
          _editor._capture,
          _editor._transformationController,
        ]),
        builder: (_, _) => _window() ?? const SizedBox.shrink(),
      ),
    ),
  );

  Widget? _window() {
    final capture = _editor._capture.value;
    if (capture != _open) {
      _open = capture;
      _area = capture?.area;
    }
    final area = _area;
    if (capture == null || area == null) return null;
    final select = _editor.currentTool;
    final page = _editor.coreInfo.pages.elementAtOrNull(capture.pageIndex);
    final canvas = page?.renderBox;
    if (select is! Select ||
        !select.doneSelecting ||
        select.selectResult != capture.selection ||
        select.selectResult.path != capture.loop ||
        page == null ||
        canvas == null ||
        !canvas.attached) {
      // the lasso let go or holds something else, or the page is gone
      _closeLater(capture);
      return null;
    }
    // this layer, as the last frame laid it out
    final layer = context.findRenderObject() as RenderBox?;
    if (layer == null || !layer.hasSize) return null;
    Offset onLayer(Offset point) =>
        layer.globalToLocal(canvas.localToGlobal(point));
    Offset onPage(Offset point) =>
        canvas.globalToLocal(layer.localToGlobal(point));
    Rect pageToLayer(Rect rect) =>
        Rect.fromPoints(onLayer(rect.topLeft), onLayer(rect.bottomRight));
    return KitCaptureWindow(
      region: pageToLayer(area),
      bounds: pageToLayer(Offset.zero & page.size)
          .intersect(Offset.zero & layer.size),
      onRegion: (rect) {
        final next = Rect.fromPoints(
          onPage(rect.topLeft),
          onPage(rect.bottomRight),
        ).intersect(Offset.zero & page.size);
        if (next.width <= 0 || next.height <= 0) return;
        setState(() => _area = next);
      },
      onSave: _save,
      onShare: _share,
      onCopy: _copy,
      onClose: _editor._closeCapture,
    );
  }
}
