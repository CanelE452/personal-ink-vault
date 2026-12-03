import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:saber/components/ink_ui/selection_bars/selection_frame_parts.dart';
import 'package:saber/components/kit/kit_text.dart';
import 'package:saber/components/kit/kit_tokens.dart';
import 'package:saber/data/ink/selection_ops.dart';

/// The lasso's resize handles (preview 12th draft 1-f 「크기 · 정렬」, CSS
/// lines 4819-4831): a dashed frame [KitTokens.selectionGap] around [rect]
/// (what the lasso holds, in this widget's coordinates) with a handle on
/// each corner. Dragging one scales [rect] with its ratio kept, the corner
/// across from it staying ([resizeScale]): the frame and the handles follow
/// at once, and the pill over them reads the scale (「120%」), never more
/// than [maxScale] gives for the corner taken (none: [resizeMax]). [onStart]
/// hears which corner was taken, [onScale] each new scale and [onEnd] the
/// last one when the hand lifts. The widget fills the area it is given;
/// touches away from the handles go through to what lies under it.
class KitResizeHandles extends StatefulWidget {
  const new({
    super.key,
    required this.rect,
    required this.onScale,
    required this.onEnd,
    this.onStart,
    this.maxScale,
  });

  final Rect rect;
  final ValueChanged<double> onScale;
  final ValueChanged<double> onEnd;
  final ValueChanged<Alignment>? onStart;
  final double Function(Alignment corner)? maxScale;

  @override
  State<KitResizeHandles> createState() => _KitResizeHandlesState();
}

class _KitResizeHandlesState extends State<KitResizeHandles> {
  static const _corners = {
    'nw': Alignment.topLeft,
    'ne': Alignment.topRight,
    'sw': Alignment.bottomLeft,
    'se': Alignment.bottomRight,
  };

  /// The corner being dragged; null: no drag.
  Alignment? _corner;

  /// Where the hand has taken that corner of [KitResizeHandles.rect].
  var _to = Offset.zero;
  var _scale = 1.0;

  void _start(Alignment corner) {
    setState(() {
      _corner = corner;
      _to = corner.withinRect(widget.rect);
      _scale = 1;
    });
    widget.onStart?.call(corner);
  }

  void _update(DragUpdateDetails details) {
    final corner = _corner;
    if (corner == null) return;
    _to += details.delta;
    final most = widget.maxScale?.call(corner) ?? resizeMax;
    final scale = math.max(
      resizeMin,
      math.min(
        most,
        resizeScale(start: widget.rect, corner: corner, dragTo: _to),
      ),
    );
    if (scale == _scale) return;
    setState(() => _scale = scale);
    widget.onScale(scale);
  }

  void _end() {
    if (_corner == null) return;
    setState(() => _corner = null);
    widget.onEnd(_scale);
  }

  @override
  Widget build(BuildContext context) {
    final corner = _corner;
    final shown = corner == null
        ? widget.rect
        : scaleRect(
            widget.rect,
            anchor: Alignment(-corner.x, -corner.y).withinRect(widget.rect),
            scale: _scale,
          );
    final frame = shown.inflate(KitTokens.selectionGap);
    // the handles sit on the corners inside the frame's line
    final inner = frame.deflate(KitTokens.selectionDash);
    return SizedBox.expand(
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fromRect(
            rect: frame,
            child: const IgnorePointer(
              child: CustomPaint(
                key: ValueKey('resize-frame'),
                painter: SelectionFramePainter(
                  radius: KitTokens.selectionFrameRadius,
                ),
              ),
            ),
          ),
          for (final MapEntry(key: name, value: at) in _corners.entries)
            _handle(name, at, at.withinRect(inner)),
          if (corner != null)
            Positioned(
              left: shown.center.dx,
              top: frame.top - KitTokens.resizePillRise,
              child: FractionalTranslation(
                translation: const Offset(-0.5, 0),
                child: IgnorePointer(
                  child: _ScalePill(percent: (_scale * 100).round()),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// The handle of [corner] (named [name]) at [centre].
  Widget _handle(String name, Alignment corner, Offset centre) =>
      selectionFrameHandle(
        key: ValueKey('resize-handle-$name'),
        centre: centre,
        label: '크기 바꾸기 손잡이',
        cursor: corner.x == corner.y
            ? SystemMouseCursors.resizeUpLeftDownRight
            : SystemMouseCursors.resizeUpRightDownLeft,
        onStart: (_) => _start(corner),
        onUpdate: _update,
        onEnd: _end,
        child: const DecoratedBox(
          decoration: BoxDecoration(
            color: KitTokens.selectionHandleFill,
            shape: BoxShape.circle,
            boxShadow: KitTokens.resizeHandleShadow,
          ),
          child: SizedBox.square(dimension: KitTokens.resizeHandle),
        ),
      );
}

/// 「120%」 over the frame while a corner is dragged.
class _ScalePill extends StatelessWidget {
  const new({required this.percent});

  final int percent;

  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('resize-pill'),
    height: KitTokens.selectionPillHeight,
    padding: const EdgeInsets.symmetric(
      horizontal: KitTokens.selectionPillPadding,
    ),
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: KitTokens.selectionPillFill,
      borderRadius: BorderRadius.circular(KitTokens.selectionPillHeight / 2),
    ),
    child: KitText(
      '$percent%',
      style: const TextStyle(
        color: KitTokens.selectionPillInk,
        fontSize: KitTokens.selectionPillTextSize,
        fontWeight: FontWeight.w600,
        height: KitTokens.lineHeightOne,
        fontFeatures: [FontFeature.tabularFigures()],
      ),
    ),
  );
}
