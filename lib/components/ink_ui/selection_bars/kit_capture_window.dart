import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'package:saber/components/ink_ui/selection_bars/selection_frame_parts.dart';
import 'package:saber/components/kit/kit_icon.dart';
import 'package:saber/components/kit/kit_pill.dart';
import 'package:saber/components/kit/kit_text.dart';
import 'package:saber/components/kit/kit_tokens.dart';

/// 화면 캡처's window (preview 12th draft 1-f, CSS `.r2cap` and `.r2cbar`
/// lines 4832-4846): [region] (in this widget's coordinates; it fills the
/// area it is given) clear in a white ring with a mark on each corner, the
/// rest darkened, and the bar of 「저장」, 「공유」, 「복사」 and, with
/// [onClose], 「닫기」 under the region, or over it where there is no room
/// ([KitTokens.captureBarDrop] and on). Dragging a corner moves its two
/// sides alone, in any ratio, and dragging inside the region moves all of
/// it: [onRegion] hears each new region, kept in [bounds] (the whole area
/// when null) and never under [KitTokens.captureMinSide] a side. Touches
/// away from the bar and the region stop here: the page under it is not
/// written on.
class KitCaptureWindow extends StatefulWidget {
  const new({
    super.key,
    required this.region,
    required this.onSave,
    required this.onShare,
    required this.onCopy,
    this.bounds,
    this.onRegion,
    this.onClose,
  });

  final Rect region;
  final Rect? bounds;
  final VoidCallback onSave;
  final VoidCallback onShare;
  final VoidCallback onCopy;
  final ValueChanged<Rect>? onRegion;
  final VoidCallback? onClose;

  @override
  State<KitCaptureWindow> createState() => _KitCaptureWindowState();
}

class _KitCaptureWindowState extends State<KitCaptureWindow> {
  static const _corners = {
    'nw': Alignment.topLeft,
    'ne': Alignment.topRight,
    'sw': Alignment.bottomLeft,
    'se': Alignment.bottomRight,
  };

  /// The corner taken ([Alignment.center]: the whole region) and the region
  /// as the drag began; null: no drag.
  Alignment? _corner;
  Rect? _from;

  /// How far the hand has taken that corner.
  var _moved = Offset.zero;

  void _start(Alignment corner) {
    _corner = corner;
    _from = widget.region;
    _moved = Offset.zero;
  }

  /// The corner taken [details]' delta further, its sides kept in [bounds]
  /// and [KitTokens.captureMinSide] off the sides across (the preview's
  /// `ccorner`, line 5497); the whole region, kept in [bounds] (`cmove`,
  /// line 5493).
  void _update(DragUpdateDetails details, Rect bounds) {
    final corner = _corner;
    final from = _from;
    if (corner == null || from == null) return;
    _moved += details.delta;
    if (corner == Alignment.center) {
      widget.onRegion?.call(
        from.shift(
          Offset(
            math.min(
              math.max(_moved.dx, bounds.left - from.left),
              bounds.right - from.right,
            ),
            math.min(
              math.max(_moved.dy, bounds.top - from.top),
              bounds.bottom - from.bottom,
            ),
          ),
        ),
      );
      return;
    }
    const least = KitTokens.captureMinSide;
    var (left, top, right, bottom) = (
      from.left,
      from.top,
      from.right,
      from.bottom,
    );
    if (corner.x < 0) {
      left = math.min(math.max(left + _moved.dx, bounds.left), right - least);
    } else {
      right = math.max(math.min(right + _moved.dx, bounds.right), left + least);
    }
    if (corner.y < 0) {
      top = math.min(math.max(top + _moved.dy, bounds.top), bottom - least);
    } else {
      bottom = math.max(
        math.min(bottom + _moved.dy, bounds.bottom),
        top + least,
      );
    }
    widget.onRegion?.call(Rect.fromLTRB(left, top, right, bottom));
  }

  void _end() {
    _corner = null;
    _from = null;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final bounds = widget.bounds ?? Offset.zero & constraints.biggest;
      final region = widget.region;
      // the box of a corner's mark sits 6 out of the region's corner
      const inset = KitTokens.captureCornerBox / 2 - KitTokens.captureCornerOut;
      return Stack(
        clipBehavior: Clip.none,
        children: [
          // the page under it is not written on
          const Positioned.fill(child: AbsorbPointer()),
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                key: const ValueKey('capture-dim'),
                painter: _DimPainter(region),
              ),
            ),
          ),
          // a drag inside moves the whole region
          Positioned.fromRect(
            rect: region,
            child: Semantics(
              label: '캡처 영역',
              child: MouseRegion(
                cursor: SystemMouseCursors.move,
                child: GestureDetector(
                  key: const ValueKey('capture-region'),
                  behavior: HitTestBehavior.opaque,
                  dragStartBehavior: DragStartBehavior.down,
                  onPanStart: (_) => _start(Alignment.center),
                  onPanUpdate: (details) => _update(details, bounds),
                  onPanEnd: (_) => _end(),
                  onPanCancel: _end,
                ),
              ),
            ),
          ),
          for (final MapEntry(key: name, value: corner) in _corners.entries)
            selectionFrameHandle(
              key: ValueKey('capture-corner-$name'),
              centre:
                  corner.withinRect(region) -
                  Offset(corner.x, corner.y) * inset,
              label: '영역 모서리',
              cursor: corner.x == corner.y
                  ? SystemMouseCursors.resizeUpLeftDownRight
                  : SystemMouseCursors.resizeUpRightDownLeft,
              onStart: (_) => _start(corner),
              onUpdate: (details) => _update(details, bounds),
              onEnd: _end,
              child: SizedBox.square(
                dimension: KitTokens.captureCornerBox,
                child: CustomPaint(painter: _CornerMark(corner)),
              ),
            ),
          CustomSingleChildLayout(delegate: _BarPlace(region), child: _bar()),
        ],
      );
    },
  );

  Widget _bar() {
    final onClose = widget.onClose;
    return Semantics(
      container: true,
      label: '화면 캡처',
      child: DecoratedBox(
        key: const ValueKey('capture-bar'),
        decoration: BoxDecoration(
          color: KitTokens.selBarBg,
          borderRadius: BorderRadius.circular(KitTokens.captureBarRadius),
          boxShadow: KitTokens.captureBarShadow,
        ),
        child: Padding(
          padding: const EdgeInsets.all(KitTokens.captureBarPadding),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: KitTokens.captureBarGap,
            children: [
              _CaptureButton(
                key: const ValueKey('capture-save'),
                label: '저장',
                icon: KitIconName.saveTo,
                onTap: widget.onSave,
              ),
              _CaptureButton(
                key: const ValueKey('capture-share'),
                label: '공유',
                icon: KitIconName.share,
                onTap: widget.onShare,
              ),
              _CaptureButton(
                key: const ValueKey('capture-copy'),
                label: '복사',
                icon: KitIconName.copy2,
                onTap: widget.onCopy,
              ),
              if (onClose != null) ...[
                const Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: KitTokens.captureLineMargin,
                  ),
                  child: SizedBox(
                    width: KitTokens.captureLineWidth,
                    height: KitTokens.captureLineHeight,
                    child: ColoredBox(color: KitTokens.selBarDivider),
                  ),
                ),
                KitSquareButton(
                  key: const ValueKey('capture-close'),
                  icon: KitIconName.close,
                  tooltip: '닫기',
                  size: KitTokens.captureButton.height,
                  width: KitTokens.captureCloseWidth,
                  radius: KitTokens.captureButtonRadius,
                  iconSize: KitTokens.captureIconSize,
                  iconStroke: KitTokens.captureIconStroke,
                  iconColor: KitTokens.selBarInk,
                  selectedFill: KitTokens.selBarOnFill,
                  selectedIconColor: KitTokens.selBarInk,
                  onPressed: onClose,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A button of the bar: its icon over its name.
class _CaptureButton extends StatelessWidget {
  const new({
    super.key,
    required this.label,
    required this.icon,
    required this.onTap,
  });

  final String label;
  final KitIconName icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final shape = BorderRadius.circular(KitTokens.captureButtonRadius);
    return Semantics(
      button: true,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: SizedBox.fromSize(
        size: KitTokens.captureButton,
        child: Material(
          type: MaterialType.transparency,
          borderRadius: shape,
          child: InkWell(
            borderRadius: shape,
            hoverColor: KitTokens.selBarOnFill,
            onTap: onTap,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                KitIcon(
                  icon,
                  size: KitTokens.captureIconSize,
                  strokeWidth: KitTokens.captureIconStroke,
                  color: KitTokens.selBarInk,
                ),
                const SizedBox(height: KitTokens.captureLabelGap),
                KitText(
                  label,
                  style: const TextStyle(
                    color: KitTokens.selBarInk,
                    fontSize: KitTokens.captureLabelSize,
                    fontWeight: FontWeight.w500,
                    height: KitTokens.lineHeightOne,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The bar 14 under [region]; 14 over it where under it would leave less
/// than 40 at the foot; 12 up inside its foot where over it would leave
/// less than 8 at the top; across the region's middle, 8 off the sides (the
/// preview's `placeCbar`, line 5386).
class _BarPlace extends SingleChildLayoutDelegate {
  const new(this.region);

  final Rect region;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size bar) {
    const edge = KitTokens.captureBarEdge;
    var top = region.bottom + KitTokens.captureBarDrop;
    if (top + bar.height > size.height - KitTokens.captureBarFoot) {
      top = region.top - bar.height - KitTokens.captureBarDrop;
    }
    if (top < edge) {
      top = math.min(
        math.max(region.bottom - bar.height - KitTokens.captureBarInside, edge),
        size.height - bar.height - edge,
      );
    }
    final left = math.min(
      math.max(region.center.dx - bar.width / 2, edge),
      size.width - bar.width - edge,
    );
    return Offset(left, top);
  }

  @override
  bool shouldRelayout(_BarPlace old) => old.region != region;
}

/// The area darkened round [region], which stays clear inside its white
/// ring.
class _DimPainter extends CustomPainter {
  const new(this.region);

  final Rect region;

  @override
  void paint(Canvas canvas, Size size) {
    final clear = RRect.fromRectAndRadius(
      region,
      const Radius.circular(KitTokens.captureRadius),
    );
    canvas.drawPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(Offset.zero & size)
        ..addRRect(clear),
      Paint()..color = KitTokens.captureDim,
    );
    canvas.drawRRect(
      clear.inflate(KitTokens.captureRing / 2),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = KitTokens.captureRing
        ..color = KitTokens.captureRingColor,
    );
  }

  @override
  bool shouldRepaint(_DimPainter old) => old.region != region;
}

/// The mark of [corner] in its box: an L along the box's two sides at that
/// corner (a CSS box with two of its borders, corners rounded).
class _CornerMark extends CustomPainter {
  const new(this.corner);

  final Alignment corner;

  @override
  void paint(Canvas canvas, Size size) {
    const length = KitTokens.captureCornerLength;
    const width = KitTokens.captureCornerWidth;
    // drawn at the top left, turned to its corner
    canvas
      ..translate(corner.x < 0 ? 0 : size.width, corner.y < 0 ? 0 : size.height)
      ..scale(corner.x < 0 ? 1 : -1, corner.y < 0 ? 1 : -1);
    canvas.drawPath(
      Path.combine(
        PathOperation.difference,
        Path()..addRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(0, 0, length, length),
            const Radius.circular(KitTokens.captureCornerRadius),
          ),
        ),
        Path()..addRect(const Rect.fromLTWH(width, width, length, length)),
      ),
      Paint()..color = KitTokens.captureCornerColor,
    );
  }

  @override
  bool shouldRepaint(_CornerMark old) => old.corner != corner;
}
