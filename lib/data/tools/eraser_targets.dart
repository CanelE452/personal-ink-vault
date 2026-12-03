import 'package:saber/components/canvas/_circle_stroke.dart';
import 'package:saber/components/canvas/_rectangle_stroke.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/settings/app_settings.dart';
import 'package:sbn/tool_id.dart';

/// What a thing on the page is, for the eraser's 「지울 대상」 and the
/// lasso's 「선택 대상」: the four kinds of stroke, then a picture and a text
/// box. Read from what the file already keeps, so the save format stays as
/// it is. Kept by name: a new kind goes at the end.
enum StrokeKind {
  /// The fountain pen and the ballpoint pen (펜(가는 촉), 가는 펜).
  pen,
  pencil,
  highlighter,

  /// The shape pen's strokes: the ones it left as drawn or made straight, and
  /// the circles and rectangles it turned them into.
  shape,

  /// A picture on the page (사진), not a stroke.
  image,

  /// A text box (글상자), not a stroke.
  textBox;

  /// Whether this is a kind of stroke ([pen], [pencil], [highlighter],
  /// [shape]); the others are things on the page.
  bool get isStroke => switch (this) {
    pen || pencil || highlighter || shape => true,
    image || textBox => false,
  };

  /// The four kinds of stroke, in order.
  static List<StrokeKind> get strokes => [
    for (final kind in values)
      if (kind.isStroke) kind,
  ];

  /// [stroke]'s kind. A circle or a rectangle is a shape whatever tool it
  /// names (they are kept without one and read back as the shape pen's);
  /// a tool with no kind of its own (none draws on a page now) counts as a
  /// pen, so with every kind on everything is erased, as before.
  static StrokeKind of(Stroke stroke) {
    if (stroke is CircleStroke || stroke is RectangleStroke) return shape;
    return switch (stroke.toolId) {
      ToolId.highlighter => highlighter,
      ToolId.pencil => pencil,
      ToolId.shapePen => shape,
      _ => pen,
    };
  }
}

/// What the eraser rubs out (「지울 대상」): any of the kinds, at least one.
/// The stroke kinds are kept by name in `stows.eraserTargets`, 사진 and 글상자
/// in `stows.eraserObjectTargets` (empty at first: both off). Until the
/// stroke list is first set, the old 「형광펜만 지우기」
/// (`stows.eraseHighlighterOnly`) decides: on, the highlighter alone, off,
/// the four stroke kinds. A stroke list that cannot be read gives the four
/// stroke kinds; a name in the other list nobody knows is skipped. The
/// eraser's advanced settings change it through here, so the last kind on
/// cannot be turned off.
abstract final class EraserTargets {
  /// The kinds the eraser rubs out now.
  static Set<StrokeKind> get value {
    final objects = _objects();
    return {..._strokes(objectsOn: objects.isNotEmpty), ...objects};
  }

  /// The stroke kinds on. The stroke list is empty either before it is first
  /// set or, once a thing is on ([objectsOn]), with every stroke kind off:
  /// [set] writes both lists, so the first change keeps the stroke kinds the
  /// fallback had on.
  static Set<StrokeKind> _strokes({required bool objectsOn}) {
    final stored = stows.eraserTargets.value;
    if (stored.isEmpty) {
      if (objectsOn) return {};
      return stows.eraseHighlighterOnly.value
          ? {StrokeKind.highlighter}
          : StrokeKind.strokes.toSet();
    }
    final byName = {for (final kind in StrokeKind.strokes) kind.name: kind};
    final kinds = <StrokeKind>{};
    for (final name in stored) {
      final kind = byName[name];
      if (kind == null) return StrokeKind.strokes.toSet();
      kinds.add(kind);
    }
    return kinds;
  }

  /// The things on (사진, 글상자); names nobody knows are skipped.
  static Set<StrokeKind> _objects() {
    final stored = stows.eraserObjectTargets.value;
    return {
      for (final kind in StrokeKind.values)
        if (!kind.isStroke && stored.contains(kind.name)) kind,
    };
  }

  /// Whether the eraser rubs out [stroke].
  static bool erases(Stroke stroke) => value.contains(StrokeKind.of(stroke));

  /// Whether [kind] is the only one on, so it cannot be turned off now. The
  /// settings table decides (its 「하나는 켜 두기」 rule over both lists).
  static bool isLocked(StrokeKind kind) =>
      settingsRegistry.keepOneReason(
        stows.eraserTargets.key,
        item: kind.name,
      ) !=
      null;

  /// Sets [kind] to [on], unless that would turn the last one off: then
  /// nothing changes and this returns false.
  static bool set(StrokeKind kind, bool on) {
    if (!on && isLocked(kind)) return false;
    final kinds = value..remove(kind);
    if (on) kinds.add(kind);
    // the strokes first: an empty stroke list reads as none only while a
    // thing is on, so each list as it is written reads as meant
    stows.eraserTargets.value = [
      for (final k in StrokeKind.strokes)
        if (kinds.contains(k)) k.name,
    ];
    stows.eraserObjectTargets.value = [
      for (final k in StrokeKind.values)
        if (!k.isStroke && kinds.contains(k)) k.name,
    ];
    return true;
  }
}
