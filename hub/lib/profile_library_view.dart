import 'package:flutter/material.dart';

import 'hub_controller.dart';
import 'profile_application_dialogs.dart';

Future<void> _editProfileCameraTrims(
  BuildContext context,
  HubController controller,
  HubProfile profile,
  List<HubCamera> cameras,
) async {
  if (cameras.isEmpty) return;
  final edits = Map<String, ProfileCameraTrim>.from(profile.cameraTrims);
  var selectedCameraId = cameras.first.cameraId;
  var current = edits[selectedCameraId] ?? const ProfileCameraTrim();
  var evOffset = current.evOffset;
  var wbKelvinOffset = current.wbKelvinOffset;

  void saveCurrent() {
    final trim = ProfileCameraTrim(
      evOffset: evOffset,
      wbKelvinOffset: wbKelvinOffset,
    );
    if (trim.isZero) {
      edits.remove(selectedCameraId);
    } else {
      edits[selectedCameraId] = trim;
    }
  }

  final updated = await showDialog<Map<String, ProfileCameraTrim>>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: Text('${profile.name} camera trims'),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Offsets are added to this profile’s EV and white-balance values for the selected camera.',
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: selectedCameraId,
                decoration: const InputDecoration(
                  labelText: 'Camera',
                  isDense: true,
                ),
                items: [
                  for (final camera in cameras)
                    DropdownMenuItem(
                      value: camera.cameraId,
                      child: Text(camera.name),
                    ),
                ],
                onChanged: (value) {
                  if (value == null) return;
                  setState(() {
                    saveCurrent();
                    selectedCameraId = value;
                    current = edits[value] ?? const ProfileCameraTrim();
                    evOffset = current.evOffset;
                    wbKelvinOffset = current.wbKelvinOffset;
                  });
                },
              ),
              const SizedBox(height: 16),
              Text(
                'Exposure trim ${evOffset >= 0 ? '+' : ''}${evOffset.toStringAsFixed(1)} EV',
              ),
              Slider(
                value: evOffset,
                min: -3,
                max: 3,
                divisions: 60,
                onChanged: (value) => setState(() => evOffset = value),
              ),
              Text(
                'White-balance trim ${wbKelvinOffset >= 0 ? '+' : ''}${wbKelvinOffset.round()} K',
              ),
              Slider(
                value: wbKelvinOffset,
                min: -1500,
                max: 1500,
                divisions: 120,
                onChanged: (value) => setState(() => wbKelvinOffset = value),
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
              saveCurrent();
              Navigator.of(dialogContext).pop(edits);
            },
            child: const Text('Save trims'),
          ),
        ],
      ),
    ),
  );
  if (updated != null) {
    final operation = await controller.setProfileCameraTrims(
      profile.id,
      updated,
    );
    if (context.mounted) showProfileOperationFailure(context, operation);
  }
}

class ProfileLibraryView extends StatelessWidget {
  const ProfileLibraryView({
    super.key,
    required this.controller,
    required this.cameras,
    required this.profiles,
    required this.selectedCameraId,
    required this.onSelectCamera,
  });

  final HubController controller;
  final List<HubCamera> cameras;
  final List<HubProfile> profiles;
  final String? selectedCameraId;
  final ValueChanged<String> onSelectCamera;

  @override
  Widget build(BuildContext context) {
    final target =
        selectedCameraId ?? (cameras.isEmpty ? null : cameras.first.cameraId);
    final fieldsSummary = target == null
        ? 'No camera selected'
        : 'Target: ${cameras.firstWhere((cam) => cam.cameraId == target).name}';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Saved profiles', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        if (target != null) Text(fieldsSummary),
        const SizedBox(height: 12),
        Expanded(
          child: profiles.isEmpty
              ? const Center(
                  child: Text(
                    'No saved profiles yet. Connect a camera and save a profile from its controls.',
                  ),
                )
              : ListView.separated(
                  itemCount: profiles.length,
                  separatorBuilder: (context, index) =>
                      const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final profile = profiles[index];
                    final fieldsText = profile.fields.keys.isEmpty
                        ? 'No fields selected'
                        : profile.fields.keys.join(', ');
                    final subtitleParts = <String>[fieldsText];
                    if (profile.lutSha256 != null) {
                      subtitleParts.add(
                        'LUT ${profile.lutSha256!.substring(0, 12)}',
                      );
                    }
                    if (profile.cameraTrims.isNotEmpty) {
                      subtitleParts.add(
                        '${profile.cameraTrims.length} camera trim${profile.cameraTrims.length == 1 ? '' : 's'}',
                      );
                    }
                    final profileSubtitle = subtitleParts.join(' • ');
                    return Card(
                      child: ListTile(
                        title: Text(profile.name),
                        subtitle: Text(profileSubtitle),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (cameras.isNotEmpty)
                              IconButton(
                                tooltip: 'Edit per-camera trims',
                                onPressed: () => _editProfileCameraTrims(
                                  context,
                                  controller,
                                  profile,
                                  cameras,
                                ),
                                icon: const Icon(Icons.tune),
                              ),
                            if (target != null)
                              TextButton(
                                onPressed: () async {
                                  final safeTargets =
                                      await confirmProfileTargets(
                                        context,
                                        cameras,
                                        [target],
                                      );
                                  if (!context.mounted ||
                                      safeTargets == null ||
                                      safeTargets.isEmpty) {
                                    return;
                                  }
                                  final applied = await controller.applyProfile(
                                    profile.id,
                                    cameraIds: safeTargets,
                                  );
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          profileResultSummary(
                                            controller,
                                            safeTargets,
                                            applied,
                                          ),
                                        ),
                                      ),
                                    );
                                  }
                                },
                                child: const Text('Apply'),
                              ),
                            if (cameras.length > 1)
                              TextButton(
                                onPressed: () async {
                                  final requestedTargets = cameras
                                      .map((cam) => cam.cameraId)
                                      .toList(growable: false);
                                  final safeTargets =
                                      await confirmProfileTargets(
                                        context,
                                        cameras,
                                        requestedTargets,
                                      );
                                  if (!context.mounted ||
                                      safeTargets == null ||
                                      safeTargets.isEmpty) {
                                    return;
                                  }
                                  final applied = await controller.applyProfile(
                                    profile.id,
                                    cameraIds: safeTargets,
                                  );
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          profileResultSummary(
                                            controller,
                                            safeTargets,
                                            applied,
                                          ),
                                        ),
                                      ),
                                    );
                                  }
                                },
                                child: const Text('Apply to all'),
                              ),
                            IconButton(
                              onPressed: () async {
                                final operation = await controller
                                    .deleteProfile(profile.id);
                                if (context.mounted) {
                                  showProfileOperationFailure(
                                    context,
                                    operation,
                                  );
                                }
                              },
                              icon: const Icon(Icons.delete_outline),
                              tooltip: 'Delete profile',
                            ),
                          ],
                        ),
                        onTap: target == null
                            ? null
                            : () => onSelectCamera(target),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
