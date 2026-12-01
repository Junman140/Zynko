import 'package:flutter/material.dart';

import 'hub_controller.dart';
import 'profile_application_dialogs.dart';

class CameraProfileControls extends StatelessWidget {
  const CameraProfileControls({
    super.key,
    required this.controller,
    required this.camera,
    required this.profiles,
    required this.selectedProfileId,
    required this.onProfileSelected,
  });

  final HubController controller;
  final HubCamera camera;
  final List<HubProfile> profiles;
  final String? selectedProfileId;
  final ValueChanged<String?> onProfileSelected;

  @override
  Widget build(BuildContext context) {
    if (profiles.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          Expanded(
            child: DropdownButtonFormField<String>(
              initialValue: selectedProfileId,
              decoration: const InputDecoration(
                labelText: 'Saved profile',
                isDense: true,
              ),
              items: [
                for (final profile in profiles)
                  DropdownMenuItem<String>(
                    value: profile.id,
                    child: Text(profile.name),
                  ),
              ],
              onChanged: onProfileSelected,
            ),
          ),
          const SizedBox(width: 12),
          FilledButton.tonal(
            onPressed: selectedProfileId == null
                ? null
                : () async {
                    final targets = await confirmProfileTargets(
                      context,
                      [camera],
                      [camera.cameraId],
                    );
                    if (!context.mounted ||
                        targets == null ||
                        targets.isEmpty) {
                      return;
                    }
                    final applied = await controller.applyProfile(
                      selectedProfileId!,
                      cameraIds: targets,
                    );
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            profileResultSummary(controller, targets, applied),
                          ),
                        ),
                      );
                    }
                  },
            child: const Text('Apply profile'),
          ),
        ],
      ),
    );
  }
}
