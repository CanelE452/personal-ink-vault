import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart'
    show Document, QuillController;
import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:saber/components/canvas/_asset_cache.dart';
import 'package:saber/components/canvas/_rectangle_stroke.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/components/canvas/image/editor_image.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/editor/text_box.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/tools/select.dart';
import 'package:saber/pages/editor/editor_clipboard.dart';
import 'package:saber/pages/editor/editor_ink_input.dart' show selectionArea;
import 'package:sbn/tool_id.dart';

/// A 1 x 1 transparent PNG.
final _photoBytes = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, //
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, //
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00, //
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00, //
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49, //
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82, //
]);

/// The lasso's fragment (stage 2 Task 23): the save format's JSON and the
/// pictures' bytes, put back at the same size wherever it goes.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  FlavorConfig.setup();

  TextBox box(String id, Rect at, String text, {bool fixedHeight = false}) =>
      TextBox(
        id: id,
        rect: at,
        fixedHeight: fixedHeight,
        quill: QuillStruct(
          controller: QuillController(
            document: Document()..insert(0, text),
            selection: const TextSelection.collapsed(offset: 0),
          ),
          focusNode: FocusNode(),
        ),
      );

  test(
    'a fragment round-trips strokes, photos and boxes at the same size',
    () async {
      final a = EditorPage();
      final pen =
          Stroke(
            color: const Color(0xFF1E5BD8),
            pressureEnabled: false,
            options: StrokeOptions(size: 7, streamline: 0),
            pageIndex: 0,
            page: a,
            toolId: ToolId.ballpointPen,
          )..addPoints([
            for (var i = 0; i <= 10; i++)
              Offset.lerp(
                const Offset(120, 200),
                const Offset(420, 260),
                i / 10,
              )!,
          ]);
      pen.options.isComplete = true;
      final square = RectangleStroke(
        color: Colors.black,
        pressureEnabled: false,
        options: StrokeOptions(size: 3),
        pageIndex: 0,
        page: a,
        toolId: .shapePen,
        rect: const Rect.fromLTWH(150, 300, 120, 80),
      );
      final photo = PngEditorImage(
        id: 4,
        assetCache: AssetCache(),
        extension: '.png',
        imageProvider: MemoryImage(_photoBytes),
        pageIndex: 0,
        pageSize: a.size,
        onMoveImage: null,
        onDeleteImage: null,
        onMiscChange: null,
        newImage: false,
        dstRect: const Rect.fromLTWH(300, 320, 160, 90),
      );
      // growing with its text: drawn 64 high, no height in its JSON
      final growing = box(
        'grows',
        const Rect.fromLTWH(140, 430, 240, 64),
        'hi',
      );
      final fixed = box(
        'fixed',
        const Rect.fromLTWH(320, 440, 200, 120),
        'there',
        fixedHeight: true,
      );
      a.strokes.addAll([pen, square]);
      a.images.add(photo);
      a.textBoxes.addAll([growing, fixed]);
      final picked = SelectResult(
        pageIndex: 0,
        strokes: [pen, square],
        images: [photo],
        textBoxes: [growing, fixed],
        path: Path()..addRect(const Rect.fromLTRB(100, 150, 600, 600)),
      );
      final source = selectionArea(picked)!;

      final fragment = await fragmentOf(picked);
      // the rectangle as drawn, the growing box's 64 counted
      expect(fragment.bounds, source);
      expect(fragment.bounds.bottom, 560);
      expect(fragment.imageBytes.single, _photoBytes);

      final b = EditorPage();
      var ids = 10;
      const centre = Offset(500, 900);
      final placed = placeFragment(
        fragment,
        b,
        centre,
        pageIndex: 2,
        sbnPath: '/b',
        assets: AssetCache(),
        nextImageId: () => ids++,
      );
      final shift = centre - source.center;

      expect(b.strokes, placed.strokes);
      expect(b.images, placed.images);
      expect(b.textBoxes, placed.textBoxes);
      expect(placed.pageIndex, 2);
      expect(placed.path.getBounds(), _closeRect(source.shift(shift)));

      final (penCopy, squareCopy) = (placed.strokes[0], placed.strokes[1]);
      expect(penCopy.pageIndex, 2);
      expect(penCopy.options.size, 7);
      expect(penCopy.color, pen.color);
      expect(penCopy.toolId, ToolId.ballpointPen);
      final penBounds = penCopy.lowQualityPath.getBounds();
      final penSource = pen.lowQualityPath.getBounds();
      expect(penBounds.size.width, closeTo(penSource.width, 1e-3));
      expect(penBounds.size.height, closeTo(penSource.height, 1e-3));
      expect(penBounds.topLeft - penSource.topLeft, _near(shift));
      expect(squareCopy, isA<RectangleStroke>());
      expect((squareCopy as RectangleStroke).rect, square.rect.shift(shift));

      final photoCopy = placed.images.single as PngEditorImage;
      expect(photoCopy.pageIndex, 2);
      expect(photoCopy.dstRect, photo.dstRect.shift(shift));
      expect(photoCopy.pageSize, b.size);
      expect((photoCopy.imageProvider as MemoryImage).bytes, _photoBytes);

      final (growingCopy, fixedCopy) = (
        placed.textBoxes[0],
        placed.textBoxes[1],
      );
      expect(growingCopy.rect.topLeft, growing.rect.topLeft + shift);
      expect(growingCopy.rect.width, 240);
      expect(growingCopy.fixedHeight, isFalse);
      expect(growingCopy.quill.controller.document.toPlainText(), 'hi\n');
      expect(fixedCopy.rect, fixed.rect.shift(shift));
      expect(fixedCopy.fixedHeight, isTrue);
      expect(fixedCopy.quill.controller.document.toPlainText(), 'there\n');

      // the original stays where it was, on its page
      expect(a.strokes, [pen, square]);
      expect(pen.pageIndex, 0);
      expect(photo.dstRect, const Rect.fromLTWH(300, 320, 160, 90));
      expect(growing.rect, const Rect.fromLTWH(140, 430, 240, 64));
    },
  );
}

/// Within 0.001 on each side (a path keeps 32-bit floats).
Matcher _closeRect(Rect expected) => predicate<Rect>(
  (r) => [
    r.left - expected.left,
    r.top - expected.top,
    r.right - expected.right,
    r.bottom - expected.bottom,
  ].every((d) => d.abs() < 1e-3),
  'within 0.001 of $expected',
);

Matcher _near(Offset expected) => predicate<Offset>(
  (o) => (o - expected).distance < 1e-3,
  'within 0.001 of $expected',
);
