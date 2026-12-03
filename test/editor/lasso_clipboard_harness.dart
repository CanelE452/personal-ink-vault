import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart'
    show Document, FlutterQuillLocalizations, QuillController;
import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/components/canvas/canvas_gesture_detector.dart';
import 'package:saber/components/canvas/image/editor_image.dart';
import 'package:saber/components/canvas/pencil_shader.dart';
import 'package:saber/data/actions/app_action_registry.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/editor/text_box.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/ink/ink_clipboard.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/pen.dart';
import 'package:saber/data/tools/select.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/editor/editor.dart';
import 'package:sbn/tool_id.dart';

import '../utils/test_mock_channel_handlers.dart';

// What the lasso clipboard's editor tests share (lasso_clipboard_test.dart,
// lasso_clipboard_system_test.dart): a system clipboard in memory, the
// editor on a 1200 x 2000 screen, ink put on its first page and held by the
// lasso, its actions run.

/// A 1 x 1 transparent PNG.
final photoBytes = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, //
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, //
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00, //
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00, //
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49, //
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82, //
]);

/// Other bytes standing for another picture (only compared, never drawn).
final otherBytes = Uint8List.fromList([...photoBytes, 0, 1, 2]);

const pngMagic = [0x89, 0x50, 0x4E, 0x47];

/// A system clipboard in memory: what the test puts there is what
/// [describe] and [readContent] give, and it counts how often each was
/// asked. A picture put on it becomes its clip, at the time it came.
class FakeBridge implements SystemClipboardBridge {
  new({this.available = false});

  @override
  final bool available;

  SystemClip? clip;
  SystemClipContent? content;
  final puts = <({Uint8List png, String? text, String? label})>[];
  Completer<void>? _putWaiter;
  var describes = 0;
  var reads = 0;

  void hold({String? label, DateTime? time, Uint8List? image, String? text}) {
    clip = (
      label: label,
      time: time,
      hasImage: image != null,
      hasText: text != null,
    );
    content = (
      image: image,
      mime: image == null ? null : 'image/png',
      text: text,
    );
  }

  @override
  Future<void> putImage(Uint8List png, {String? text, String? label}) async {
    puts.add((png: png, text: text, label: label));
    hold(label: label, time: DateTime.now(), image: png, text: text);
    _putWaiter?.complete();
    _putWaiter = null;
  }

  /// The next [putImage]. Called within `runAsync`: a completer made in the
  /// test's fake time would wait for a pump there.
  Future<void> nextPut() => (_putWaiter = Completer<void>()).future;

  @override
  Future<SystemClip?> describe() async {
    describes++;
    return clip;
  }

  @override
  Future<SystemClipContent?> readContent() async {
    reads++;
    return content;
  }
}

/// The setUp of these tests: the pencil's shader, mock channels, the
/// flavour, the files.
void setUpLassoClipboard() {
  setUpAll(PencilShader.init);
  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    setupMockPathProvider();
    setupMockPrinting();
    setupMockWindowManager();
    FlavorConfig.setup();
    await FileManager.init();
  });
}

/// An editor of its own note [name] under [clipboard] on a 1200 x 2000
/// screen; the settings it changes go back after the test.
Future<EditorState> mount(
  WidgetTester tester,
  InkClipboard clipboard,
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
  await tester.pumpWidget(
    InkClipboardScope(
      clipboard: clipboard,
      child: MediaQuery(
        data: const MediaQueryData(size: size),
        child: TranslationProvider(
          child: MaterialApp(
            localizationsDelegates: const [FlutterQuillLocalizations.delegate],
            home: Editor(
              key: ValueKey(name),
              path: '/lasso-clipboard-$name',
              onSaveSnapshot: (_, _) async {},
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return tester.state<EditorState>(find.byType(Editor));
}

/// The editor gone and its photos let go (5 s after they left the screen).
Future<void> finish(WidgetTester tester, EditorState editor) async {
  editor.cancelAutosaveAndMarkSaved();
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 6));
}

Stroke line(
  EditorPage page,
  Offset from,
  Offset to, {
  double size = 9,
  int pageIndex = 0,
}) {
  final stroke = Stroke(
    color: const Color(0xFF1E5BD8),
    pressureEnabled: false,
    options: StrokeOptions(size: size, streamline: 0),
    pageIndex: pageIndex,
    page: page,
    toolId: ToolId.ballpointPen,
  )..addPoints([for (var i = 0; i <= 10; i++) Offset.lerp(from, to, i / 10)!]);
  stroke.options.isComplete = true;
  return stroke;
}

PngEditorImage photo(
  EditorCoreInfo note,
  Rect at, {
  ImageProvider? provider,
  int pageIndex = 0,
}) => PngEditorImage(
  id: note.nextImageId++,
  assetCache: note.assetCache,
  extension: '.png',
  imageProvider: provider ?? MemoryImage(photoBytes),
  pageIndex: pageIndex,
  pageSize: const Size(1000, 1400),
  onMoveImage: null,
  onDeleteImage: null,
  onMiscChange: null,
  newImage: false,
  dstRect: at,
);

TextBox box(String id, Rect at, String text) => TextBox(
  id: id,
  rect: at,
  quill: QuillStruct(
    controller: QuillController(
      document: Document()..insert(0, text),
      selection: const TextSelection.collapsed(offset: 0),
    ),
    focusNode: FocusNode(),
  ),
);

String textOf(TextBox box) => box.quill.controller.document.toPlainText();

/// [strokes], [images] and [boxes] on the first page, drawn.
Future<EditorPage> put(
  WidgetTester tester,
  EditorState editor, {
  List<Stroke> strokes = const [],
  List<EditorImage> images = const [],
  List<TextBox> boxes = const [],
}) async {
  final page = editor.coreInfo.pages.first;
  page.strokes.addAll(strokes);
  page.images.addAll(images);
  page.textBoxes.addAll(boxes);
  editor.rebuild(() {});
  await tester.pumpAndSettle();
  return page;
}

/// The lasso in hand holding [strokes], [images] and [boxes] of the first
/// page.
Future<void> pick(
  WidgetTester tester,
  EditorState editor, {
  List<Stroke> strokes = const [],
  List<EditorImage> images = const [],
  List<TextBox> boxes = const [],
}) async {
  editor.rebuild(() => editor.currentTool = Select.currentSelect);
  Select.currentSelect
    ..selectResult = SelectResult(
      pageIndex: 0,
      strokes: [...strokes],
      images: [...images],
      textBoxes: [...boxes],
      path: Path()..addRect(const Rect.fromLTRB(0, 0, 1000, 1400)),
    )
    ..doneSelecting = true;
  editor.rebuild(() {});
  await tester.pumpAndSettle();
}

bool run(WidgetTester tester, String id) => tester
    .widget<AppActionScope>(find.byType(AppActionScope))
    .notifier!
    .run(id, tester.element(find.byType(Editor)));

/// Runs [id] and lets what it waits for (no real work) end.
Future<void> runAndSettle(WidgetTester tester, String id) async {
  expect(run(tester, id), isTrue, reason: id);
  await tester.pumpAndSettle();
}

/// The middle of what the editor shows, on [page].
Offset viewCentre(WidgetTester tester, EditorPage page) => page.renderBox!
    .globalToLocal(tester.getRect(find.byType(CanvasGestureDetector)).center);

Uint8List bytesOf(EditorImage image) =>
    ((image as PngEditorImage).imageProvider as MemoryImage).bytes;

Matcher near(Offset expected, [double within = 1e-3]) => predicate<Offset>(
  (o) => (o - expected).distance < within,
  'within $within of $expected',
);
