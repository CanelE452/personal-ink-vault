part of 'editor.dart';

/// Typing in a page's text and in its text boxes as undo steps, and the
/// boxes the editor makes and moves. An undo step finds its page by the page
/// object and its box by the box id, wherever the page is by then.
extension EditorTextBoxes on EditorState {
  /// Records each change to [page]'s text, or to [box]'s on it, as an undo
  /// step. A box stays on one page all its life. Listening to the same text
  /// again drops the earlier listening.
  void listenToQuillChanges(EditorPage page, {TextBox? box}) {
    final quill = box?.quill ?? page.quill;
    quill.changeSubscription?.cancel();
    // the events the cancelled listening had still to hear are dropped
    quill.undoEventsDue = 0;
    quill.changeSubscription = quill.controller.changes.listen((event) {
      // the editor's own undo or redo of this text, not typing
      final ownUndo = quill.undoEventsDue > 0;
      if (ownUndo) quill.undoEventsDue--;
      final pageIndex = coreInfo.pages.indexOf(page);
      if (pageIndex < 0) return;
      final undoRedoButtonsNeedUpdating = !history.canUndo || history.canRedo;
      if (!ownUndo) {
        _addQuillChangeToHistory(
          quill: quill,
          page: page,
          pageIndex: pageIndex,
          textBoxId: box?.id,
          event: event,
        );
      }
      createPage(pageIndex); // create empty last page
      if (undoRedoButtonsNeedUpdating) _setState();
      autosaveAfterDelay();
    });
    quill.focusNode.addListener(_onQuillFocusChange);
  }

  /// Listens to [page]'s text and to each of its boxes (a page put in or
  /// opened).
  void _listenToPage(EditorPage page) {
    listenToQuillChanges(page);
    for (final box in page.textBoxes) {
      listenToQuillChanges(page, box: box);
    }
  }

  void _onQuillFocusChange() {
    final left = quillFocus.value;
    for (final page in coreInfo.pages) {
      for (final quill in [
        page.quill,
        for (final b in page.textBoxes) b.quill,
      ]) {
        if (quill.focusNode.hasFocus) quillFocus.value = quill;
      }
    }
    // flutter_quill draws the caret of a text that lost the focus until the
    // text is built again: the page text left for a box kept one. The pages
    // are built again once the text's own focus handling is done (a text
    // waiting to be built then asks for the focus back). A box left with no
    // text goes then.
    if (left != null && !left.focusNode.hasFocus) {
      scheduleMicrotask(() {
        if (!mounted || left.focusNode.hasFocus) return;
        _setState();
        for (final page in coreInfo.pages) {
          final box = page.textBoxes.where((b) => b.quill == left).firstOrNull;
          if (box != null) return _dropIfEmpty(page, box);
        }
      });
    }
  }

  void _addQuillChangeToHistory({
    required QuillStruct quill,
    required EditorPage page,
    required int pageIndex,
    required String? textBoxId,
    required flutter_quill.DocChange event,
  }) {
    // an undo the text field made itself (its own key), not through the
    // editor's history
    final eventWasUndo = quill.controller.hasRedo;
    if (eventWasUndo) return;

    // the change subscription sometimes fires multiple times for the same
    // change, so compare the "before" of each change to merge them
    if (history.canUndo && !history.canRedo) {
      final lastChange = history.peekUndo();
      if (lastChange.type == .quillChange &&
          identical(lastChange.page, page) &&
          lastChange.textBoxId == textBoxId &&
          lastChange.quillChange!.before == event.before) {
        history.undo(); // remove the last change, to be replaced
      }
    }

    history.recordChange(
      EditorHistoryItem(
        type: .quillChange,
        pageIndex: pageIndex,
        strokes: const [],
        images: const [],
        page: page,
        textBoxId: textBoxId,
        quillChange: event,
      ),
    );
    // Quill folds what is typed within 400 ms into one step of its own undo;
    // here each change is a step, so the next change starts a new one there
    // too (this runs before the next key)
    quill.controller.document.history.lastRecorded = 0;
  }

  /// Puts a new text box at [rect] on [page], on top of the others, as one
  /// undo step; none in a locked note (null then). It holds [text] if given
  /// (a paste), in the same step.
  TextBox? addTextBox(EditorPage page, Rect rect, {String? text}) {
    if (_noteLocked) return null;
    final box = _putTextBox(page, rect, text: text);
    // heard through the page list's onTextBoxAdded
    pageList.recordReplace([
      (
        page: page,
        swap: InkSwap(addedTextBoxes: [(page.textBoxes.length - 1, box)]),
      ),
    ]);
    createPage(coreInfo.pages.indexOf(page)); // create empty last page
    _setState();
    autosaveAfterDelay();
    return box;
  }

  /// A new text box at [rect] on top of [page]'s others, holding [text] if
  /// given. No undo step and no save: the caller records the change.
  TextBox _putTextBox(EditorPage page, Rect rect, {String? text}) {
    final box = TextBox(id: newId(), rect: rect);
    if (text != null) box.quill.controller.document.insert(0, text);
    page.textBoxes.add(box);
    return box;
  }

  /// Once [box] is drawn (its height known then), moves it up to end on
  /// [page] if it would run past the page's foot.
  void _keepBoxOnPage(EditorPage page, TextBox box) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final over = box.rect.bottom - page.size.height;
        if (!mounted || over <= 0 || !page.textBoxes.contains(box)) return;
        box.rect = box.rect.shift(Offset(0, -min(over, box.rect.top)));
        _setState();
      });

  /// [canvas] with its texts' undo and redo keys (Ctrl+Z, Ctrl+Y,
  /// Ctrl+Shift+Z in the page text or a box) as the editor's undo and redo:
  /// the text's own undo would bypass the editor's history, and a redo of
  /// its last step would come back as new typing.
  Widget _withTextUndoKeys(Widget canvas) => Actions(
    actions: {
      UndoTextIntent: CallbackAction<UndoTextIntent>(
        onInvoke: (_) => _actions.run(AppActionIds.undo, context),
      ),
      RedoTextIntent: CallbackAction<RedoTextIntent>(
        onInvoke: (_) => _actions.run(AppActionIds.redo, context),
      ),
    },
    child: canvas,
  );

  /// The text tool's tap at [at] on [page], away from the page text: while
  /// a box has the focus, it only puts that box down. Otherwise a new box
  /// there, as wide as the preview's share of the page (moved left where
  /// the page would end it), with the focus. None in a locked note.
  void _makeTextBoxAt(EditorPage page, Offset at) {
    for (final each in coreInfo.pages) {
      for (final box in each.textBoxes) {
        if (box.quill.focusNode.hasFocus) return box.quill.focusNode.unfocus();
      }
    }
    final width = page.size.width * KitTokens.textBoxNewWidthShare;
    final left = max(0.0, min(at.dx, page.size.width - width));
    final box = addTextBox(page, Rect.fromLTWH(left, at.dy, width, 0));
    box?.quill.focusNode.requestFocus();
  }

  /// Takes [box] off [page] if its text is empty and the change that put it
  /// there is still to undo, together with every change to it: an empty box
  /// left behind would be saved, invisible, and make the note version 21.
  /// No undo step and no save (a save the box's putting there was waiting
  /// for is called off).
  void _dropIfEmpty(EditorPage page, TextBox box) {
    if (!box.isBlank) return;
    // the change of addTextBox: this box put on this page, nothing else
    bool putThere(EditorHistoryItem item) {
      final swaps = item.swaps;
      if (item.type != .replace || swaps == null || swaps.length != 1) {
        return false;
      }
      final (page: on, :swap) = swaps.single;
      return identical(on, page) &&
          swap.addedTextBoxes.length == 1 &&
          identical(swap.addedTextBoxes.single.$2, box) &&
          swap.removedTextBoxes.isEmpty &&
          swap.addedStrokes.isEmpty &&
          swap.removedStrokes.isEmpty &&
          swap.addedImages.isEmpty &&
          swap.removedImages.isEmpty;
    }

    if (!history.forget(putThere)) return;
    history.forget((item) => item.textBoxId == box.id);
    page.textBoxes.remove(box);
    box.quill.changeSubscription?.cancel();
    if (quillFocus.value == box.quill) quillFocus.value = null;
    // the box's editor goes with this build; its text after that
    WidgetsBinding.instance.addPostFrameCallback((_) => box.dispose());
    pageList.tidyEnd();
    autosaveAfterDelay();
    _setState();
  }

  /// Records that [box] on [page], which was at [before], is now at its
  /// rect, as one undo step; nothing when it has not changed. The screen
  /// changes the box's rect while it is dragged and calls this once at the
  /// end.
  void recordTextBoxMove(EditorPage page, TextBox box, Rect before) {
    if (_noteLocked) {
      // a locked note does not change: the box goes back
      box.rect = before;
      _setState();
      return;
    }
    final after = box.rect;
    if (after == before) return;
    history.recordChange(
      EditorHistoryItem(
        type: .moveTextBox,
        pageIndex: coreInfo.pages.indexOf(page),
        strokes: const [],
        images: const [],
        page: page,
        textBoxId: box.id,
        offset: .fromLTRB(
          after.left - before.left,
          after.top - before.top,
          after.right - before.right,
          after.bottom - before.bottom,
        ),
      ),
    );
    _setState();
    autosaveAfterDelay();
  }
}
