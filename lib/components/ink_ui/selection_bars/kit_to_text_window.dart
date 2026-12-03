import 'package:flutter/material.dart';

import 'package:saber/components/kit/kit_icon.dart';
import 'package:saber/components/kit/kit_text.dart';
import 'package:saber/components/kit/kit_tokens.dart';

/// Lasso ⋯ 「글자로 바꾸기」's window (preview `plConvert`, line 3296): the
/// readings of the lassoed handwriting as chips, the best one first and
/// dark. Pressing a chip closes the window with that text; the close button
/// closes it with none. It takes the readings only, not the recognizer.
Future<String?> showKitToTextWindow(
  BuildContext context, {
  required List<String> candidates,
}) => showDialog<String>(
  context: context,
  barrierColor: KitTokens.toTextScrim,
  builder: (_) => KitToTextWindow(candidates: candidates),
);

class KitToTextWindow extends StatelessWidget {
  const new({super.key, required this.candidates});

  final List<String> candidates;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(KitTokens.penPanelRadius);
    return Align(
      alignment: Alignment.topCenter,
      child: Padding(
        padding: const EdgeInsets.only(top: KitTokens.toTextTop),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: KitTokens.menuBg,
            borderRadius: radius,
            boxShadow: KitTokens.menuShadow,
          ),
          child: ClipRRect(
            borderRadius: radius,
            child: Material(
              type: MaterialType.transparency,
              child: SizedBox(
                key: const ValueKey('kit-to-text-window'),
                width: KitTokens.toTextWidth,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const _Header(),
                    Padding(
                      padding: KitTokens.toTextChipsPad,
                      child: Wrap(
                        spacing: KitTokens.toTextChipGap,
                        runSpacing: KitTokens.toTextChipGap,
                        children: [
                          for (final (index, text) in candidates.indexed)
                            _Chip(index: index, text: text),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// `.kdh`: the close button at the left, the title in the middle.
class _Header extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) => SizedBox(
    height: KitTokens.toTextHeaderHeight,
    child: Padding(
      padding: KitTokens.toTextHeaderPad,
      child: Row(
        children: [
          Semantics(
            key: const ValueKey('to-text-close'),
            button: true,
            label: '닫기',
            excludeSemantics: true,
            onTap: () => Navigator.of(context).pop(),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => Navigator.of(context).pop(),
              child: const SizedBox.square(
                dimension: KitTokens.toTextCloseSize,
                child: Center(
                  child: KitIcon(
                    KitIconName.close,
                    size: KitTokens.toTextCloseIconSize,
                    strokeWidth: KitTokens.toTextCloseIconStroke,
                    color: KitTokens.menuSub,
                  ),
                ),
              ),
            ),
          ),
          const Expanded(
            child: KitText(
              '글자로 바꾸기',
              maxLines: 1,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: KitTokens.toTextTitleSize,
                height: KitTokens.toTextTitleHeight,
                fontWeight: FontWeight.w600,
                color: KitTokens.menuInk,
                letterSpacing: 0,
                decoration: TextDecoration.none,
              ),
            ),
          ),
          // as wide as the close button, so the title stays in the middle
          const SizedBox(width: KitTokens.toTextCloseSize),
        ],
      ),
    ),
  );
}

/// `.kchip`: a reading; the first one is `.on`.
class _Chip extends StatelessWidget {
  const new({required this.index, required this.text});

  final int index;
  final String text;

  @override
  Widget build(BuildContext context) {
    final on = index == 0;
    return Semantics(
      key: ValueKey('to-text-candidate-$index'),
      button: true,
      label: text,
      excludeSemantics: true,
      onTap: () => Navigator.of(context).pop(text),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => Navigator.of(context).pop(text),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: on ? KitTokens.menuInk : KitTokens.toTextChipBg,
            borderRadius: BorderRadius.circular(KitTokens.toTextChipRadius),
          ),
          child: SizedBox(
            height: KitTokens.toTextChipHeight,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: KitTokens.toTextChipPadH,
              ),
              child: Center(
                widthFactor: 1,
                child: KitText(
                  text,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: KitTokens.toTextChipSize,
                    color: on
                        ? KitTokens.toTextChipOnInk
                        : KitTokens.toTextChipInk,
                    letterSpacing: 0,
                    decoration: TextDecoration.none,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
