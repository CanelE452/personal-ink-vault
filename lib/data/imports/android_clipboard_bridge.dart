import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:saber/data/ink/ink_clipboard.dart';

/// Android's system clipboard (channel `personal_ink_vault/clipboard`):
/// `putImage` writes the PNG under the app's files and puts it there as a
/// content address other apps can read, `describe` tells the clip's label,
/// time and kinds without reading it, `readContent` reads its first item (a
/// picture other than PNG or JPEG comes as PNG). Elsewhere there is none.
class AndroidClipboardBridge implements SystemClipboardBridge {
  const new({
    this.channel = const MethodChannel('personal_ink_vault/clipboard'),
    this.platform,
  });

  final MethodChannel channel;
  final TargetPlatform? platform;

  @override
  bool get available =>
      !kIsWeb && (platform ?? defaultTargetPlatform) == TargetPlatform.android;

  @override
  Future<void> putImage(Uint8List png, {String? text, String? label}) async {
    if (!available) return;
    await channel.invokeMethod<void>('putImage', {
      'png': png,
      'text': text,
      'label': label,
    });
  }

  @override
  Future<SystemClip?> describe() async {
    if (!available) return null;
    final clip = await channel.invokeMapMethod<String, Object?>('describe');
    if (clip == null) return null;
    final time = clip['time'];
    return (
      label: clip['label'] as String?,
      time: time is int && time > 0
          ? DateTime.fromMillisecondsSinceEpoch(time)
          : null,
      hasImage: clip['hasImage'] == true,
      hasText: clip['hasText'] == true,
    );
  }

  @override
  Future<SystemClipContent?> readContent() async {
    if (!available) return null;
    final content = await channel.invokeMapMethod<String, Object?>(
      'readContent',
    );
    if (content == null) return null;
    final image = content['image'];
    return (
      image: image is Uint8List ? image : null,
      mime: content['mime'] as String?,
      text: content['text'] as String?,
    );
  }
}
