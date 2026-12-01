import 'package:flutter/material.dart';

import 'switcher_hotkeys.dart';

Future<Map<String, String>?> showHubHotkeyEditor(
  BuildContext context, {
  required Map<String, String> currentHotkeys,
}) {
  final candidate = Map<String, String>.from(currentHotkeys);
  String? validationError;

  return showDialog<Map<String, String>>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setDialogState) => AlertDialog(
        title: const Text('Switcher hotkeys'),
        content: SizedBox(
          width: 480,
          height: 520,
          child: Column(
            children: [
              const Text(
                'Use keys such as 1, Shift+1, Ctrl+K, Space, Enter, or B. Clear a field to disable it.',
              ),
              if (validationError != null)
                Text(
                  validationError!,
                  style: const TextStyle(color: Colors.orangeAccent),
                ),
              Expanded(
                child: ListView(
                  children: [
                    for (final entry in switcherHotkeyActions.entries)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: TextFormField(
                          key: ValueKey('hotkey-${entry.key}'),
                          initialValue: candidate[entry.key] ?? '',
                          onChanged: (value) => candidate[entry.key] = value,
                          decoration: InputDecoration(
                            labelText: entry.value,
                            hintText: 'Unassigned',
                            isDense: true,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              try {
                final normalized = <String, String>{
                  for (final entry in candidate.entries)
                    entry.key: normalizeHotkey(entry.value),
                };
                if (switcherHotkeysHaveCollisions(normalized)) {
                  setDialogState(
                    () =>
                        validationError = 'Each action needs a unique hotkey.',
                  );
                  return;
                }
                Navigator.of(dialogContext).pop(normalized);
              } on FormatException catch (error) {
                setDialogState(() => validationError = error.message);
              }
            },
            child: const Text('Save hotkeys'),
          ),
        ],
      ),
    ),
  );
}
