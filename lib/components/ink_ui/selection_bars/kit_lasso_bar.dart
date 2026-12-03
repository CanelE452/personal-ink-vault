import 'package:flutter/material.dart';

import 'package:saber/components/ink_ui/pen_panel/kit_pen_color_row.dart';
import 'package:saber/components/ink_ui/pen_panel/pen_panel_common.dart';
import 'package:saber/components/ink_ui/selection_bars/selection_bar_anchor.dart';
import 'package:saber/components/ink_ui/selection_bars/selection_bar_parts.dart';
import 'package:saber/components/kit/kit_icon.dart';
import 'package:saber/components/kit/kit_selection_bar.dart';
import 'package:saber/components/kit/kit_tokens.dart';
import 'package:saber/data/actions/app_action_ids.dart';
import 'package:saber/data/actions/app_action_registry.dart';

/// The lasso's bar (preview-v9c 1-2, line 906) under the lassoed area at
/// [selectionRect] (in this widget's coordinates; it fills the area it is
/// given). It draws only what the lasso can do now: the colour chip |
/// duplicate · delete | ⋯ (자르기 · 맨 앞으로 · 맨 뒤로 on top, then copy ·
/// duplicate · paste, resize, 화면 캡처 · 글자로 바꾸기, link, delete). The AI
/// slot, the bar's cut and the menu's other rows wait.
///
/// Cut, copy, paste, duplicate, resize, 화면 캡처, 글자로 바꾸기, delete,
/// link, 맨 앞으로 and 맨 뒤로 run the actions `cutSelection`,
/// `copySelection`, `paste`, `duplicateSelection`, `resizeSelection`,
/// `captureSelection`, `selectionToText`, `deleteSelection`, `linkSelection`,
/// `bringToFront` and `sendToBack` of the [AppActionScope] above; a button or
/// row whose action is not published is not drawn. Opening the menu reads no
/// clipboard: the paste row is always there. The colour is a value, which an
/// action does not take, so
/// [recolorSelection] stays a callback.
class KitLassoBar extends StatefulWidget {
  const new({
    super.key,
    required this.recolorSelection,
    required this.selectionRect,
    this.selectionColor,
  });

  /// Gives the lassoed strokes the colour chosen at the chip.
  final ValueChanged<Color> recolorSelection;
  final Rect selectionRect;

  /// The lassoed strokes' colour for the chip; null when the lasso holds
  /// no strokes (pictures only), which dims the chip.
  final Color? selectionColor;

  @override
  State<KitLassoBar> createState() => _KitLassoBarState();
}

class _KitLassoBarState extends State<KitLassoBar> {
  final _colourAnchor = GlobalKey();
  final _moreAnchor = GlobalKey();
  String? _open;

  Future<void> _openWindow(String name, Future<void> Function() open) async {
    setState(() => _open = name);
    await open();
    if (mounted) setState(() => _open = null);
  }

  Future<void> _openColours() => _openWindow(
    'colour',
    () => showSelectionColours(
      context: context,
      anchor: _colourAnchor,
      row: (window) => KitPenColorRow(
        key: const ValueKey('lasso-bar-colours'),
        selected: widget.selectionColor,
        onSelected: (colour) {
          Navigator.of(window).pop();
          widget.recolorSelection(colour);
        },
      ),
    ),
  );

  Future<void> _openMore() {
    final actions = AppActionScope.read(context);
    bool has(String id) => actions?.has(id) ?? false;
    // dimmed (no press) while the action is off: a locked note, no strokes
    // for 글자로 바꾸기, a device without its engine
    VoidCallback? tap(String id) => actions?.lookup(id)?.enabled ?? false
        ? () => actions?.run(id, context)
        : null;
    return _openWindow(
      'more',
      () => showSelectionMenu(
        context: context,
        anchor: _moreAnchor,
        width: KitTokens.objMenuLassoWidth,
        // the preview's top row, a third of the width each
        top: [
          if (has(AppActionIds.cutSelection))
            SelectionMenuRow(
              key: const ValueKey('lasso-menu-cut'),
              label: '자르기',
              icon: KitIconName.scissors,
              onTap: tap(AppActionIds.cutSelection),
            ),
          if (has(AppActionIds.bringToFront))
            SelectionMenuRow(
              key: const ValueKey('lasso-menu-front'),
              label: '맨 앞으로',
              icon: KitIconName.layerUp,
              onTap: tap(AppActionIds.bringToFront),
            ),
          if (has(AppActionIds.sendToBack))
            SelectionMenuRow(
              key: const ValueKey('lasso-menu-back'),
              label: '맨 뒤로',
              icon: KitIconName.layerDown,
              onTap: tap(AppActionIds.sendToBack),
            ),
        ],
        groups: [
          if (has(AppActionIds.copySelection) ||
              has(AppActionIds.duplicateSelection) ||
              has(AppActionIds.paste))
            [
              if (has(AppActionIds.copySelection))
                SelectionMenuRow(
                  key: const ValueKey('lasso-menu-copy'),
                  label: '복사하기',
                  icon: KitIconName.copy2,
                  onTap: tap(AppActionIds.copySelection),
                ),
              if (has(AppActionIds.duplicateSelection))
                SelectionMenuRow(
                  key: const ValueKey('lasso-menu-duplicate'),
                  label: '복제',
                  icon: KitIconName.dup,
                  onTap: tap(AppActionIds.duplicateSelection),
                ),
              if (has(AppActionIds.paste))
                SelectionMenuRow(
                  key: const ValueKey('lasso-menu-paste'),
                  label: '붙여넣기',
                  icon: KitIconName.paste,
                  onTap: tap(AppActionIds.paste),
                ),
            ],
          if (has(AppActionIds.resizeSelection))
            [
              SelectionMenuRow(
                key: const ValueKey('lasso-menu-resize'),
                label: '크기 바꾸기',
                icon: KitIconName.resize,
                onTap: tap(AppActionIds.resizeSelection),
              ),
            ],
          // the preview's group after 크기 바꾸기 (line 892); its AI rows wait
          if (has(AppActionIds.captureSelection) ||
              has(AppActionIds.selectionToText))
            [
              if (has(AppActionIds.captureSelection))
                SelectionMenuRow(
                  key: const ValueKey('lasso-menu-capture'),
                  label: '화면 캡처',
                  icon: KitIconName.screenshot,
                  onTap: tap(AppActionIds.captureSelection),
                ),
              if (has(AppActionIds.selectionToText))
                SelectionMenuRow(
                  key: const ValueKey('lasso-menu-to-text'),
                  label: '글자로 바꾸기',
                  icon: KitIconName.toText,
                  onTap: tap(AppActionIds.selectionToText),
                ),
            ],
          if (has(AppActionIds.linkSelection))
            [
              SelectionMenuRow(
                key: const ValueKey('selection-link'),
                label: '링크',
                icon: KitIconName.link,
                onTap: tap(AppActionIds.linkSelection),
              ),
            ],
          if (has(AppActionIds.deleteSelection))
            [
              SelectionMenuRow(
                key: const ValueKey('lasso-menu-delete'),
                label: '삭제',
                icon: KitIconName.trash,
                danger: true,
                onTap: tap(AppActionIds.deleteSelection),
              ),
            ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colour = widget.selectionColor;
    final actions = AppActionScope.of(context);
    // dimmed while the action is off (a locked note)
    VoidCallback? press(String id) => actions.lookup(id)?.enabled ?? false
        ? () => actions.run(id, context)
        : null;
    final bar = KitSelectionBar(
      groups: [
        [
          selectionWindowAnchor(
            anchor: _colourAnchor,
            left: -KitTokens.selPopShift,
            button: SelectionColourChip(
              key: const ValueKey('lasso-bar-colour'),
              label: '색 바꾸기',
              // as the page shows the strokes
              colour: colour == null
                  ? KitTokens.textBarDefaultInk
                  : visibleInk(colour, inkInverted(context)),
              selected: _open == 'colour',
              onPressed: colour == null ? null : _openColours,
            ),
          ),
        ],
        // no button, no group (and no line beside it)
        if (actions.has(AppActionIds.duplicateSelection) ||
            actions.has(AppActionIds.deleteSelection))
          [
            if (actions.has(AppActionIds.duplicateSelection))
              KitSelectionBarButton(
                key: const ValueKey('lasso-bar-duplicate'),
                icon: KitIconName.dup,
                tooltip: '복제',
                onPressed: press(AppActionIds.duplicateSelection),
              ),
            if (actions.has(AppActionIds.deleteSelection))
              KitSelectionBarButton(
                key: const ValueKey('lasso-bar-delete'),
                icon: KitIconName.trash,
                tooltip: '삭제',
                danger: true,
                onPressed: press(AppActionIds.deleteSelection),
              ),
          ],
        [
          selectionWindowAnchor(
            anchor: _moreAnchor,
            left: -KitTokens.lassoMenuShift,
            button: KitSelectionBarButton(
              key: const ValueKey('lasso-bar-more'),
              icon: KitIconName.more,
              tooltip: '더 보기',
              selected: _open == 'more',
              onPressed: _openMore,
            ),
          ),
        ],
      ],
    );
    return SelectionBarAnchor(target: widget.selectionRect, child: bar);
  }
}
