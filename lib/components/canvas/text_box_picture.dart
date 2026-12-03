import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart';

/// A text box's [document] drawn as a picture, with no editor, focus or
/// controller: a page's thumbnail or export draws its boxes so. Each line
/// takes [styles]' paragraph or heading look, its alignment and its list
/// mark; its text the inline bold, italic, underline, strike-through,
/// colour, highlight and size. [highlight] changes a highlight's look (an
/// inverted page, as the editor's box does it). Pictures in the text are
/// left out.
class TextBoxPicture extends StatelessWidget {
  const new({
    super.key,
    required this.document,
    required this.styles,
    required this.padding,
    this.highlight,
  });

  final Document document;
  final DefaultStyles styles;
  final EdgeInsets padding;
  final TextStyle Function(Attribute attribute)? highlight;

  @override
  Widget build(BuildContext context) {
    final lines = <Widget>[];
    var spans = <InlineSpan>[];
    var number = 0;
    for (final op in document.toDelta().toList()) {
      final data = op.data;
      if (data is! String) continue;
      final attributes = op.attributes ?? const <String, dynamic>{};
      final parts = data.split('\n');
      for (var i = 0; i < parts.length; i++) {
        if (parts[i].isNotEmpty) {
          spans.add(TextSpan(text: parts[i], style: _inline(attributes)));
        }
        if (i == parts.length - 1) break;
        // a newline ends a line and holds the line's own look
        number = attributes['list'] == 'ordered' ? number + 1 : 0;
        lines.add(_line(context, spans, attributes, number));
        spans = [];
      }
    }
    return Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: .stretch,
        mainAxisSize: .min,
        children: lines,
      ),
    );
  }

  Widget _line(
    BuildContext context,
    List<InlineSpan> spans,
    Map<String, dynamic> attributes,
    int number,
  ) {
    final base = switch (attributes['header']) {
      1 => styles.h1?.style,
      2 => styles.h2?.style,
      3 => styles.h3?.style,
      _ => styles.paragraph?.style,
    };
    final mark = switch (attributes['list']) {
      'bullet' => '• ',
      'ordered' => '$number. ',
      'checked' => '☑ ',
      'unchecked' => '☐ ',
      _ => null,
    };
    // laid out as the editor's line is (flutter_quill's TextLine): the
    // line's own look at the root, not the screen's text style, and a strut
    // from it; else a line breaks elsewhere than in the editor
    final style = base ?? const TextStyle();
    return RichText(
      text: TextSpan(
        style: style,
        children: [?(mark == null ? null : TextSpan(text: mark)), ...spans],
      ),
      textAlign: switch (attributes['align']) {
        'center' => .center,
        'right' => .right,
        'justify' => .justify,
        _ => .start,
      },
      strutStyle: StrutStyle.fromTextStyle(style),
      textScaler: MediaQuery.textScalerOf(context),
    );
  }

  TextStyle _inline(Map<String, dynamic> attributes) {
    final lines = [
      if (attributes['underline'] == true) TextDecoration.underline,
      if (attributes['strike'] == true) TextDecoration.lineThrough,
    ];
    final size = attributes['size'];
    final style = TextStyle(
      fontWeight: attributes['bold'] == true ? FontWeight.bold : null,
      fontStyle: attributes['italic'] == true ? FontStyle.italic : null,
      decoration: lines.isEmpty ? null : TextDecoration.combine(lines),
      color: _colour(attributes['color']),
      backgroundColor: _colour(attributes['background']),
      fontSize: switch (size) {
        'small' => styles.sizeSmall?.fontSize,
        'large' => styles.sizeLarge?.fontSize,
        'huge' => styles.sizeHuge?.fontSize,
        num() => size.toDouble(),
        String() => double.tryParse(size),
        _ => null,
      },
    );
    final background = attributes['background'];
    if (highlight == null || background == null) return style;
    return style.merge(
      highlight!(Attribute.clone(Attribute.background, background)),
    );
  }

  /// A Quill colour (`#rrggbb` or `#aarrggbb`), or null.
  static Color? _colour(Object? value) {
    if (value is! String || !value.startsWith('#')) return null;
    var hex = value.substring(1);
    if (hex.length == 6) hex = 'ff$hex';
    final argb = hex.length == 8 ? int.tryParse(hex, radix: 16) : null;
    return argb == null ? null : Color(argb);
  }
}
