import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart'
    show Document, QuillController;
import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:saber/components/canvas/_asset_cache.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/components/canvas/image/editor_image.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/editor/text_box.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/select.dart';
import 'package:sbn/has_size.dart';

void main() {
  group('Select tool', () {
    test('selects the right strokes', () async {
      final select = Select.currentSelect;
      final options = StrokeOptions(size: 9);

      // Drag gesture in a 10x10 square shape, on page 0
      select.onDragStart(Offset.zero, 0);
      select.onDragUpdate(const Offset(0, 10));
      select.onDragUpdate(const Offset(10, 10));
      select.onDragUpdate(const Offset(10, 0));

      expect(
        select.selectResult.pageIndex,
        0,
        reason: 'The page index should be 0',
      );

      const page = HasSize(Size(100, 100));

      final strokes = <Stroke>[
        // index 0 is inside
        Stroke(
          color: Stroke.defaultColor,
          pressureEnabled: Stroke.defaultPressureEnabled,
          options: options,
          pageIndex: 0,
          page: page,
          toolId: .fountainPen,
        )..addPoint(const Offset(5, 5)),
        // index > 0 is outside
        Stroke(
          color: Stroke.defaultColor,
          pressureEnabled: Stroke.defaultPressureEnabled,
          options: options,
          pageIndex: 0,
          page: page,
          toolId: .fountainPen,
        )..addPoint(const Offset(10, 10)),
        Stroke(
          color: Stroke.defaultColor,
          pressureEnabled: Stroke.defaultPressureEnabled,
          options: options,
          pageIndex: 0,
          page: page,
          toolId: .fountainPen,
        )..addPoint(const Offset(15, 15)),
      ];

      select.onDragEnd(strokes, const [], const []);

      expect(
        select.selectResult.strokes,
        hasLength(1),
        reason: 'Only one stroke should be selected',
      );
      expect(
        select.selectResult.strokes.first,
        strokes[0],
        reason: 'The first stroke should be selected',
      );
      expect(
        select.selectResult.images,
        isEmpty,
        reason: 'No images should be selected',
      );
    });

    test('selects the right images', () async {
      final select = Select.currentSelect;

      // Drag gesture in a 10x10 square shape, on page 0
      select.onDragStart(Offset.zero, 0);
      select.onDragUpdate(const Offset(0, 10));
      select.onDragUpdate(const Offset(10, 10));
      select.onDragUpdate(const Offset(10, 0));

      expect(
        select.selectResult.pageIndex,
        0,
        reason: 'The page index should be 0',
      );

      final List<EditorImage> images = [
        // index 0 is inside (100% in the selection)
        TestImage(dstRect: const .fromLTWH(0, 0, 10, 10)),
        // index 1 is inside (> 70% in the selection)
        TestImage(dstRect: const .fromLTWH(0, 0, 10 / 0.75, 10 / 0.75)),
        // index 2 is outside (< 70% in the selection)
        TestImage(dstRect: const .fromLTWH(0, 0, 10 / 0.6, 10 / 0.6)),
      ];

      select.onDragEnd(const [], images, const []);

      expect(
        select.selectResult.images,
        hasLength(2),
        reason: 'Two images should be selected',
      );
      expect(
        select.selectResult.images,
        contains(images[0]),
        reason: 'The first image should be selected',
      );
      expect(
        select.selectResult.images,
        contains(images[1]),
        reason: 'The second image should be selected',
      );
      expect(
        select.selectResult.strokes,
        isEmpty,
        reason: 'No strokes should be selected',
      );
    });

    group('getDominantStrokeColor', () {
      test('not done selecting', () {
        final select = Select.currentSelect;
        select.unselect();
        expect(select.getDominantStrokeColor(), isNull);
      });

      test('with no selected strokes', () {
        final select = Select.currentSelect;
        select.selectResult = SelectResult(
          pageIndex: 0,
          strokes: const [],
          images: const [],
          path: Path(),
        );
        expect(select.getDominantStrokeColor(), isNull);
      });

      test('with selected strokes', () {
        final select = Select.currentSelect;
        select.selectResult = SelectResult(
          pageIndex: 0,
          strokes: [
            _strokeWithColor(Colors.red),
            _strokeWithColor(Colors.blue),
            _strokeWithColor(Colors.blue),
            _strokeWithColor(Colors.blue),
            _strokeWithColor(Colors.red),
          ],
          images: const [],
          path: Path(),
        );
        select.doneSelecting = true;
        expect(select.getDominantStrokeColor(), Colors.blue);
      });
    });
  });

  // 「선택 대상」 글상자: a box is picked like a photo, by how much of its
  // rectangle the loop holds.
  group('Select tool and text boxes', () {
    setUpAll(() {
      TestWidgetsFlutterBinding.ensureInitialized();
      FlavorConfig.setup();
    });
    void reset() {
      stows.selectRectangle.value = false;
      stows.selectInk.value = stows.selectInk.defaultValue;
      stows.selectTextBoxes.value = stows.selectTextBoxes.defaultValue;
    }

    setUp(reset);
    tearDown(reset);

    /// A loop around (0, 0)-(100, 100) of page 0.
    Select loop() {
      final select = Select.currentSelect;
      select.onDragStart(Offset.zero, 0);
      select.onDragUpdate(const Offset(0, 100));
      select.onDragUpdate(const Offset(100, 100));
      select.onDragUpdate(const Offset(100, 0));
      return select;
    }

    TextBox box(String id, Rect rect, {String text = 'note'}) => TextBox(
      id: id,
      rect: rect,
      fixedHeight: true,
      quill: QuillStruct(
        controller: QuillController(
          document: text.isEmpty ? Document() : (Document()..insert(0, text)),
          selection: const TextSelection.collapsed(offset: 0),
        ),
        focusNode: FocusNode(),
      ),
    );

    test('a box mostly inside the loop is picked', () {
      final inside = box('inside', const .fromLTWH(10, 10, 60, 30));
      // more than 70% inside, like the photo the lasso picks
      final mostly = box(
        'mostly',
        const .fromLTWH(0, 0, 100 / 0.75, 100 / 0.75),
      );
      // a box with no text is picked like any other
      final blank = box('blank', const .fromLTWH(20, 50, 40, 20), text: '');
      // less than 70% inside
      final half = box('half', const .fromLTWH(0, 0, 100 / 0.6, 100 / 0.6));
      final away = box('away', const .fromLTWH(150, 150, 40, 20));
      expect(stows.selectTextBoxes.value, isTrue, reason: 'on at first');

      final select = loop()
        ..onDragEnd(const [], const [], [inside, mostly, blank, half, away]);

      expect(select.selectResult.textBoxes, [inside, mostly, blank]);
      expect(select.selectResult.strokes, isEmpty);
      expect(select.selectResult.images, isEmpty);
      expect(
        select.selectResult.isEmpty,
        isFalse,
        reason: 'a loop around boxes only is a selection',
      );
    });

    test('with 글상자 off no box is picked', () {
      stows.selectTextBoxes.value = false;
      final inside = box('inside', const .fromLTWH(10, 10, 60, 30));
      final stroke = Stroke(
        color: Stroke.defaultColor,
        pressureEnabled: Stroke.defaultPressureEnabled,
        options: StrokeOptions(size: 9),
        pageIndex: 0,
        page: const HasSize(Size(200, 200)),
        toolId: .fountainPen,
      )..addPoint(const Offset(50, 50));

      final select = loop()..onDragEnd([stroke], const [], [inside]);

      expect(select.selectResult.textBoxes, isEmpty);
      expect(select.selectResult.strokes, [stroke], reason: '손글씨 still on');
    });
  });
}

// ignore: missing_override_of_must_be_overridden
class TestImage extends PngEditorImage {
  static final _assetCache = AssetCache();

  new({required super.dstRect})
    : super(
        id: -1,
        extension: '.png',
        imageProvider: MemoryImage(Uint8List(0)),
        pageIndex: 0,
        pageSize: const Size(100, 100),
        onMoveImage: null,
        onDeleteImage: null,
        onMiscChange: null,
        assetCache: _assetCache,
      );

  @override
  Future<void> firstLoad() async {
    // do nothing
  }
}

Stroke _strokeWithColor(Color color) {
  return Stroke(
    color: color,
    pressureEnabled: false,
    options: StrokeOptions(),
    pageIndex: 0,
    page: const HasSize(Size.zero),
    toolId: .fountainPen,
  );
}
