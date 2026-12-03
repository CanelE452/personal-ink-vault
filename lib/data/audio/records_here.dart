import 'dart:io';

/// Set by tests only: whether this device records ([recordsHere]), true
/// or false for Android or not; null asks the platform.
bool? debugRecordsOnAndroid;

/// Whether this device records a note: Android only (supplement design). The
/// editor's audio and the infinite note's toolbar both ask it.
bool get recordsHere => debugRecordsOnAndroid ?? Platform.isAndroid;
