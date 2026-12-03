import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_test/flutter_test.dart';
import 'package:saber/components/ink_ui/selection_bars/kit_capture_window.dart';
import 'package:saber/components/kit/kit_icon.dart';

/// 화면 캡처's window (stage 2 Task 24, preview 12th draft 1-f, CSS
/// `.r2cap` and `.r2cbar` lines 4832-4846, `placeCbar` line 5386): the bar
/// of 저장 · 공유 · 복사 under the region or over it, the corners that
/// change the region in any ratio, the outside darkened.
void main() {
  const area = Size(800, 600);

  /// An 800 x 600 screen at ratio 1, put back after the test.
  void screen(WidgetTester tester) {
    tester.view.physicalSize = area;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  /// The window over [region] on white, the region following [onRegion]
  /// as the app's editor does; returns what it heard.
  Future<List<Rect>> mount(
    WidgetTester tester,
    Rect region, {
    Rect? bounds,
    GlobalKey? boundary,
    List<String>? pressed,
  }) async {
    final heard = <Rect>[];
    var shown = region;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: area),
          child: RepaintBoundary(
            key: boundary,
            child: ColoredBox(
              color: const Color(0xffffffff),
              child: StatefulBuilder(
                builder: (context, setState) => KitCaptureWindow(
                  region: shown,
                  bounds: bounds,
                  onRegion: (rect) {
                    heard.add(rect);
                    setState(() => shown = rect);
                  },
                  onSave: () => pressed?.add('save'),
                  onShare: () => pressed?.add('share'),
                  onCopy: () => pressed?.add('copy'),
                  onClose: () => pressed?.add('close'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return heard;
  }

  Rect bar(WidgetTester tester) =>
      tester.getRect(find.byKey(const ValueKey('capture-bar')));

  testWidgets('the bar sits under the region and moves above when there is '
      'no room', (tester) async {
    screen(tester);
    final pressed = <String>[];

    // room under it: 14 under the region, across its middle
    const middle = Rect.fromLTWH(200, 100, 300, 150);
    await mount(tester, middle, pressed: pressed);
    // 저장 · 공유 · 복사 62 x 56, a line, 닫기 44 wide, 2 apart, 5 in
    const width = 5.0 + 62 * 3 + 2 * 4 + (3 + 1 + 3) + 44 + 5;
    expect(bar(tester).size, const Size(width, 66));
    expect(bar(tester).top, middle.bottom + 14);
    expect(bar(tester).center.dx, middle.center.dx);
    final decoration =
        tester
                .widget<DecoratedBox>(find.byKey(const ValueKey('capture-bar')))
                .decoration
            as BoxDecoration;
    expect(decoration.color, const Color(0xfff2f2f4));
    expect(decoration.borderRadius, BorderRadius.circular(18));
    for (final (key, label, icon) in const [
      ('save', '저장', KitIconName.saveTo),
      ('share', '공유', KitIconName.share),
      ('copy', '복사', KitIconName.copy2),
    ]) {
      final button = find.byKey(ValueKey('capture-$key'));
      expect(tester.getSize(button), const Size(62, 56));
      expect(
        find.descendant(of: button, matching: find.text(label)),
        findsOneWidget,
      );
      final text = tester.widget<Text>(
        find.descendant(of: button, matching: find.text(label)),
      );
      expect(text.style!.fontSize, 11.5);
      expect(text.style!.fontWeight, FontWeight.w500);
      expect(
        find.descendant(
          of: button,
          matching: find.byWidgetPredicate(
            (w) => w is KitIcon && w.name == icon && w.size == 24,
          ),
        ),
        findsOneWidget,
      );
      await tester.tap(button);
      await tester.pump();
    }
    await tester.tap(find.byKey(const ValueKey('capture-close')));
    await tester.pump();
    expect(pressed, ['save', 'share', 'copy', 'close']);

    // under it would leave less than 40 at the foot: 14 over it
    const low = Rect.fromLTWH(200, 400, 300, 150);
    await mount(tester, low);
    expect(bar(tester).bottom, low.top - 14);
    expect(bar(tester).center.dx, low.center.dx);

    // no room over it either: 12 up inside its foot
    const tall = Rect.fromLTWH(100, 50, 400, 520);
    await mount(tester, tall);
    expect(bar(tester).bottom, tall.bottom - 12);

    // by a side: 8 off the area's edge
    const left = Rect.fromLTWH(0, 100, 100, 100);
    await mount(tester, left);
    expect(bar(tester).left, 8);
    expect(bar(tester).top, left.bottom + 14);
  });

  testWidgets('corners change the region freely', (tester) async {
    screen(tester);
    const start = Rect.fromLTWH(200, 100, 300, 150);
    final heard = await mount(tester, start);
    Finder corner(String name) => find.byKey(ValueKey('capture-corner-$name'));

    // the bottom right: wider and lower, the top left staying, the ratio
    // not kept
    await tester.drag(corner('se'), const Offset(60, -20));
    await tester.pumpAndSettle();
    expect(heard.last, const Rect.fromLTRB(200, 100, 560, 230));

    // the top left: the bottom right staying
    await tester.drag(corner('nw'), const Offset(-30, 40));
    await tester.pumpAndSettle();
    expect(heard.last, const Rect.fromLTRB(170, 140, 560, 230));

    // the top right and the bottom left move their own sides only
    await tester.drag(corner('ne'), const Offset(20, -10));
    await tester.pumpAndSettle();
    expect(heard.last, const Rect.fromLTRB(170, 130, 580, 230));
    await tester.drag(corner('sw'), const Offset(-10, 30));
    await tester.pumpAndSettle();
    expect(heard.last, const Rect.fromLTRB(160, 130, 580, 260));

    // never under 60 a side, nor out of the area
    await tester.drag(corner('se'), const Offset(-1000, 1000));
    await tester.pumpAndSettle();
    expect(heard.last, const Rect.fromLTRB(160, 130, 220, 600));
  });

  testWidgets('the outside is darkened and the region stays clear', (
    tester,
  ) async {
    screen(tester);
    final boundary = GlobalKey();
    const region = Rect.fromLTWH(200, 100, 300, 150);
    await mount(tester, region, boundary: boundary);

    late ByteData pixels;
    await tester.runAsync(() async {
      final image =
          await (boundary.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary)
              .toImage();
      pixels = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      image.dispose();
    });
    List<int> at(int x, int y) => [
      for (var c = 0; c < 3; c++)
        pixels.getUint8((y * area.width.toInt() + x) * 4 + c),
    ];

    // white under #141a24 at .44
    final outside = [
      for (final ink in const [20, 26, 36]) 255 * (1 - .44) + ink * .44,
    ];
    for (final (x, y) in const [(50, 50), (750, 50), (50, 550), (700, 120)]) {
      final got = at(x, y);
      for (var c = 0; c < 3; c++) {
        expect(got[c], closeTo(outside[c], 2), reason: 'outside at $x, $y');
      }
    }
    // the region clear, and its 2 white ring
    expect(at(350, 175), [255, 255, 255]);
    expect(at(region.left.toInt() - 1, 175), [255, 255, 255]);
    expect(at(350, region.top.toInt() - 2), [255, 255, 255]);
    // each corner's L 22 long from 6 out (an 18 content box and its 4
    // border): white 20 along it, 4 out of the region
    final (left, top) = (region.left.toInt(), region.top.toInt());
    final (right, bottom) = (region.right.toInt(), region.bottom.toInt());
    for (final (x, y) in [
      (left - 6 + 20, top - 4),
      (left - 4, top - 6 + 20),
      (right + 6 - 21, bottom + 3),
      (right + 3, bottom + 6 - 21),
    ]) {
      expect(at(x, y), [255, 255, 255], reason: 'a corner mark at $x, $y');
    }
  });

  testWidgets('a drag inside moves the whole region, kept in its bounds', (
    tester,
  ) async {
    screen(tester);
    const region = Rect.fromLTWH(200, 100, 300, 150);
    const bounds = Rect.fromLTRB(100, 50, 700, 500);
    final heard = await mount(tester, region, bounds: bounds);
    final inside = find.byKey(const ValueKey('capture-region'));
    expect(tester.getRect(inside), region);

    await tester.drag(inside, const Offset(50, 30));
    await tester.pumpAndSettle();
    expect(heard.last, region.shift(const Offset(50, 30)));

    // its size kept, its sides stopped at the bounds'
    await tester.drag(inside, const Offset(-1000, -1000));
    await tester.pumpAndSettle();
    expect(heard.last, const Rect.fromLTWH(100, 50, 300, 150));
    await tester.drag(inside, const Offset(1000, 1000));
    await tester.pumpAndSettle();
    expect(heard.last, const Rect.fromLTRB(400, 350, 700, 500));

    // a corner stops at the bounds too
    await tester.drag(
      find.byKey(const ValueKey('capture-corner-nw')),
      const Offset(-1000, -1000),
    );
    await tester.pumpAndSettle();
    expect(heard.last, bounds);

    // a touch outside the region moves nothing
    final count = heard.length;
    await tester.dragFrom(const Offset(40, 40), const Offset(60, 60));
    await tester.pumpAndSettle();
    expect(heard.length, count);
  });
}
