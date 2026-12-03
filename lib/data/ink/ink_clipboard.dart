import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:saber/data/ink/ink_fragment.dart';
import 'package:saber/data/user_error.dart';

/// What the system clipboard holds, told without reading it: its label, when
/// it was put there, and whether it has a picture or text.
typedef SystemClip = ({
  String? label,
  DateTime? time,
  bool hasImage,
  bool hasText,
});

/// The system clipboard's first item: a picture (PNG or JPEG, [mime]) or
/// text.
typedef SystemClipContent = ({Uint8List? image, String? mime, String? text});

/// The system clipboard, which other apps share. Reading is in two steps:
/// [describe] tells what is there without reading it (Android 12 and later
/// show a notice only when the content is read), [readContent] reads it.
abstract interface class SystemClipboardBridge {
  /// Whether there is a system clipboard to put a picture on.
  bool get available;

  /// Puts [png] (and [text] with it) on the system clipboard, under [label].
  Future<void> putImage(Uint8List png, {String? text, String? label});

  /// What is there now; null when nothing is.
  Future<SystemClip?> describe();

  /// The first item; null when nothing is there.
  Future<SystemClipContent?> readContent();
}

/// No system clipboard: an editor without an [InkClipboardScope] above it
/// (tests) pastes only what was copied in the app.
class NoSystemClipboard implements SystemClipboardBridge {
  const new();

  @override
  bool get available => false;

  @override
  Future<void> putImage(Uint8List png, {String? text, String? label}) async {}

  @override
  Future<SystemClip?> describe() async => null;

  @override
  Future<SystemClipContent?> readContent() async => null;
}

/// What a paste puts in: the lasso's [fragment], or else an outside
/// picture ([image], of [imageExtension]) or text.
typedef InkPaste = ({
  InkFragment? fragment,
  Uint8List? image,
  String? imageExtension,
  String? text,
});

/// The lasso's clipboard, one for the app: the fragment copied last, and a
/// picture of it on the system clipboard for other apps.
class InkClipboard extends ChangeNotifier {
  new({required this.bridge});

  /// The label of the clips [copy] puts on the system clipboard: a clip of
  /// ours coming back pastes the fragment, not its picture.
  static const label = 'piv-ink-fragment';

  final SystemClipboardBridge bridge;

  InkFragment? _fragment;

  /// When [_fragment] was copied: an outside clip from before then is older.
  var _copiedAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// How many copies were started: each knows its own number.
  var _copies = 0;

  /// The fragment copied last; none after the app restarts.
  InkFragment? get fragment => _fragment;

  /// Whether [dispose] was called: a copy ending after it keeps nothing.
  var _disposed = false;

  /// Keeps [fragment] and puts [png] (and [text]) on the system clipboard
  /// with [label], by the rules of [hold].
  Future<void> copy(
    InkFragment fragment, {
    Uint8List? png,
    String? text,
  }) async {
    await hold(
      () async => fragment,
      png: png == null ? null : (_) async => png,
      text: text,
    );
  }

  /// Keeps the fragment [make] gives and returns it, unless a copy started
  /// after this one (that one is newer, even when it ends first) or the
  /// clipboard was disposed meanwhile: null then. Then, if there is a system
  /// clipboard, puts the picture [png] makes of it (and [text]) there, still
  /// unless a later copy came.
  Future<InkFragment?> hold(
    Future<InkFragment> Function() make, {
    Future<Uint8List?> Function(InkFragment fragment)? png,
    String? text,
  }) async {
    final mine = ++_copies;
    final fragment = await make();
    if (mine != _copies || _disposed) return null;
    _keep(fragment);
    if (png != null && bridge.available) {
      unawaited(_putPicture(mine, fragment, png, text));
    }
    return fragment;
  }

  Future<void> _putPicture(
    int mine,
    InkFragment fragment,
    Future<Uint8List?> Function(InkFragment fragment) png,
    String? text,
  ) async {
    final Uint8List? bytes;
    try {
      bytes = await png(fragment);
    } catch (error, stackTrace) {
      // the fragment stays in the app only
      logUserError(error, stackTrace);
      return;
    }
    if (bytes == null || mine != _copies || _disposed) return;
    await _put(bytes, text: text, label: label);
  }

  /// Puts [png] alone on the system clipboard, with no label (a screen
  /// capture's 「복사」).
  Future<void> copyImage(Uint8List png) async {
    ++_copies;
    await _put(png);
  }

  /// What to paste: called only when 붙여넣기 is pressed, never when a menu
  /// or a bar opens. A clip with our [label] is the fragment (its picture
  /// when the app restarted and lost it); an unlabelled one copied after the
  /// fragment wins over it, at the same moment too, and one that tells no
  /// time loses. Only a clip that wins is read.
  Future<InkPaste?> read() async {
    final fragment = _fragment;
    final InkPaste? kept = fragment == null
        ? null
        : (fragment: fragment, image: null, imageExtension: null, text: null);
    final clip = await _guard(bridge.describe);
    if (clip == null || !(clip.hasImage || clip.hasText)) return kept;
    if (fragment != null) {
      if (clip.label == label) return kept;
      final time = clip.time;
      if (time == null || time.isBefore(_copiedAt)) return kept;
    }
    final content = await _guard(bridge.readContent);
    if (content?.image case final image?) {
      return (
        fragment: null,
        image: image,
        imageExtension: content?.mime == 'image/jpeg' ? '.jpg' : '.png',
        text: null,
      );
    }
    if (content?.text case final text? when text.isNotEmpty) {
      return (fragment: null, image: null, imageExtension: null, text: text);
    }
    return kept;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _keep(InkFragment fragment) {
    _fragment = fragment;
    _copiedAt = DateTime.now();
    notifyListeners();
  }

  Future<void> _put(Uint8List png, {String? text, String? label}) =>
      _guard(() => bridge.putImage(png, text: text, label: label));

  /// [call]'s result, or null when the system clipboard failed (logged).
  static Future<T?> _guard<T>(Future<T> Function() call) async {
    try {
      return await call();
    } catch (error, stackTrace) {
      logUserError(error, stackTrace);
      return null;
    }
  }
}

/// Gives the widgets below the app's [InkClipboard]. Read without listening:
/// the paste row is always on, so nothing builds again when it changes.
class InkClipboardScope extends InheritedWidget {
  const new({super.key, required this.clipboard, required super.child});

  final InkClipboard clipboard;

  static InkClipboard? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<InkClipboardScope>()?.clipboard;

  @override
  bool updateShouldNotify(InkClipboardScope oldWidget) =>
      clipboard != oldWidget.clipboard;
}
