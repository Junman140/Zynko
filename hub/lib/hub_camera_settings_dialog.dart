import 'package:flutter/material.dart';

import 'hub_controller.dart';
import 'selected_camera_panel.dart';

/// Camera settings surface hosted by the dashboard's modal route.
class HubCameraSettingsDialog extends StatelessWidget {
  const HubCameraSettingsDialog({
    super.key,
    required this.controller,
    required this.camera,
    required this.profiles,
    required this.hubProto,
  });

  final HubController controller;
  final HubCamera camera;
  final List<HubProfile> profiles;
  final int hubProto;

  @override
  Widget build(BuildContext context) => Dialog(
    child: SizedBox(
      width: 760,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    camera.name,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  tooltip: 'Close camera settings',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            SelectedCameraPanel(
              controller: controller,
              camera: camera,
              profiles: profiles,
              hubProto: hubProto,
            ),
          ],
        ),
      ),
    ),
  );
}
