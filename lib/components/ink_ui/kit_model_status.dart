import 'package:flutter/material.dart';

import 'package:saber/components/kit/kit_tokens.dart';

/// What the app says while a handwriting model downloads and when it ends:
/// one wording for the calendar (a thin line under its header and snack
/// bars) and for the lasso's 「글자로 바꾸기」 (the editor's line and notice).
/// The language name and the failure's text come from the caller.
abstract final class KitModelStatus {
  /// The thin line that runs while a download does.
  static Widget strip() => const LinearProgressIndicator(
    key: ValueKey('handwriting-model-progress'),
    minHeight: KitTokens.modelStripHeight,
    color: KitTokens.accent,
    backgroundColor: KitTokens.modelStripTrack,
    semanticsLabel: '손글씨 모델을 받는 중',
  );

  /// The download of the model of [languageName] has begun.
  static String busy(String languageName) => '$languageName 손글씨 모델을 받는 중입니다.';

  /// A download ended well, and what its action is called.
  static const done = '손글씨 모델을 받았습니다';
  static const convert = '글자로 바꾸기';

  /// A download ended badly for [reason], and what its action is called.
  static String failed(String reason) => '손글씨 모델을 받지 못했습니다: $reason';
  static const retry = '다시 받기';
}
