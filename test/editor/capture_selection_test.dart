import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saber/components/canvas/canvas_gesture_detector.dart';
import 'package:saber/components/canvas/inner_canvas.dart';
import 'package:saber/components/canvas/interactive_canvas.dart';
import 'package:saber/components/ink_ui/selection_bars/kit_capture_window.dart';
import 'package:saber/components/ink_ui/selection_bars/kit_lasso_bar.dart';
import 'package:saber/data/actions/app_action_ids.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/editor_exporter.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/editor/picture_saver.dart';
import 'package:saber/data/ink/ink_clipboard.dart';
import 'package:saber/data/tools/select.dart';
import 'package:saber/pages/editor/editor.dart';
import 'package:saber/pages/editor/editor_ink_input.dart';
import 'package:sbn/canvas_background_pattern.dart';

import 'lasso_clipboard_harness.dart';

/// Lasso ⋯ 「화면 캡처」 (stage 2 Task 24): the region's picture, at the
/// screen's pixels or finer (2 to 4 a page unit), of all that shows there;
/// 저장 puts it in the device's photo library, 공유 hands it to the share
/// sheet, 복사 puts it on the system clipboard with no label.
void main() {
  setUpLassoClipboard();

  /// [png]'s size and its pixels (RGBA, row by row).
  Future<(Size, ByteData)> decode(WidgetTester tester, Uint8List png) async {
    late Size size;
    late ByteData pixels;
    await tester.runAsync(() async {
      final codec = await ui.instantiateImageCodec(png);
      final image = (await codec.getNextFrame()).image;
      size = Size(image.width.toDouble(), image.height.toDouble());
      pixels = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      image.dispose();
      codec.dispose();
    });
    return (size, pixels);
  }

  /// What the first page draws as the lasso's.
  SelectResult? selectionOnPage(WidgetTester tester) => tester
      .widget<InnerCanvas>(find.byType(InnerCanvas).first)
      .currentSelection;

  /// ⋯ 「화면 캡처」 pressed on what the lasso holds.
  Future<void> pressCapture(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('lasso-bar-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('lasso-menu-capture')));
    await tester.pumpAndSettle();
  }

  /// The region 화면 캡처 shows, on the screen.
  Rect shownRegion(WidgetTester tester) {
    final window = find.byType(KitCaptureWindow);
    return tester
        .widget<KitCaptureWindow>(window)
        .region
        .shift(tester.getTopLeft(window));
  }

  /// Presses [button] of the bar and waits (in real time) for what [done]
  /// makes.
  Future<void> press(
    WidgetTester tester,
    String button,
    Future<void> Function() done,
  ) async {
    await tester.runAsync(() async {
      final waiting = done();
      await tester.tap(find.byKey(ValueKey('capture-$button')));
      await waiting.timeout(const Duration(seconds: 30));
    });
    await tester.pump();
  }

  /// The lasso holding a stroke on the editor's first page, ⋯ 「화면 캡처」
  /// pressed: returns the region it shows, in page units.
  Future<Rect> openCapture(WidgetTester tester, EditorState editor) async {
    final page = editor.coreInfo.pages.first;
    final stroke = line(page, const Offset(100, 150), const Offset(300, 200));
    await put(tester, editor, strokes: [stroke]);
    await pick(tester, editor, strokes: [stroke]);
    await pressCapture(tester);
    expect(find.byType(KitCaptureWindow), findsOneWidget);
    // the lasso's bar steps aside, and the page leaves out its loop
    expect(find.byType(KitLassoBar), findsNothing);
    expect(selectionOnPage(tester), isNull);

    // the lasso's box, 16 further round on the screen
    final scale = screenScaleOf(page);
    final expected = selectionArea(Select.currentSelect.selectResult)!
        .inflate(16 / scale);
    final shown = shownRegion(tester);
    final onScreen = Rect.fromPoints(
      page.renderBox!.localToGlobal(expected.topLeft),
      page.renderBox!.localToGlobal(expected.bottomRight),
    );
    for (final (got, want) in [
      (shown.topLeft, onScreen.topLeft),
      (shown.bottomRight, onScreen.bottomRight),
    ]) {
      expect(got, near(want, 1e-6));
    }
    return expected;
  }

  testWidgets(
    "the capture is the region's size times the pixel ratio and shows what "
    'is under it',
    (tester) async {
      final page = EditorPage(size: const Size(600, 800));
      final note = EditorCoreInfo(filePath: '/capture-region')
        ..backgroundPattern = CanvasBackgroundPattern.none
        ..pages.add(page);
      addTearDown(note.dispose);
      // ink in the region's lower right; another line where a crop that
      // took the region's place in page units off the doubled picture would
      // look (page 100-150 across, 150-175 down)
      page.strokes.addAll([
        line(page, const Offset(260, 330), const Offset(290, 330), size: 10),
        line(page, const Offset(105, 160), const Offset(145, 160), size: 10),
      ]);
      const region = Rect.fromLTWH(200, 300, 100, 50);

      late Uint8List png;
      await tester.runAsync(() async {
        png = await EditorExporter.captureRegion(note, 0, region);
      });
      expect(png.take(4), pngMagic);
      final (size, pixels) = await decode(tester, png);
      expect(size, region.size * 2);

      List<int> at(int x, int y) => [
        for (var c = 0; c < 3; c++)
          pixels.getUint8((y * size.width.toInt() + x) * 4 + c),
      ];
      // the line at 275, 330 on the page
      final ink = at(150, 60);
      expect(ink[2] - ink[0], greaterThan(100), reason: 'blue ink: $ink');
      // the paper at 220, 310
      const paper = InnerCanvas.defaultBackgroundColor;
      final white = [
        (paper.r * 255).round(),
        (paper.g * 255).round(),
        (paper.b * 255).round(),
      ];
      expect(at(40, 20), white);

      // three pixels a unit: the same region, three times its size
      await tester.runAsync(() async {
        png = await EditorExporter.captureRegion(
          note,
          0,
          region,
          pixelRatio: 3,
        );
      });
      final (size3, pixels3) = await decode(tester, png);
      expect(size3, region.size * 3);
      List<int> at3(int x, int y) => [
        for (var c = 0; c < 3; c++)
          pixels3.getUint8((y * size3.width.toInt() + x) * 4 + c),
      ];
      final ink3 = at3(225, 90);
      expect(ink3[2] - ink3[0], greaterThan(100), reason: 'blue ink: $ink3');
      expect(at3(60, 30), white);
    },
  );

  testWidgets('a region of no whole pixels has no see-through last row or '
      'column', (tester) async {
    final page = EditorPage(size: const Size(600, 800));
    final note = EditorCoreInfo(filePath: '/capture-region-edge')
      ..backgroundPattern = CanvasBackgroundPattern.none
      ..pages.add(page);
    addTearDown(note.dispose);
    // 100.3 x 50.3 at 2, 2.625 and 3 pixels a unit: 200.6 x 100.6,
    // 263.29 x 132.04, 300.9 x 150.9 (the picture is made a whole pixel
    // larger)
    const region = Rect.fromLTWH(200.2, 300.1, 100.3, 50.3);
    for (final ratio in const [2.0, 2.625, 3.0]) {
      late Uint8List png;
      await tester.runAsync(() async {
        png = await EditorExporter.captureRegion(
          note,
          0,
          region,
          pixelRatio: ratio,
        );
      });
      final (size, pixels) = await decode(tester, png);
      final width = size.width.toInt(), height = size.height.toInt();
      int alpha(int x, int y) => pixels.getUint8((y * width + x) * 4 + 3);
      expect(
        [for (var y = 0; y < height; y++) alpha(width - 1, y)],
        everyElement(255),
        reason: 'last column at $ratio',
      );
      expect(
        [for (var x = 0; x < width; x++) alpha(x, height - 1)],
        everyElement(255),
        reason: 'last row at $ratio',
      );
    }
  });

  test('a picture is stamped with the date and time it was made', () {
    expect(pictureStamp(DateTime(2026, 12, 3, 14, 25, 1)), '20261203-142501');
    expect(pictureStamp(DateTime(2027, 1, 9, 8, 5, 30)), '20270109-080530');
  });

  testWidgets('save goes to the gallery and shows 기기 사진 보관함에 저장했습니다', (
    tester,
  ) async {
    final clipboard = InkClipboard(bridge: FakeBridge(available: true));
    addTearDown(clipboard.dispose);
    final editor = await mount(tester, clipboard, 'capture-to-gallery');
    final saves = <({Uint8List png, String name})>[];
    // made within runAsync: one made in the test's fake time would wait for
    // a pump
    late Completer<void> saved;
    editor.savePicture = (png, name) async {
      saves.add((png: png, name: name));
      saved.complete();
      return true;
    };
    final region = await openCapture(tester, editor);

    await press(tester, 'save', () => (saved = Completer<void>()).future);
    final save = saves.single;
    expect(save.png.take(4), pngMagic);
    // the note's name and the time (picture_saver.dart, shared with the
    // infinite note)
    expect(
      save.name,
      matches(
        RegExp(
          '^${RegExp.escape(editor.coreInfo.fileName)} \\d{8}-\\d{6}\\.png\$',
        ),
      ),
    );
    final (size, _) = await decode(tester, save.png);
    expect(size.width, closeTo(region.width * 2, 1));
    expect(size.height, closeTo(region.height * 2, 1));
    expect(find.text('기기 사진 보관함에 저장했습니다'), findsOneWidget);
    await finish(tester, editor);
  });

  testWidgets('a save that fails says why; one a computer saved elsewhere or '
      'cancelled says nothing', (tester) async {
    final clipboard = InkClipboard(bridge: FakeBridge(available: true));
    addTearDown(clipboard.dispose);
    final editor = await mount(tester, clipboard, 'capture-save-fails');
    late Completer<void> tried;
    var refused = true;
    editor.savePicture = (png, name) async {
      tried.complete();
      if (refused) {
        throw StateError('사진 보관함에 저장하지 못했습니다. 권한이 없습니다');
      }
      return false;
    };
    await openCapture(tester, editor);

    await press(tester, 'save', () => (tried = Completer<void>()).future);
    await tester.pump();
    expect(find.byType(SnackBar), findsOneWidget);
    expect(find.textContaining('사진 보관함에 저장하지 못했습니다. 권한이 없습니다'), findsOneWidget);
    expect(find.text('기기 사진 보관함에 저장했습니다'), findsNothing);
    ScaffoldMessenger.of(tester.element(find.byType(Editor)))
        .removeCurrentSnackBar();
    await tester.pumpAndSettle();

    // a computer's save-as, saved there or cancelled: no word
    refused = false;
    await press(tester, 'save', () => (tried = Completer<void>()).future);
    await tester.pump();
    expect(find.byType(SnackBar), findsNothing);
    expect(find.text('기기 사진 보관함에 저장했습니다'), findsNothing);
    await finish(tester, editor);
  });

  testWidgets('share hands the PNG to the share sheet', (tester) async {
    final bridge = FakeBridge(available: true);
    final clipboard = InkClipboard(bridge: bridge);
    addTearDown(clipboard.dispose);
    final editor = await mount(tester, clipboard, 'capture-to-share');
    final shares = <({Uint8List png, String name})>[];
    late Completer<void> shared;
    editor.sharePicture = (png, name) async {
      shares.add((png: png, name: name));
      shared.complete();
    };
    final region = await openCapture(tester, editor);

    await press(tester, 'share', () => (shared = Completer<void>()).future);
    final share = shares.single;
    expect(share.png.take(4), pngMagic);
    expect(share.name, endsWith('.png'));
    final (size, _) = await decode(tester, share.png);
    expect(size.width, closeTo(region.width * 2, 1));
    expect(size.height, closeTo(region.height * 2, 1));
    // not the clipboard, and no word of its own
    expect(bridge.puts, isEmpty);
    expect(find.text('그림을 복사했습니다'), findsNothing);
    await finish(tester, editor);
  });

  testWidgets('a lasso partly off the screen starts on what shows, and a '
      "zoomed capture keeps the screen's pixels", (tester) async {
    final bridge = FakeBridge(available: true);
    final clipboard = InkClipboard(bridge: bridge);
    addTearDown(clipboard.dispose);
    final editor = await mount(tester, clipboard, 'capture-zoomed');
    final page = editor.coreInfo.pages.first;
    final stroke = line(page, const Offset(100, 150), const Offset(700, 200));
    await put(tester, editor, strokes: [stroke]);
    tester
        .widget<InteractiveCanvasViewer>(find.byType(InteractiveCanvasViewer))
        .transformationController!
        .value = Matrix4.diagonal3Values(
      3,
      3,
      1,
    );
    await tester.pumpAndSettle();
    await pick(tester, editor, strokes: [stroke]);
    final scale = screenScaleOf(page);
    expect(scale, greaterThan(2.5));
    final area = selectionArea(Select.currentSelect.selectResult)!;
    final view = tester.getRect(find.byType(CanvasGestureDetector));
    final whole = Rect.fromPoints(
      page.renderBox!.localToGlobal(area.topLeft),
      page.renderBox!.localToGlobal(area.bottomRight),
    ).inflate(16);
    expect(whole.right, greaterThan(view.right), reason: 'partly off');

    await pressCapture(tester);
    final shown = shownRegion(tester);
    for (final corner in [
      shown.topLeft,
      shown.topRight,
      shown.bottomLeft,
      shown.bottomRight,
    ]) {
      expect(corner.dx, inInclusiveRange(view.left - 1e-6, view.right + 1e-6));
      expect(corner.dy, inInclusiveRange(view.top - 1e-6, view.bottom + 1e-6));
    }
    // the lasso's box where it shows, cut at the view's edge
    expect(shown.left, closeTo(whole.left, 1e-6));
    expect(shown.top, closeTo(whole.top, 1e-6));
    expect(shown.right, closeTo(view.right, 1e-6));

    // as many pixels as the screen gives the region (the zoom times the
    // device's 1), 2 to 4 a page unit
    await press(tester, 'copy', bridge.nextPut);
    final (size, _) = await decode(tester, bridge.puts.single.png);
    final ratio = scale.clamp(2.0, 4.0);
    expect(size.width, closeTo(shown.width / scale * ratio, 2));
    expect(size.height, closeTo(shown.height / scale * ratio, 2));
    await finish(tester, editor);
  });

  testWidgets('it closes when the lasso lets go or holds something else', (
    tester,
  ) async {
    final clipboard = InkClipboard(bridge: FakeBridge(available: true));
    addTearDown(clipboard.dispose);
    final editor = await mount(tester, clipboard, 'capture-lasso-goes');

    // another tool
    await openCapture(tester, editor);
    await runAndSettle(tester, AppActionIds.toolPen);
    expect(find.byType(KitCaptureWindow), findsNothing);
    // closed, not hidden: the lasso again shows its bar, not the old window
    final stroke = editor.coreInfo.pages.first.strokes.single;
    await pick(tester, editor, strokes: [stroke]);
    expect(find.byType(KitCaptureWindow), findsNothing);
    expect(find.byType(KitLassoBar), findsOneWidget);
    expect(selectionOnPage(tester), isNotNull);

    // 삭제 (the Delete key's action)
    await pressCapture(tester);
    expect(find.byType(KitCaptureWindow), findsOneWidget);
    await runAndSettle(tester, AppActionIds.deleteSelection);
    expect(editor.coreInfo.pages.first.strokes, isEmpty);
    expect(find.byType(KitCaptureWindow), findsNothing);

    // 복제: the lasso holds the copies
    final copied = line(
      editor.coreInfo.pages.first,
      const Offset(100, 150),
      const Offset(300, 200),
    );
    await put(tester, editor, strokes: [copied]);
    await pick(tester, editor, strokes: [copied]);
    await pressCapture(tester);
    expect(find.byType(KitCaptureWindow), findsOneWidget);
    await runAndSettle(tester, AppActionIds.duplicateSelection);
    expect(find.byType(KitCaptureWindow), findsNothing);
    expect(find.byType(KitLassoBar), findsOneWidget);
    await finish(tester, editor);
  });

  testWidgets("Android's back closes 화면 캡처 first", (tester) async {
    final clipboard = InkClipboard(bridge: FakeBridge(available: true));
    addTearDown(clipboard.dispose);
    final editor = await mount(tester, clipboard, 'capture-back');
    await openCapture(tester, editor);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(KitCaptureWindow), findsNothing);
    expect(find.byType(KitLassoBar), findsOneWidget);
    expect(find.byType(Editor), findsOneWidget);
    expect(editor.mounted, isTrue);
    await finish(tester, editor);
  });

  testWidgets(
    'copy puts a PNG without our label on the system clipboard and shows '
    '그림을 복사했습니다',
    (tester) async {
      final bridge = FakeBridge(available: true);
      final clipboard = InkClipboard(bridge: bridge);
      addTearDown(clipboard.dispose);
      final editor = await mount(tester, clipboard, 'capture-to-clipboard');
      final region = await openCapture(tester, editor);

      await tester.runAsync(() async {
        final put = bridge.nextPut();
        await tester.tap(find.byKey(const ValueKey('capture-copy')));
        await put.timeout(const Duration(seconds: 30));
      });
      await tester.pump();
      final sent = bridge.puts.single;
      expect(sent.label, isNull);
      expect(sent.text, isNull);
      expect(sent.png.take(4), pngMagic);
      final (size, _) = await decode(tester, sent.png);
      expect(size.width, closeTo(region.width * 2, 1));
      expect(size.height, closeTo(region.height * 2, 1));
      expect(find.text('그림을 복사했습니다'), findsOneWidget);

      // 닫기: the lasso, its loop and its bar again
      await tester.tap(find.byKey(const ValueKey('capture-close')));
      await tester.pumpAndSettle();
      expect(find.byType(KitCaptureWindow), findsNothing);
      expect(find.byType(KitLassoBar), findsOneWidget);
      expect(selectionOnPage(tester), Select.currentSelect.selectResult);
      await finish(tester, editor);
    },
  );
}
