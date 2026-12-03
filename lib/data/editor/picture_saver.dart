import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:saver_gallery/saver_gallery.dart';

/// Puts the picture [png] named [fileName] somewhere the user keeps
/// pictures and says whether it went into the device's photo library;
/// throws, with the reason, when it could not be saved.
typedef PictureSaver = Future<bool> Function(Uint8List png, String fileName);

/// [at] as 20261203-142501.
String pictureStamp(DateTime at) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${at.year}${two(at.month)}${two(at.day)}-'
      '${two(at.hour)}${two(at.minute)}${two(at.second)}';
}

/// A 화면 캡처 picture's file name: [title], then the time now.
String pictureName(String title) => '$title ${pictureStamp(DateTime.now())}.png';

/// The device's photo library, in the app's album, as the page PNG export
/// saves (FileManager.exportFile): true once it is in; a failure throws
/// SaverGallery's reason. That export asks no permission (its check grants
/// always), so neither does this; a refusal comes back as SaverGallery's
/// failure. A computer has no photo library: it asks where to save the
/// picture and says false, saved there or cancelled.
Future<bool> savePictureToGallery(Uint8List png, String fileName) async {
  if (!Platform.isAndroid && !Platform.isIOS) {
    await FilePicker.saveFile(
      fileName: fileName,
      initialDirectory: (await getDownloadsDirectory())?.path,
      type: FileType.custom,
      allowedExtensions: [fileName.split('.').last],
      bytes: png,
    );
    return false;
  }
  final result = await SaverGallery.saveImage(
    png,
    fileName: fileName,
    albumPath: 'PersonalInkVault',
    skipIfExists: true,
  );
  if (!result.isSuccess) {
    throw StateError('사진 보관함에 저장하지 못했습니다. ${result.errorMessage ?? ''}'.trim());
  }
  return true;
}
