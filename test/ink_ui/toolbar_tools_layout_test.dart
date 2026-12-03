import 'package:flutter_test/flutter_test.dart';
import 'package:saber/components/ink_ui/editor_toolbar/toolbar_tools_layout.dart';
import 'package:saber/components/kit/kit_icons.g.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/tools/_tool.dart';
import 'package:saber/data/tools/eraser.dart';
import 'package:saber/data/tools/highlighter.dart';
import 'package:saber/data/tools/laser_pointer.dart';
import 'package:saber/data/tools/pen.dart';
import 'package:saber/data/tools/pencil.dart';
import 'package:saber/data/tools/select.dart';
import 'package:saber/data/tools/shape_pen.dart';

/// The editor toolbar's tools (9th draft c, Task 15b without 「모양」): lasso,
/// pen, eraser, text, picture on the bar, the laser pen in the ⌄ window; 1
/// to 6 on the bar.
void main() {
  const defaults = ['lasso', 'pen', 'eraser', 'text', 'image', '!laser'];

  test('the default layout and order', () {
    final layout = ToolbarToolsLayout.decode(const []);
    expect(layout.encode(), defaults);
    expect(layout.shownIds, ['lasso', 'pen', 'eraser', 'text', 'image']);
    expect(layout.hiddenIds, ['laser']);
  });

  test('a saved order is kept and missing tools follow in default order', () {
    final layout = ToolbarToolsLayout.decode(const ['pen', '!lasso', 'laser']);
    expect(layout.encode(), [
      'pen',
      '!lasso',
      'laser',
      'eraser',
      'text',
      'image',
    ]);
    // a missing tool joins the bar while it has room
    expect(
      ToolbarToolsLayout.decode(const [
        'laser',
        'pen',
        'lasso',
        'eraser',
        'text',
      ]).encode(),
      ['laser', 'pen', 'lasso', 'eraser', 'text', 'image'],
    );
  });

  test('corrupt stored layout falls back to defaults', () {
    final fallback = ToolbarToolsLayout.decode(const []).encode();
    expect(
      ToolbarToolsLayout.decode(const ['', '!', 'zzz', 'pen', 'pen']).encode(),
      fallback,
    );
    for (final broken in const [
      [''],
      ['!'],
      ['zzz'],
      ['pen', 'pen'],
      ['emoji'],
      // nothing on the bar
      ['!lasso', '!pen', '!eraser', '!text', '!image', '!laser'],
    ]) {
      expect(
        ToolbarToolsLayout.decode(broken).encode(),
        fallback,
        reason: '$broken',
      );
    }
  });

  test('a saved layout with shapes drops it and keeps the rest', () {
    const kept = ['laser', '!lasso', 'pen', 'eraser', '!text', 'image'];
    expect(
      ToolbarToolsLayout.decode(const [
        'laser',
        '!lasso',
        'pen',
        'shapes',
        'eraser',
        '!text',
        'image',
      ]).encode(),
      kept,
    );
    expect(
      ToolbarToolsLayout.decode(const [
        'laser',
        '!lasso',
        'pen',
        '!shapes',
        'eraser',
        '!text',
        'image',
      ]).encode(),
      kept,
    );
    // with only 「모양」 on the bar, nothing is left on it: the default
    expect(
      ToolbarToolsLayout.decode(const [
        'shapes',
        '!lasso',
        '!pen',
        '!eraser',
        '!text',
        '!image',
        '!laser',
      ]).encode(),
      defaults,
    );
  });

  test('229 layout migrates with hidden flags', () {
    expect(
      ToolbarToolsLayout.migrate(const ['!pen', 'select', 'photo', 'laser'])
          .encode(),
      ['!pen', 'lasso', 'image', 'laser', 'eraser', 'text'],
    );
    // 229's own default: the pencil and highlighter buttons and the 228
    // page actions are gone from the new bar
    expect(
      ToolbarToolsLayout.migrate(const [
        'pen',
        '!pencil',
        'highlighter',
        'eraser',
        'select',
        'photo',
        'text',
        '!laser',
        'insertPage',
      ]).encode(),
      ['pen', 'eraser', 'lasso', 'image', 'text', '!laser'],
    );
    expect(ToolbarToolsLayout.migrate(const []).encode(), defaults);
  });

  test('the 229 layout with shapes drops it', () {
    final layout = ToolbarToolsLayout.migrate(const [
      'shapes',
      '!pen',
      'select',
    ]);
    expect(layout.ids, isNot(contains('shapes')));
    expect(layout.encode(), [
      '!pen',
      'lasso',
      'eraser',
      'text',
      'image',
      '!laser',
    ]);
  });

  // Final review B-7 (Review Focus): broken 229 entries.
  test('a broken 229 entry is skipped, the rest of its layout kept', () {
    expect(ToolbarToolsLayout.migrate(const ['', '!']).encode(), defaults);
    expect(
      ToolbarToolsLayout.read(stored: const [], stored229: const ['', '!'])
          .encode(),
      defaults,
    );
    expect(
      ToolbarToolsLayout.migrate(const ['', '!pen', '!', 'select']).encode(),
      ['!pen', 'lasso', 'eraser', 'text', 'image', '!laser'],
    );
  });

  test('the saved layout wins over the 229 one once the bar is customized', () {
    expect(
      ToolbarToolsLayout.read(
        stored: const [],
        stored229: const ['!select'],
      ).encode(),
      ['!lasso', 'pen', 'eraser', 'text', 'image', '!laser'],
    );
    expect(
      ToolbarToolsLayout.read(
        stored: const ['laser', '!pen'],
        stored229: const ['!select'],
      ).shownIds,
      ['laser', 'lasso', 'eraser', 'text', 'image'],
    );
  });

  test('reset writes a full layout so the 229 one is not migrated again', () {
    final reset = ToolbarToolsLayout.decode(const []).encode();
    expect(reset, isNotEmpty);
    expect(
      ToolbarToolsLayout.read(stored: reset, stored229: const ['!pen']).encode(),
      defaults,
    );
  });

  test('1 to 6 tools on the bar', () {
    // six tools: the laser pen fills the bar (the 6 limit waits for the
    // emoji tool)
    final five = ToolbarToolsLayout.decode(const []);
    final (filled, six) = five.withShown('laser', true);
    expect(filled, ToolbarToolSwitch.done);
    expect(six.shownIds, ['lasso', 'pen', 'eraser', 'text', 'image', 'laser']);

    var layout = five;
    for (final id in ['lasso', 'pen', 'eraser', 'text']) {
      final (result, next) = layout.withShown(id, false);
      expect(result, ToolbarToolSwitch.done);
      layout = next;
    }
    expect(layout.shownIds, ['image']);
    final (tooFew, kept) = layout.withShown('image', false);
    expect(tooFew, ToolbarToolSwitch.tooFew);
    expect(kept.shownIds, ['image']);

    final (done, four) = five.withShown('pen', false);
    expect(done, ToolbarToolSwitch.done);
    final (on, back) = four.withShown('laser', true);
    expect(on, ToolbarToolSwitch.done);
    expect(back.shownIds, ['lasso', 'eraser', 'text', 'image', 'laser']);
  });

  test('moving a tool keeps where each one is', () {
    final layout = ToolbarToolsLayout.decode(const []).moved(5, 0);
    expect(layout.encode(), [
      '!laser',
      'lasso',
      'pen',
      'eraser',
      'text',
      'image',
    ]);
  });

  test('the toolbar has no shapes tool', () {
    expect([
      for (final tool in toolbarTools) tool.id,
    ], isNot(contains('shapes')));
  });

  test("the tool in hand shows its toolbar button's icon", () {
    FlavorConfig.setup();
    // the pen button holds every pen; the lasso shows its kind
    for (final (tool, icon) in <(Tool, KitIconName)>[
      (Pen.fountainPen(), KitIconName.pen),
      (Highlighter.currentHighlighter, KitIconName.pen),
      (Pencil.currentPencil, KitIconName.pen),
      (Eraser(), KitIconName.eraser),
      (Select.currentSelect, KitIconName.lassoFree),
      (ShapePen(), KitIconName.shapes),
      (Tool.textEditing, KitIconName.text),
      (LaserPointer.currentLaserPointer, KitIconName.laser),
    ]) {
      expect(kitIconForTool(tool, lassoRect: false), icon, reason: '$tool');
    }
    expect(
      kitIconForTool(Select.currentSelect, lassoRect: true),
      KitIconName.lassoRect,
    );
    expect(kitIconForTool(Pen.fountainPen(), lassoRect: true), KitIconName.pen);
    expect(
      toolbarToolIcon(toolbarToolOf('lasso'), lassoRect: true),
      KitIconName.lassoRect,
    );
  });
}
