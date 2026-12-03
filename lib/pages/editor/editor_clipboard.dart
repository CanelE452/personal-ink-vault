import 'dart:typed_data';
import 'dart:ui';

import 'package:saber/components/canvas/_asset_cache.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/components/canvas/image/editor_image.dart';
import 'package:saber/components/kit/kit_tokens.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/editor_exporter.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/editor/page_clipboard.dart';
import 'package:saber/data/editor/text_box.dart';
import 'package:saber/data/ink/ink_fragment.dart';
import 'package:saber/data/tools/select.dart';
import 'package:saber/pages/editor/editor_ink_input.dart' show selectionArea;
import 'package:sbn/canvas_background_pattern.dart';

/// How far a copy goes from where its original is (복제, a second paste).
const copyNudge = KitTokens.copyNudge;

/// [picked] as a fragment, its pictures' bytes read now: a picture of an
/// open note is often its asset file, which saving that note numbers again.
Future<InkFragment> fragmentOf(SelectResult picked) async {
  final assets = OrderedAssetCache();
  final images = [for (final image in picked.images) image.toJson(assets)];
  return InkFragment(
    strokes: [for (final stroke in picked.strokes) stroke.toJson()],
    images: images,
    imageBytes: [
      for (var i = 0; i < assets.length; i++)
        Uint8List.fromList(await assets.getBytes(i)),
    ],
    textBoxes: [for (final box in picked.textBoxes) box.toJson()],
    // the boxes as drawn: one growing with its text has no height in JSON
    bounds: selectionArea(picked) ?? Rect.zero,
  );
}

/// Puts copies of [fragment]'s things on [page] (the note's page
/// [pageIndex]), the middle of their rectangle at [centre], and returns them
/// as the lasso holds them. Each picture gets an id from [nextImageId] and
/// its bytes in memory (saving the note writes them as its own), each box a
/// new id. The fragment stays as it was, to be placed again.
SelectResult placeFragment(
  InkFragment fragment,
  EditorPage page,
  Offset centre, {
  required int pageIndex,
  required String sbnPath,
  required AssetCache assets,
  required int Function() nextImageId,
}) {
  final shift = centre - fragment.bounds.center;
  Map<String, dynamic> onThisPage(Map<String, dynamic> json) =>
      (copyJson(json) as Map<String, dynamic>)..['i'] = pageIndex;

  final strokes = [
    for (final json in fragment.strokes)
      Stroke.fromJson(
        onThisPage(json),
        fileVersion: InkFragment.version,
        pageIndex: pageIndex,
        page: page,
      )..shift(shift),
  ];
  final images = [
    for (final json in fragment.images)
      EditorImage.fromJson(
          onThisPage(json),
          inlineAssets: fragment.imageBytes,
          sbnPath: sbnPath,
          assetCache: assets,
        )
        ..id = nextImageId()
        ..pageSize = page.size,
  ];
  for (final image in images) {
    image.dstRect = image.dstRect.shift(shift);
  }
  final boxes = <TextBox>[];
  for (final json in fragment.textBoxes) {
    final read = TextBox.fromJson(copyJson(json));
    if (read == null) continue;
    boxes.add(
      read.copyWith(newIdentity: true)
        ..shiftBy(Rect.fromLTRB(shift.dx, shift.dy, shift.dx, shift.dy)),
    );
    read.dispose();
  }

  page.strokes.addAll(strokes);
  page.images.addAll(images);
  page.textBoxes.addAll(boxes);
  return SelectResult(
    pageIndex: pageIndex,
    strokes: strokes,
    images: images,
    textBoxes: boxes,
    path: Path()..addRect(fragment.bounds.shift(shift)),
  );
}

/// A PNG of [fragment] on a blank page just round it, two pixels a unit.
Future<Uint8List?> fragmentPng(InkFragment fragment) async {
  const margin = 8.0;
  final size = fragment.bounds.size + const Offset(margin * 2, margin * 2);
  final page = EditorPage(size: size);
  final note = EditorCoreInfo(filePath: '')
    ..backgroundPattern = CanvasBackgroundPattern.none
    ..pages.add(page);
  try {
    placeFragment(
      fragment,
      page,
      size.center(Offset.zero),
      pageIndex: 0,
      sbnPath: '',
      assets: note.assetCache,
      nextImageId: () => note.nextImageId++,
    );
    final image = await EditorExporter.screenshotPage(
      coreInfo: note,
      pageIndex: 0,
      rasterizeAllStrokes: true,
    );
    final png = await image.toByteData(format: ImageByteFormat.png);
    image.dispose();
    return png?.buffer.asUint8List();
  } finally {
    note.dispose();
  }
}
