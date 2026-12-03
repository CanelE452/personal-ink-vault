import 'package:flutter/material.dart';
import 'package:one_dollar_unistroke_recognizer/one_dollar_unistroke_recognizer.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/components/canvas/image/editor_image.dart';
import 'package:saber/components/canvas/inner_canvas.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/tools/_tool.dart';
import 'package:saber/data/tools/select.dart';
import 'package:sbn/tool_id.dart';

class Canvas extends StatelessWidget {
  const new({
    super.key,
    required this.path,
    required this.page,
    required this.pageIndex,
    required this.textEditing,
    this.inkLocked = false,
    required this.coreInfo,
    required this.currentStroke,
    required this.currentStrokeDetectedShape,
    required this.currentSelection,
    required this.setAsBackground,
    required this.currentTool,
    required this.currentScale,
    this.placeholder = false,
    this.linkLayer,
    this.cacheInk = false,
    this.onTextTap,
  });

  final String path;
  final EditorPage page;
  final int pageIndex;

  final bool textEditing;

  /// The editor's 「읽기 전용」: the text box and the pictures take no input.
  final bool inkLocked;
  final EditorCoreInfo coreInfo;
  final Stroke? currentStroke;
  final RecognizedUnistroke? currentStrokeDetectedShape;
  final SelectResult? currentSelection;

  final void Function(EditorImage image)? setAsBackground;

  final Tool currentTool;
  final double currentScale;
  final bool placeholder;

  /// The page's links, handed to [InnerCanvas.linkLayer].
  final Widget? linkLayer;

  /// Handed to [InnerCanvas.cacheInk]: the editor's pages on screen only.
  final bool cacheInk;

  /// Handed to [InnerCanvas.onTextTap].
  final ValueChanged<Offset>? onTextTap;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: FittedBox(
        child: DecoratedBox(
          decoration: BoxDecoration(
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(
                  alpha: 0.1,
                ), // dark regardless of theme
                blurRadius: 10,
                spreadRadius: 2,
              ),
            ],
          ),
          child: !placeholder
              ? SizedBox(
                  width: page.size.width,
                  height: page.size.height,
                  child: SizedBox(
                    child: InnerCanvas(
                      key: page.innerCanvasKey,
                      pageIndex: pageIndex,
                      redrawPageListenable: page,
                      width: page.size.width,
                      height: page.size.height,
                      textEditing: textEditing,
                      inkLocked: inkLocked,
                      coreInfo: coreInfo,
                      currentStroke: currentStroke,
                      currentStrokeDetectedShape: currentStrokeDetectedShape,
                      currentSelection: currentSelection,
                      setAsBackground: setAsBackground,
                      currentToolIsSelect: currentTool.toolId == ToolId.select,
                      selectionErases: currentTool.toolId == ToolId.eraser,
                      currentScale: currentScale,
                      linkLayer: linkLayer,
                      cacheInk: cacheInk,
                      onTextTap: onTextTap,
                    ),
                  ),
                )
              : SizedBox(width: page.size.width, height: page.size.height),
        ),
      ),
    );
  }
}
