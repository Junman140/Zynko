import 'package:flutter/material.dart';

import 'hub_controller.dart';

class CameraHealthPanel extends StatelessWidget {
  const CameraHealthPanel({
    super.key,
    required this.camera,
    required this.healthSummary,
    required this.healthColor,
  });

  final HubCamera camera;
  final String healthSummary;
  final Color healthColor;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (camera.batteryPercent != null ||
            camera.thermal != null ||
            camera.networkQuality != null ||
            camera.outputStatus != null ||
            camera.warning != null) ...[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: healthColor.withAlpha(40),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: healthColor),
            ),
            child: Row(
              children: [
                Icon(
                  healthSummary == 'Healthy'
                      ? Icons.check_circle
                      : Icons.warning_amber_rounded,
                  color: healthColor,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Health: $healthSummary',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (camera.batteryPercent != null)
                Chip(label: Text('Battery ${camera.batteryPercent}%')),
              if (camera.thermal != null)
                Chip(label: Text('Thermal ${camera.thermal}')),
              if (camera.networkQuality != null)
                Chip(label: Text('Network ${camera.networkQuality}')),
              if (camera.outputStatus != null)
                Chip(label: Text('Output ${camera.outputStatus}')),
              if (camera.warning != null)
                Chip(
                  label: Text(camera.warning!),
                  backgroundColor: Colors.orange.withAlpha(80),
                ),
              if (camera.clockSync != null)
                Chip(label: Text(camera.clockSync!.summary)),
            ],
          ),
          const SizedBox(height: 12),
        ],
        if (camera.lastStateChangeAt != null ||
            camera.lastStateSource != null) ...[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.blue.withAlpha(18),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.blue.withAlpha(120)),
            ),
            child: Row(
              children: [
                const Icon(Icons.timeline, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Telemetry: ${camera.lastStateSource ?? 'hub'} • ${camera.lastStateChangeLabel}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
      ],
    );
  }
}
