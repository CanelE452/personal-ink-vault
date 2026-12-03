import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart'
    show FlutterQuillLocalizations, QuillEditor;
import 'package:flutter_test/flutter_test.dart';
import 'package:saber/components/canvas/text_box_picture.dart';
import 'package:saber/components/kit/kit_tokens.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/editor/editor.dart';

import '../utils/screen_capture.dart';
import '../utils/test_mock_channel_handlers.dart';

/// A text box in the left pane's thumbnail breaks its lines where the
/// editor's box does (task 17), in the app's fonts. In a file of its own:
/// the fonts it loads stay loaded for every later test of the same file.
void main() {
  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    setupMockPathProvider();
    setupMockPrinting();
    setupMockWindowManager();
    FlavorConfig.setup();
    await FileManager.init();
  });

  testWidgets('a box in a thumbnail breaks its lines where the editor does', (
    tester,
  ) async {
    // the preview's box in the app's fonts, as the thumbnail capture shows
    // it: the editor's box and the left pane's thumbnail of the same page
    const text = '회의 전에 3쪽 식을 다시 확인하고, 표는 다음 주까지 정리하기.';
    await tester.runAsync(() async {
      await loadCaptureFonts();
      final neucha = FontLoader('Neucha')
        ..addFont(
          Future.value(
            ByteData.sublistView(
              File(
                'assets/google_fonts/Neucha/Neucha-Regular.ttf',
              ).readAsBytesSync(),
            ),
          ),
        );
      await neucha.load();
      // the box text's fallback for Korean, as a device has one
      final korean = FontLoader('sans-serif')
        ..addFont(
          Future.value(
            ByteData.sublistView(
              File(
                File('C:/Windows/Fonts/NotoSansKR-VF.ttf').existsSync()
                    ? 'C:/Windows/Fonts/NotoSansKR-VF.ttf'
                    : 'C:/Windows/Fonts/malgun.ttf',
              ).readAsBytesSync(),
            ),
          ),
        );
      await korean.load();
    });
    const size = Size(760, 780);
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(size: size, devicePixelRatio: 2),
        child: TranslationProvider(
          child: MaterialApp(
            localizationsDelegates: const [FlutterQuillLocalizations.delegate],
            theme: ThemeData(
              fontFamily: captureLatin,
              fontFamilyFallback: const [captureKorean],
            ),
            home: Editor(
              path: '/text-box-screen-thumbnail-wrap',
              onSaveSnapshot: (_, _) async {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final editor = tester.state<EditorState>(find.byType(Editor));
    addTearDown(editor.cancelAutosaveAndMarkSaved);
    final page = editor.coreInfo.pages.first;
    // where the preview has its box, at the width a new box takes
    final box = editor.addTextBox(
      page,
      Rect.fromLTWH(
        page.size.width * 0.1,
        page.size.height * 0.55,
        page.size.width * KitTokens.textBoxNewWidthShare,
        0,
      ),
    )!;
    box.quill.controller.replaceText(0, 0, text, null);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('editor-page-list')));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    // where each line starts: the text at the left edge, top to bottom
    List<int> starts(RenderParagraph paragraph) => <int>{
      for (var y = 0.5; y < paragraph.size.height; y += 1)
        paragraph.getPositionForOffset(Offset(0, y)).offset,
    }.toList();
    final inEditor = tester.renderObject<RenderParagraph>(
      find
          .descendant(
            of: find.byWidgetPredicate(
              (w) => w is QuillEditor && w.controller == box.quill.controller,
            ),
            matching: find.byType(RichText),
          )
          .first,
    );
    final inThumbnail = tester.renderObject<RenderParagraph>(
      find
          .descendant(
            of: find.byType(TextBoxPicture).first,
            matching: find.byType(RichText),
          )
          .first,
    );
    double shownWidth(RenderBox paragraph) =>
        paragraph.localToGlobal(Offset(paragraph.size.width, 0)).dx -
        paragraph.localToGlobal(Offset.zero).dx;

    expect(
      shownWidth(inThumbnail),
      lessThan(shownWidth(inEditor) / 2),
      reason: "the left pane's thumbnail, drawn small",
    );
    expect(inThumbnail.text.toPlainText(), text, reason: 'drawn as stored');
    expect(starts(inEditor).length, greaterThan(1), reason: 'wraps');
    expect(starts(inThumbnail), starts(inEditor));
  }, skip: !Platform.isWindows);
}
