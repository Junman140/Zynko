import 'package:control_hub/switcher_hotkeys.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'default switcher bindings cover inputs and transition actions uniquely',
    () {
      final bindings = defaultSwitcherHotkeys();

      expect(bindings.length, 21);
      expect(switcherHotkeysHaveCollisions(bindings), isFalse);
      expect(shortcutForHotkey(bindings['cut']!), isA<SingleActivator>());
      expect(shortcutForHotkey(bindings['preview:4']!), isA<SingleActivator>());
    },
  );

  test(
    'hotkey normalization is case-insensitive and canonicalizes modifiers',
    () {
      expect(normalizeHotkey('Shift + 1'), 'shift+1');
      expect(normalizeHotkey('CTRL+Alt+K'), 'ctrl+alt+k');
      expect(normalizeHotkey('Spacebar'), 'space');
      expect(normalizeHotkey(''), '');
    },
  );

  test('duplicate and unsupported hotkeys are rejected', () {
    expect(
      switcherHotkeysHaveCollisions({'cut': 'SPACE', 'mix': 'space'}),
      isTrue,
    );
    expect(() => normalizeHotkey('ctrl+'), throwsFormatException);
    expect(() => normalizeHotkey('ctrl+nope'), throwsFormatException);
  });
}
