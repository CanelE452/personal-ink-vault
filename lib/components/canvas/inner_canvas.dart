import 'dart:math';

import 'package:defer_pointer/defer_pointer.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:one_dollar_unistroke_recognizer/one_dollar_unistroke_recognizer.dart';
import 'package:saber/components/canvas/_canvas_background_painter.dart';
import 'package:saber/components/canvas/_canvas_painter.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/components/canvas/canvas_image.dart';
import 'package:saber/components/canvas/image/editor_image.dart';
import 'package:saber/components/canvas/page_ink_cache.dart';
import 'package:saber/components/canvas/text_box_picture.dart';
import 'package:saber/components/kit/kit_tokens.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/editor/text_box.dart';
import 'package:saber/data/extensions/color_extensions.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/select.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:sbn/canvas_background_pattern.dart';
import 'package:sbn/quill_styles.dart';

class InnerCanvas extends StatefulWidget {
  const new({
    super.key,
    required this.pageIndex,
    this.redrawPageListenable,
    required this.width,
    required this.height,
    this.showPageIndicator = true,
    this.textEditing = false,
    this.inkLocked = false,
    required this.coreInfo,
    required this.currentStroke,
    required this.currentStrokeDetectedShape,
    required this.currentSelection,
    this.setAsBackground,
    this.onRenderObjectChange,
    required this.currentToolIsSelect,
    this.selectionErases = false,
    required this.currentScale,
    this.linkLayer,
    this.cacheInk = false,
    this.previewOnly = false,
    this.onTextTap,
  });

  final int pageIndex;
  final Listenable? redrawPageListenable;
  final double width;
  final double height;
  final bool showPageIndicator;
  final bool textEditing;

  /// The editor's 「읽기 전용」: the text box and the pictures take no input.
  final bool inkLocked;
  final EditorCoreInfo coreInfo;
  final Stroke? currentStroke;
  final RecognizedUnistroke? currentStrokeDetectedShape;
  final SelectResult? currentSelection;
  final void Function(EditorImage image)? setAsBackground;
  final ValueChanged<RenderObject>? onRenderObjectChange;

  final bool currentToolIsSelect;

  /// The selection is the eraser's loop: draw it in the error colour.
  final bool selectionErases;

  final double currentScale;

  /// The page's links (a `PageLinkLayer`), over its pictures. Only the editor
  /// gives one: previews and exports draw the page without links.
  final Widget? linkLayer;

  /// Keeps the finished strokes as pictures at the page's scale on screen
  /// ([PageInkCache]). Only the editor's pages do: a preview or an export
  /// draws the paths, at its own scale.
  final bool cacheInk;

  /// A picture of the page (a thumbnail, an export): its text boxes are drawn
  /// as pictures of their text, with no focus, editor or controller.
  final bool previewOnly;

  /// With the text tool, a tap on the page where no line of the page text
  /// is: the point on the page. Only the editor gives one.
  final ValueChanged<Offset>? onTextTap;

  static const defaultBackgroundColor = Color(0xFFFCFCFC);

  /// On an inverted page a text highlight is drawn with its lightness
  /// inverted, as the strokes are, so the white letters stay readable on it
  /// (a pale highlight would put white on white). The note keeps its colour.
  static TextStyle invertedHighlight(Attribute attribute) {
    final value = attribute.value;
    if (attribute.key != Attribute.background.key ||
        value is! String ||
        !value.startsWith('#')) {
      return const TextStyle();
    }
    var hex = value.substring(1);
    if (hex.length == 6) hex = 'ff$hex';
    final argb = hex.length == 8 ? int.tryParse(hex, radix: 16) : null;
    if (argb == null) return const TextStyle();
    return TextStyle(backgroundColor: Color(argb).withInversion());
  }

  @override
  State<InnerCanvas> createState() => _InnerCanvasState();
}

class _InnerCanvasState extends State<InnerCanvas> {
  /// The text box's, kept from one build to the next.
  final _scrollController = ScrollController();

  PageInkCache? _inkCache;

  /// The page's scale on screen in logical pixels.
  double _viewScale() {
    final box = context.findRenderObject();
    if (box == null || !box.attached) return 0;
    final m = box.getTransformTo(null).storage;
    return sqrt(m[0] * m[0] + m[1] * m[1]);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _inkCache?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final brightness = theme.brightness;
    final invert = stows.editorAutoInvert.value && brightness == .dark;
    final Color backgroundColor =
        widget.coreInfo.backgroundColor ?? InnerCanvas.defaultBackgroundColor;

    if (widget.coreInfo.pages.isEmpty) {
      return SizedBox(width: widget.width, height: widget.height);
    }

    final page = widget.coreInfo.pages[widget.pageIndex];

    final inkCache = widget.cacheInk
        ? (_inkCache ??= PageInkCache(viewScale: _viewScale))
        : null;
    if (inkCache != null) {
      inkCache.devicePixelRatio = MediaQuery.devicePixelRatioOf(context);
      inkCache.scheduleCheck();
    }

    final textStyles = SaberQuillStyles.get(
      invert: invert,
      secondary: colorScheme.secondary,
      lineHeight: widget.coreInfo.lineHeight,
    );
    final canType =
        !widget.coreInfo.readOnly && !widget.inkLocked && widget.textEditing;
    // what a resize handle of the lasso drags: its layer draws it
    final lifted = (widget.currentSelection?.lifted ?? false)
        ? widget.currentSelection
        : null;

    /// [box] at its place: the editor's own text, or a picture of it.
    Widget textBox(TextBox box) => Positioned(
      key: ObjectKey(box),
      left: box.rect.left,
      top: box.rect.top,
      width: box.rect.width,
      height: box.fixedHeight ? box.rect.height : null,
      child: Opacity(
        opacity: (lifted?.textBoxes.contains(box) ?? false) ? 0 : 1,
        child: widget.previewOnly
            ? TextBoxPicture(
                document: box.quill.controller.document,
                styles: textStyles,
                padding: KitTokens.textBoxPadding,
                highlight: invert ? InnerCanvas.invertedHighlight : null,
              )
            : _DrawnHeight(
                box: box,
                child: IgnorePointer(
                  ignoring: !canType,
                  child: QuillEditor(
                    controller: box.quill.controller,
                    config: QuillEditorConfig(
                      customStyles: textStyles,
                      customStyleBuilder: invert
                          ? InnerCanvas.invertedHighlight
                          : null,
                      scrollable: false,
                      autoFocus: false,
                      expands: box.fixedHeight,
                      showCursor: true,
                      keyboardAppearance: invert ? .dark : .light,
                      padding: KitTokens.textBoxPadding,
                      showCodeBlockLineNumbers: false,
                    ),
                    scrollController: _scrollController,
                    focusNode: box.quill.focusNode,
                  ),
                ),
              ),
      ),
    );

    final quillEditor = widget.coreInfo.pages.isNotEmpty
        ? QuillEditor(
            controller:
                widget.coreInfo.pages[widget.pageIndex].quill.controller,
            config: QuillEditorConfig(
              customStyles: textStyles,
              customStyleBuilder: invert ? InnerCanvas.invertedHighlight : null,
              scrollable: false,
              autoFocus: false,
              expands: true,
              // where a tap makes a box, no prompt to write on the page
              placeholder: widget.textEditing && widget.onTextTap == null
                  ? t.editor.quill.typeSomething
                  : null,
              showCursor: true,
              keyboardAppearance: invert ? .dark : .light,
              padding: .only(
                top: widget.coreInfo.lineHeight * 1.2,
                left: widget.coreInfo.lineHeight * 0.5,
                right: widget.coreInfo.lineHeight * 0.5,
                bottom: widget.coreInfo.lineHeight * 0.5,
              ),
              showCodeBlockLineNumbers: false,
            ),
            scrollController: _scrollController,
            focusNode: widget.coreInfo.pages[widget.pageIndex].quill.focusNode,
          )
        : null;

    return RepaintBoundary(
      child: CustomPaint(
        painter: CanvasBackgroundPainter(
          invert: invert,
          backgroundColor: () {
            if (page.backgroundImage != null) {
              return Colors.white;
            } else {
              return backgroundColor;
            }
          }(),
          backgroundPattern: () {
            if (page.backgroundImage != null) {
              return CanvasBackgroundPattern.none;
            } else {
              return page.backgroundPattern ??
                  widget.coreInfo.backgroundPattern;
            }
          }(),
          lineHeight: widget.coreInfo.lineHeight,
          lineThickness: widget.coreInfo.lineThickness,
          primaryColor: colorScheme.primary,
          secondaryColor: colorScheme.secondary,
        ),
        foregroundPainter: CanvasPainter(
          repaint: inkCache == null
              ? widget.redrawPageListenable
              : Listenable.merge([widget.redrawPageListenable, inkCache]),
          invert: invert,
          strokes: page.strokes,
          laserStrokes: page.laserStrokes,
          currentStroke: widget.currentStroke,
          currentSelection: widget.currentSelection,
          primaryColor: widget.selectionErases
              ? colorScheme.error
              : colorScheme.primary,
          page: page,
          showPageIndicator: widget.showPageIndicator,
          pageIndex: widget.pageIndex,
          totalPages: widget.coreInfo.pages.length,
          currentScale: widget.currentScale,
          defaultTextStyle: theme.textTheme.bodyMedium!,
          inkCache: inkCache,
        ),
        isComplex: true,
        willChange: true,
        child: SizedBox(
          width: widget.width,
          height: widget.height,
          child: DeferredPointerHandler(
            child: Stack(
              children: [
                if (page.backgroundImage != null)
                  CanvasImage(
                    filePath: widget.coreInfo.filePath,
                    image: page.backgroundImage!,
                    pageSize: Size(widget.width, widget.height),
                    setAsBackground: null,
                    isBackground: true,
                    readOnly: true,
                  ),
                // the text tool's tap where the page text has no line
                if (canType && widget.onTextTap != null)
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: .opaque,
                      onTapUp: (details) =>
                          widget.onTextTap!(details.localPosition),
                    ),
                  ),
                Positioned(
                  top: 0,
                  left: 0,
                  width: widget.width,
                  height: widget.height,
                  child: IgnorePointer(
                    ignoring: !canType,
                    child: _PageTextLines(
                      page: page,
                      linesOnly: widget.onTextTap != null,
                      child: quillEditor,
                    ),
                  ),
                ),
                for (final box in page.textBoxes) textBox(box),
                for (int i = 0; i < page.images.length; i++)
                  CanvasImage(
                    filePath: widget.coreInfo.filePath,
                    image: page.images[i],
                    pageSize: Size(widget.width, widget.height),
                    setAsBackground: widget.setAsBackground,
                    readOnly:
                        widget.coreInfo.readOnly ||
                        widget.inkLocked ||
                        !widget.currentToolIsSelect,
                    selected:
                        widget.currentSelection?.images.contains(
                          page.images[i],
                        ) ??
                        false,
                    hidden:
                        lifted?.images.contains(page.images[i]) ?? false,
                  ),
                if (widget.linkLayer case final linkLayer?)
                  Positioned.fill(child: linkLayer),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A text box that grows with its text: the height it is drawn at becomes
/// its rect's, which is neither recorded nor saved.
class _DrawnHeight extends SingleChildRenderObjectWidget {
  const new({required this.box, super.child});

  final TextBox box;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderDrawnHeight(box);

  @override
  void updateRenderObject(BuildContext context, _RenderDrawnHeight render) =>
      render.box = box;
}

class _RenderDrawnHeight extends RenderProxyBox {
  new(this.box);

  TextBox box;

  @override
  void performLayout() {
    super.performLayout();
    final rect = box.rect;
    if (box.fixedHeight || rect.height == size.height) return;
    box.rect = Rect.fromLTWH(rect.left, rect.top, rect.width, size.height);
  }
}

/// The page text layer, taking a touch only on its lines when [linesOnly]
/// (the text tool's tap elsewhere makes a text box), and none while it has
/// no text.
class _PageTextLines extends SingleChildRenderObjectWidget {
  const new({required this.page, required this.linesOnly, super.child});

  final EditorPage page;
  final bool linesOnly;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderPageTextLines(page, linesOnly);

  @override
  void updateRenderObject(BuildContext context, _RenderPageTextLines render) =>
      render
        ..page = page
        ..linesOnly = linesOnly;
}

class _RenderPageTextLines extends RenderProxyBox {
  new(this.page, this.linesOnly);

  EditorPage page;
  bool linesOnly;

  // The Quill render box under this, found once.
  RenderEditor? _editor;

  RenderEditor? get _text {
    if (_editor?.attached ?? false) return _editor;
    _editor = null;
    void visit(RenderObject object) {
      if (_editor != null) return;
      if (object is RenderEditor) {
        _editor = object;
        return;
      }
      object.visitChildren(visit);
    }

    visitChildren(visit);
    return _editor;
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!linesOnly) return super.hitTest(result, position: position);
    final text = _text;
    if (text == null || !page.hasPageText) return false;
    final at = text.globalToLocal(localToGlobal(position));
    var onLine = false;
    text.visitChildren((line) {
      if (onLine || line is! RenderBox) return;
      final offset = (line.parentData! as BoxParentData).offset;
      onLine = (offset & line.size).contains(at);
    });
    return onLine && super.hitTest(result, position: position);
  }
}
