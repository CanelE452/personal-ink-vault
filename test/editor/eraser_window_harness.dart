import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart'
    show FlutterQuillLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/eraser.dart';
import 'package:saber/data/tools/pen.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/editor/editor.dart';
import 'package:sbn/tool_id.dart';

import '../utils/test_mock_channel_handlers.dart';

// What the eraser window's editor tests share (selective_erase_test.dart,
// kit_eraser_clear_page_test.dart): the editor on a 1200 x 2000 screen with
// the eraser's settings put back after, a line on page 0, the eraser's
// 「고급 설정」 opened from the toolbar, and the end of a test.

/// The setUp of an editor test: mock channels, the flavour, the files.
Future<void> setUpEditorFiles() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupMockPathProvider();
  setupMockPrinting();
  setupMockWindowManager();
  FlavorConfig.setup();
  await FileManager.init();
}

/// An editor of the note at [path] (each test its own) on a 1200 x 2000
/// screen; the settings it changes go back after the test.
Future<EditorState> mountEraserEditor(WidgetTester tester, String path) async {
  const size = Size(1200, 2000);
  final previousLayout = stows.pageToolbarLayout.value;
  final previousTools = stows.editorToolbarTools.value;
  final previousTool = stows.lastTool.value;
  final previousMode = stows.eraserMode.value;
  final previousFinger = stows.editorFingerDrawing.value;
  stows.pageToolbarLayout.value = const [];
  stows.editorToolbarTools.value = const [];
  stows.lastTool.value = stows.lastTool.defaultValue;
  stows.eraserMode.value = EraserMode.stroke;
  stows.editorGestureMode.value = false;
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    stows.pageToolbarLayout.value = previousLayout;
    stows.editorToolbarTools.value = previousTools;
    stows.lastTool.value = previousTool;
    stows.eraserMode.value = previousMode;
    stows.editorFingerDrawing.value = previousFinger;
    stows.eraserTargets.value = stows.eraserTargets.defaultValue;
    stows.eraserObjectTargets.value = stows.eraserObjectTargets.defaultValue;
    Pen.currentStroke = null;
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pumpWidget(
    MediaQuery(
      data: const MediaQueryData(size: size),
      child: TranslationProvider(
        child: MaterialApp(
          localizationsDelegates: const [FlutterQuillLocalizations.delegate],
          home: Editor(path: path, onSaveSnapshot: (_, _) async {}),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return tester.state<EditorState>(find.byType(Editor));
}

/// A line of [tool] across page 0 at [y], x 300 to 700.
Stroke inkLine(
  EditorState editor,
  double y, [
  ToolId tool = ToolId.ballpointPen,
]) => Stroke(
  color: Colors.black,
  pressureEnabled: false,
  options: Pen.defaultOptions.copyWith(),
  pageIndex: 0,
  page: editor.coreInfo.pages.first,
  toolId: tool,
)..addPoints([Offset(300, y), Offset(500, y), Offset(700, y)]);

/// The eraser's 「고급 설정」 window.
final eraserAdvancedPanel = find.byKey(
  const ValueKey('kit-eraser-advanced-panel'),
);

/// Takes the eraser from the toolbar (unless its bar is there) and opens
/// its 「고급 설정」.
Future<void> openEraserAdvanced(WidgetTester tester) async {
  final button = find.byKey(const ValueKey('floating-bar-eraser-advanced'));
  if (button.evaluate().isEmpty) {
    await tester.tap(find.byKey(const ValueKey('editor-tool-eraser')));
    await tester.pumpAndSettle();
  }
  await tester.tap(button);
  await tester.pumpAndSettle();
  expect(eraserAdvancedPanel, findsOneWidget);
}

/// Closes the window with a tap far from it.
Future<void> closeEraserAdvanced(WidgetTester tester) async {
  await tester.tapAt(const Offset(1190, 1990));
  await tester.pumpAndSettle();
  expect(eraserAdvancedPanel, findsNothing);
}

/// Whether [f] is on for screen readers (true when it says nothing).
bool semanticsEnabled(WidgetTester tester, Finder f) =>
    tester.getSemantics(f).flagsCollection.isEnabled.toBoolOrNull() ?? true;

/// Ends an editor test: no save waits, and a picture's 5 s timer (it lets
/// its image go after it leaves the screen) has run.
Future<void> closeEraserEditor(WidgetTester tester, EditorState editor) async {
  editor.cancelAutosaveAndMarkSaved();
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 6));
}
