import 'package:flutter/material.dart';
import 'package:saber/components/ink_ui/pen_panel/size_level.dart';
import 'package:saber/components/ink_ui/tool_panels/tool_panel_common.dart';
import 'package:saber/components/kit/kit_controls.dart';
import 'package:saber/components/kit/kit_icon.dart';
import 'package:saber/components/kit/kit_tokens.dart';
import 'package:saber/data/actions/app_action_ids.dart';
import 'package:saber/data/actions/app_action_registry.dart';
import 'package:saber/data/ink/ink_engine.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/settings/app_settings.dart';
import 'package:saber/data/tools/eraser.dart';
import 'package:saber/data/tools/eraser_targets.dart';

/// The eraser's kinds (preview 10th draft `MODES`): the mode, its name, its
/// short name on the bar's chip, its icon and what it does.
const eraserKinds = [
  (
    mode: EraserMode.partial,
    name: '일반 지우개',
    short: '일반',
    icon: KitIconName.eraser,
    help: '닿은 부분만 지우고 나머지 획은 남깁니다.',
  ),
  (
    mode: EraserMode.stroke,
    name: '획 지우개',
    short: '획',
    icon: KitIconName.eraseStroke,
    help: '닿은 획 하나를 통째로 지웁니다.',
  ),
  (
    mode: EraserMode.lasso,
    name: '원형 선택 지우기',
    short: '원형',
    icon: KitIconName.eraseLasso,
    help: '둘러 그린 안쪽을 한꺼번에 지웁니다.',
  ),
];

/// [eraserKinds]' entry for [mode].
({EraserMode mode, String name, String short, KitIconName icon, String help})
eraserKindOf(EraserMode mode) => eraserKinds.firstWhere((k) => k.mode == mode);

/// The eraser size on the slider's 1-100 scale.
int eraserLevel() => sizeToLevel(
  stows.eraserSize.value,
  min: KitTokens.eraserSizeMin,
  max: KitTokens.eraserSizeMax,
);

/// Keeps [level] as the eraser size. The same number keeps a size kept
/// between two numbers (an older size).
void keepEraserLevel(int level) {
  if (level == eraserLevel()) return;
  stows.eraserSize.value = levelToSize(
    level,
    min: KitTokens.eraserSizeMin,
    max: KitTokens.eraserSizeMax,
  );
}

/// 「지우개 종류」 (opened from the bar's kind chip): the kinds as cards and
/// what the chosen one does. A card is taken at once. Only the kinds
/// [engine] has show; its kind in effect is marked.
class KitEraserTypePanel extends StatelessWidget {
  const new({super.key, this.engine = InkEngineSupport.editor});

  /// What the document's ink engine has.
  final InkEngineSupport engine;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: stows.eraserMode,
    builder: (context, chosen, _) {
      final offered = engine.eraserModes;
      final mode = engine.eraserModeOf(chosen);
      return ToolWindow(
        key: const ValueKey('kit-eraser-type-panel'),
        title: '지우개 종류',
        children: [
          ToolCards<EraserMode>(
            cards: [
              for (final kind in eraserKinds)
                if (offered == null || offered.contains(kind.mode))
                  (
                    value: kind.mode,
                    label: kind.name,
                    icon: kind.icon,
                    key: 'eraser-kind-${kind.mode.name}',
                  ),
            ],
            value: mode,
            onChanged: (m) => stows.eraserMode.value = m,
          ),
          toolWindowHelp(
            eraserKindOf(mode).help,
            key: const ValueKey('eraser-kind-help'),
          ),
        ],
      );
    },
  );
}

/// 「고급 설정」 (opened from the bar's toggles button): the size slider
/// (1-100, dimmed in circle select, which does not use it), 「지울 대상」 펜 ·
/// 연필 · 형광펜 · 도형 · 사진 · 글상자 and 「자동 해제」. The last target on
/// cannot be turned off; trying says why in red until another one changes.
///
/// With [counts] (a document with pages; 12th draft 1-f) each row shows how
/// many of its kind the page in view holds, read once as the window opens,
/// and under 「자동 해제」 「켠 대상 지우기 (N개)」, N the kinds on, runs
/// `selectiveErase` and the red-lettered 「쪽 비우기」 `clearPage` (which
/// asks first), each closing the window ([onClose]) first. They run on the
/// [AppActionScope] above; one is dimmed while its count is 0 or its action
/// is off. Without [counts] (the infinite note) neither shows.
///
/// Dragging the size only redraws the slider; the size is kept once, when the
/// drag ends.
///
/// Only the 「지울 대상」 rows [engine] has show (the infinite note: 펜 and
/// 형광펜; the quick note: the four strokes); then the last of those on is
/// the one that stays.
class KitEraserAdvancedPanel extends StatefulWidget {
  const new({
    super.key,
    this.onClose,
    this.counts,
    this.engine = InkEngineSupport.editor,
  });

  /// Closes the window (before a button runs its action).
  final VoidCallback? onClose;

  /// The page's things by kind.
  final InkTargetCounts? counts;

  /// What the document's ink engine has.
  final InkEngineSupport engine;

  /// Why the last target on cannot be turned off (the settings table's line).
  static String get keepOne =>
      settingsRegistry.keepOneText(stows.eraserTargets.key)!;

  @override
  State<KitEraserAdvancedPanel> createState() => _KitEraserAdvancedPanelState();
}

class _KitEraserAdvancedPanelState extends State<KitEraserAdvancedPanel> {
  late final ValueNotifier<int> _level;

  /// Set when the last target was tried; cleared by the next change.
  var _refused = false;

  /// [KitEraserAdvancedPanel.counts] as the window opened.
  late final Map<StrokeKind, int>? _counts = widget.counts?.call();

  static const _targets = [
    (StrokeKind.pen, '펜', KitIconName.pen),
    (StrokeKind.pencil, '연필', KitIconName.pencil),
    (StrokeKind.highlighter, '형광펜', KitIconName.marker),
    (StrokeKind.shape, '도형', KitIconName.shapes),
    (StrokeKind.image, '사진', KitIconName.image),
    (StrokeKind.textBox, '글상자', KitIconName.text),
  ];

  @override
  void initState() {
    super.initState();
    _level = ValueNotifier(eraserLevel());
    stows.eraserSize.addListener(_sizeChanged);
  }

  @override
  void dispose() {
    stows.eraserSize.removeListener(_sizeChanged);
    _level.dispose();
    super.dispose();
  }

  void _sizeChanged() => _level.value = eraserLevel();

  @override
  Widget build(BuildContext context) => ToolWindow(
    key: const ValueKey('kit-eraser-advanced-panel'),
    title: '고급 설정',
    children: [
      const ToolWindowGroupTitle('크기'),
      SizedBox(
        height: KitTokens.penPanelRowHeight,
        child: Center(
          child: ListenableBuilder(
            listenable: Listenable.merge([stows.eraserMode, _level]),
            builder: (context, _) => KitSlider(
              key: const ValueKey('eraser-advanced-size'),
              value: _level.value,
              onChanged: (v) => _level.value = v,
              onChangeEnd: keepEraserLevel,
              enabled:
                  widget.engine.eraserModeOf(stows.eraserMode.value) !=
                  EraserMode.lasso,
              // the 7th draft eraser panel's slider (`SLD.esize`)
              label: '지우개 크기',
              decreaseLabel: '작게',
              increaseLabel: '크게',
              markColor: KitTokens.eraserMarkInk,
              markDiameter: (v) =>
                  KitTokens.eraserMarkBase + v * KitTokens.eraserMarkPerLevel,
            ),
          ),
        ),
      ),
      const ToolWindowGroupTitle('지울 대상'),
      ListenableBuilder(
        listenable: Listenable.merge([
          stows.eraserTargets,
          stows.eraserObjectTargets,
          stows.eraseHighlighterOnly,
        ]),
        builder: (context, _) {
          final on = EraserTargets.value;
          final shown = widget.engine.eraserTargets ?? StrokeKind.values;
          final shownNames = [for (final k in shown) k.name];
          String? lockedReason(StrokeKind kind) =>
              settingsRegistry.keepOneReason(
                stows.eraserTargets.key,
                item: kind.name,
                among: shownNames,
              );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (kind, label, icon) in _targets)
                if (shown.contains(kind))
                  ToolSwitchRow(
                    key: ValueKey('eraser-target-${kind.name}'),
                    label: label,
                    icon: icon,
                    count: switch (_counts) {
                      final counts? => '${counts[kind] ?? 0}개',
                      null => null,
                    },
                    value: on.contains(kind),
                    lockedReason: lockedReason(kind),
                    onLocked: () => setState(() => _refused = true),
                    onChanged: (v) {
                      if (EraserTargets.set(kind, v)) {
                        setState(() => _refused = false);
                      }
                    },
                  ),
            ],
          );
        },
      ),
      toolWindowHelp(
        // the 10th draft's line where no buttons are under it
        _counts == null
            ? '꺼 둔 대상의 흔적은 지우지 않습니다.'
            : '지우개로 문지를 때도, 아래 단추로 한꺼번에 지울 때도 켠 대상만 지웁니다.',
        key: const ValueKey('eraser-target-help'),
        left: true,
      ),
      if (_refused)
        toolWindowMessage(
          KitEraserAdvancedPanel.keepOne,
          key: const ValueKey('eraser-target-message'),
        ),
      const ToolWindowLine(),
      ValueListenableBuilder(
        valueListenable: stows.disableEraserAfterUse,
        builder: (context, on, _) => ToolSwitchRow(
          key: const ValueKey('eraser-auto-release'),
          label: '자동 해제',
          value: on,
          onChanged: (v) => stows.disableEraserAfterUse.value = v,
        ),
      ),
      toolWindowNote('지우고 나면 전에 쓰던 도구로 돌아갑니다.'),
      if (_counts case final counts?) ...[
        const ToolWindowLine(),
        ListenableBuilder(
          listenable: Listenable.merge([
            stows.eraserTargets,
            stows.eraserObjectTargets,
            stows.eraseHighlighterOnly,
          ]),
          builder: (context, _) => _buttons(context, counts),
        ),
      ],
    ],
  );

  /// 「켠 대상 지우기 (N개)」 wide on the left, 「쪽 비우기」 as wide as its
  /// name on the right (`.r2btns`).
  Widget _buttons(BuildContext context, Map<StrokeKind, int> counts) {
    final actions = AppActionScope.read(context);
    final shown = widget.engine.eraserTargets ?? StrokeKind.values;
    final on = EraserTargets.value;
    var targets = 0;
    var all = 0;
    for (final kind in shown) {
      final count = counts[kind] ?? 0;
      all += count;
      if (on.contains(kind)) targets += count;
    }
    VoidCallback? run(String id, int count) {
      if (count == 0 || actions?.lookup(id)?.enabled != true) return null;
      return () {
        widget.onClose?.call();
        actions!.run(id, context);
      };
    }

    return Padding(
      padding: KitTokens.eraserButtonsPadding,
      child: Row(
        spacing: KitTokens.eraserButtonsGap,
        children: [
          Expanded(
            child: ToolWindowButton(
              key: const ValueKey('eraser-erase-targets'),
              label: '켠 대상 지우기 ($targets개)',
              onTap: run(AppActionIds.selectiveErase, targets),
            ),
          ),
          ToolWindowButton(
            key: const ValueKey('eraser-clear-page'),
            label: '쪽 비우기',
            danger: true,
            onTap: run(AppActionIds.clearPage, all),
          ),
        ],
      ),
    );
  }
}

/// Asks before 「쪽 비우기」 (the editor's `clearPage` asks it, wherever it
/// is run from); true when the user goes on. A tool window (the eraser
/// window's surface, menu shadow and no outline, as the floating bar's tool
/// windows; title, note, line and red row) in the middle of the screen,
/// over the 12th draft's dim (`.r2dim`; a step that clears a page keeps a
/// dim behind it). 「취소」 is the bolder row under a 1 px line (final review
/// design call 1).
Future<bool> confirmClearPage(BuildContext context) async {
  final radius = BorderRadius.circular(KitTokens.penPanelRadius);
  return await showDialog<bool>(
        context: context,
        barrierColor: KitTokens.clearPageScrim,
        builder: (context) => Center(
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
                child: ToolWindow(
                  title: '쪽 비우기',
                  titleBottom: KitTokens.clearPageTitlePadBottom,
                  bottom: KitTokens.clearPagePadBottom,
                  children: [
                    toolWindowHelp(
                      '이 쪽의 필기와 사진을 모두 지웁니다. 실행 취소로 되돌릴 수 있습니다.',
                      key: const ValueKey('eraser-clear-page-note'),
                      left: true,
                      padding: const EdgeInsets.fromLTRB(
                        KitTokens.toolWindowPadH,
                        KitTokens.clearPageNotePadTop,
                        KitTokens.toolWindowPadH,
                        KitTokens.clearPageNotePadBottom,
                      ),
                    ),
                    // two rows of 44, each with its 1 px line on top
                    const _ConfirmLine(key: ValueKey('eraser-clear-page-line')),
                    _ConfirmRow(
                      ToolWindowRedButton(
                        key: const ValueKey('eraser-clear-page-confirm'),
                        label: '지우기',
                        onTap: () => Navigator.of(context).pop(true),
                      ),
                    ),
                    const _ConfirmLine(
                      key: ValueKey('eraser-clear-page-divider'),
                    ),
                    _ConfirmRow(
                      ToolWindowRedButton(
                        key: const ValueKey('eraser-clear-page-cancel'),
                        label: '취소',
                        danger: false,
                        onTap: () => Navigator.of(context).pop(false),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ) ??
      false;
}

/// The 1 px line on top of a row of the clear-page question.
class _ConfirmLine extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) => const SizedBox(
    height: KitTokens.toolLineWidth,
    child: ColoredBox(color: KitTokens.toolLineColor),
  );
}

/// A row of the clear-page question under its line: 44 from line to line.
class _ConfirmRow extends StatelessWidget {
  const new(this.button);

  final Widget button;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: KitTokens.toolRowHeight - KitTokens.toolLineWidth,
    child: button,
  );
}
