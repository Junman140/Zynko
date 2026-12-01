import 'package:flutter/material.dart';
import 'package:zynko_shared/zynko_shared.dart';

import 'camera_control_sheet.dart';
import 'camera_image_settings_view.dart';
import 'camera_look_profile.dart';
import 'camera_ndi_output_session.dart';
import 'camera_runtime_state.dart';
import 'camera_shell_platform.dart';

/// Camera settings route, assembled from focused controls and settings views.
class CameraSettingsRoute extends StatefulWidget {
  const CameraSettingsRoute({
    super.key,
    required this.runtime,
    required this.platform,
    this.logger,
    required this.savedLooks,
    required this.activeLutSha256,
    required this.ndiMaxLongEdge,
    required this.ndiOutput,
    required this.running,
    required this.busy,
    required this.onRoleChange,
    required this.onStartCamera,
    required this.onStopCamera,
    required this.onNdiResolution,
    required this.onApplied,
    required this.onSaveLook,
    required this.onApplyLook,
    required this.onDeleteLook,
    required this.onLoadLut,
    required this.onLutEnabled,
    required this.onLutIntensity,
    required this.onFlatMonitor,
    required this.onMonitorAid,
    required this.onExportSupportBundle,
  });

  final CameraRuntimeState runtime;
  final CameraShellPlatform platform;
  final ZynkoLogger? logger;
  final List<CameraLookProfile> Function() savedLooks;
  final String? Function() activeLutSha256;
  final int ndiMaxLongEdge;
  final CameraNdiOutputSession ndiOutput;
  final bool running;
  final bool busy;
  final ValueChanged<String>? onRoleChange;
  final VoidCallback onStartCamera;
  final VoidCallback onStopCamera;
  final ValueChanged<int> onNdiResolution;
  final Future<void> Function(
    Map<String, dynamic> applied,
    Map<String, dynamic> requested,
  )
  onApplied;
  final Future<void> Function() onSaveLook;
  final Future<void> Function(CameraLookProfile) onApplyLook;
  final Future<void> Function(CameraLookProfile) onDeleteLook;
  final Future<void> Function() onLoadLut;
  final Future<void> Function(bool) onLutEnabled;
  final Future<void> Function(double) onLutIntensity;
  final Future<void> Function(bool) onFlatMonitor;
  final Future<void> Function(String, bool) onMonitorAid;
  final Future<void> Function() onExportSupportBundle;

  @override
  State<CameraSettingsRoute> createState() => _CameraSettingsRouteState();
}

class _CameraSettingsRouteState extends State<CameraSettingsRoute> {
  @override
  Widget build(BuildContext context) {
    final runtime = widget.runtime;
    final capabilities = runtime.capabilities;
    if (capabilities == null) return const SizedBox.shrink();
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Settings'),
          actions: [
            if (widget.onRoleChange != null)
              PopupMenuButton<String>(
                tooltip: 'Switch app mode',
                onSelected: widget.onRoleChange,
                itemBuilder: (context) => const [
                  PopupMenuItem(value: 'camera', child: Text('Camera mode')),
                  PopupMenuItem(
                    value: 'controller',
                    child: Text('Controller mode'),
                  ),
                ],
                icon: const Icon(Icons.switch_account),
              ),
            IconButton(
              tooltip: widget.running ? 'Stop camera' : 'Start camera',
              onPressed: widget.busy
                  ? null
                  : widget.running
                  ? widget.onStopCamera
                  : widget.onStartCamera,
              icon: Icon(widget.running ? Icons.stop : Icons.play_arrow),
            ),
          ],
          bottom: const TabBar(
            tabs: [
              Tab(icon: Icon(Icons.camera_alt_outlined), text: 'Camera'),
              Tab(icon: Icon(Icons.color_lens_outlined), text: 'Image'),
              Tab(icon: Icon(Icons.cast), text: 'Output'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            CameraControlSheet(
              asPage: true,
              platform: widget.platform,
              logger: widget.logger,
              capabilities: capabilities,
              actualValues: runtime.actualValues,
              formatsByLens: Map<String, dynamic>.from(
                runtime.diagnostics['formats_by_lens'] as Map? ?? const {},
              ),
              isOnProgram: runtime.tally,
              stabilizationAvailable:
                  runtime.diagnostics['stabilization_available'] == true,
              aeLockAvailable: runtime.diagnostics['ae_lock_available'] == true,
              awbLockAvailable:
                  runtime.diagnostics['awb_lock_available'] == true,
              tapToFocusAvailable:
                  runtime.diagnostics['tap_to_focus_available'] == true,
              focusDistanceMax:
                  (runtime.diagnostics['focus_distance_max'] as num?)
                      ?.toDouble() ??
                  1,
              onApplied: widget.onApplied,
            ),
            CameraImageSettingsView(
              savedLooks: widget.savedLooks(),
              activeLutSha256: widget.activeLutSha256(),
              onSaveLook: () async {
                await widget.onSaveLook();
                if (mounted) setState(() {});
              },
              onApplyLook: widget.onApplyLook,
              onDeleteLook: widget.onDeleteLook,
              onLoadLut: widget.onLoadLut,
              onLutEnabled: widget.onLutEnabled,
              onLutIntensity: widget.onLutIntensity,
              onFlatMonitor: widget.onFlatMonitor,
              onMonitorAid: widget.onMonitorAid,
            ),
            ListenableBuilder(
              listenable: widget.ndiOutput,
              builder: (context, _) => _OutputSettings(
                maxLongEdge: widget.ndiMaxLongEdge,
                fps: widget.ndiOutput.ndiFps,
                width: widget.ndiOutput.ndiWidth,
                height: widget.ndiOutput.ndiHeight,
                sendError: widget.ndiOutput.ndiSendError,
                onResolutionChanged: widget.onNdiResolution,
                onExportSupportBundle: widget.onExportSupportBundle,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OutputSettings extends StatelessWidget {
  const _OutputSettings({
    required this.maxLongEdge,
    required this.fps,
    required this.width,
    required this.height,
    required this.sendError,
    required this.onResolutionChanged,
    required this.onExportSupportBundle,
  });

  final int maxLongEdge;
  final int fps;
  final int width;
  final int height;
  final String? sendError;
  final ValueChanged<int> onResolutionChanged;
  final Future<void> Function() onExportSupportBundle;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
    children: [
      Text('Network video', style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 8),
      const Text(
        'Choose the maximum video size sent to the Hub. Higher settings use more Wi-Fi bandwidth.',
      ),
      const SizedBox(height: 16),
      DropdownButtonFormField<int>(
        initialValue: maxLongEdge,
        decoration: const InputDecoration(labelText: 'NDI resolution'),
        items: const [
          DropdownMenuItem(value: 640, child: Text('640 px · low bandwidth')),
          DropdownMenuItem(value: 1280, child: Text('1280 px · 720p class')),
          DropdownMenuItem(
            value: 1920,
            child: Text('1920 px · highest available'),
          ),
        ],
        onChanged: (value) {
          if (value != null) onResolutionChanged(value);
        },
      ),
      const SizedBox(height: 12),
      ListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Phone NDI output'),
        subtitle: Text(
          fps > 0 ? '$width×$height · $fps fps' : 'Waiting for video frames',
        ),
      ),
      if (sendError != null)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.warning_amber, color: Colors.orangeAccent),
          title: const Text('Video sender issue'),
          subtitle: Text(sendError!),
        ),
      const Divider(height: 32),
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.support_agent_outlined),
        title: const Text('Export support bundle'),
        subtitle: const Text('Save redacted diagnostics and device context.'),
        onTap: onExportSupportBundle,
      ),
    ],
  );
}
