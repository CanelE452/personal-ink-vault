/// One thing in a page's list, as the order rule of 맨 앞으로 · 맨 뒤로 sees
/// it: a highlighter keeps to the run of its [colour] and [alpha] (0 to
/// 255); anything else ([highlighter] false, colour and alpha unused) is
/// one run, whatever its pen. Pictures and text boxes are all
/// `highlighter: false`.
typedef StackItem = ({bool highlighter, int colour, int alpha});

/// 맨 앞으로: the old places of [items] in their new order, the [picked]
/// places moved to the end of their run (after the run's last thing), so a
/// highlighter stays under the ink. The picked keep their own order, and so
/// does the rest.
List<int> frontOrder(List<StackItem> items, Set<int> picked) =>
    _restack(items, picked, toFront: true);

/// 맨 뒤로: as [frontOrder], the [picked] places moved to the start of their
/// run (before the run's first thing), so ink sent back stays over the
/// highlighters.
List<int> backOrder(List<StackItem> items, Set<int> picked) =>
    _restack(items, picked, toFront: false);

/// The run [item] keeps to.
(bool, int, int) _runOf(StackItem item) =>
    item.highlighter ? (true, item.colour, item.alpha) : (false, 0, 0);

List<int> _restack(
  List<StackItem> items,
  Set<int> picked, {
  required bool toFront,
}) {
  // where each run's picked things go: after its last thing, or before
  // its first
  final edge = <(bool, int, int), int>{};
  final moving = <(bool, int, int), List<int>>{};
  for (final (i, item) in items.indexed) {
    final run = _runOf(item);
    if (toFront || !edge.containsKey(run)) edge[run] = i;
    if (picked.contains(i)) moving.putIfAbsent(run, () => []).add(i);
  }
  return [
    for (final (i, item) in items.indexed) ...[
      if (!toFront && edge[_runOf(item)] == i) ...?moving[_runOf(item)],
      if (!picked.contains(i)) i,
      if (toFront && edge[_runOf(item)] == i) ...?moving[_runOf(item)],
    ],
  ];
}
