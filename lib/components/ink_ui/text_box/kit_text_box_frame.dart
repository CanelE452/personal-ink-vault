import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:saber/components/ink_ui/selection_bars/selection_frame_parts.dart';
import 'package:saber/components/kit/kit_icon.dart';
import 'package:saber/components/kit/kit_text.dart';
import 'package:saber/components/kit/kit_tokens.dart';

/// The frame of the text box being written in (preview 12th draft 1-f
/// 「글상자」, CSS line 4819-4831): a dashed line around [rect], the move
/// handle over its top middle, the width handles at its sides, and the width
/// pill under it while a width handle is dragged. [rect] is the box in this
/// widget's coordinates; the frame fills the area it is given and touches
/// away from the handles go through to what lies under it.
///
/// [onMove] gets each move of the box, [onWidth] its new width, never under
/// [minWidth] nor past [bounds] (the page, in this widget's coordinates):
/// from the left handle with keepRight, the box's right edge stays (its left
/// edge and width change at once, so a box against the page's right edge
/// can narrow from the left). [onEnd]
/// ends a drag. The pill reads the width in page units: [pageScale] is the
/// screen pixels per unit.
class KitTextBoxFrame extends StatefulWidget {
  const new({
    super.key,
    required this.rect,
    required this.onMove,
    required this.onWidth,
    required this.onEnd,
    this.pageScale = 1,
    this.minWidth = KitTokens.textBoxMinWidth,
    this.bounds,
  });

  final Rect rect;
  final ValueChanged<Offset> onMove;
  final void Function(double width, {required bool keepRight}) onWidth;
  final VoidCallback onEnd;
  final double pageScale;
  final double minWidth;
  final Rect? bounds;

  @override
  State<KitTextBoxFrame> createState() => _KitTextBoxFrameState();
}

class _KitTextBoxFrameState extends State<KitTextBoxFrame> {
  /// The box as a width drag began and how far the hand has gone since;
  /// null: no width drag.
  Rect? _from;
  var _dx = 0.0;

  void _widthStart() => setState(() {
    _from = widget.rect;
    _dx = 0;
  });

  void _widthUpdate(DragUpdateDetails details, {required bool leftSide}) {
    final from = _from;
    if (from == null) return;
    _dx += details.delta.dx;
    // as far as the page goes on the side that moves
    final bounds = widget.bounds;
    final most = bounds == null
        ? double.infinity
        : leftSide
        ? from.right - bounds.left
        : bounds.right - from.left;
    final width = math.max(
      widget.minWidth,
      math.min(most, leftSide ? from.width - _dx : from.width + _dx),
    );
    widget.onWidth(width, keepRight: leftSide);
  }

  void _end() {
    if (_from != null) setState(() => _from = null);
    widget.onEnd();
  }

  @override
  Widget build(BuildContext context) {
    final rect = widget.rect;
    const line = KitTokens.selectionDash;
    // the frame's line runs inside its edge, 2 off the box
    final frame = rect.inflate(KitTokens.textBoxFrameGap);
    final inner = frame.deflate(line);
    final moveCentre = Offset(
      inner.center.dx,
      inner.top - KitTokens.textBoxMoveRise + KitTokens.textBoxMoveHandle / 2,
    );
    final widthHandle = DecoratedBox(
      decoration: const BoxDecoration(
        color: KitTokens.selectionHandleFill,
        borderRadius: BorderRadius.all(
          Radius.circular(KitTokens.textBoxWidthHandleRadius),
        ),
        boxShadow: KitTokens.textBoxWidthShadow,
      ),
      child: SizedBox.fromSize(size: KitTokens.textBoxWidthHandle),
    );
    return SizedBox.expand(
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fromRect(
            rect: frame,
            child: const IgnorePointer(
              child: CustomPaint(
                key: ValueKey('text-box-frame'),
                painter: SelectionFramePainter(
                  radius: KitTokens.selectionFrameRadius,
                ),
              ),
            ),
          ),
          // the stem from the move handle down to the frame
          Positioned(
            left: inner.center.dx - line / 2,
            top: inner.top - KitTokens.textBoxMoveRise +
                KitTokens.textBoxMoveHandle,
            width: line,
            height: KitTokens.textBoxMoveStem,
            child: const IgnorePointer(
              child: ColoredBox(color: KitTokens.selectionInk),
            ),
          ),
          selectionFrameHandle(
            key: const ValueKey('text-box-move'),
            centre: moveCentre,
            label: '글상자 옮기기',
            cursor: SystemMouseCursors.move,
            onStart: (_) {},
            onUpdate: (details) => widget.onMove(details.delta),
            onEnd: _end,
            child: const DecoratedBox(
              decoration: BoxDecoration(
                color: KitTokens.selectionHandleFill,
                shape: BoxShape.circle,
                boxShadow: KitTokens.textBoxMoveShadow,
              ),
              child: SizedBox.square(
                dimension: KitTokens.textBoxMoveHandle,
                child: Center(
                  child: KitIcon(
                    KitIconName.move,
                    size: KitTokens.textBoxMoveIcon,
                    strokeWidth: KitTokens.textBoxMoveIconStroke,
                    color: KitTokens.selectionInk,
                  ),
                ),
              ),
            ),
          ),
          for (final leftSide in [true, false])
            selectionFrameHandle(
              key: ValueKey(
                leftSide ? 'text-box-width-left' : 'text-box-width-right',
              ),
              centre: Offset(
                leftSide ? inner.left : inner.right,
                inner.center.dy,
              ),
              label: leftSide ? '폭 바꾸기 (왼쪽)' : '폭 바꾸기 (오른쪽)',
              cursor: SystemMouseCursors.resizeLeftRight,
              onStart: (_) => _widthStart(),
              onUpdate: (details) =>
                  _widthUpdate(details, leftSide: leftSide),
              onEnd: _end,
              child: widthHandle,
            ),
          if (_from != null)
            Positioned(
              left: rect.center.dx,
              top: rect.bottom + KitTokens.textBoxPillDrop,
              child: FractionalTranslation(
                translation: const Offset(-0.5, 0),
                child: IgnorePointer(
                  child: _WidthPill(
                    width: (rect.width / widget.pageScale).round(),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 「폭 220」 under the box while its width changes.
class _WidthPill extends StatelessWidget {
  const new({required this.width});

  final int width;

  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('text-box-width-pill'),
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
      '폭 $width',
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
