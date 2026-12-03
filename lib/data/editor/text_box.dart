import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:ink_vault_core/ink_vault_core.dart' show newId;
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/user_error.dart';

/// A text box on a page: text of its own over the page, at [rect] in page
/// coordinates. A page keeps its boxes in [EditorPage.textBoxes] and saves
/// them under `tb` as `{id, x, y, w, h, q}`, `h` only when [fixedHeight].
/// Builds that do not know the key skip it.
class TextBox {
  new({
    required this.id,
    required this.rect,
    this.fixedHeight = false,
    QuillStruct? quill,
  }) : quill =
           quill ??
           QuillStruct(
             controller: QuillController.basic(),
             focusNode: FocusNode(debugLabel: 'Text box focus node'),
           );

  final String id;

  /// Where the box is on its page. When the box grows with its text (not
  /// [fixedHeight]) the height is not saved: it is 0 when the note opens
  /// and the screen sets it to the height it draws, which is neither
  /// recorded nor saved.
  Rect rect;

  /// Whether the box keeps the height it was given, rather than growing
  /// with its text.
  bool fixedHeight;

  final QuillStruct quill;

  /// Whether the box has no text: such a box is left out when the page is
  /// saved, and is no reason for version 21 nor for a page to be kept.
  bool get isBlank => quill.controller.document.isEmpty();

  Map<String, dynamic> toJson() => {
    'id': id,
    'x': rect.left,
    'y': rect.top,
    'w': rect.width,
    if (fixedHeight) 'h': rect.height,
    'q': quill.controller.document.toDelta().toJson(),
  };

  /// A box read back from a page, or null when the entry is broken: an
  /// entry this build cannot use is dropped, never an error that would stop
  /// the note from opening.
  static TextBox? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final x = json['x'];
    final y = json['y'];
    final width = json['w'];
    final height = json['h'];
    final text = json['q'];
    if (id is! String || x is! num || y is! num || width is! num) return null;
    if (text != null && text is! List) return null;
    final Document? document;
    try {
      document = text is List ? Document.fromJson(text) : null;
    } catch (error, stackTrace) {
      // text the editor cannot read (an operation other than an insert, an
      // entry that is no operation): this box only is dropped
      logUserError(error, stackTrace);
      return null;
    }
    return TextBox(
      id: id,
      rect: Rect.fromLTWH(
        x.toDouble(),
        y.toDouble(),
        width.toDouble(),
        height is num ? height.toDouble() : 0,
      ),
      fixedHeight: height is num,
      quill: QuillStruct(
        controller: document != null
            ? QuillController(
                document: document,
                selection: const TextSelection.collapsed(offset: 0),
              )
            : QuillController.basic(),
        focusNode: FocusNode(debugLabel: 'Text box focus node'),
      ),
    );
  }

  /// A copy with its own text (a deep copy of the document) and focus; a
  /// new id when [newIdentity].
  TextBox copyWith({bool newIdentity = false}) => TextBox(
    id: newIdentity ? newId() : id,
    rect: rect,
    fixedHeight: fixedHeight,
    quill: QuillStruct(
      controller: QuillController(
        document: Document.fromDelta(quill.controller.document.toDelta()),
        selection: const TextSelection.collapsed(offset: 0),
      ),
      focusNode: FocusNode(debugLabel: 'Text box focus node'),
    ),
  );

  /// Adds [change]'s left, top, right and bottom to [rect]'s: a move, or a
  /// change of width. Undoing calls it with the values negated.
  void shiftBy(Rect change) {
    rect = Rect.fromLTRB(
      rect.left + change.left,
      rect.top + change.top,
      rect.right + change.right,
      rect.bottom + change.bottom,
    );
  }

  void dispose() => quill.dispose();
}
