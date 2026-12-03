import 'package:flutter/foundation.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/components/canvas/image/editor_image.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/editor/text_box.dart';
import 'package:saber/data/tools/eraser_targets.dart';

/// One page's change of strokes, pictures and text boxes by their places:
/// what was taken out, at its place in the list before the change, and what
/// was put in, at its place in the list after it. Undoing it puts each thing
/// back between the neighbours it had. A text box taken out is not disposed:
/// undoing puts that very box back.
@immutable
class InkSwap {
  const new({
    this.removedStrokes = const [],
    this.addedStrokes = const [],
    this.removedImages = const [],
    this.addedImages = const [],
    this.removedTextBoxes = const [],
    this.addedTextBoxes = const [],
  });

  /// The change of strokes from [before] to [after]: the strokes only in
  /// [before], at their places there, were taken out, and the ones only in
  /// [after], at their places there, were put in (the same objects count as
  /// the same stroke). A piece the eraser made and cut again in the same
  /// drag is in neither.
  factory strokesBetween(List<Stroke> before, List<Stroke> after) {
    final (removed, added) = _between(before, after);
    return InkSwap(removedStrokes: removed, addedStrokes: added);
  }

  /// [page]'s change of strokes, pictures and text boxes since [before]
  /// was copied from it ([pageInkOf]), each list as [strokesBetween].
  factory since(PageInk before, EditorPage page) {
    final strokes = _between(before.strokes, page.strokes);
    final images = _between(before.images, page.images);
    final boxes = _between(before.textBoxes, page.textBoxes);
    return InkSwap(
      removedStrokes: strokes.$1,
      addedStrokes: strokes.$2,
      removedImages: images.$1,
      addedImages: images.$2,
      removedTextBoxes: boxes.$1,
      addedTextBoxes: boxes.$2,
    );
  }

  final List<(int, Stroke)> removedStrokes;
  final List<(int, Stroke)> addedStrokes;
  final List<(int, EditorImage)> removedImages;
  final List<(int, EditorImage)> addedImages;
  final List<(int, TextBox)> removedTextBoxes;
  final List<(int, TextBox)> addedTextBoxes;

  /// The same change the other way round: undoing it redoes this one.
  InkSwap get reversed => InkSwap(
    removedStrokes: addedStrokes,
    addedStrokes: removedStrokes,
    removedImages: addedImages,
    addedImages: removedImages,
    removedTextBoxes: addedTextBoxes,
    addedTextBoxes: removedTextBoxes,
  );

  bool get isEmpty =>
      removedStrokes.isEmpty &&
      addedStrokes.isEmpty &&
      removedImages.isEmpty &&
      addedImages.isEmpty &&
      removedTextBoxes.isEmpty &&
      addedTextBoxes.isEmpty;

  /// Takes what was put in off [page] (the same objects) and puts back what
  /// was taken out, lowest place first, each at its place.
  void undoOn(EditorPage page) {
    _undoIn(page.strokes, removed: removedStrokes, added: addedStrokes);
    _undoIn(page.images, removed: removedImages, added: addedImages);
    _undoIn(page.textBoxes, removed: removedTextBoxes, added: addedTextBoxes);
  }
}

/// Takes [page]'s strokes, pictures and text boxes off; the change, by
/// places. The page text stays, as clearing a page has always left it.
PageSwap emptyPage(EditorPage page) {
  final swap = InkSwap(
    removedStrokes: [...page.strokes.indexed],
    removedImages: [...page.images.indexed],
    removedTextBoxes: [...page.textBoxes.indexed],
  );
  page.strokes.clear();
  page.images.clear();
  page.textBoxes.clear();
  return (page: page, swap: swap);
}

/// How many of each kind [page] holds (the eraser's 「지울 대상」 rows): its
/// strokes by [StrokeKind.of], its pictures and its text boxes with text (a
/// blank box is not saved: it is nothing on the page).
Map<StrokeKind, int> inkCountsOf(EditorPage page) {
  final counts = {for (final kind in StrokeKind.values) kind: 0};
  for (final stroke in page.strokes) {
    counts.update(StrokeKind.of(stroke), (n) => n + 1);
  }
  counts[StrokeKind.image] = page.images.length;
  counts[StrokeKind.textBox] = page.textBoxes
      .where((box) => !box.isBlank)
      .length;
  return counts;
}

/// Takes [page]'s things of [kinds] off, as [inkCountsOf] counts them (a
/// blank box stays); the change, by places.
PageSwap takeKinds(EditorPage page, Set<StrokeKind> kinds) {
  final before = pageInkOf(page);
  page.strokes.removeWhere((stroke) => kinds.contains(StrokeKind.of(stroke)));
  if (kinds.contains(StrokeKind.image)) page.images.clear();
  if (kinds.contains(StrokeKind.textBox)) {
    page.textBoxes.removeWhere((box) => !box.isBlank);
  }
  return (page: page, swap: InkSwap.since(before, page));
}

/// What is only in [before], at its places there, and what is only in
/// [after], at its places there (the same objects count as the same).
(List<(int, T)>, List<(int, T)>) _between<T extends Object>(
  List<T> before,
  List<T> after,
) {
  final inBefore = Set<T>.identity()..addAll(before);
  final inAfter = Set<T>.identity()..addAll(after);
  return (
    [
      for (final (i, item) in before.indexed)
        if (!inAfter.contains(item)) (i, item),
    ],
    [
      for (final (i, item) in after.indexed)
        if (!inBefore.contains(item)) (i, item),
    ],
  );
}

void _undoIn<T extends Object>(
  List<T> list, {
  required List<(int, T)> removed,
  required List<(int, T)> added,
}) {
  for (final (_, item) in added) {
    final at = list.indexWhere((other) => identical(other, item));
    if (at != -1) list.removeAt(at);
  }
  final back = [...removed]..sort((a, b) => a.$1.compareTo(b.$1));
  for (final (at, item) in back) {
    list.insert(at.clamp(0, list.length), item);
  }
}

/// A page and the change of its strokes and pictures.
typedef PageSwap = ({EditorPage page, InkSwap swap});

/// Copies of a page's strokes, pictures and text boxes lists, to tell later
/// what changed ([InkSwap.since]).
typedef PageInk = ({
  List<Stroke> strokes,
  List<EditorImage> images,
  List<TextBox> textBoxes,
});

/// Copies of [page]'s lists as they are now.
PageInk pageInkOf(EditorPage page) => (
  strokes: List.of(page.strokes),
  images: List.of(page.images),
  textBoxes: List.of(page.textBoxes),
);

/// Each page's change the other way round (what redo undoes).
List<PageSwap> reversedSwaps(List<PageSwap> swaps) => [
  for (final (:page, :swap) in swaps) (page: page, swap: swap.reversed),
];
