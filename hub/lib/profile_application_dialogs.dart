import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:zynko_shared/zynko_shared.dart';

import 'hub_controller.dart';

Future<void> saveCameraProfileDialog(
  BuildContext context,
  HubController controller,
  HubCamera cam,
) async {
  final state = cam.stateJson == null
      ? <String, dynamic>{}
      : Map<String, dynamic>.from(jsonDecode(cam.stateJson!) as Map);
  if (state.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('No camera state to save yet.')),
    );
    return;
  }

  final nameController = TextEditingController(text: '${cam.name} profile');
  final selected = <String, bool>{
    for (final key in state.keys.toList()..sort()) key: true,
  };
  String? lutSha256;

  final result = await showDialog<_SavedProfileDraft?>(
    context: context,
    builder: (dialogContext) {
      return StatefulBuilder(
        builder: (context, setState) {
          return AlertDialog(
            title: const Text('Save profile'),
            content: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameController,
                    decoration: const InputDecoration(
                      labelText: 'Profile name',
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: Text('Fields to include'),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final key in state.keys.toList()..sort())
                        FilterChip(
                          label: Text(key),
                          selected: selected[key] ?? false,
                          onSelected: (value) => setState(() {
                            selected[key] = value;
                          }),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      onPressed: () async {
                        final file = await FilePicker.pickFile(
                          type: FileType.custom,
                          allowedExtensions: const ['cube'],
                        );
                        if (file == null) return;
                        final bytes = await file.readAsBytes();
                        final hash =
                            await (await ContentAddressedAssetStore.forApplication(
                              pathSegments: const ['zynko', 'luts'],
                              extension: 'cube',
                            )).save(bytes);
                        if (context.mounted) {
                          setState(() => lutSha256 = hash);
                        }
                      },
                      icon: const Icon(Icons.upload_file),
                      label: Text(
                        lutSha256 == null
                            ? 'Attach .cube LUT'
                            : 'LUT ${lutSha256!.substring(0, 12)} attached',
                      ),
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
                  final chosen = <String, dynamic>{
                    for (final entry in state.entries)
                      if (selected[entry.key] ?? false) entry.key: entry.value,
                  };
                  if (chosen.isEmpty && lutSha256 == null) {
                    ScaffoldMessenger.of(dialogContext).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Select at least one field or attach a LUT.',
                        ),
                      ),
                    );
                    return;
                  }
                  Navigator.of(dialogContext).pop(
                    _SavedProfileDraft(
                      name: nameController.text,
                      fields: chosen,
                      lutSha256: lutSha256,
                    ),
                  );
                },
                child: const Text('Save'),
              ),
            ],
          );
        },
      );
    },
  );

  if (result == null) return;
  final operation = await controller.saveProfile(
    result.name,
    fields: result.fields,
    lutSha256: result.lutSha256,
  );
  if (context.mounted) showProfileOperationFailure(context, operation);
}

void showProfileOperationFailure(
  BuildContext context,
  ZynkoResult<void> result,
) {
  result.fold<void>(
    success: (_) {},
    failure: (failure) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(failure.message)));
    },
  );
}

class _SavedProfileDraft {
  const _SavedProfileDraft({
    required this.name,
    required this.fields,
    this.lutSha256,
  });

  final String name;
  final Map<String, dynamic> fields;
  final String? lutSha256;
}

String profileResultSummary(
  HubController controller,
  Iterable<String> targets,
  ZynkoResult<HubProfileApplicationReport> operation,
) => operation.fold(
  failure: (failure) => failure.message,
  success: (report) {
    final outcomes = {
      for (final outcome in report.outcomes) outcome.cameraId: outcome,
    };
    final cameras = {
      for (final camera in controller.cameraList) camera.cameraId: camera,
    };
    final results = [
      for (final cameraId in targets)
        '${cameras[cameraId]?.name ?? cameraId}: ${outcomes[cameraId]?.summary ?? cameras[cameraId]?.profileResult ?? 'Not applied'}',
    ];
    return results.isEmpty ? 'No cameras selected.' : results.join(' • ');
  },
);

Future<List<String>?> confirmProfileTargets(
  BuildContext context,
  List<HubCamera> cameras,
  List<String> targetIds,
) async {
  final targets = cameras
      .where((camera) => targetIds.contains(camera.cameraId))
      .toList(growable: false);
  final onProgram = targets.where((camera) => camera.tally == 'program');
  if (onProgram.isEmpty) return targetIds;
  if (targetIds.length == 1) {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Apply profile to program camera?'),
        content: Text(
          '${onProgram.first.name} is on program. Exposure and white-balance changes will be visible.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Apply'),
          ),
        ],
      ),
    );
    return confirmed == true ? targetIds : null;
  }

  final nonProgramIds = targets
      .where((camera) => camera.tally != 'program')
      .map((camera) => camera.cameraId)
      .toList(growable: false);
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Apply profile to selected cameras?'),
      content: Text(
        '${onProgram.map((camera) => camera.name).join(', ')} ${onProgram.length == 1 ? 'is' : 'are'} on program. Applying the profile may make visible changes.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('Cancel'),
        ),
        if (nonProgramIds.isNotEmpty)
          OutlinedButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Apply non-program only'),
          ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('Apply to all'),
        ),
      ],
    ),
  );
  if (confirmed == null) return null;
  return confirmed ? targetIds : nonProgramIds;
}
