import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:logging/logging.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/components/canvas/canvas_image.dart';
import 'package:saber/components/kit/kit_tokens.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/editor_history.dart';
import 'package:saber/data/editor/ink_swap.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/editor/page_list.dart';
import 'package:saber/data/extensions/change_notifier_extensions.dart';
import 'package:saber/data/ink/hold_to_line.dart';
import 'package:saber/data/ink/ink_input_policy.dart';
import 'package:saber/data/ink/pen_kind.dart';
import 'package:saber/data/ink/pen_prefs.dart';
import 'package:saber/data/ink/selection_ops.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/_tool.dart';
import 'package:saber/data/tools/eraser.dart';
import 'package:saber/data/tools/laser_pointer.dart';
import 'package:saber/data/tools/pen.dart';
import 'package:saber/data/tools/select.dart';

/// What the editor's ink input reads and asks of the editor.
abstract interface class EditorInkHost {
  EditorCoreInfo get coreInfo;
  EditorHistory get history;
  PageList get pageList;
  Tool get currentTool;
  set currentTool(Tool tool);

  /// The last [currentTool] that was not the eraser.
  Tool get lastNonEraserTool;

  /// The page under the current draw gesture.
  int? get dragPageIndex;
  set dragPageIndex(int? index);

  bool get mounted;

  /// Whether the note is read-only, locked, loading, placing a link,
  /// picking a colour or in gesture mode: pens and fingers draw nothing.
  bool get inkBlocked;

  /// Where the pen is on screen now, null when it is lifted.
  set strokeAt(Offset? at);

  /// 객체 정렬's guides while a move of what the lasso holds snaps; null
  /// when none.
  set alignGuides(AlignGuides? guides);

  /// Where what the lasso holds is while it is moved, for its one dashed
  /// frame; null when no move goes on.
  set movingFrame(MovingFrame? frame);

  /// Builds the editor again (the editor's `setState`).
  void rebuild(VoidCallback fn);

  /// A draw gesture began: the note is busy and dirty.
  void drawBegan();

  /// A draw gesture ended. [save] starts the delayed autosave.
  void drawEnded({required bool save});

  int? onWhichPageIsFocalPoint(Offset focalPoint);
  void undo([EditorHistoryItem? item]);
}

/// 객체 정렬's guide lines on the page at [pageIndex], each from one end to
/// the other, in page units.
typedef AlignGuides = ({int pageIndex, List<(Offset, Offset)> lines});

/// What the lasso holds on the page at [pageIndex] while it is moved: the
/// rectangle round it ([selectionArea]), in page units.
typedef MovingFrame = ({int pageIndex, Rect area});

/// The rectangle around the lassoed strokes, pictures and text boxes (not
/// the loop); null when it holds none.
Rect? selectionArea(SelectResult selection) {
  Rect? area;
  for (final rect in [
    for (final stroke in selection.strokes) stroke.lowQualityPath.getBounds(),
    for (final image in selection.images) image.dstRect,
    for (final box in selection.textBoxes) box.rect,
  ]) {
    area = area?.expandToInclude(rect) ?? rect;
  }
  return area;
}

/// What a move on [page] may snap to with 객체 정렬: each stroke but the
/// highlighters (the preview leaves them out, line 5354), picture and text
/// box that is not one of [moving].
List<Rect> snapTargets(EditorPage page, Iterable<Object> moving) {
  final skip = Set<Object>.identity()..addAll(moving);
  return [
    for (final stroke in page.strokes)
      if (stroke.toolId != .highlighter && !skip.contains(stroke))
        stroke.lowQualityPath.getBounds(),
    for (final image in page.images)
      if (!skip.contains(image)) image.dstRect,
    for (final box in page.textBoxes)
      if (!skip.contains(box)) box.rect,
  ];
}

/// Where 객체 정렬 shifts [moving] (a move as far as the hand took it) on a
/// page of [page] size among [targets], [pageScale] screen pixels a unit; no
/// shift and no guides while the document ⋯ switch is off.
SnapResult snapWhenAligning({
  required Rect moving,
  required List<Rect> targets,
  required Size page,
  required double pageScale,
}) => stows.objectAlignment.value
    ? snapMove(
        moving: moving,
        others: targets,
        page: page,
        tolerance: KitTokens.alignSnapDistance / pageScale,
      )
    : (delta: Offset.zero, guides: const []);

/// Screen pixels per unit of [page] (as it is drawn now).
double screenScaleOf(EditorPage page) {
  final box = page.renderBox!;
  return box.localToGlobal(const Offset(1, 0)).dx -
      box.localToGlobal(Offset.zero).dx;
}

/// The editor's draw gestures: pen, eraser, selection and laser pointer
/// strokes, and telling a stroke from a pinch.
class EditorInkInput {
  new(this.host);

  final EditorInkHost host;
  final _log = Logger('EditorInkInput');

  Tool get _tool => host.currentTool;

  /// The position of the previous draw gesture event.
  /// Used to move a selection.
  Offset previousPosition = .zero;

  /// The total offset of the current move gesture (the hand's).
  Offset moveOffset = .zero;

  /// A move of what the lasso holds: where it was as the move began (null:
  /// no such move), what else on its page it may snap to (객체 정렬), the
  /// screen pixels a page unit, and how far it has moved, snapped (recorded
  /// in the history). Each frame snaps where the hand is, [moveOffset], so
  /// the hand pulls a snapped move free again.
  Rect? _moveFrom;
  var _snapTargets = const <Rect>[];
  var _pageScale = 1.0;
  Offset _moved = .zero;

  var isHovering = true;

  /// Whether the last pen or eraser gesture added a history item.
  var lastDrawRecorded = false;

  /// The drag page's strokes, pictures and text boxes when the eraser
  /// touched down: the eraser takes them off as it goes, and the undo step
  /// needs their places.
  PageInk? _eraseStart;

  /// The eraser kind the drag started with ([stows.eraserMode] then).
  var _eraseMode = EraserMode.stroke;

  /// The eraser the drag started with, null when it started with another
  /// tool. The drag's moves and its end belong to it even when another tool
  /// is picked before the eraser lifts, and an eraser picked during another
  /// tool's drag erases nothing until the next touch.
  Eraser? _erasing;
  PointerDeviceKind? currentPointerKind;
  double? currentPressure;

  // used to prevent accidentally drawing when pinch zooming
  var lastSeenPointerCount = 0;
  Timer? _lastSeenPointerCountTimer;

  /// If the stylus button is pressed, or was pressed, during the current draw gesture.
  ///
  /// For now, this also includes when an [PointerDeviceKind.inverseStylus] is
  /// used since the stylus rear-end and stylus button currently act the same.
  /// If we add customized button bindings, we may have to separate this again.
  var stylusButtonWasPressed = false;

  /// 「멈추면 직선」 of the stroke an ink pen is drawing (null for other
  /// tools), and the wait for the pen to stay still.
  HoldToLine? _hold;
  Timer? _holdTimer;

  void dispose() {
    _lastSeenPointerCountTimer?.cancel();
    _holdTimer?.cancel();
    // a move cut off (the note closed mid-drag) leaves the loop drawn again
    Select.currentSelect.selectResult.moving = false;
  }

  /// Waits [holdToLineDelay] again for the pen to stay still on [page].
  void _waitForHold(EditorPage page) {
    _holdTimer?.cancel();
    _holdTimer = Timer(holdToLineDelay, () {
      final stroke = Pen.currentStroke;
      if (stroke == null) return;
      _hold?.turn();
      // the end follows the pen itself from now on
      stroke.stabilise(0);
      _straighten(stroke);
      // only the stroke being drawn is drawn again, not the editor
      page.redrawStrokes();
    });
  }

  /// The held stroke as a line from its first point to the pen, on an axis
  /// with the pen's 수평/수직 (usable only with its straight line on).
  void _straighten(Stroke stroke) {
    final kind = penKindOf(_tool);
    stroke.straightenWhileDrawing(
      axisLock: kind != null && straightLineOf(kind) && axisLockOf(kind),
    );
  }

  bool isDrawGesture(ScaleStartDetails details) {
    if (host.inkBlocked) return false;

    CanvasImage.activeListener
        .notifyListenersPlease(); // un-select active image

    final acceptedStylus =
        details.pointerCount == 1 &&
        (details.kind == PointerDeviceKind.stylus ||
            details.kind == PointerDeviceKind.invertedStylus);
    _lastSeenPointerCountTimer?.cancel();
    if (acceptedStylus) {
      // The touch debounce must not delay a pen or undo its completed stroke.
      lastSeenPointerCount = 0;
    } else if (lastSeenPointerCount >= 2) {
      // was a zoom gesture, ignore
      return false;
    } else if (details.pointerCount >= 2) {
      // is a zoom gesture, remove accidental stroke
      // Only the first finger's own change: a stroke or erase that changed
      // nothing left no history, and the item before it is the user's.
      if (lastSeenPointerCount == 1 &&
          lastDrawRecorded &&
          stows.editorFingerDrawing.value &&
          (_tool is Pen || _tool is Eraser)) {
        lastDrawRecorded = false;
        final item = host.history.removeAccidentalStroke();
        if (item != null) host.undo(item);
      }
      lastSeenPointerCount = details.pointerCount;
      return false;
    } else {
      // is a stroke
      lastSeenPointerCount = details.pointerCount;
    }

    host.dragPageIndex = host.onWhichPageIsFocalPoint(details.focalPoint);
    if (host.dragPageIndex == null) return false;

    if (_tool == Tool.textEditing) {
      return false;
    } else if (inkRoute(
              device: details.kind ?? PointerDeviceKind.touch,
              touches: details.pointerCount,
              gestureMode: false,
              fingerDrawing: stows.editorFingerDrawing.value,
            ) ==
            InkRoute.draw ||
        currentPointerKind == PointerDeviceKind.stylus ||
        currentPointerKind == PointerDeviceKind.invertedStylus ||
        currentPressure != null) {
      return true;
    } else {
      _log.fine('Non-stylus found, rejected stroke');
      return false;
    }
  }

  void onDrawStart(ScaleStartDetails details) {
    host.strokeAt = details.focalPoint;
    host.drawBegan();
    final dragPageIndex = host.dragPageIndex!;
    final page = host.coreInfo.pages[dragPageIndex];
    final position = page.renderBox!.globalToLocal(details.focalPoint);
    host.history.canRedo = false;
    _erasing = null;

    if (_tool is Pen) {
      // The page's zoom and fit on screen, so the stabiliser smooths and the
      // pen stays still the same on screen however far the page is zoomed.
      final screenScale = page.renderBox!
          .getTransformTo(null)
          .getMaxScaleOnAxis();
      (_tool as Pen).onDragStart(
        position,
        page,
        dragPageIndex,
        currentPressure,
        screenScale: screenScale,
      );
      // every ink pen, whatever its straight line; not the shape pen. The
      // wait starts once the pen leaves where it touched down, so a pause
      // there before writing keeps the stroke freehand.
      _holdTimer?.cancel();
      _hold = null;
      if (isInkTool(_tool)) {
        _hold = HoldToLine(slop: holdToLineSlop / screenScale)..start(position);
      }
    } else if (_tool is Eraser) {
      final eraser = _erasing = _tool as Eraser;
      _eraseStart = pageInkOf(page);
      _eraseMode = stows.eraserMode.value;
      switch (_eraseMode) {
        case EraserMode.lasso:
          // Nothing is erased until the loop is closed (onDrawEnd).
          eraser.startLasso(position, dragPageIndex);
        case EraserMode.partial:
          // The page's strokes change at each frame now: its ink cache
          // draws the paths until the eraser is lifted.
          page.inkChanging = true;
          eraser.partialEraseAt(position, page);
          eraser.eraseObjectsAt(position, page);
        case EraserMode.stroke:
          // Empty pages are tidied in onDrawEnd: removing the page under the
          // eraser here would leave the drag on a page that is gone.
          for (final stroke in eraser.checkForOverlappingStrokes(
            position,
            page.strokes,
          )) {
            page.strokes.remove(stroke);
          }
          eraser.eraseObjectsAt(position, page);
      }
    } else if (_tool is Select) {
      final select = _tool as Select;
      _moveFrom = null;
      if (select.doneSelecting &&
          select.selectResult.pageIndex == dragPageIndex &&
          select.selectResult.path.contains(position)) {
        // drag selection in onDrawUpdate
        final picked = select.selectResult;
        _moveFrom = selectionArea(picked);
        _snapTargets = snapTargets(page, [
          ...picked.strokes,
          ...picked.images,
          ...picked.textBoxes,
        ]);
        _pageScale = screenScaleOf(page);
      } else {
        select.onDragStart(position, dragPageIndex);
        host.history.canRedo = true; // selection doesn't affect history
      }
    } else if (_tool is LaserPointer) {
      (_tool as LaserPointer).onDragStart(position, page, dragPageIndex);
    }

    previousPosition = position;
    moveOffset = .zero;
    _moved = .zero;

    if (_tool is! Select) {
      Select.currentSelect.unselect();
    }

    // setState to let canvas know about currentStroke
    host.rebuild(() {});
  }

  void onDrawUpdate(ScaleUpdateDetails details) {
    host.strokeAt = details.focalPoint;
    final page = host.coreInfo.pages[host.dragPageIndex!];
    final position = page.renderBox!.globalToLocal(details.focalPoint);
    final offset = position - previousPosition;

    if (_erasing == null && _tool is Pen) {
      (_tool as Pen).onDragUpdate(position, currentPressure);
      if (_hold case final hold?) {
        if (hold.isLine) {
          if (Pen.currentStroke case final stroke?) _straighten(stroke);
        } else if (hold.moved(position)) {
          _waitForHold(page);
        }
      }
      page.redrawStrokes();
    } else if (_erasing case final eraser?) {
      switch (_eraseMode) {
        case EraserMode.lasso:
          eraser.extendLasso(position);
        case EraserMode.partial:
          eraser.partialEraseAt(position, page, from: previousPosition);
          // a picture or box rubbed out is a widget less on the page
          if (eraser.eraseObjectsAt(position, page, from: previousPosition)) {
            host.rebuild(() {});
          }
        case EraserMode.stroke:
          for (final stroke in eraser.checkForOverlappingStrokes(
            position,
            page.strokes,
          )) {
            page.strokes.remove(stroke);
          }
          if (eraser.eraseObjectsAt(position, page)) host.rebuild(() {});
      }
      page.redrawStrokes();
    } else if (_tool is Select) {
      final select = _tool as Select;
      if (select.doneSelecting) {
        var to = moveOffset + offset;
        if (_moveFrom case final from?) {
          final snap = snapWhenAligning(
            moving: from.shift(to),
            targets: _snapTargets,
            page: page.size,
            pageScale: _pageScale,
          );
          to += snap.delta;
          host.alignGuides = snap.guides.isEmpty
              ? null
              : (pageIndex: host.dragPageIndex!, lines: snap.guides);
          // one dashed frame, not the loop (the 12th draft's 「크기 · 정렬」)
          select.selectResult.moving = true;
          host.movingFrame = (
            pageIndex: host.dragPageIndex!,
            area: from.shift(to),
          );
        }
        final step = to - _moved;
        _moved = to;
        for (final stroke in select.selectResult.strokes) {
          stroke.shift(step);
        }
        for (final image in select.selectResult.images) {
          image.dstRect = image.dstRect.shift(step);
        }
        final boxes = select.selectResult.textBoxes;
        for (final box in boxes) {
          box.shiftBy(.fromLTRB(step.dx, step.dy, step.dx, step.dy));
        }
        select.selectResult.path = select.selectResult.path.shift(step);
        // a box is a widget placed by its rect
        if (boxes.isNotEmpty) host.rebuild(() {});
      } else {
        select.onDragUpdate(position);
      }
      page.redrawStrokes();
    } else if (_tool is LaserPointer) {
      (_tool as LaserPointer).onDragUpdate(position);
      page.redrawStrokes();
    }
    previousPosition = position;
    moveOffset += offset;
  }

  void onDrawEnd(ScaleEndDetails details) {
    host.strokeAt = null;
    host.alignGuides = null;
    host.movingFrame = null;
    final dragPageIndex = host.dragPageIndex!;
    final page = host.coreInfo.pages[dragPageIndex];
    // the loop as before the move
    final picked = Select.currentSelect.selectResult;
    if (picked.moving) {
      picked.moving = false;
      page.redrawStrokes();
    }
    bool shouldSave = true;
    lastDrawRecorded = false;
    _holdTimer?.cancel();
    final held = _hold?.isLine ?? false;
    _hold = null;
    host.rebuild(() {
      if (_erasing == null && _tool is Pen) {
        final newStroke = (_tool as Pen).onDragEnd();
        if (newStroke == null) return;
        if (newStroke.isEmpty) return;

        // A held line ends where the pen lifts; it is not judged again.
        // Otherwise the pen's own straight line (not the shape pen's).
        final kind = penKindOf(_tool);
        if (held) {
          if (newStroke.length >= 2) newStroke.convertToLine();
        } else if (kind != null &&
            straightLineOf(kind) &&
            newStroke.isStraightLine()) {
          newStroke.convertToLine();
        }

        host.pageList.fillTo(newStroke.pageIndex);
        page.insertStroke(newStroke);
        host.history.recordChange(
          EditorHistoryItem(
            type: .draw,
            pageIndex: dragPageIndex,
            strokes: [newStroke],
            images: [],
            page: page,
          ),
        );
        lastDrawRecorded = true;
      } else if (_erasing case final eraser?) {
        _erasing = null;
        if (page.inkChanging) {
          // the page's pictures are made once, in the frame the eraser lifts
          page.inkChanging = false;
          page.redrawStrokes();
        }
        if (eraser.lassoPath != null) {
          if (details.pointerCount > 0) {
            // Another finger landed (a pinch), so the gesture ended with the
            // loop unfinished: drop it rather than erase half a loop.
            eraser.cancelLasso();
          } else {
            // The pen was lifted: erase what the loop holds (the pictures
            // and boxes taken off the page here), in one undo step.
            final inside = eraser.finishLasso(page.strokes, page: page);
            for (final stroke in inside) {
              page.strokes.remove(stroke);
            }
            if (inside.isNotEmpty) page.redrawStrokes();
          }
        }
        eraser.onDragEnd();
        // What the drag took out (strokes, pictures, text boxes) and put in
        // (the partial eraser's pieces), each at its place.
        final swap = InkSwap.since(_eraseStart!, page);
        _eraseStart = null;
        _eraserLifted();
        if (swap.isEmpty) return;
        // One undo step; empty pages are tidied only now, once the eraser
        // is lifted, and the record keeps this page.
        host.pageList.recordReplace([(page: page, swap: swap)]);
        lastDrawRecorded = true;
      } else if (_tool is Eraser) {
        // picked during another tool's drag: it erased nothing
        _eraserLifted();
      } else if (_tool is Select) {
        if (moveOffset == .zero) return;
        final select = _tool as Select;
        if (select.doneSelecting) {
          // as far as it moved, snapped
          if (_moved == .zero) return;
          host.history.recordChange(
            EditorHistoryItem(
              type: .move,
              pageIndex: dragPageIndex,
              strokes: select.selectResult.strokes,
              images: select.selectResult.images,
              textBoxes: select.selectResult.textBoxes,
              offset: .fromLTRB(_moved.dx, _moved.dy, _moved.dx, _moved.dy),
            ),
          );
        } else {
          shouldSave = false;
          select.onDragEnd(page.strokes, page.images, page.textBoxes);

          if (select.selectResult.isEmpty) {
            Select.currentSelect.unselect();
          }
        }
      } else if (_tool is LaserPointer) {
        shouldSave = false;
        final newStroke = (_tool as LaserPointer).onDragEnd(
          page.redrawStrokes,
          (Stroke stroke) {
            page.laserStrokes.remove(stroke);
          },
        );
        if (newStroke != null) page.laserStrokes.add(newStroke);
      }
    });

    host.drawEnded(save: shouldSave);
  }

  /// Takes the tool before the eraser again when the stylus button picked
  /// the eraser or 「사용 후 지우개 해제」 is on, unless another tool was
  /// picked before the eraser lifted.
  void _eraserLifted() {
    if (!stylusButtonWasPressed && !stows.disableEraserAfterUse.value) return;
    stylusButtonWasPressed = false;
    if (_tool is Eraser) host.currentTool = host.lastNonEraserTool;
  }

  void onInteractionEnd(ScaleEndDetails details) {
    // reset after 1ms to keep track of the same gesture only
    _lastSeenPointerCountTimer?.cancel();
    _lastSeenPointerCountTimer = Timer(const Duration(milliseconds: 10), () {
      lastSeenPointerCount = 0;
    });
  }

  void updatePointerData(PointerDeviceKind kind, double? pressure) {
    currentPointerKind = kind;
    currentPressure = pressure;
  }

  void onHovering() {
    isHovering = true;
  }

  void onHoveringEnd() {
    isHovering = false;
  }

  void onStylusButtonChanged(bool buttonIsPressed) {
    stylusButtonWasPressed |= buttonIsPressed;

    if (!isHovering) return;
    if (buttonIsPressed) {
      // button pressed while hovering, switch to Eraser
      if (_tool is! Eraser) {
        host.currentTool = Eraser();
      }
    } else {
      // button was released while hovering, switch back to non-Eraser
      if (_tool is Eraser) {
        host.currentTool = host.lastNonEraserTool;
      }
    }

    if (host.mounted) host.rebuild(() {});
  }
}
