import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/data/editor/ink_swap.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/ink/stack_rule.dart';
import 'package:saber/data/ink/stroke_style.dart';
import 'package:saber/data/tools/select.dart';

/// 맨 앞으로: puts what [picked] holds of [page] over the rest of its kind
/// (strokes, pictures, text boxes), by [frontOrder]; a highlighter only
/// over the highlighters of its colour and opacity. The page's lists change
/// here, the same objects in a new order, so [picked] still holds them. The
/// change, for one undo step; empty when nothing moved.
InkSwap bringToFront(EditorPage page, SelectResult picked) =>
    _restack(page, picked, frontOrder);

/// 맨 뒤로: as [bringToFront], under the rest, by [backOrder].
InkSwap sendToBack(EditorPage page, SelectResult picked) =>
    _restack(page, picked, backOrder);

typedef _Order = List<int> Function(List<StackItem> items, Set<int> picked);

const StackItem _plain = (highlighter: false, colour: 0, alpha: 0);

StackItem _itemOf(Stroke stroke) => (
  highlighter: stroke.toolId == .highlighter,
  colour: stroke.color.toARGB32(),
  alpha: stroke.style.alpha ?? defaultAlphaOf(stroke.toolId),
);

InkSwap _restack(EditorPage page, SelectResult picked, _Order order) {
  final strokes = _reorder(page.strokes, picked.strokes, order, _itemOf);
  final images = _reorder(page.images, picked.images, order, (_) => _plain);
  final boxes = _reorder(
    page.textBoxes,
    picked.textBoxes,
    order,
    (_) => _plain,
  );
  return InkSwap(
    removedStrokes: strokes.$1,
    addedStrokes: strokes.$2,
    removedImages: images.$1,
    addedImages: images.$2,
    removedTextBoxes: boxes.$1,
    addedTextBoxes: boxes.$2,
  );
}

/// Puts [list] in [order], the things of [picked] moved; the picked things
/// taken out at their old places and put in at their new ones (the rest
/// keep their order, so undoing puts each back), or nothing when the order
/// stays.
(List<(int, T)>, List<(int, T)>) _reorder<T extends Object>(
  List<T> list,
  List<T> picked,
  _Order order,
  StackItem Function(T) itemOf,
) {
  final chosen = Set<T>.identity()..addAll(picked);
  final places = {
    for (final (i, thing) in list.indexed)
      if (chosen.contains(thing)) i,
  };
  final newOrder = order([for (final thing in list) itemOf(thing)], places);
  if (newOrder.indexed.every((place) => place.$1 == place.$2)) {
    return (const [], const []);
  }
  final before = List.of(list);
  list
    ..clear()
    ..addAll([for (final i in newOrder) before[i]]);
  return (
    [for (final i in places) (i, before[i])],
    [
      for (final (at, i) in newOrder.indexed)
        if (places.contains(i)) (at, before[i]),
    ],
  );
}
