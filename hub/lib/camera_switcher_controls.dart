import 'package:flutter/material.dart';

import 'hub_controller.dart';

class CameraSwitcherControls extends StatelessWidget {
  const CameraSwitcherControls({
    super.key,
    required this.controller,
    required this.camera,
  });

  final HubController controller;
  final HubCamera camera;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: camera.linkHandle == null
                  ? null
                  : () => controller.setPreviewCamera(camera.cameraId),
              icon: const Icon(Icons.visibility),
              label: Text(
                camera.linkHandle == null
                    ? 'Preview offline'
                    : controller.isPreviewCamera(camera.cameraId)
                    ? 'Preview active'
                    : 'Set preview',
              ),
            ),
            OutlinedButton.icon(
              onPressed: camera.linkHandle == null
                  ? null
                  : () => controller.setProgramCamera(camera.cameraId),
              icon: const Icon(Icons.live_tv),
              label: Text(
                camera.linkHandle == null
                    ? 'Program offline'
                    : controller.isProgramCamera(camera.cameraId)
                    ? 'Program active'
                    : 'Set program',
              ),
            ),
            OutlinedButton.icon(
              onPressed: camera.linkHandle == null
                  ? null
                  : () =>
                        controller.cutToProgram(previewCamera: camera.cameraId),
              icon: const Icon(Icons.swap_horiz),
              label: const Text('Cut to program'),
            ),
            OutlinedButton.icon(
              onPressed: camera.linkHandle == null
                  ? null
                  : () => controller.setPreviewOnly(camera.cameraId),
              icon: const Icon(Icons.visibility_off),
              label: const Text('Preview only'),
            ),
            OutlinedButton.icon(
              onPressed: camera.linkHandle == null
                  ? null
                  : () => controller.mixToProgram(
                      previewCamera: camera.cameraId,
                      durationMs: controller.transitionDurationMs,
                    ),
              icon: const Icon(Icons.auto_awesome_motion),
              label: const Text('Mix to program'),
            ),
            OutlinedButton.icon(
              onPressed: camera.linkHandle == null
                  ? null
                  : () async {
                      final result = await controller.identifyCamera(
                        camera.cameraId,
                      );
                      result.fold(
                        success: (_) {},
                        failure: (failure) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text(failure.message)),
                          );
                        },
                      );
                    },
              icon: const Icon(Icons.flash_on),
              label: const Text('Identify'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (controller.previewCameraId == camera.cameraId)
              OutlinedButton(
                onPressed: () => controller.clearPreview(),
                child: const Text('Clear preview'),
              ),
            if (controller.programCameraId == camera.cameraId)
              OutlinedButton(
                onPressed: () => controller.moveProgramToPreview(),
                child: const Text('Move program to preview'),
              ),
            if (controller.previewCameraId != null ||
                controller.programCameraId != null)
              OutlinedButton(
                onPressed: () => controller.clearBusSelection(),
                child: const Text('Reset bus'),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ChoiceChip(
              label: const Text('Off'),
              selected: camera.tally == 'off',
              onSelected: (_) => controller.setTally(camera.cameraId, 'off'),
            ),
            ChoiceChip(
              label: const Text('Preview'),
              selected: camera.tally == 'preview',
              onSelected: (_) =>
                  controller.setTally(camera.cameraId, 'preview'),
            ),
            ChoiceChip(
              label: const Text('Program'),
              selected: camera.tally == 'program',
              onSelected: (_) =>
                  controller.setTally(camera.cameraId, 'program'),
            ),
          ],
        ),
        const SizedBox(height: 12),
      ],
    );
  }
}
