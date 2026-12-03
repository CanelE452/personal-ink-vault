import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart'
    show FlutterQuillLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/components/kit/kit_tokens.dart';
import 'package:saber/data/actions/app_action_ids.dart';
import 'package:saber/data/actions/app_action_registry.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/ink/ink_clipboard.dart';
import 'package:saber/data/planner/handwriting_recognizer.dart';
import 'package:saber/data/planner/planner_models.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/pen.dart';
import 'package:saber/data/tools/select.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/editor/editor.dart';
import 'package:saber/pages/editor/editor_ink_input.dart' show selectionArea;

import 'lasso_clipboard_harness.dart';

/// A recognizer that reads nothing from the strokes: it answers [candidates]
/// and keeps what it was asked.
class _FakeRecognizer implements HandwritingRecognizer {
  new({this.state = HandwritingModelState.ready});

  final candidates = const ['안녕', '안영'];
  HandwritingModelState state;
  Future<void> Function()? download;
  final asked = <({List<InkStroke> strokes, String language, Size area})>[];

  @override
  late final models = HandwritingModels(
    (_) => download?.call() ?? Future.value(),
  );

  /// While set, [modelState] waits for it.
  Completer<void>? gate;

  @override
  Future<HandwritingModelState> modelState(String language) async {
    await gate?.future;
    return state;
  }

  @override
  Future<void> downloadModel(String language) async {}

  @override
  Future<List<String>> recognize(
    List<InkStroke> strokes, {
    String language = 'ko',
    required Size area,
  }) async {
    asked.add((strokes: strokes, language: language, area: area));
    return candidates;
  }
}

const _window = ValueKey('kit-to-text-window');
const _toTextRow = ValueKey('lasso-menu-to-text');

/// [mount] of the lasso tests with [recognizer] under the editor.
Future<EditorState> _mount(
  WidgetTester tester,
  HandwritingRecognizer recognizer,
  String name,
) async {
  const size = Size(1200, 2000);
  final previousLayout = stows.pageToolbarLayout.value;
  final previousTool = stows.lastTool.value;
  stows.pageToolbarLayout.value = const [];
  stows.lastTool.value = stows.lastTool.defaultValue;
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    stows.pageToolbarLayout.value = previousLayout;
    stows.lastTool.value = previousTool;
    Select.currentSelect.unselect();
    Pen.currentStroke = null;
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  final clipboard = InkClipboard(bridge: FakeBridge());
  addTearDown(clipboard.dispose);
  await tester.pumpWidget(
    HandwritingRecognizerScope(
      recognizer: recognizer,
      child: InkClipboardScope(
        clipboard: clipboard,
        child: MediaQuery(
          data: const MediaQueryData(size: size),
          child: TranslationProvider(
            child: MaterialApp(
              localizationsDelegates: const [
                FlutterQuillLocalizations.delegate,
              ],
              home: Editor(
                key: ValueKey(name),
                path: '/selection-to-text-$name',
                onSaveSnapshot: (_, _) async {},
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return tester.state<EditorState>(find.byType(Editor));
}

Future<void> _openMore(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('lasso-bar-more')));
  await tester.pumpAndSettle();
}

/// Two strokes of writing, lassoed.
Future<({EditorPage page, List<Stroke> strokes})> _writing(
  WidgetTester tester,
  EditorState editor,
) async {
  final page = editor.coreInfo.pages.first;
  final strokes = [
    line(page, const Offset(140, 220), const Offset(260, 330)),
    line(page, const Offset(300, 240), const Offset(420, 320)),
  ];
  await put(tester, editor, strokes: strokes);
  await pick(tester, editor, strokes: strokes);
  return (page: page, strokes: strokes);
}

void main() {
  setUpLassoClipboard();

  testWidgets(
    'a fake recognizer returning 안녕 turns the picked strokes into a 안녕 box '
    'at their place, and one undo brings the strokes back',
    (tester) async {
      final recognizer = _FakeRecognizer();
      final editor = await _mount(tester, recognizer, 'convert');
      final (:page, :strokes) = await _writing(tester, editor);
      final area = selectionArea(Select.currentSelect.selectResult)!;
      final canUndo = editor.history.canUndo;

      await _openMore(tester);
      await tester.tap(find.byKey(_toTextRow));
      await tester.pumpAndSettle();
      expect(find.byKey(_window), findsOneWidget);
      expect(find.text('안녕'), findsOneWidget);
      expect(find.text('안영'), findsOneWidget);
      expect(page.strokes, strokes, reason: 'nothing changes before a pick');

      await tester.tap(find.byKey(const ValueKey('to-text-candidate-0')));
      await tester.pumpAndSettle();
      expect(find.byKey(_window), findsNothing);
      expect(page.strokes, isEmpty);
      expect(page.textBoxes, hasLength(1));
      final made = page.textBoxes.single;
      expect(textOf(made).trimRight(), '안녕');
      expect(made.rect.left, closeTo(area.left, 0.01));
      expect(made.rect.top, closeTo(area.top, 0.01));
      expect(made.rect.width, closeTo(area.width, 0.01));
      expect(
        editor.history.canUndo,
        isTrue,
        reason: 'the change is in the history',
      );

      editor.undo();
      await tester.pumpAndSettle();
      expect(page.textBoxes, isEmpty);
      expect(page.strokes, strokes, reason: 'the same strokes, same order');
      expect(editor.history.canUndo, canUndo, reason: 'one undo step');
      await finish(tester, editor);
    },
  );

  testWidgets('points are passed as fractions of the picked area', (
    tester,
  ) async {
    final recognizer = _FakeRecognizer();
    final editor = await _mount(tester, recognizer, 'fractions');
    final (:strokes, page: _) = await _writing(tester, editor);
    // a photo far from the writing is in the lasso too
    final picture = photo(
      editor.coreInfo,
      const Rect.fromLTWH(600, 800, 300, 200),
    );
    await put(tester, editor, images: [picture]);
    await pick(tester, editor, strokes: strokes, images: [picture]);
    final whole = selectionArea(Select.currentSelect.selectResult)!;
    final area = selectionArea(
      Select.currentSelect.selectResult.copyWith(images: const []),
    )!;
    expect(whole, isNot(area), reason: 'the photo makes the lasso larger');

    expect(run(tester, AppActionIds.selectionToText), isTrue);
    await tester.pumpAndSettle();

    expect(recognizer.asked, hasLength(1));
    final asked = recognizer.asked.single;
    expect(asked.language, 'ko');
    expect(asked.area, area.size, reason: 'the writing area is the area');
    expect(asked.strokes, hasLength(2), reason: 'both strokes, in order');
    for (final (i, stroke) in strokes.indexed) {
      final read = asked.strokes[i].points;
      final points = stroke.pointsForReading;
      expect(read, hasLength(points.length * 2));
      for (final (j, point) in points.indexed) {
        expect(read[j * 2], inInclusiveRange(0, 1));
        expect(read[j * 2 + 1], inInclusiveRange(0, 1));
        // back to the page: the fractions of the area at its place
        expect(area.left + read[j * 2] * area.width, closeTo(point.dx, 1e-6));
        expect(
          area.top + read[j * 2 + 1] * area.height,
          closeTo(point.dy, 1e-6),
        );
      }
    }
    // the first stroke begins left of the second: not page units
    expect(asked.strokes.first.points.first, lessThan(0.5));
    // close the window without a pick
    await tester.tap(find.byKey(const ValueKey('to-text-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(_window), findsNothing);
    expect(editor.coreInfo.pages.first.strokes, strokes);
    expect(editor.coreInfo.pages.first.textBoxes, isEmpty);
    await finish(tester, editor);
  });

  testWidgets('while the model downloads the calendar\'s chip shows', (
    tester,
  ) async {
    final download = Completer<void>();
    final recognizer = _FakeRecognizer(state: HandwritingModelState.missing)
      ..download = () => download.future;
    final editor = await _mount(tester, recognizer, 'model');
    final (:strokes, :page) = await _writing(tester, editor);

    expect(run(tester, AppActionIds.selectionToText), isTrue);
    await tester.pumpAndSettle();
    // asked first, as the calendar asks
    final ask = find.byKey(const ValueKey('handwriting-model-notice'));
    expect(ask, findsOneWidget);
    expect(recognizer.models.downloading('ko'), isFalse);
    await tester.tap(find.byKey(const ValueKey('handwriting-model-download')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(recognizer.models.downloading('ko'), isTrue);
    expect(find.text('한국어 손글씨 모델을 받는 중입니다.'), findsOneWidget);
    expect(recognizer.asked, isEmpty);

    // the calendar's thin line stays up the whole download, after the
    // notice has gone
    const strip = ValueKey('handwriting-model-progress');
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(seconds: 3));
      expect(find.byKey(strip), findsOneWidget, reason: '${(i + 1) * 3} s in');
    }
    expect(find.text('한국어 손글씨 모델을 받는 중입니다.'), findsNothing);
    // in the design's colours (`.plprog`): blue bar on a pale track
    final bar = tester.widget<LinearProgressIndicator>(find.byKey(strip));
    expect(bar.color, KitTokens.accent);
    expect(bar.backgroundColor, KitTokens.modelStripTrack);

    // done: the line goes, the notice says so and offers the conversion
    recognizer.state = HandwritingModelState.ready;
    download.complete();
    await tester.pumpAndSettle();
    expect(find.byKey(strip), findsNothing);
    expect(find.text('손글씨 모델을 받았습니다'), findsOneWidget);
    await tester.tap(find.text('글자로 바꾸기'));
    await tester.pumpAndSettle();
    expect(recognizer.asked, hasLength(1));
    expect(find.byKey(_window), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('to-text-candidate-1')));
    await tester.pumpAndSettle();
    expect(page.strokes, isEmpty);
    expect(textOf(page.textBoxes.single).trimRight(), '안영');
    expect(strokes, hasLength(2));
    await finish(tester, editor);
  });

  testWidgets('the finished notice has no conversion once the lasso is gone', (
    tester,
  ) async {
    final download = Completer<void>();
    final recognizer = _FakeRecognizer(state: HandwritingModelState.missing)
      ..download = () => download.future;
    final editor = await _mount(tester, recognizer, 'model-gone');
    await _writing(tester, editor);
    expect(run(tester, AppActionIds.selectionToText), isTrue);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('handwriting-model-download')));
    await tester.pump();

    editor.rebuild(Select.currentSelect.unselect);
    await tester.pump();
    download.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('손글씨 모델을 받았습니다'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('kit-undo-notice-action')),
      findsNothing,
      reason: 'nothing is lassoed to convert',
    );
    await finish(tester, editor);
  });

  testWidgets('a failed download says so and offers to try again', (
    tester,
  ) async {
    final recognizer = _FakeRecognizer(state: HandwritingModelState.missing)
      ..download = () => Future<void>.error(StateError('offline'));
    final editor = await _mount(tester, recognizer, 'model-fail');
    await _writing(tester, editor);

    expect(run(tester, AppActionIds.selectionToText), isTrue);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('handwriting-model-download')));
    await tester.pumpAndSettle();
    expect(find.textContaining('손글씨 모델을 받지 못했습니다'), findsOneWidget);
    expect(find.text('다시 받기'), findsOneWidget);
    expect(recognizer.asked, isEmpty);
    await finish(tester, editor);
  });

  testWidgets('a device without the engine dims the row and does nothing', (
    tester,
  ) async {
    final recognizer = _FakeRecognizer(
      state: HandwritingModelState.unavailable,
    );
    final editor = await _mount(tester, recognizer, 'no-engine');
    final (:strokes, :page) = await _writing(tester, editor);
    await tester.pumpAndSettle();

    final registry = tester
        .widget<AppActionScope>(find.byType(AppActionScope))
        .notifier!;
    expect(registry.lookup(AppActionIds.selectionToText)?.enabled, isFalse);
    expect(run(tester, AppActionIds.selectionToText), isFalse);
    await _openMore(tester);
    final row = find.byKey(_toTextRow);
    expect(row, findsOneWidget, reason: 'the row is there, dimmed');
    expect(
      tester.getSemantics(row),
      isSemantics(isEnabled: false, hasEnabledState: true),
    );
    await tester.tap(row, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(recognizer.asked, isEmpty);
    expect(find.byKey(_window), findsNothing);
    expect(page.strokes, strokes);
    await finish(tester, editor);
  });

  testWidgets('the engine answer arriving late dims the row at once', (
    tester,
  ) async {
    final recognizer = _FakeRecognizer(state: HandwritingModelState.unavailable)
      ..gate = Completer<void>();
    final editor = await _mount(tester, recognizer, 'late-answer');
    await _writing(tester, editor);
    final registry = tester
        .widget<AppActionScope>(find.byType(AppActionScope))
        .notifier!;
    expect(
      registry.lookup(AppActionIds.selectionToText)?.enabled,
      isTrue,
      reason: 'not known yet',
    );

    recognizer.gate!.complete();
    await tester.pump();
    expect(registry.lookup(AppActionIds.selectionToText)?.enabled, isFalse);
    await finish(tester, editor);
  });

  testWidgets('redo puts the box back, and the note saves it as version 21', (
    tester,
  ) async {
    final editor = await _mount(tester, _FakeRecognizer(), 'redo-save');
    final (:page, :strokes) = await _writing(tester, editor);
    expect(run(tester, AppActionIds.selectionToText), isTrue);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('to-text-candidate-0')));
    await tester.pumpAndSettle();
    final made = page.textBoxes.single;

    editor.undo();
    await tester.pumpAndSettle();
    expect(page.strokes, strokes);
    expect(page.textBoxes, isEmpty);
    editor.redo();
    await tester.pumpAndSettle();
    expect(page.strokes, isEmpty, reason: 'redo takes the strokes off again');
    expect(page.textBoxes, [made]);

    // saved and read again: the box is there, the note is version 21
    expect(editor.coreInfo.versionToWrite(), 21);
    final (bson, _) = editor.coreInfo.saveToBinary(currentPageIndex: null);
    final reopened = await EditorCoreInfo.loadFromFileContents(
      bsonBytes: bson,
      path: '/selection-to-text-reopened',
      onlyFirstPage: false,
    );
    expect(reopened.pages.first.strokes, isEmpty);
    expect(reopened.pages.first.textBoxes, hasLength(1));
    expect(textOf(reopened.pages.first.textBoxes.single).trimRight(), '안녕');
    reopened.dispose();
    await finish(tester, editor);
  });

  testWidgets('writing at the foot of the page gets a box that ends on it', (
    tester,
  ) async {
    final editor = await _mount(tester, _FakeRecognizer(), 'foot');
    final page = editor.coreInfo.pages.first;
    final strokes = [
      line(page, const Offset(140, 1370), const Offset(420, 1385)),
    ];
    await put(tester, editor, strokes: strokes);
    await pick(tester, editor, strokes: strokes);
    expect(run(tester, AppActionIds.selectionToText), isTrue);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('to-text-candidate-0')));
    await tester.pumpAndSettle();
    final made = page.textBoxes.single;
    expect(made.rect.height, greaterThan(0), reason: 'the screen drew it');
    expect(made.rect.bottom, lessThanOrEqualTo(page.size.height + 0.01));
    await finish(tester, editor);
  });

  testWidgets('a locked note ignores every new lasso and eraser action', (
    tester,
  ) async {
    final recognizer = _FakeRecognizer();
    final editor = await _mount(tester, recognizer, 'locked');
    final (:strokes, :page) = await _writing(tester, editor);
    final registry = tester
        .widget<AppActionScope>(find.byType(AppActionScope))
        .notifier!;
    const ids = [
      AppActionIds.selectiveErase,
      AppActionIds.cutSelection,
      AppActionIds.paste,
      AppActionIds.resizeSelection,
      AppActionIds.bringToFront,
      AppActionIds.sendToBack,
      AppActionIds.selectionToText,
    ];
    // all of them work on a note that is not locked
    for (final id in ids) {
      expect(registry.lookup(id)?.enabled, isTrue, reason: '$id unlocked');
    }
    // something to paste
    await runAndSettle(tester, AppActionIds.copySelection);

    expect(run(tester, AppActionIds.readOnly), isTrue);
    await tester.pumpAndSettle();
    expect(editor.inkLocked.value, isTrue);
    // locking lets go of the lasso; hold the strokes again, so that only
    // the lock keeps the actions off
    await pick(tester, editor, strokes: strokes);
    final canUndo = editor.history.canUndo;
    final select = Select.currentSelect;

    void expectUnchanged(String how) {
      expect(page.strokes, strokes, reason: how);
      expect(page.textBoxes, isEmpty, reason: how);
      expect(page.images, isEmpty, reason: how);
      expect(editor.history.canUndo, canUndo, reason: how);
      expect(recognizer.asked, isEmpty, reason: how);
      expect(find.byKey(_window), findsNothing, reason: how);
      expect(select.selectResult.framed, isFalse, reason: how);
    }

    // as the keyboard and the buttons call them
    for (final id in ids) {
      expect(run(tester, id), isFalse, reason: id);
    }
    await tester.pumpAndSettle();
    expectUnchanged('actions');

    // the keyboard's paste
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expectUnchanged('Ctrl+V');

    // the lasso's ⋯ rows
    for (final key in const [
      'lasso-menu-cut',
      'lasso-menu-front',
      'lasso-menu-back',
      'lasso-menu-resize',
      'lasso-menu-paste',
      'lasso-menu-to-text',
    ]) {
      await _openMore(tester);
      final row = find.byKey(ValueKey(key));
      expect(row, findsOneWidget, reason: key);
      await tester.tap(row, warnIfMissed: false);
      await tester.pumpAndSettle();
      expectUnchanged(key);
    }
    await finish(tester, editor);
  });
}
