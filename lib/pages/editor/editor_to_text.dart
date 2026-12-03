part of 'editor.dart';

/// Lasso ⋯ 「글자로 바꾸기」 (stage 2 Task 25): the recognizer reads the
/// lassoed strokes, the user picks a reading in [KitToTextWindow], and the
/// strokes become a text box of that text at their place, as one undo step.
/// The language is Korean. A model that is not on the device is asked for
/// and downloaded as the calendar does, with the same words
/// ([KitModelStatus]) in the editor's notice.
extension _EditorToText on EditorState {
  static const _language = 'ko';

  HandwritingRecognizer get _recognizer =>
      HandwritingRecognizerScope.maybeOf(context) ??
      PlatformHandwritingRecognizer.shared;

  /// Asks once whether this device has an engine; without one the lasso's
  /// row stays dimmed.
  Future<void> _probeTextEngine() async {
    try {
      final state = await _recognizer.modelState(_language);
      if (!mounted ||
          (state == HandwritingModelState.unavailable) == _textEngineGone) {
        return;
      }
      _textEngineGone = state == HandwritingModelState.unavailable;
      _publishActions();
    } catch (error, stackTrace) {
      logUserError(error, stackTrace);
    }
  }

  /// Reads what the lasso holds and offers the readings. Nothing happens to
  /// the page until one is picked.
  Future<void> _selectionToText() async {
    final select = currentTool;
    if (select is! Select || !select.doneSelecting || _noteLocked) return;
    final picked = select.selectResult;
    final page = coreInfo.pages.elementAtOrNull(picked.pageIndex);
    final area = selectionArea(
      picked.copyWith(images: const [], textBoxes: const []),
    );
    if (page == null || area == null) return;
    // in the order they were written
    final strokes = [
      for (final stroke in page.strokes)
        if (picked.strokes.contains(stroke)) stroke,
    ];
    final recognizer = _recognizer;
    final List<String> readings;
    try {
      final state = await recognizer.modelState(_language);
      if (!mounted) return;
      if (state == HandwritingModelState.unavailable) {
        throw HandwritingUnavailable();
      }
      if (state == HandwritingModelState.missing) {
        return await _askForModel(recognizer, picked);
      }
      readings = await recognizer.recognize(
        [
          for (final stroke in strokes)
            InkStroke(
              points: [
                for (final point in stroke.pointsForReading) ...[
                  (point.dx - area.left) / area.width,
                  (point.dy - area.top) / area.height,
                ],
              ],
              color: stroke.color.toARGB32(),
              width: stroke.options.size,
            ),
        ],
        language: _language,
        area: area.size,
      );
    } on HandwritingModelMissing {
      // removed since the check
      if (mounted) await _askForModel(recognizer, picked);
      return;
    } on HandwritingUnavailable catch (error) {
      if (mounted) _side.notice.show(error.message);
      return;
    } catch (error, stackTrace) {
      logUserError(error, stackTrace);
      if (mounted) {
        _side.notice.show('손글씨를 알아보지 못했습니다: ${userErrorMessage(error)}');
      }
      return;
    }
    if (!mounted) return;
    if (readings.isEmpty) {
      _side.notice.show('글자를 알아보지 못했습니다.');
      return;
    }
    final text = await showKitToTextWindow(context, candidates: readings);
    final chosen = text?.trim();
    if (chosen == null || chosen.isEmpty || !mounted) return;
    // the page may have changed while the window was open
    if (_noteLocked ||
        !identical(currentTool, select) ||
        !select.doneSelecting ||
        !identical(select.selectResult, picked) ||
        strokes.any((stroke) => !page.strokes.contains(stroke))) {
      return;
    }
    _replaceWithText(page, select, strokes, area, chosen);
  }

  /// [strokes] off [page] and a box of [text] where they were ([area]), as
  /// one undo step. The box is as wide as the strokes, but not narrower
  /// than a box can be made, and stays on the page.
  void _replaceWithText(
    EditorPage page,
    Select select,
    List<Stroke> strokes,
    Rect area,
    String text,
  ) {
    final before = pageInkOf(page);
    strokes.forEach(page.strokes.remove);
    final width = min(
      max(area.width, page.size.width * KitTokens.textBoxMinWidthShare),
      page.size.width,
    );
    final left = min(max(area.left, 0.0), page.size.width - width);
    final box = _putTextBox(
      page,
      Rect.fromLTWH(left, area.top, width, 0),
      text: text,
    );
    select.unselect();
    // a swap, so the new box is heard (PageList.onTextBoxAdded)
    pageList.recordReplace([(page: page, swap: InkSwap.since(before, page))]);
    createPage(coreInfo.pages.indexOf(page));
    autosaveAfterDelay();
    _setState();
    _keepBoxOnPage(page, box);
  }

  /// The calendar's thin line under the header while the model downloads
  /// (nothing otherwise), over the top of the page area.
  Widget _modelStrip() => ListenableBuilder(
    listenable: _recognizer.models,
    builder: (context, _) => _recognizer.models.downloading(_language)
        ? KitModelStatus.strip()
        : const SizedBox.shrink(),
  );

  /// The model is not on the device: asks to download it (not when it is
  /// coming already), then notes how the download goes. [picked] is what
  /// the lasso holds now.
  Future<void> _askForModel(
    HandwritingRecognizer recognizer,
    SelectResult picked,
  ) async {
    if (!recognizer.models.downloading(_language)) {
      final download = await showModelNotice(context, language: _language);
      if (!download || !mounted) return;
    }
    _downloadModel(recognizer, picked);
  }

  /// Downloads the model in the background; the editor stays usable and
  /// [_modelStrip] runs meanwhile. The notice says it began and, once it
  /// ended, offers 「글자로 바꾸기」 again (while the lasso still holds
  /// [picked], as the calendar offers its day) or 「다시 받기」.
  void _downloadModel(HandwritingRecognizer recognizer, SelectResult picked) {
    final models = recognizer.models;
    final download = models.start(_language);
    _side.notice.show(
      KitModelStatus.busy(handwritingLanguages[_language]!.name),
    );
    unawaited(
      download.then((_) {
        if (!mounted) return;
        final error = models.lastError(_language);
        if (error != null) {
          _side.notice.show(
            KitModelStatus.failed(userErrorMessage(error)),
            action: KitModelStatus.retry,
            onAction: () {
              if (mounted) _downloadModel(recognizer, picked);
            },
          );
          return;
        }
        final select = currentTool;
        final still =
            select is Select &&
            select.doneSelecting &&
            identical(select.selectResult, picked);
        _side.notice.show(
          KitModelStatus.done,
          action: KitModelStatus.convert,
          onAction: still
              ? () {
                  if (mounted) unawaited(_selectionToText());
                }
              : null,
        );
      }),
    );
  }
}
