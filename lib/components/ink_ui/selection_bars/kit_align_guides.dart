import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/widgets.dart';

import 'package:saber/components/kit/kit_tokens.dart';

/// 객체 정렬's guides (preview 12th draft 1-f 「크기 · 정렬」, `.r2g` line
/// 4829): each of [lines], straight across or straight down in this widget's
/// coordinates, drawn [KitTokens.alignGuideWidth] wide in
/// [KitTokens.alignGuide] on a whole pixel and
/// [KitTokens.alignGuideOverhang] past both its ends, as far as [within]
/// (the page) goes. Touches go through.
class KitAlignGuides extends StatelessWidget {
  const new({super.key, required this.lines, required this.within});

  final List<(Offset, Offset)> lines;
  final Rect within;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: CustomPaint(
      size: Size.infinite,
      painter: _GuidePainter(lines, within),
    ),
  );
}

class _GuidePainter extends CustomPainter {
  new(this.lines, this.within);

  final List<(Offset, Offset)> lines;
  final Rect within;

  @override
  void paint(Canvas canvas, Size size) {
    const width = KitTokens.alignGuideWidth;
    const past = KitTokens.alignGuideOverhang;
    final paint = Paint()..color = KitTokens.alignGuide;
    for (final (a, b) in lines) {
      final down = a.dx == b.dx;
      final Rect rect;
      if (down) {
        final x = a.dx.roundToDouble();
        rect = Rect.fromLTRB(
          x,
          math.min(a.dy, b.dy) - past,
          x + width,
          math.max(a.dy, b.dy) + past,
        );
      } else {
        final y = a.dy.roundToDouble();
        rect = Rect.fromLTRB(
          math.min(a.dx, b.dx) - past,
          y,
          math.max(a.dx, b.dx) + past,
          y + width,
        );
      }
      final shown = rect.intersect(within);
      if (shown.width > 0 && shown.height > 0) canvas.drawRect(shown, paint);
    }
  }

  @override
  bool shouldRepaint(_GuidePainter old) =>
      old.within != within || !listEquals(old.lines, lines);
}
