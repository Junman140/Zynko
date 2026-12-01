import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'camera_look_profile.dart';
import 'camera_runtime_state.dart';

class CameraImageSettingsView extends ConsumerWidget {
  const CameraImageSettingsView({
    super.key,
    required this.savedLooks,
    required this.activeLutSha256,
    required this.onSaveLook,
    required this.onApplyLook,
    required this.onDeleteLook,
    required this.onLoadLut,
    required this.onLutEnabled,
    required this.onLutIntensity,
    required this.onFlatMonitor,
    required this.onMonitorAid,
  });

  final List<CameraLookProfile> savedLooks;
  final String? activeLutSha256;
  final Future<void> Function() onSaveLook;
  final Future<void> Function(CameraLookProfile) onApplyLook;
  final Future<void> Function(CameraLookProfile) onDeleteLook;
  final Future<void> Function() onLoadLut;
  final Future<void> Function(bool) onLutEnabled;
  final Future<void> Function(double) onLutIntensity;
  final Future<void> Function(bool) onFlatMonitor;
  final Future<void> Function(String, bool) onMonitorAid;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final runtime = ref.watch(cameraRuntimeProvider);
    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        children: [
          Text('Looks', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          FilledButton.tonalIcon(
            onPressed: onSaveLook,
            icon: const Icon(Icons.bookmark_add_outlined),
            label: const Text('Save current look'),
          ),
          if (savedLooks.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 18),
              child: Text('Saved looks will appear here.'),
            )
          else
            for (final look in savedLooks)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.palette_outlined),
                  title: Text(look.name),
                  subtitle: Text(
                    look.lutSha256 == null
                        ? 'Camera controls'
                        : 'Camera controls and LUT',
                  ),
                  trailing: PopupMenuButton<String>(
                    tooltip: 'Look actions',
                    onSelected: (action) {
                      if (action == 'apply') unawaited(onApplyLook(look));
                      if (action == 'delete') unawaited(onDeleteLook(look));
                    },
                    itemBuilder: (context) => const [
                      PopupMenuItem(value: 'apply', child: Text('Apply')),
                      PopupMenuItem(value: 'delete', child: Text('Delete')),
                    ],
                  ),
                  onTap: () => unawaited(onApplyLook(look)),
                ),
              ),
          const Divider(height: 28),
          Text('Color', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.color_lens_outlined),
                  title: Text(
                    runtime.cubeLut == null
                        ? 'No LUT loaded'
                        : 'Cube LUT · ${runtime.cubeLut!.size}³',
                  ),
                  subtitle: activeLutSha256 == null
                      ? null
                      : Text(
                          'Saved with current look · ${activeLutSha256!.substring(0, activeLutSha256!.length.clamp(0, 12))}',
                        ),
                  trailing: IconButton(
                    tooltip: 'Load .cube LUT',
                    onPressed: onLoadLut,
                    icon: const Icon(Icons.folder_open_outlined),
                  ),
                ),
                SwitchListTile(
                  title: const Text('Enable LUT'),
                  value: runtime.lutEnabled,
                  onChanged: runtime.cubeLut == null ? null : onLutEnabled,
                ),
                if (runtime.cubeLut != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Intensity · ${(runtime.lutIntensity * 100).round()}%',
                        ),
                        Slider(
                          value: runtime.lutIntensity.clamp(0, 1),
                          min: 0,
                          max: 1,
                          onChanged: onLutIntensity,
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          Card(
            child: Column(
              children: [
                SwitchListTile(
                  title: const Text('Flat monitor'),
                  subtitle: const Text(
                    'View a neutral image while the LUT is applied to output.',
                  ),
                  value: runtime.flatMonitor,
                  onChanged: onFlatMonitor,
                ),
                const Divider(height: 1),
                SwitchListTile(
                  title: const Text('Exposure zebra'),
                  value: runtime.zebraEnabled,
                  onChanged: (value) => onMonitorAid('zebra', value),
                ),
                SwitchListTile(
                  title: const Text('Focus peaking'),
                  value: runtime.peakingEnabled,
                  onChanged: (value) => onMonitorAid('peaking', value),
                ),
                SwitchListTile(
                  title: const Text('Framing grid'),
                  value: runtime.gridEnabled,
                  onChanged: (value) => onMonitorAid('grid', value),
                ),
                SwitchListTile(
                  title: const Text('Histogram'),
                  value: runtime.histogramEnabled,
                  onChanged: (value) => onMonitorAid('histogram', value),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
