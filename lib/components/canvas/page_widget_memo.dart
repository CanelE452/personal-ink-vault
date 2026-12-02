import 'package:flutter/widgets.dart';

/// The page widgets the canvas built last for the pages on screen. While
/// only the view moves (a pan), the canvas gives Flutter the same widget
/// again, so the page is not built again at each frame.
///
/// The canvas forgets them all ([clear]) when the editor builds it again
/// and when its size changes. They are also forgotten at another zoom (the
/// painter and the links read it) or another number of pages (each page
/// draws it), and a page's own once it leaves the screen ([forget]).
class PageWidgetMemo {
  final _built = <int, Widget>{};
  double? _scale;
  int? _pageCount;

  void clear() => _built.clear();

  void forget(int pageIndex) => _built.remove(pageIndex);

  /// The widget of page [pageIndex]: the one built last, at the same [scale]
  /// and [pageCount], else a new one from [build].
  Widget widgetFor(
    int pageIndex, {
    required double scale,
    required int pageCount,
    required Widget Function() build,
  }) {
    if (scale != _scale || pageCount != _pageCount) {
      _built.clear();
      _scale = scale;
      _pageCount = pageCount;
    }
    return _built[pageIndex] ??= build();
  }
}
