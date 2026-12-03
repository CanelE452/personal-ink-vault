import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saber/data/actions/app_action_ids.dart';
import 'package:saber/data/imports/android_clipboard_bridge.dart';
import 'package:saber/data/ink/ink_clipboard.dart';
import 'package:saber/data/ink/ink_fragment.dart';

import 'lasso_clipboard_harness.dart';

InkFragment _fragment(Rect bounds) => InkFragment(
  strokes: const [],
  images: const [],
  imageBytes: const [],
  textBoxes: const [],
  bounds: bounds,
);

/// The lasso clipboard and the system clipboard (stage 2 Task 23): what
/// another app copied after the fragment pastes instead of it (a picture as
/// a photo, text as a new box), our own clip coming back stays the fragment,
/// the newest copy wins, and the Android channel's calls.
void main() {
  setUpLassoClipboard();

  testWidgets('a newer external image pastes as a photo', (tester) async {
    final bridge = FakeBridge();
    final clipboard = InkClipboard(bridge: bridge);
    addTearDown(clipboard.dispose);
    final editor = await mount(tester, clipboard, 'newer-image');
    final page = editor.coreInfo.pages.first;
    final stroke = line(page, const Offset(100, 150), const Offset(300, 200));
    await put(tester, editor, strokes: [stroke]);
    await pick(tester, editor, strokes: [stroke]);
    await runAndSettle(tester, AppActionIds.copySelection);

    // another app copied a picture a minute after the fragment
    bridge.hold(
      time: DateTime.now().add(const Duration(minutes: 1)),
      image: otherBytes,
    );
    await runAndSettle(tester, AppActionIds.paste);
    expect(page.strokes, [stroke]);
    expect(page.images, hasLength(1));
    expect(bytesOf(page.images.single), otherBytes);

    // one copied before the fragment: the fragment
    bridge.hold(
      time: DateTime.now().subtract(const Duration(hours: 1)),
      image: otherBytes,
    );
    await runAndSettle(tester, AppActionIds.paste);
    expect(page.strokes, hasLength(2));
    expect(page.images, hasLength(1));
    await finish(tester, editor);
  });

  testWidgets('an external text pastes as a new box', (tester) async {
    final bridge = FakeBridge()
      ..hold(time: DateTime.now(), text: 'from another app');
    final clipboard = InkClipboard(bridge: bridge);
    addTearDown(clipboard.dispose);
    final editor = await mount(tester, clipboard, 'text');
    final page = editor.coreInfo.pages.first;

    await runAndSettle(tester, AppActionIds.paste);
    expect(page.strokes, isEmpty);
    expect(page.images, isEmpty);
    final pasted = page.textBoxes.single;
    expect(textOf(pasted), 'from another app\n');
    final centre = viewCentre(tester, page);
    expect(pasted.rect.center.dx, closeTo(centre.dx, 1e-6));
    expect(pasted.rect.top, closeTo(centre.dy, 1e-6));

    await runAndSettle(tester, AppActionIds.undo);
    expect(page.textBoxes, isEmpty, reason: 'one undo');
    await finish(tester, editor);
  });

  testWidgets('a long external text stays on the page', (tester) async {
    final lines = [for (var i = 1; i <= 25; i++) 'line $i'].join('\n');
    final bridge = FakeBridge()..hold(time: DateTime.now(), text: lines);
    final clipboard = InkClipboard(bridge: bridge);
    addTearDown(clipboard.dispose);
    final editor = await mount(tester, clipboard, 'long-text');
    final page = editor.coreInfo.pages.first;
    final centre = viewCentre(tester, page);

    await runAndSettle(tester, AppActionIds.paste);
    final pasted = page.textBoxes.single;
    expect(
      centre.dy + pasted.rect.height,
      greaterThan(page.size.height),
      reason: 'from the middle it would run past the page',
    );
    expect(pasted.rect.height, lessThan(page.size.height));
    expect(pasted.rect.bottom, lessThanOrEqualTo(page.size.height + 1e-6));
    expect(pasted.rect.top, greaterThanOrEqualTo(0));
    await finish(tester, editor);
  });

  testWidgets(
    'our own PNG coming back later still pastes the vector fragment',
    (tester) async {
      final bridge = FakeBridge();
      final clipboard = InkClipboard(bridge: bridge);
      addTearDown(clipboard.dispose);
      final editor = await mount(tester, clipboard, 'own-png');
      final page = editor.coreInfo.pages.first;
      final stroke = line(page, const Offset(100, 150), const Offset(300, 200));
      final picture = photo(
        editor.coreInfo,
        const Rect.fromLTWH(120, 240, 100, 60),
      );
      final note = box('own', const Rect.fromLTWH(100, 330, 200, 0), 'note');
      await put(
        tester,
        editor,
        strokes: [stroke],
        images: [picture],
        boxes: [note],
      );
      await pick(
        tester,
        editor,
        strokes: [stroke],
        images: [picture],
        boxes: [note],
      );
      await runAndSettle(tester, AppActionIds.copySelection);

      // the clip the copy made, back later with our label
      bridge.hold(
        label: InkClipboard.label,
        time: DateTime.now().add(const Duration(minutes: 1)),
        image: otherBytes,
        text: 'note',
      );
      await runAndSettle(tester, AppActionIds.paste);
      expect(page.strokes, hasLength(2));
      expect(page.images, hasLength(2));
      expect(bytesOf(page.images.last), photoBytes, reason: 'not the PNG');
      expect(page.textBoxes, hasLength(2));
      expect(bridge.reads, 0, reason: 'the label alone told it');
      await finish(tester, editor);
    },
  );

  testWidgets(
    'an unlabelled external image copied after the fragment pastes as a photo',
    (tester) async {
      final bridge = FakeBridge(available: true);
      final clipboard = InkClipboard(bridge: bridge);
      addTearDown(clipboard.dispose);
      final editor = await mount(tester, clipboard, 'unlabelled');
      final page = editor.coreInfo.pages.first;
      final stroke = line(page, const Offset(100, 150), const Offset(300, 200));
      await put(tester, editor, strokes: [stroke]);
      await pick(tester, editor, strokes: [stroke]);
      await tester.runAsync(() async {
        final put = bridge.nextPut();
        expect(run(tester, AppActionIds.copySelection), isTrue);
        await put.timeout(const Duration(seconds: 30));
      });
      expect(bridge.clip!.label, InkClipboard.label);

      // another app's picture, a second after ours
      bridge.hold(
        time: bridge.clip!.time!.add(const Duration(seconds: 1)),
        image: otherBytes,
      );
      await runAndSettle(tester, AppActionIds.paste);
      expect(page.strokes, [stroke]);
      expect(bytesOf(page.images.single), otherBytes);

      // one that tells no time: the fragment
      bridge.hold(image: otherBytes);
      await runAndSettle(tester, AppActionIds.paste);
      expect(page.strokes, hasLength(2));
      expect(page.images, hasLength(1));
      await finish(tester, editor);
    },
  );

  testWidgets('a labelled clip after the app restarted pastes as a photo', (
    tester,
  ) async {
    // a new app: its clipboard holds no fragment
    final bridge = FakeBridge()
      ..hold(
        label: InkClipboard.label,
        time: DateTime.now(),
        image: otherBytes,
        text: 'note',
      );
    final clipboard = InkClipboard(bridge: bridge);
    addTearDown(clipboard.dispose);
    final editor = await mount(tester, clipboard, 'restart');
    final page = editor.coreInfo.pages.first;

    await runAndSettle(tester, AppActionIds.paste);
    expect(page.strokes, isEmpty);
    expect(page.textBoxes, isEmpty);
    expect(bytesOf(page.images.single), otherBytes);
    await finish(tester, editor);
  });

  test('a later copy wins over an earlier slower one', () async {
    final bridge = FakeBridge(available: true);
    final clipboard = InkClipboard(bridge: bridge);
    addTearDown(clipboard.dispose);
    final slow = _fragment(const Rect.fromLTWH(0, 0, 10, 10));
    final fast = _fragment(const Rect.fromLTWH(0, 0, 20, 20));
    final pictured = <InkFragment>[];
    Future<Uint8List?> png(InkFragment fragment) async {
      pictured.add(fragment);
      return photoBytes;
    }

    final reading = Completer<InkFragment>();
    final first = clipboard.hold(() => reading.future, png: png, text: 'a');
    final second = await clipboard.hold(() async => fast, png: png, text: 'b');
    reading.complete(slow);
    expect(await first, isNull, reason: 'overtaken');
    expect(second, same(fast));
    expect(clipboard.fragment, same(fast));
    await pumpEventQueue();
    expect(pictured, [fast]);
    expect(bridge.puts.single.text, 'b');
  });

  test('a copy ending after the clipboard is disposed keeps nothing', () async {
    final bridge = FakeBridge(available: true);
    final clipboard = InkClipboard(bridge: bridge);
    final reading = Completer<InkFragment>();
    final copying = clipboard.hold(
      () => reading.future,
      png: (_) async => photoBytes,
    );
    clipboard.dispose();
    reading.complete(_fragment(const Rect.fromLTWH(0, 0, 10, 10)));
    expect(await copying, isNull);
    await pumpEventQueue();
    expect(bridge.puts, isEmpty);
  });

  test('the Android bridge calls its channel with these names', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('personal_ink_vault/clipboard');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    final jpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF]);
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'describe' => {
          'label': InkClipboard.label,
          'time': 1700000000000,
          'hasImage': true,
          'hasText': false,
        },
        'readContent' => {'image': jpeg, 'mime': 'image/jpeg', 'text': null},
        _ => null,
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    const android = AndroidClipboardBridge(platform: TargetPlatform.android);
    expect(android.available, isTrue);
    await android.putImage(photoBytes, text: 'note', label: InkClipboard.label);
    final clip = await android.describe();
    final content = await android.readContent();
    expect(calls.map((c) => c.method), ['putImage', 'describe', 'readContent']);
    expect(calls.first.arguments, {
      'png': photoBytes,
      'text': 'note',
      'label': InkClipboard.label,
    });
    expect(clip!.label, InkClipboard.label);
    expect(clip.time, DateTime.fromMillisecondsSinceEpoch(1700000000000));
    expect(clip.hasImage, isTrue);
    expect(clip.hasText, isFalse);
    expect(content!.image, jpeg);
    expect(content.mime, 'image/jpeg');
    expect(content.text, isNull);

    // elsewhere no call at all
    calls.clear();
    const windows = AndroidClipboardBridge(platform: TargetPlatform.windows);
    expect(windows.available, isFalse);
    await windows.putImage(photoBytes);
    expect(await windows.describe(), isNull);
    expect(await windows.readContent(), isNull);
    expect(calls, isEmpty);
  });
}
