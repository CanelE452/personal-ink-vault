part of 'editor.dart';

/// Lasso ⋯ 자르기 · 복사하기 · 붙여넣기 (and Ctrl+V): the app's clipboard
/// keeps what the lasso held as it is, the system's gets a picture of it.
/// A paste puts in that fragment, or what another app copied after it: a
/// picture as a photo, text as a new box. Each is one undo step.
extension _EditorLassoClipboard on EditorState {
  InkClipboard get _inkClipboard =>
      InkClipboardScope.maybeOf(context) ??
      (_ownClipboard ??= InkClipboard(bridge: const NoSystemClipboard()));

  /// Copies what the lasso holds; with [cut], takes it off the page once
  /// its photos' bytes are read, unless the lasso let go or holds something
  /// else by then, or a later copy overtook this one (it would be in none).
  /// A photo that cannot be read stops it (logged, the notice line says
  /// so), the page and the clip copied before as they were.
  Future<void> _copySelection({bool cut = false}) async {
    final select = currentTool;
    if (select is! Select || !select.doneSelecting) return;
    final picked = select.selectResult;
    if (picked.isEmpty || (cut && _noteLocked)) return;
    final page = coreInfo.pages[picked.pageIndex];
    final clipboard = _inkClipboard;
    final InkFragment? fragment;
    try {
      fragment = await clipboard.hold(
        () => fragmentOf(picked),
        png: fragmentPng,
        text: _boxesText(picked.textBoxes),
      );
    } catch (error, stackTrace) {
      logUserError(error, stackTrace);
      if (mounted) _side.notice.show('복사하지 못했습니다');
      return;
    }
    if (fragment == null || !mounted) return;
    _takenSpots.removeWhere((spot) => !identical(spot.fragment, fragment));
    if (!cut) {
      // the original stays: a paste on its page goes beside it
      _takenSpots.add((
        fragment: fragment,
        page: page,
        at: fragment.bounds.topLeft,
      ));
      return;
    }
    final still =
        identical(currentTool, select) &&
        select.doneSelecting &&
        identical(select.selectResult, picked);
    if (still && !_noteLocked) _deleteSelection();
  }

  /// Pastes what was copied last ([InkClipboard.read], which reads the
  /// system clipboard only now). The box being written in takes Ctrl+V
  /// itself; the menu row does nothing then.
  Future<void> paste() async {
    if (quillFocus.value?.focusNode.hasFocus ?? false) return;
    if (_noteLocked) return;
    final pasting = await _inkClipboard.read();
    if (pasting == null || !mounted || _noteLocked) return;
    if (pasting.fragment case final fragment?) {
      _pasteFragment(fragment);
    } else if (pasting.image case final image?) {
      await _pickPhotos([
        (bytes: image, extension: pasting.imageExtension ?? '.png'),
      ]);
    } else if (pasting.text case final text?) {
      _pasteText(text);
    }
  }

  /// [fragment] in the middle of the view on the page shown, the lasso
  /// holding it. A fragment that cannot be read puts nothing in (logged,
  /// the notice line says so).
  void _pasteFragment(InkFragment fragment) {
    final pageIndex = currentPageIndex;
    final page = coreInfo.pages[pageIndex];
    // spots of a fragment copied before are no use now (nor its photos)
    _takenSpots.removeWhere((spot) => !identical(spot.fragment, fragment));
    final spot = _pasteSpot(fragment, page);
    final before = pageInkOf(page);
    final SelectResult placed;
    try {
      placed = placeFragment(
        fragment,
        page,
        spot.center,
        pageIndex: pageIndex,
        sbnPath: coreInfo.filePath,
        assets: coreInfo.assetCache,
        nextImageId: () => coreInfo.nextImageId++,
      );
    } catch (error, stackTrace) {
      logUserError(error, stackTrace);
      _side.notice.show('붙여넣지 못했습니다');
      return;
    }
    // its photos answer to this editor, as those of a note it opens do
    for (final image in placed.images) {
      image.onMoveImage = onMoveImage;
      image.onDeleteImage = onDeleteImage;
      image.onMiscChange = autosaveAfterDelay;
    }
    _takenSpots.add((fragment: fragment, page: page, at: spot.topLeft));
    // a swap, so the new boxes are heard (PageList.onTextBoxAdded)
    pageList.recordReplace([(page: page, swap: InkSwap.since(before, page))]);
    createPage(pageIndex);

    final select = Select.currentSelect;
    currentTool = select;
    select
      ..selectResult = placed
      ..doneSelecting = true;
    autosaveAfterDelay();
    _setState();
  }

  /// Where [fragment] goes on [page]: in the middle of the view, inside the
  /// page if it fits (its top left inside if not), [copyNudge] further while
  /// its original or an earlier paste of it is there, still inside the page
  /// (in a corner of the page it stays where it is).
  Rect _pasteSpot(InkFragment fragment, EditorPage page) {
    final size = fragment.bounds.size;
    double into(double start, double length, double room) =>
        length >= room ? 0 : start.clamp(0, room - length).toDouble();
    Rect onPage(Offset topLeft) => Rect.fromLTWH(
      into(topLeft.dx, size.width, page.size.width),
      into(topLeft.dy, size.height, page.size.height),
      size.width,
      size.height,
    );
    var spot = onPage(_viewCentreOnPage(page) - size.center(Offset.zero));
    final taken = [
      for (final s in _takenSpots)
        if (identical(s.fragment, fragment) && identical(s.page, page)) s.at,
    ];
    while (taken.any((at) => (at - spot.topLeft).distance <= 1)) {
      final next = onPage(spot.topLeft + copyNudge);
      if (next == spot) break;
      spot = next;
    }
    return spot;
  }

  /// The middle of what the editor shows, on [page], kept on the page; the
  /// page's middle when the page is not drawn.
  Offset _viewCentreOnPage(EditorPage page) {
    final view = _canvasGestureDetectorKey.currentContext?.findRenderObject();
    final drawn = page.renderBox;
    var at = page.size.center(Offset.zero);
    if (view is RenderBox && view.hasSize && drawn != null && drawn.attached) {
      at = drawn.globalToLocal(
        view.localToGlobal(view.size.center(Offset.zero)),
      );
    }
    return Offset(
      at.dx.clamp(0, page.size.width).toDouble(),
      at.dy.clamp(0, page.size.height).toDouble(),
    );
  }

  /// Another app's [text] as a new box, its top in the middle of the view;
  /// once drawn (its height known then), moved up to end on the page if it
  /// would run past it.
  void _pasteText(String text) {
    final page = coreInfo.pages[currentPageIndex];
    final width = page.size.width * KitTokens.textBoxNewWidthShare;
    final centre = _viewCentreOnPage(page);
    final left = max(0.0, min(centre.dx - width / 2, page.size.width - width));
    final box = addTextBox(
      page,
      Rect.fromLTWH(left, centre.dy, width, 0),
      text: text,
    );
    if (box == null) return;
    _keepBoxOnPage(page, box);
  }
}

/// The boxes' text for other apps, from the top box down; null without
/// boxes.
String? _boxesText(List<TextBox> boxes) {
  if (boxes.isEmpty) return null;
  final fromTop = [...boxes]..sort((a, b) => a.rect.top.compareTo(b.rect.top));
  return [
    for (final box in fromTop)
      box.quill.controller.document.toPlainText().trimRight(),
  ].join('\n');
}
