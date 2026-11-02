import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

const switcherHotkeyActions = <String, String>{
  'program:1': 'Select program input 1',
  'program:2': 'Select program input 2',
  'program:3': 'Select program input 3',
  'program:4': 'Select program input 4',
  'program:5': 'Select program input 5',
  'program:6': 'Select program input 6',
  'program:7': 'Select program input 7',
  'program:8': 'Select program input 8',
  'program:9': 'Select program input 9',
  'preview:1': 'Select preview input 1',
  'preview:2': 'Select preview input 2',
  'preview:3': 'Select preview input 3',
  'preview:4': 'Select preview input 4',
  'preview:5': 'Select preview input 5',
  'preview:6': 'Select preview input 6',
  'preview:7': 'Select preview input 7',
  'preview:8': 'Select preview input 8',
  'preview:9': 'Select preview input 9',
  'cut': 'Cut to program',
  'mix': 'Mix to program',
  'fade': 'Fade to black',
};

Map<String, String> defaultSwitcherHotkeys() => {
  for (var input = 1; input <= 9; input++) 'program:$input': '$input',
  for (var input = 1; input <= 9; input++) 'preview:$input': 'shift+$input',
  'cut': 'space',
  'mix': 'enter',
  'fade': 'b',
};

/// Returns a normalized accelerator string; an empty value disables a binding.
String normalizeHotkey(String value) {
  final trimmed = value.trim().toLowerCase().replaceAll(' ', '');
  if (trimmed.isEmpty) return '';
  final tokens = trimmed.split('+');
  final modifiers = <String>{};
  String? key;
  for (final token in tokens) {
    if (const {'shift', 'ctrl', 'alt', 'meta'}.contains(token)) {
      if (!modifiers.add(token)) {
        throw FormatException('Repeated hotkey modifier: $token');
      }
    } else if (token.isNotEmpty && key == null) {
      key = _normalizeKey(token);
    } else {
      throw FormatException('Invalid hotkey: $value');
    }
  }
  if (key == null) throw FormatException('Hotkey requires a key: $value');
  final ordered = [
    for (final modifier in const ['ctrl', 'alt', 'meta', 'shift'])
      if (modifiers.contains(modifier)) modifier,
    key,
  ];
  return ordered.join('+');
}

String _normalizeKey(String key) {
  if (key == 'spacebar' || key == 'space') return 'space';
  if (key == 'return' || key == 'enter') return 'enter';
  if (RegExp(r'^[a-z]$').hasMatch(key) || RegExp(r'^[0-9]$').hasMatch(key)) {
    return key;
  }
  if (RegExp(r'^f([1-9]|1[0-2])$').hasMatch(key)) return key;
  throw FormatException('Unsupported hotkey key: $key');
}

bool switcherHotkeysHaveCollisions(Map<String, String> bindings) {
  final used = <String>{};
  for (final value in bindings.values) {
    final normalized = normalizeHotkey(value);
    if (normalized.isNotEmpty && !used.add(normalized)) return true;
  }
  return false;
}

ShortcutActivator? shortcutForHotkey(String value) {
  final normalized = normalizeHotkey(value);
  if (normalized.isEmpty) return null;
  final parts = normalized.split('+');
  final keyName = parts.last;
  final key = _logicalKey(keyName);
  return SingleActivator(
    key,
    control: parts.contains('ctrl'),
    alt: parts.contains('alt'),
    meta: parts.contains('meta'),
    shift: parts.contains('shift'),
  );
}

LogicalKeyboardKey _logicalKey(String key) {
  if (key == 'space') return LogicalKeyboardKey.space;
  if (key == 'enter') return LogicalKeyboardKey.enter;
  if (key.length == 1 && RegExp(r'^[0-9]$').hasMatch(key)) {
    return switch (key) {
      '0' => LogicalKeyboardKey.digit0,
      '1' => LogicalKeyboardKey.digit1,
      '2' => LogicalKeyboardKey.digit2,
      '3' => LogicalKeyboardKey.digit3,
      '4' => LogicalKeyboardKey.digit4,
      '5' => LogicalKeyboardKey.digit5,
      '6' => LogicalKeyboardKey.digit6,
      '7' => LogicalKeyboardKey.digit7,
      '8' => LogicalKeyboardKey.digit8,
      _ => LogicalKeyboardKey.digit9,
    };
  }
  if (key.length == 1 && RegExp(r'^[a-z]$').hasMatch(key)) {
    final letterIds = <String, LogicalKeyboardKey>{
      'a': LogicalKeyboardKey.keyA,
      'b': LogicalKeyboardKey.keyB,
      'c': LogicalKeyboardKey.keyC,
      'd': LogicalKeyboardKey.keyD,
      'e': LogicalKeyboardKey.keyE,
      'f': LogicalKeyboardKey.keyF,
      'g': LogicalKeyboardKey.keyG,
      'h': LogicalKeyboardKey.keyH,
      'i': LogicalKeyboardKey.keyI,
      'j': LogicalKeyboardKey.keyJ,
      'k': LogicalKeyboardKey.keyK,
      'l': LogicalKeyboardKey.keyL,
      'm': LogicalKeyboardKey.keyM,
      'n': LogicalKeyboardKey.keyN,
      'o': LogicalKeyboardKey.keyO,
      'p': LogicalKeyboardKey.keyP,
      'q': LogicalKeyboardKey.keyQ,
      'r': LogicalKeyboardKey.keyR,
      's': LogicalKeyboardKey.keyS,
      't': LogicalKeyboardKey.keyT,
      'u': LogicalKeyboardKey.keyU,
      'v': LogicalKeyboardKey.keyV,
      'w': LogicalKeyboardKey.keyW,
      'x': LogicalKeyboardKey.keyX,
      'y': LogicalKeyboardKey.keyY,
      'z': LogicalKeyboardKey.keyZ,
    };
    return letterIds[key]!;
  }
  final functionKey = int.parse(key.substring(1));
  return switch (functionKey) {
    1 => LogicalKeyboardKey.f1,
    2 => LogicalKeyboardKey.f2,
    3 => LogicalKeyboardKey.f3,
    4 => LogicalKeyboardKey.f4,
    5 => LogicalKeyboardKey.f5,
    6 => LogicalKeyboardKey.f6,
    7 => LogicalKeyboardKey.f7,
    8 => LogicalKeyboardKey.f8,
    9 => LogicalKeyboardKey.f9,
    10 => LogicalKeyboardKey.f10,
    11 => LogicalKeyboardKey.f11,
    _ => LogicalKeyboardKey.f12,
  };
}
