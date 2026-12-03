import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart'
    show FlutterQuillLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:saber/data/actions/app_action_ids.dart';
import 'package:saber/data/actions/app_action_registry.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/_tool.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/editor/editor.dart';
import 'package:sbn/canvas_background_pattern.dart';

import '../utils/screen_capture.dart';
import '../utils/test_mock_channel_handlers.dart';

/// Writes screenshots of text boxes on the page (Task 17 stage 2) to
/// build/screen-review/t17/app-t17-textbox-*.png with the app's fonts at
/// device pixel ratio 2, in a real editor 586 wide (its page fitted to 586,
/// as the 12th draft's `#penfig12` page) on a grid note: the box being
/// written in with its frame (`frame`), its width being dragged (`width`),
/// it stopped at the least width (`minwidth`), two boxes (`two`), the old
/// page text being written in (`page-text`) and
/// the left panel's thumbnails (`thumbnail`). The preview's box (60, 452,
/// 280 wide on its page 586 wide) is put at the same place. Runs only with
/// PIV_CAPTURE=1.
final _capture = Platform.environment['PIV_CAPTURE'] == '1';
final _outDir = captureDir('build/screen-review/t17');

/// The preview's text (`TEXT`, line 5329).
const _previewText = '회의 전에 3쪽 식을 다시 확인하고, 표는 다음 주까지 정리하기.';

/// The page units of a point on the preview's page, 586 wide.
const _k = 1000 / 586;

Future<void> _fonts() async {
  await loadCaptureFonts();
  // the note's text: Neucha, and for Korean the system font as a device
  // finds it (its fallback list ends in sans-serif)
  final neucha = FontLoader('Neucha')
    ..addFont(
      Future.value(
        ByteData.sublistView(
          File('assets/google_fonts/Neucha/Neucha-Regular.ttf')
              .readAsBytesSync(),
        ),
      ),
    );
  await neucha.load();
  final path = File('C:/Windows/Fonts/NotoSansKR-VF.ttf').existsSync()
      ? 'C:/Windows/Fonts/NotoSansKR-VF.ttf'
      : 'C:/Windows/Fonts/malgun.ttf';
  final korean = FontLoader('sans-serif')
    ..addFont(Future.value(ByteData.sublistView(File(path).readAsBytesSync())));
  await korean.load();
}

Future<void> _write(
  WidgetTester tester,
  GlobalKey boundary,
  String name,
) async {
  debugDisableShadows = false;
  try {
    void mark(RenderObject o) {
      o.markNeedsPaint();
      o.visitChildren(mark);
    }

    mark(boundary.currentContext!.findRenderObject()!);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pump();
    await tester.runAsync(() async {
      final object =
          boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await object.toImage(pixelRatio: 2);
      final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      Directory(_outDir).createSync(recursive: true);
      File('$_outDir/app-t17-textbox-$name.png')
          .writeAsBytesSync(png.buffer.asUint8List());
      image.dispose();
    });
  } finally {
    debugDisableShadows = true;
  }
  expect(tester.takeException(), isNull);
}

void main() {
  FlavorConfig.setup();

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    setupMockPathProvider();
    setupMockPrinting();
    setupMockWindowManager();
    await FileManager.init();
    final saved = (
      stows.lastTool.value,
      stows.editorToolbarTools.value,
      stows.pageToolbarLayout.value,
    );
    stows.editorToolbarTools.value = const [];
    stows.pageToolbarLayout.value = const [];
    addTearDown(() {
      stows.lastTool.value = saved.$1;
      stows.editorToolbarTools.value = saved.$2;
      stows.pageToolbarLayout.value = saved.$3;
    });
  });

  /// A real editor [width] wide over a page area [page] high on a grid
  /// note, the text tool in hand, then [then] (given the editor and its
  /// first page).
  Future<void> shoot(
    WidgetTester tester,
    String name, {
    double width = 586,
    double page = 734,
    required Future<void> Function(EditorState editor, EditorPage page) then,
  }) async {
    await tester.runAsync(_fonts);
    final size = Size(width, 46 + page);
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final boundary = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: TranslationProvider(
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            localizationsDelegates: const [FlutterQuillLocalizations.delegate],
            theme: ThemeData(
              fontFamily: captureLatin,
              fontFamilyFallback: const [captureKorean],
            ),
            home: Editor(
              path:
                  '/text-box-capture-${DateTime.now().microsecondsSinceEpoch}',
              customTitle: '강의노트 3주차',
              showDocumentHeader: false,
              onSaveSnapshot: (_, _) async {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final editor = tester.state<EditorState>(find.byType(Editor));
    addTearDown(editor.cancelAutosaveAndMarkSaved);
    editor.coreInfo.backgroundPattern = CanvasBackgroundPattern.grid;
    if (editor.currentTool != Tool.textEditing) {
      tester
          .widget<AppActionScope>(find.byType(AppActionScope))
          .notifier!
          .run(AppActionIds.toolText, tester.element(find.byType(Editor)));
    }
    // ignore: invalid_use_of_protected_member
    editor.setState(() {});
    await tester.pump();
    await then(editor, editor.coreInfo.pages.first);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await _write(tester, boundary, name);
  }

  /// The preview's box, made by a tap with the text tool as on the device
  /// (a new box is 280 of the preview's 586 wide), with its text.
  Future<void> previewBox(
    WidgetTester tester,
    EditorState editor,
    EditorPage page,
  ) async {
    await tester.tapAt(
      page.renderBox!.localToGlobal(const Offset(60 * _k, 452 * _k)),
    );
    await tester.pump();
    await tester.pump();
    final box = page.textBoxes.last;
    box.quill.controller.replaceText(0, 0, _previewText, null);
    await tester.pump();
    await tester.pump();
    expect(box.quill.focusNode.hasFocus, isTrue);
    expect(page.quill.focusNode.hasFocus, isFalse);
  }

  group('text box captures', skip: !_capture, () {
    testWidgets(
      'frame',
      (tester) => shoot(
        tester,
        'frame',
        then: (editor, page) => previewBox(tester, editor, page),
      ),
    );
    testWidgets('width', (tester) async {
      TestGesture? hand;
      await shoot(
        tester,
        'width',
        then: (editor, page) async {
          await previewBox(tester, editor, page);
          await tester.pump();
          // the preview's 「폭 220」: 60 narrower on the screen, still held
          hand = await tester.startGesture(
            tester.getCenter(
              find.byKey(const ValueKey('text-box-width-right')),
            ),
          );
          await hand!.moveBy(const Offset(-60, 0));
          await tester.pump();
        },
      );
      await hand?.up();
      await tester.pump();
    });
    testWidgets('minwidth', (tester) async {
      TestGesture? hand;
      await shoot(
        tester,
        'minwidth',
        then: (editor, page) async {
          await previewBox(tester, editor, page);
          await tester.pump();
          // narrower than the least width, still held: it stops at 120 of
          // the preview's 586
          hand = await tester.startGesture(
            tester.getCenter(
              find.byKey(const ValueKey('text-box-width-right')),
            ),
          );
          await hand!.moveBy(const Offset(-20, 0));
          await hand!.moveBy(const Offset(-280, 0));
          await tester.pump();
        },
      );
      await hand?.up();
      await tester.pump();
    });
    testWidgets(
      'two',
      (tester) => shoot(
        tester,
        'two',
        then: (editor, page) async {
          final other = editor.addTextBox(
            page,
            const Rect.fromLTWH(330 * _k, 120 * _k, 220 * _k, 0),
          )!;
          other.quill.controller.replaceText(0, 0, 'Second box', null);
          await previewBox(tester, editor, page);
        },
      ),
    );
    testWidgets(
      'page-text',
      (tester) => shoot(
        tester,
        'page-text',
        then: (editor, page) async {
          page.quill.controller.replaceText(
            0,
            0,
            'Old page text\nwritten before boxes',
            null,
          );
          await tester.pump();
          page.quill.focusNode.requestFocus();
          await tester.pump();
        },
      ),
    );
    testWidgets(
      'thumbnail',
      (tester) => shoot(
        tester,
        'thumbnail',
        width: 760,
        then: (editor, page) async {
          final other = editor.addTextBox(
            page,
            const Rect.fromLTWH(330 * _k, 120 * _k, 220 * _k, 0),
          )!;
          other.quill.controller.replaceText(0, 0, 'Second box', null);
          await previewBox(tester, editor, page);
          await tester.tap(find.byKey(const ValueKey('editor-page-list')));
          for (var i = 0; i < 10; i++) {
            await tester.pump(const Duration(milliseconds: 50));
          }
        },
      ),
    );
  });
}
