import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:path_drawing/path_drawing.dart';

import 'package:saber/components/kit/kit_tokens.dart';

/// The parts the text box's frame and the lasso's resize handles share
/// (preview 12th draft 1-f, CSS lines 4819-4831): the dashed frame and a
/// handle on it.

/// The frame's dashed line, inside the edge of the area it is given, with
/// corners [radius] ([KitTokens.selectionFrameRadius] for both frames).
class SelectionFramePainter extends CustomPainter {
  const new({required this.radius});

  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    const line = KitTokens.selectionDash;
    final edge = RRect.fromRectAndRadius(
      (Offset.zero & size).deflate(line / 2),
      Radius.circular(radius - line / 2),
    );
    canvas.drawPath(
      dashPath(
        Path()..addRRect(edge),
        dashArray: CircularIntervalList([
          KitTokens.selectionDashOn,
          KitTokens.selectionDashOff,
        ]),
      ),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = line
        ..color = KitTokens.selectionInk,
    );
  }

  @override
  bool shouldRepaint(SelectionFramePainter old) => old.radius != radius;
}

/// A handle of the frame, in its Stack: [child] in the middle of 44 x 44
/// ([KitTokens.selBarButton]) pressed around [centre], read out as [label].
/// [key] is the gesture's. A drag starts at the touch ([onStart]), goes on
/// ([onUpdate]) and ends in [onEnd], also when it is cancelled.
Widget selectionFrameHandle({
  required Key key,
  required Offset centre,
  required String label,
  required MouseCursor cursor,
  required GestureDragStartCallback onStart,
  required GestureDragUpdateCallback onUpdate,
  required VoidCallback onEnd,
  required Widget child,
}) {
  const hit = KitTokens.selBarButton;
  return Positioned(
    left: centre.dx - hit / 2,
    top: centre.dy - hit / 2,
    width: hit,
    height: hit,
    child: Semantics(
      button: true,
      label: label,
      child: MouseRegion(
        cursor: cursor,
        child: GestureDetector(
          key: key,
          behavior: HitTestBehavior.opaque,
          dragStartBehavior: DragStartBehavior.down,
          onPanStart: onStart,
          onPanUpdate: onUpdate,
          onPanEnd: (_) => onEnd(),
          onPanCancel: onEnd,
          child: Center(child: child),
        ),
      ),
    ),
  );
}
