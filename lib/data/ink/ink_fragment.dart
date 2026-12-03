import 'dart:typed_data';
import 'dart:ui' show Rect;

/// What the lasso held (strokes, pictures and text boxes), copied to be
/// pasted, in this note or another. It keeps its own picture bytes, so it
/// does not depend on the note it came from (saving that note may number
/// its pictures again).
///
/// Each list holds the save format's JSON as it is: a stroke's
/// `Stroke.toJson`, a picture's `EditorImage.toJson` (its `'a'` an index
/// into [imageBytes]) and a box's `TextBox.toJson`.
class InkFragment {
  const new({
    required this.strokes,
    required this.images,
    required this.imageBytes,
    required this.textBoxes,
    required this.bounds,
  });

  final List<Map<String, dynamic>> strokes;
  final List<Map<String, dynamic>> images;
  final List<Uint8List> imageBytes;
  final List<Map<String, dynamic>> textBoxes;

  /// The rectangle round them where they were, in page units. A box that
  /// grows with its text has no height in its JSON: this counts the height
  /// it was drawn with.
  final Rect bounds;

  /// The note version the JSON is read with.
  static const version = 21;
}
