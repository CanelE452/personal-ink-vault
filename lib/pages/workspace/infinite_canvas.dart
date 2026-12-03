import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:ink_vault_core/ink_vault_core.dart' show newId;
import 'package:perfect_freehand/perfect_freehand.dart' show StrokeOptions;
import 'package:saber/components/ink_ui/editor_toolbar/kit_editor_toolbar.dart';
import 'package:saber/components/ink_ui/editor_toolbar/toolbar_tools_layout.dart';
import 'package:saber/components/ink_ui/floating_bar/kit_floating_bar.dart';
import 'package:saber/components/ink_ui/host_focus.dart';
import 'package:saber/components/ink_ui/hover_badge.dart';
import 'package:saber/components/ink_ui/kit_mode_pill.dart';
import 'package:saber/components/ink_ui/kit_zoom_badge.dart';
import 'package:saber/components/ink_ui/selection_bars/kit_capture_window.dart';
import 'package:saber/components/ink_ui/selection_bars/kit_lasso_bar.dart';
import 'package:saber/components/ink_ui/selection_bars/kit_resize_handles.dart';
import 'package:saber/components/ink_ui/selection_bars/selection_frame_parts.dart';
import 'package:saber/components/kit/kit_icon.dart';
import 'package:saber/components/kit/kit_pen_art.dart';
import 'package:saber/components/kit/kit_tokens.dart';
import 'package:saber/components/kit/kit_undo_notice.dart';
import 'package:saber/components/user_error_text.dart';
import 'package:saber/data/actions/app_action.dart';
import 'package:saber/data/actions/app_action_ids.dart';
import 'package:saber/data/actions/app_action_registry.dart';
import 'package:saber/data/actions/shortcut_keys.dart';
import 'package:saber/data/audio/records_here.dart';
import 'package:saber/data/editor/picture_saver.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/ink/hold_to_line.dart';
import 'package:saber/data/ink/ink_clipboard.dart';
import 'package:saber/data/ink/ink_engine.dart';
import 'package:saber/data/ink/ink_fragment.dart';
import 'package:saber/data/ink/ink_input_policy.dart';
import 'package:saber/data/ink/ink_tool_state.dart';
import 'package:saber/data/ink/partial_erase.dart';
import 'package:saber/data/ink/stack_rule.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/_tool.dart';
import 'package:saber/data/tools/eraser.dart';
import 'package:saber/data/tools/eraser_targets.dart';
import 'package:saber/data/tools/highlighter.dart';
import 'package:saber/data/tools/pen.dart';
import 'package:saber/data/user_error.dart';
import 'package:saber/data/vault/infinite_document.dart';
import 'package:saber/pages/workspace/infinite_clipboard.dart';
import 'package:saber/pages/workspace/infinite_painters.dart';
import 'package:sbn/tool_id.dart';

part 'infinite_ink_adapter.dart';
part 'infinite_lasso.dart';

enum _Tool { pen, highlighter, eraser, lasso, pan }

class InfiniteCanvas extends StatefulWidget {
  final InfiniteDocument initialDocument;
  final Future<void> Function(InfiniteDocument) onSave;
  final InfiniteViewport initialViewport;
  final Future<void> Function(InfiniteViewport)? onSaveViewport;
  final ValueChanged<bool>? onDirtyChanged;
  final ValueChanged<bool>? onBusyChanged;
  final Duration autosaveDelay;

  /// Whether the vault keeps attachments such as recordings and the quick
  /// note (format 2): the editor's toolbar there has a record button on
  /// Android and the 「노트 창」 button, which the bar makes room for.
  final bool vaultKeepsAttachments;

  /// The note's name: 화면 캡처 names its pictures after it (none: 「무한
  /// 노트」).
  final String? title;
  const new({
    super.key,
    required this.initialDocument,
    required this.onSave,
    this.initialViewport = const InfiniteViewport(),
    this.onSaveViewport,
    this.onDirtyChanged,
    this.onBusyChanged,
    this.autosaveDelay = const Duration(milliseconds: 700),
    this.vaultKeepsAttachments = false,
    this.title,
  });
  @override
  State<InfiniteCanvas> createState() => InfiniteCanvasState();
}

/// The infinite note (Task 18): the editor's toolbar with the tools its
/// engine has (펜 · 지우개 · 올가미 · 이동, and 원점으로 · 저장 at the end),
/// the floating bar and its windows for the pen, the highlighter and the
/// eraser ([_InkAdapter]), the pen tip badge, the mode pill and the zoom
/// badge over the page.
class InfiniteCanvasState extends State<InfiniteCanvas> {
  /// The pen widths, the floating bar's three among them; the highlighter's
  /// are [_highlighterScale] times as wide.
  static const _quickWidths = [1.0, 2.5, 5.0];
  static const _minWidth = 1.0;
  static const _maxWidth = 8.0;
  static const _highlighterScale = 5.0;
  late InfiniteDocument _document;
  var _view = const InfiniteViewport();

  /// The view scale for the zoom pill; it notifies only when the scale changes.
  final _zoomScale = ValueNotifier<double>(1);
  Size _surfaceSize = Size.zero;

  InfiniteViewport get _viewport => _view;
  set _viewport(InfiniteViewport value) {
    _view = value;
    _zoomScale.value = value.scale;
  }

  final _undo = <InfiniteDocument>[];
  final _redo = <InfiniteDocument>[];
  final _contacts = <int, PointerEvent>{};
  final _selected = <String>{};
  final _erased = <String>{};
  final _points = <InfinitePoint>[];
  final _lasso = <Offset>[];
  _Tool _tool = _Tool.pen;

  /// The pen or the highlighter last in hand, and the last tool that is not
  /// the eraser (its 「자동 해제」 goes back to it).
  _Tool _lastInk = _Tool.pen;
  _Tool _lastNonEraser = _Tool.pen;
  _Tool? _activeTool;

  /// The colour of new strokes: the floating bar's first dot at first
  /// (ledger ruling, Task 18), so that dot is ringed. It and the pen's
  /// [_width] are heard by the floating bar alone (through the ink tool
  /// state): changing them builds and paints nothing else.
  late final ValueNotifier<int> _color;
  final _width = ValueNotifier(2.5);
  var _activeWidth = 2.5;

  /// The pen of the stroke being drawn and its opacity and line, taken as
  /// it starts (stage 2 Task 27); null for the other tools.
  InfiniteInkTool? _activeInk;
  var _activeStyle = const StrokeStyle();

  /// 「멈추면 직선」 of the stroke being drawn, and the wait for the pen to
  /// stay still.
  HoldToLine? _hold;
  Timer? _holdTimer;

  /// The partial eraser: whether it is going, where it was at the last
  /// event, and the document as it has cut it (null until it cuts). Lifted,
  /// that document is one step back ([_commit]).
  var _cutting = false;
  Offset? _cutFrom;
  InfiniteDocument? _cutDocument;
  final _strokeInk = InfiniteInk();
  int? _activePointer;
  int? _panPointer;
  var _stylusDown = false;
  DateTime? _lastStylus;
  Offset? _selectionStart;
  Offset _selectionDelta = Offset.zero;
  InfiniteViewport? _touchStartViewport;
  Offset? _touchStartFocal;
  double _touchStartDistance = 1;
  var _generation = 0;
  var _savedGeneration = 0;
  var _lastDirty = false;
  var _lastBusy = false;
  var _saving = false;
  var _saveFailed = false;
  Timer? _autosave;
  Completer<void>? _interactionDone;
  Future<void>? _saveFuture;

  final _actions = AppActionRegistry();
  late final _ink = _InkAdapter(this);
  late final _lassoActions = _InfiniteLasso(this);

  /// 화면 캡처's 저장: the device's photo library (a computer asks where).
  @visibleForTesting
  PictureSaver savePicture = savePictureToGallery;
  final _floatingBarOpen = ValueNotifier(true);
  final _floatingBarFrom = ValueNotifier<double?>(null);
  final _hoverBadge = HoverBadgeController();
  final _focus = FocusNode(debugLabel: 'Infinite note');

  /// The tip of the stroke on the page now, on the screen: the floating bar
  /// fades out of its way.
  final _strokeAt = ValueNotifier<Offset?>(null);

  /// Whether fingers are on the page, for the zoom badge.
  final _touching = ValueNotifier(false);

  InfiniteDocument get document => _document;
  InfiniteViewport get viewport => _viewport;
  bool get _interacting => _activePointer != null;
  bool get _dirty => _generation != _savedGeneration;

  @override
  void initState() {
    super.initState();
    _document = widget.initialDocument;
    _viewport = widget.initialViewport;
    _color = ValueNotifier(floatingBarDotColours().first.toARGB32())
      ..addListener(_ink.sync);
    _width.addListener(_ink.sync);
    stows.editorGestureMode.addListener(_gestureModeChanged);
    stows.editorFingerDrawing.addListener(_sharedSettingChanged);
    stows.lastZoomLock.addListener(_sharedSettingChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) takeFocusFromHost(_focus);
    });
  }

  /// Gesture mode on: the pen tip badge forgets where the pen was.
  void _gestureModeChanged() {
    if (stows.editorGestureMode.value) _hoverBadge.value = null;
  }

  /// 손가락 필기 and 확대 잠금 are the editor's settings: the actions and
  /// the zoom badge show them again.
  void _sharedSettingChanged() {
    if (mounted) setState(() {});
  }

  void _notifyState() {
    final busy = _interacting || _saving;
    if (_lastBusy != busy) {
      _lastBusy = busy;
      widget.onBusyChanged?.call(busy);
    }
    if (_lastDirty != _dirty) {
      _lastDirty = _dirty;
      widget.onDirtyChanged?.call(_dirty);
    }
  }

  void _scheduleSave() {
    _autosave?.cancel();
    _autosave = Timer(widget.autosaveDelay, () {
      if (mounted) unawaited(_saveFromUi());
    });
  }

  void _commit(InfiniteDocument next) {
    _undo.add(_document);
    _redo.clear();
    _document = next;
    _generation++;
    _notifyState();
    _scheduleSave();
  }

  void _undoOrRedo({required bool redo}) {
    if (_interacting) return;
    final source = redo ? _redo : _undo;
    if (source.isEmpty) return;
    setState(() {
      (redo ? _undo : _redo).add(_document);
      _document = source.removeLast();
      _selected.clear();
      _lassoActions.letGo();
      _generation++;
      _notifyState();
      _scheduleSave();
    });
  }

  Future<void> save() {
    _autosave?.cancel();
    final existing = _saveFuture;
    if (existing != null) return existing;
    final saving = _saveCurrent();
    _saveFuture = saving;
    saving.then(
      (_) {
        if (identical(_saveFuture, saving)) _saveFuture = null;
      },
      onError: (Object _, StackTrace _) {
        if (identical(_saveFuture, saving)) _saveFuture = null;
      },
    );
    return saving;
  }

  Future<void> _saveCurrent() async {
    _saving = true;
    _notifyState();
    if (mounted) setState(() {});
    try {
      while (true) {
        await _interactionDone?.future;
        if (!_dirty) break;
        final generation = _generation;
        await widget.onSave(_document);
        _savedGeneration = generation;
        _saveFailed = false;
        _notifyState();
      }
      await widget.onSaveViewport?.call(_viewport);
    } catch (_) {
      _saveFailed = true;
      rethrow;
    } finally {
      _saving = false;
      if (mounted) {
        _notifyState();
        setState(() {});
      }
    }
  }

  Future<void> _saveFromUi() async {
    try {
      await save();
    } catch (_) {
      // The dirty document and retry action stay visible.
    }
  }

  bool _isStylus(PointerEvent event) =>
      event.kind == PointerDeviceKind.stylus ||
      event.kind == PointerDeviceKind.invertedStylus;

  InfinitePoint _point(PointerEvent event) {
    final world = _viewport.screenToWorld(event.localPosition);
    final range = event.pressureMax - event.pressureMin;
    final pressure = range > 0
        ? ((event.pressure - event.pressureMin) / range)
              .clamp(0.0, 1.0)
              .toDouble()
        : 1.0;
    return InfinitePoint(world.dx, world.dy, pressure: pressure);
  }

  void _down(PointerDownEvent event) {
    final stylus = _isStylus(event);
    if (stylusTurnsFingerDrawingOff(
      device: event.kind,
      autoDisable: stows.autoDisableFingerDrawingWhenStylusDetected.value,
      toggleHidden: stows.hideFingerDrawingToggle.value,
    )) {
      stows.editorFingerDrawing.value = false;
    }
    if (event.kind == PointerDeviceKind.touch &&
        (_stylusDown ||
            (_lastStylus != null &&
                DateTime.now().difference(_lastStylus!) <
                    const Duration(milliseconds: 300))))
      return;
    if (stylus) {
      if (_activePointer != null &&
          _contacts[_activePointer]?.kind == PointerDeviceKind.touch) {
        setState(() => _finish(cancel: true));
      }
      _stylusDown = true;
      _lastStylus = DateTime.now();
      _contacts.removeWhere(
        (_, contact) => contact.kind == PointerDeviceKind.touch,
      );
    }
    _contacts[event.pointer] = event;
    _touching.value = _touches.isNotEmpty;
    final route = inkRoute(
      device: event.kind,
      touches: event.kind == PointerDeviceKind.touch ? _touches.length : 1,
      gestureMode: stows.editorGestureMode.value,
      fingerDrawing: stows.editorFingerDrawing.value,
      panTool: _tool == _Tool.pan,
      singleFingerPanLock: stows.lastSingleFingerPanLock.value,
    );
    if (event.kind == PointerDeviceKind.touch && route != InkRoute.draw) {
      if (_activePointer != null &&
          _contacts[_activePointer]?.kind == PointerDeviceKind.touch)
        setState(() => _finish(cancel: true));
      if (route == InkRoute.ignore) {
        _touchStartViewport = null;
      } else {
        _resetTouch();
      }
      return;
    }
    if (_activePointer != null) return;
    // a mouse's middle and secondary buttons move the view (outside the
    // rule, like the pen's button)
    if (event.kind == PointerDeviceKind.mouse &&
        event.buttons & (kMiddleMouseButton | kSecondaryMouseButton) != 0) {
      _panPointer = event.pointer;
      return;
    }
    if (route == InkRoute.pan) {
      _panPointer = event.pointer;
      return;
    }
    if (route == InkRoute.ignore) return;
    setState(() {
      _activePointer = event.pointer;
      final activeTool = event.kind == PointerDeviceKind.invertedStylus
          ? _Tool.eraser
          : _tool;
      _activeTool = activeTool;
      _activeWidth = _width.value * _widthScale(activeTool);
      _interactionDone = Completer<void>();
      _points.clear();
      _lasso.clear();
      _erased.clear();
      _selectionStart = null;
      _selectionDelta = Offset.zero;
      _strokeAt.value = event.position;
      final world = _viewport.screenToWorld(event.localPosition);
      if (_activeTool == _Tool.lasso) {
        if (_selectionBounds?.inflate(12 / _viewport.scale).contains(world) ??
            false) {
          _selectionStart = world;
        } else {
          _selected.clear();
          _lassoActions.letGo();
          _lasso.add(world);
        }
      } else if (_activeTool == _Tool.eraser) {
        _cutting = stows.eraserMode.value == EraserMode.partial;
        if (_cutting) {
          _cutAt(world);
        } else {
          _eraseAt(world);
        }
      } else {
        _selected.clear();
        final hand = activeTool == _Tool.highlighter
            ? _ink.highlighter
            : _ink.pen;
        _activeInk = hand.inkTool;
        _activeStyle = hand.style;
        _points.add(_point(event));
        // 8 px on the screen, in the note's units
        _hold = HoldToLine(slop: holdToLineSlop / _viewport.scale)
          ..start(world);
      }
      _notifyState();
    });
  }

  List<PointerEvent> get _touches => _contacts.values
      .where((contact) => contact.kind == PointerDeviceKind.touch)
      .take(2)
      .toList();

  Offset _focal(List<PointerEvent> touches) => touches.length == 1
      ? touches.first.localPosition
      : (touches[0].localPosition + touches[1].localPosition) / 2;

  void _resetTouch() {
    final touches = _touches;
    _touchStartViewport = touches.isEmpty ? null : _viewport;
    _touchStartFocal = touches.isEmpty ? null : _focal(touches);
    _touchStartDistance = touches.length < 2
        ? 1
        : math.max(
            1,
            (touches[0].localPosition - touches[1].localPosition).distance,
          );
  }

  void _move(PointerMoveEvent event) {
    if (!_contacts.containsKey(event.pointer)) return;
    _contacts[event.pointer] = event;
    if (_isStylus(event)) _lastStylus = DateTime.now();
    if (_panPointer == event.pointer) {
      setState(() => _viewport = _viewport.pan(event.localDelta));
      return;
    }
    if (_activePointer == event.pointer) {
      _strokeAt.value = event.position;
      setState(() {
        final world = _viewport.screenToWorld(event.localPosition);
        if (_activeTool == _Tool.lasso) {
          if (_selectionStart != null)
            _selectionDelta = world - _selectionStart!;
          else if (stows.selectRectangle.value)
            _lassoBox(world);
          else
            _lasso.add(world);
        } else if (_activeTool == _Tool.eraser) {
          if (_cutting) {
            _cutAt(world);
          } else {
            _eraseAt(world);
          }
        } else {
          _points.add(_point(event));
          if (_hold case final hold?) {
            if (hold.isLine) {
              _straighten();
            } else if (hold.moved(world)) {
              _waitForHold();
            }
          }
        }
      });
      return;
    }
    if (event.kind == PointerDeviceKind.touch &&
        !_stylusDown &&
        _touchStartViewport != null) {
      final touches = _touches;
      if (touches.isEmpty) return;
      // the single-finger lock holds after a second finger lifts too
      if (touches.length < 2 && stows.lastSingleFingerPanLock.value) return;
      final focal = _focal(touches);
      // 확대 잠금 (the editor's): two fingers move the view only
      final factor = touches.length < 2 || stows.lastZoomLock.value
          ? 1.0
          : (touches[0].localPosition - touches[1].localPosition).distance /
                _touchStartDistance;
      setState(
        () => _viewport = _touchStartViewport!
            .zoomAt(_touchStartFocal!, math.max(.01, factor))
            .pan(focal - _touchStartFocal!),
      );
    }
  }

  void _up(PointerEvent event, {bool cancel = false}) {
    // a touch on the page brings the keys here (on lifting: a field
    // elsewhere gives its focus back as the touch lands)
    if (!_focus.hasFocus) _focus.requestFocus();
    _contacts.remove(event.pointer);
    _touching.value = _touches.isNotEmpty;
    if (_isStylus(event)) {
      _stylusDown = false;
      _lastStylus = DateTime.now();
    }
    if (_activePointer == event.pointer) {
      setState(() => _finish(cancel: cancel && _activeTool == _Tool.lasso));
    }
    if (_panPointer == event.pointer) _panPointer = null;
    if (event.kind == PointerDeviceKind.touch) _resetTouch();
  }

  void _finish({required bool cancel}) {
    if (!cancel) {
      if (_activeTool == _Tool.lasso) {
        if (_selectionStart != null && _selectionDelta != Offset.zero) {
          _commit(
            InfiniteDocument(
              strokes: [
                for (final stroke in _document.strokes)
                  if (_selected.contains(stroke.id))
                    stroke.translated(_selectionDelta)
                  else
                    stroke,
              ],
            ),
          );
        } else if (_lasso.length >= 3) {
          final path = Path()..addPolygon(_lasso, true);
          for (final stroke in _document.strokes) {
            if (!_lassoPicks(stroke)) continue;
            if (stroke.points.any((point) => path.contains(point.offset)) ||
                _crossesLasso(stroke))
              _selected.add(stroke.id);
          }
        }
      } else if (_activeTool == _Tool.eraser) {
        if (_cutDocument case final cut?)
          _commit(cut);
        else if (_erased.isNotEmpty)
          _commit(
            InfiniteDocument(
              strokes: _document.strokes
                  .where((stroke) => !_erased.contains(stroke.id))
                  .toList(),
            ),
          );
        // 「자동 해제」: back to the tool before the eraser
        if (_tool == _Tool.eraser && stows.disableEraserAfterUse.value)
          _pickTool(_lastNonEraser);
      } else if (_points.isNotEmpty) {
        _commit(
          InfiniteDocument(
            strokes: [
              ..._document.strokes,
              InfiniteStroke(
                id: newId(),
                tool: _activeInk!,
                color: _color.value,
                width: _activeWidth,
                points: _points,
                style: _activeStyle,
              ),
            ],
          ),
        );
      }
    }
    _activePointer = null;
    _activeTool = null;
    _activeInk = null;
    _holdTimer?.cancel();
    _hold = null;
    _cutting = false;
    _cutFrom = null;
    _cutDocument = null;
    _points.clear();
    _lasso.clear();
    _erased.clear();
    _selectionStart = null;
    _selectionDelta = Offset.zero;
    _strokeAt.value = null;
    _interactionDone?.complete();
    _interactionDone = null;
    _notifyState();
  }

  /// The kinds of stroke the eraser rubs out: those its 「지울 대상」 has
  /// on, or with none of its rows on the first (its window keeps that one
  /// on).
  Set<StrokeKind> get _eraserTargets {
    final shown = _ink.engine.eraserTargets!;
    final on = EraserTargets.value.where(shown.contains).toSet();
    return on.isEmpty ? {shown.first} : on;
  }

  static StrokeKind _kindOf(InfiniteStroke stroke) =>
      stroke.tool.isHighlighter ? StrokeKind.highlighter : StrokeKind.pen;

  /// The eraser's size (`stows.eraserSize`, 10 at first) is its reach on the
  /// screen; it rubs out whole the strokes of its [_eraserTargets] it
  /// touches.
  void _eraseAt(Offset point) {
    final radius = stows.eraserSize.value / _viewport.scale;
    final targets = _eraserTargets;
    for (final stroke in _document.strokes) {
      if (!targets.contains(_kindOf(stroke))) continue;
      if (!stroke.bounds.inflate(radius).contains(point)) continue;
      if (stroke.points.length == 1 &&
          (stroke.points.first.offset - point).distance <=
              radius + stroke.width / 2)
        _erased.add(stroke.id);
      for (var i = 1; i < stroke.points.length; i++) {
        if (_distanceToSegment(
              point,
              stroke.points[i - 1].offset,
              stroke.points[i].offset,
            ) <=
            radius + stroke.width / 2)
          _erased.add(stroke.id);
      }
    }
  }

  /// The partial eraser at [point], and on the way from where it was at
  /// most 0.48 of its size apart (the editor's Eraser rubs so): cuts what it
  /// covers out of the strokes of its [_eraserTargets], each stroke's
  /// pieces taking its place.
  void _cutAt(Offset point) {
    final radius = stows.eraserSize.value / _viewport.scale;
    final from = _cutFrom ?? point;
    _cutFrom = point;
    final steps = math.max(
      1,
      ((point - from).distance / (radius * .48)).ceil(),
    );
    final centres = [
      for (var i = 1; i <= steps; i++) Offset.lerp(from, point, i / steps)!,
    ];
    final targets = _eraserTargets;
    final strokes = <InfiniteStroke>[];
    var changed = false;
    for (final stroke in (_cutDocument ?? _document).strokes) {
      final pieces = targets.contains(_kindOf(stroke))
          ? _cut(stroke, centres, radius)
          : null;
      if (pieces == null) {
        strokes.add(stroke);
      } else {
        strokes.addAll(pieces);
        changed = true;
      }
    }
    if (changed) _cutDocument = InfiniteDocument(strokes: strokes);
  }

  /// [stroke]'s pieces left by the eraser of [radius] at each of [centres]
  /// in turn ([cutByEraser]), each a new stroke with its pen, colour, width
  /// and look; null when none touches it.
  static List<InfiniteStroke>? _cut(
    InfiniteStroke stroke,
    List<Offset> centres,
    double radius,
  ) {
    final reach = stroke.bounds.inflate(radius);
    if (!centres.any(reach.contains)) return null;
    final halfWidth =
        stroke.width / (stroke.style.lineStyle == KitPenDash.thin ? 4 : 2);
    List<InkPiece> pieces = [
      (
        points: [for (final point in stroke.points) point.offset],
        pressures: [for (final point in stroke.points) point.pressure],
        cutStart: false,
        cutEnd: false,
      ),
    ];
    var touched = false;
    for (final centre in centres) {
      final next = <InkPiece>[];
      for (final piece in pieces) {
        final cut = cutByEraser(
          points: piece.points,
          pressures: piece.pressures,
          halfWidth: halfWidth,
          centre: centre,
          radius: radius,
        );
        touched |= cut != null;
        next.addAll(cut ?? [piece]);
      }
      pieces = next;
    }
    if (!touched) return null;
    return [
      for (final piece in pieces)
        InfiniteStroke(
          id: newId(),
          tool: stroke.tool,
          color: stroke.color,
          width: stroke.width,
          style: stroke.style,
          points: [
            for (final (i, point) in piece.points.indexed)
              InfinitePoint(
                point.dx,
                point.dy,
                pressure: piece.pressures![i].clamp(0.0, 1.0).toDouble(),
              ),
          ],
        ),
    ];
  }

  /// Waits [holdToLineDelay] again for the pen to stay still; then the
  /// stroke being drawn is a line from its first point, its end following
  /// the pen.
  void _waitForHold() {
    _holdTimer?.cancel();
    _holdTimer = Timer(holdToLineDelay, () {
      final hold = _hold;
      if (!mounted || hold == null) return;
      setState(() {
        hold.turn();
        _straighten();
      });
    });
  }

  /// Keeps the first point of the stroke being drawn and the latest.
  void _straighten() {
    if (_points.length > 2) _points.removeRange(1, _points.length - 1);
  }

  void _signal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || _interacting) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (event) {
      final scroll = event as PointerScrollEvent;
      final zoom = HardwareKeyboard.instance.isControlPressed;
      // 확대 잠금: Ctrl and the wheel do nothing
      if (zoom && stows.lastZoomLock.value) return;
      setState(
        () => _viewport = zoom
            ? _viewport.zoomAt(
                scroll.localPosition,
                math.exp(-scroll.scrollDelta.dy / 300),
              )
            : _viewport.pan(-scroll.scrollDelta),
      );
    });
  }

  void _update(VoidCallback change) => setState(change);

  /// Takes [tool] up (the lasso keeps what it holds).
  void _setTool(_Tool tool) => setState(() => _pickTool(tool));

  void _pickTool(_Tool tool) {
    _tool = tool;
    if (tool == _Tool.pen || tool == _Tool.highlighter) _lastInk = tool;
    if (tool != _Tool.eraser) _lastNonEraser = tool;
    if (tool != _Tool.lasso) _selected.clear();
    _ink.sync();
  }

  double _widthScale(_Tool tool) =>
      tool == _Tool.highlighter ? _highlighterScale : 1;

  void _selectWidth(double width) {
    final next = width.clamp(_minWidth, _maxWidth);
    if (_interacting) return;
    _width.value = next;
  }

  void _setColor(Color color) {
    if (_interacting) return;
    _color.value = color.toARGB32();
  }

  void _goToOrigin() => setState(() => _viewport = const InfiniteViewport());

  /// Closes the lasso's capture window if it is open over the note, and
  /// says whether it was: Android's back closes it before the note (the
  /// workspace's back asks this first, as the editor's closeOpenWindow).
  bool closeOpenWindow() => _lassoActions.closeCapture();

  /// Zooms around the centre of the view to [target] (the zoom badge goes
  /// back to 100 %, the workspace row's 「확대 비율」 picks a scale).
  void zoomTo(double target) {
    if (_interacting) return;
    final focal = _surfaceSize.center(Offset.zero);
    setState(
      () => _viewport = _viewport.zoomAt(focal, target / _viewport.scale),
    );
  }

  /// The floating bar: for the pen, the highlighter and the eraser while the
  /// toolbar shows it, not in gesture mode.
  Widget _floatingBar() => ListenableBuilder(
    listenable: Listenable.merge([_floatingBarOpen, stows.editorGestureMode]),
    builder: (context, _) => KitFloatingBar(
      host: _ink,
      actions: _actions,
      penPanelCollapsed: stows.penPanelCollapsed,
      growFrom: _floatingBarFrom,
      strokeAt: _strokeAt,
      engine: _ink.engine,
      visible:
          !stows.editorGestureMode.value &&
          _floatingBarOpen.value &&
          (_tool == _Tool.pen ||
              _tool == _Tool.highlighter ||
              _tool == _Tool.eraser),
    ),
  );

  /// The pen tip badge with the tool in hand; none in gesture mode.
  Widget _hoverBadgeLayer() => ListenableBuilder(
    listenable: Listenable.merge([
      stows.editorGestureMode,
      stows.selectRectangle,
    ]),
    builder: (context, _) => stows.editorGestureMode.value
        ? const SizedBox.shrink()
        : KitHoverBadge(
            controller: _hoverBadge,
            toolIcon: toolbarToolIcon(
              _ink.toolbarTool,
              lassoRect: stows.selectRectangle.value,
            ),
          ),
  );

  @override
  Widget build(BuildContext context) {
    _actions.publish(this, _ink.actions());
    return AppActionScope(
      actions: _actions,
      child: CallbackShortcuts(
        bindings: _keys(context),
        child: Focus(
          focusNode: _focus,
          autofocus: true,
          child: _screen(context),
        ),
      ),
    );
  }

  Widget _screen(BuildContext context) => Column(
    children: [
      SafeArea(
        bottom: false,
        child: KitEditorToolbar(
          actions: _actions,
          title: '',
          floatingBarOpen: _floatingBarOpen,
          floatingBarFrom: _floatingBarFrom,
          tools: _infiniteTools,
          docMenu: false,
          engine: _ink.engine,
          recordSlot: widget.vaultKeepsAttachments && recordsHere,
          noteSlot: widget.vaultKeepsAttachments,
        ),
      ),
      if (_saveFailed)
        Material(
          color: Theme.of(context).colorScheme.errorContainer,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              children: [
                const Expanded(child: Text('저장하지 못했습니다. 다시 시도하세요.')),
                TextButton(
                  key: const ValueKey('infinite-retry-save'),
                  onPressed: () => unawaited(_saveFromUi()),
                  child: const Text('다시 시도'),
                ),
              ],
            ),
          ),
        ),
      Expanded(
        child: LayoutBuilder(
          builder: (context, constraints) {
            _surfaceSize = constraints.biggest;
            return Stack(
              children: [
                Positioned.fill(
                  child: HoverBadgeListener(
                    controller: _hoverBadge,
                    child: ClipRect(
                      child: Listener(
                        key: const ValueKey('infinite-surface'),
                        behavior: HitTestBehavior.opaque,
                        onPointerDown: _down,
                        onPointerMove: _move,
                        onPointerUp: _up,
                        onPointerCancel: (event) => _up(event, cancel: true),
                        onPointerSignal: _signal,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            // the paper and the finished strokes, painted
                            // again only when the document or the view
                            // changes (structure review #1)
                            RepaintBoundary(
                              key: const ValueKey('infinite-strokes'),
                              child: CustomPaint(
                                painter: InfiniteStrokesPainter(
                                  document: _cutDocument ?? _document,
                                  viewport: _viewport,
                                  erased: Set.of(_erased),
                                  selected: Set.of(_selected),
                                  selectionDelta: _selectionDelta,
                                  ink: _strokeInk,
                                  selectionScale:
                                      _lassoActions.resizing?.scale ?? 1,
                                  scaleAnchor:
                                      _lassoActions.resizing?.anchor ??
                                      Offset.zero,
                                ),
                                child: const SizedBox.expand(),
                              ),
                            ),
                            // the stroke being drawn, in its own layer
                            RepaintBoundary(
                              key: const ValueKey('infinite-active'),
                              child: CustomPaint(
                                painter: InfiniteDrawingPainter(
                                  viewport: _viewport,
                                  points: List.of(_points),
                                  tool: _activeInk,
                                  style: _activeStyle,
                                  color: _color.value,
                                  width: _activeWidth,
                                  lasso: List.of(_lasso),
                                  ink: _strokeInk,
                                ),
                                child: const SizedBox.expand(),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned.fill(
                  child: KitZoomBadge(
                    scale: _zoomScale,
                    shouldShow: () => true,
                    touching: _touching,
                    // locked, as the editor's, it cannot be pressed
                    onReset: _interacting || stows.lastZoomLock.value
                        ? null
                        : () => zoomTo(1),
                  ),
                ),
                Positioned.fill(child: _lassoActions.layer()),
                Positioned.fill(child: _floatingBar()),
                Positioned.fill(child: _hoverBadgeLayer()),
                Positioned.fill(
                  child: KitModePill(gestureMode: stows.editorGestureMode),
                ),
              ],
            );
          },
        ),
      ),
    ],
  );

  /// The keys it shares with the editor ([appShortcutKeys]), for the ids it
  /// published just now in [build]; the others (Ctrl+S, F11, Ctrl+V, ...) are
  /// not bound and go on to its ancestors.
  Map<ShortcutActivator, VoidCallback> _keys(BuildContext context) =>
      shortcutCallbacks(_actions, context);

  @override
  void dispose() {
    stows.editorGestureMode.removeListener(_gestureModeChanged);
    stows.editorFingerDrawing.removeListener(_sharedSettingChanged);
    stows.lastZoomLock.removeListener(_sharedSettingChanged);
    _focus.dispose();
    _actions.dispose();
    _floatingBarOpen.dispose();
    _floatingBarFrom.dispose();
    _color.dispose();
    _width.dispose();
    _ink.toolState.dispose();
    _hoverBadge.dispose();
    _strokeAt.dispose();
    _touching.dispose();
    _zoomScale.dispose();
    _autosave?.cancel();
    _holdTimer?.cancel();
    _strokeInk.dispose();
    _lassoActions.dispose();
    _interactionDone?.complete();
    _interactionDone = null;
    super.dispose();
  }
}

double _distanceToSegment(Offset point, Offset a, Offset b) {
  final segment = b - a;
  final squaredLength = segment.dx * segment.dx + segment.dy * segment.dy;
  if (squaredLength == 0) return (point - a).distance;
  final relative = point - a;
  final t =
      ((relative.dx * segment.dx + relative.dy * segment.dy) / squaredLength)
          .clamp(0.0, 1.0);
  return (point - (a + segment * t)).distance;
}
