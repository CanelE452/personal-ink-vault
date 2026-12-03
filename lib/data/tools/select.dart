import 'package:flutter/material.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/components/canvas/image/editor_image.dart';
import 'package:saber/data/editor/text_box.dart';
import 'package:saber/data/ink/ink_hit_test.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/_tool.dart';
import 'package:saber/data/tools/eraser_targets.dart';
import 'package:sbn/tool_id.dart';

class Select extends Tool {
  new _();

  static final _currentSelect = Select._();
  static Select get currentSelect => _currentSelect;

  /// The minimum ratio of points inside a stroke, image or text box
  /// for it to be selected.
  static const minPercentInside = 0.7;

  var selectResult = SelectResult(
    pageIndex: -1,
    strokes: const [],
    images: const [],
    path: Path(),
  );
  var doneSelecting = false;

  @override
  ToolId get toolId => .select;

  void unselect() {
    doneSelecting = false;
    selectResult.pageIndex = -1;
  }

  Color? getDominantStrokeColor() {
    if (!doneSelecting) return null;
    if (selectResult.strokes.isEmpty) return null;

    final colorDistribution = <Color, int>{};
    for (final stroke in selectResult.strokes) {
      colorDistribution.update(
        stroke.color,
        (value) => value + stroke.length,
        ifAbsent: () => stroke.length,
      );
    }
    assert(colorDistribution.isNotEmpty);

    return colorDistribution.entries.reduce((a, b) {
      return a.value > b.value ? a : b;
    }).key;
  }

  /// Where the drag started; the rectangle lasso spans from here.
  var _start = Offset.zero;

  void onDragStart(Offset position, int pageIndex) {
    doneSelecting = false;
    selectResult = SelectResult(
      pageIndex: pageIndex,
      strokes: [],
      images: [],
      textBoxes: [],
      path: Path(),
    );
    _start = position;
    selectResult.path.moveTo(position.dx, position.dy);
    onDragUpdate(position);
  }

  void onDragUpdate(Offset position) {
    if (stows.selectRectangle.value) {
      selectResult.path = Path()..addRect(Rect.fromPoints(_start, position));
    } else {
      selectResult.path.lineTo(position.dx, position.dy);
    }
  }

  /// Adds the [strokes], [images] and [textBoxes] that are inside the
  /// selection area to [selectResult]. The lasso window decides which kinds
  /// count: handwriting (pens and pencil), highlighter, shapes, images and
  /// text boxes each have their own switch. Images and text boxes are
  /// judged by their rectangles ([rectPercentInside]).
  void onDragEnd(
    List<Stroke> strokes,
    List<EditorImage> images,
    List<TextBox> textBoxes,
  ) {
    selectResult.path.close();
    doneSelecting = true;
    final ink = stows.selectInk.value;
    final highlighter = stows.selectHighlighter.value;
    final shapes = stows.selectShapes.value;

    for (int i = 0; i < strokes.length; i++) {
      final stroke = strokes[i];
      final picks = switch (StrokeKind.of(stroke)) {
        StrokeKind.highlighter => highlighter,
        StrokeKind.shape => shapes,
        StrokeKind.pen || StrokeKind.pencil => ink,
        // not the kind of any stroke
        StrokeKind.image || StrokeKind.textBox => false,
      };
      if (!picks) continue;
      final percentInside = fractionInside(
        selectResult.path,
        stroke.lowQualityPolygon,
      );
      if (percentInside > minPercentInside) {
        selectResult.strokes.add(stroke);
      }
    }

    if (stows.selectImages.value) {
      for (int i = 0; i < images.length; i++) {
        final image = images[i];
        final percentInside = rectPercentInside(
          selectResult.path,
          image.dstRect,
        );
        if (percentInside >= minPercentInside) {
          selectResult.images.add(image);
        }
      }
    }

    if (stows.selectTextBoxes.value) {
      for (final box in textBoxes) {
        if (rectPercentInside(selectResult.path, box.rect) >=
            minPercentInside) {
          selectResult.textBoxes.add(box);
        }
      }
    }
  }

  static double rectPercentInside(Path selection, Rect rect) {
    const int gridSize = 5;
    final gridCellWidth = rect.width / (gridSize - 1);
    final gridCellHeight = rect.height / (gridSize - 1);

    int pointsInside = 0;
    for (int x = 0; x < gridSize; x++) {
      for (int y = 0; y < gridSize; y++) {
        if (selection.contains(
          Offset(rect.left + gridCellWidth * x, rect.top + gridCellHeight * y),
        )) {
          pointsInside++;
        }
      }
    }

    // times 1.25 because the grid is not very accurate
    return pointsInside / (gridSize * gridSize) * 1.25;
  }
}

class SelectResult {
  int pageIndex;
  final List<Stroke> strokes;
  final List<EditorImage> images;
  final List<TextBox> textBoxes;
  Path path;

  /// Its resize handles show (lasso ⋯ 「크기 바꾸기」): the page draws
  /// only their frame, not the loop.
  var framed = false;

  /// A resize handle is being dragged: the page leaves these out, and
  /// the handles' layer draws them at the scale the handle has.
  var lifted = false;

  /// What the lasso holds is being moved: the page leaves out the loop,
  /// and the editor draws one dashed frame round them instead.
  var moving = false;

  /// The page draws the loop: not while the resize handles show
  /// ([framed]) nor while a move goes on ([moving]).
  bool get showsLoop => !framed && !moving;

  new({
    required this.pageIndex,
    required this.strokes,
    required this.images,
    this.textBoxes = const [],
    required this.path,
  });

  bool get isEmpty {
    return strokes.isEmpty && images.isEmpty && textBoxes.isEmpty;
  }

  SelectResult copyWith({
    int? pageIndex,
    List<Stroke>? strokes,
    List<EditorImage>? images,
    List<TextBox>? textBoxes,
    Path? path,
  }) {
    return SelectResult(
      pageIndex: pageIndex ?? this.pageIndex,
      strokes: strokes ?? this.strokes,
      images: images ?? this.images,
      textBoxes: textBoxes ?? this.textBoxes,
      path: path ?? this.path,
    );
  }
}
