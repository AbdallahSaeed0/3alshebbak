import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// How long a copied card detail stays on the clipboard.
const clipLifetime = Duration(seconds: 45);

const _device = MethodChannel('shebbak/device');
Timer? _clear;

/// Copies a card detail for pasting on a payment page, then takes it off the
/// clipboard after [clipLifetime]. On Android it's marked sensitive, so the
/// copy preview hides it and keyboards keeping a clipboard history (Gboard,
/// Samsung's) are asked to leave it out.
Future<void> copySecret(String text) async {
  var marked = false;
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    try {
      marked =
          await _device.invokeMethod<bool>('copySensitive', {'text': text}) ??
          false;
    } catch (_) {}
  }
  if (!marked) await Clipboard.setData(ClipboardData(text: text));
  _clear?.cancel();
  _clear = Timer(clipLifetime, () => clearSecret(text));
}

/// Takes [text] off the clipboard now. Android checks it's still what's
/// there; iPhone can't look without asking, so it empties the clipboard.
Future<void> clearSecret(String text) async {
  _clear?.cancel();
  _clear = null;
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    try {
      await _device.invokeMethod<bool>('clearClip', {'text': text});
      return;
    } catch (_) {}
  }
  await Clipboard.setData(const ClipboardData(text: ''));
}
