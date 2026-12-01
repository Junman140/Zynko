import 'dart:async';

import 'package:flutter/material.dart';
import 'package:zynko_shared/zynko_shared.dart';

import 'hub_controller.dart';
import 'profile_application_dialogs.dart';
import 'camera_switcher_controls.dart';
import 'camera_health_panel.dart';
import 'camera_profile_controls.dart';
import 'camera_telemetry_refresh_button.dart';
import 'selected_camera_panel_model.dart';

class SelectedCameraPanel extends StatefulWidget {
  const SelectedCameraPanel({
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
  State<SelectedCameraPanel> createState() => SelectedCameraPanelState();
}

class SelectedCameraPanelState extends State<SelectedCameraPanel> {
  Map<String, dynamic> _state = const {};
  String? _selectedProfileId;

  @override
  void initState() {
    super.initState();
    _state = SelectedCameraPanelModel.decodeJson(widget.camera.stateJson);
    _selectedProfileId = widget.profiles.isNotEmpty
        ? widget.profiles.first.id
        : null;
  }

  @override
  void didUpdateWidget(covariant SelectedCameraPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.camera.stateJson != widget.camera.stateJson) {
      _state = SelectedCameraPanelModel.decodeJson(widget.camera.stateJson);
    }
    if (oldWidget.camera.cameraId != widget.camera.cameraId &&
        widget.camera.linkHandle != null) {
      unawaited(widget.controller.requestState(widget.camera.cameraId));
    }
    if (oldWidget.profiles != widget.profiles && widget.profiles.isNotEmpty) {
      if (_selectedProfileId == null ||
          !widget.profiles.any((profile) => profile.id == _selectedProfileId)) {
        _selectedProfileId = widget.profiles.first.id;
      }
    }
  }

  Future<void> _selectFormat(String encoded) async {
    final messenger = ScaffoldMessenger.of(context);
    final values = encoded.split(':').map(int.tryParse).toList();
    if (values.length != 3 || values.any((value) => value == null)) return;
    final width = values[0]!;
    final height = values[1]!;
    final fps = values[2]!;
    if (widget.controller.isProgramCamera(widget.camera.cameraId)) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Change on-program format?'),
          content: const Text(
            'The camera is currently on program. Changing format may interrupt its output.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Change format'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    final result = await widget.controller.applyCameraFormat(
      widget.camera.cameraId,
      width: width,
      height: height,
      fps: fps,
      force: true,
    );
    if (mounted) {
      final failure = result.fold<String?>(
        success: (_) => null,
        failure: (failure) => failure.message,
      );
      if (failure == null) return;
      messenger.showSnackBar(SnackBar(content: Text(failure)));
    }
  }

  Future<void> _set(String key, dynamic value) async {
    if (!mounted) return;
    final patch = <String, dynamic>{key: value};
    final result = await widget.controller.applyCameraSettings(
      widget.camera.cameraId,
      patch,
    );
    if (!mounted) return;
    _showOperationFailure(result);
  }

  Future<void> _setCameraLock(String lock, bool enabled) async {
    final result = await widget.controller.setCameraLock(
      widget.camera.cameraId,
      lock,
      enabled,
    );
    if (mounted) _showOperationFailure(result);
  }

  void _showOperationFailure(ZynkoResult<void> result) {
    result.fold(
      success: (_) {},
      failure: (failure) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(failure.message)));
      },
    );
  }

  String _healthSummary() {
    return SelectedCameraPanelModel.healthSummary(widget.camera);
  }

  Color _healthColor() {
    final summary = _healthSummary();
    if (summary == 'Healthy') return Colors.green.shade400;
    if (summary == 'Output offline' ||
        summary == 'Thermal limit reached' ||
        widget.camera.thermal == 'critical') {
      return Colors.red.shade400;
    }
    return Colors.orange.shade400;
  }

  @override
  Widget build(BuildContext context) {
    final state = _state;
    final capInventory = SelectedCameraPanelModel.decodeJson(
      widget.camera.capabilitiesJson,
    );
    final capabilities = SelectedCameraPanelModel.capabilityLabels(
      capInventory,
    );
    final isoRange = SelectedCameraPanelModel.capabilityRange(
      capInventory['iso'],
      const [50, 6400],
    );
    final shutterRange = SelectedCameraPanelModel.capabilityRange(
      capInventory['shutter_us'],
      const [1000, 100000],
    );
    final wbRange = SelectedCameraPanelModel.capabilityRange(
      capInventory['wb_kelvin'],
      const [2500, 10000],
    );
    final evRange = SelectedCameraPanelModel.capabilityRange(
      capInventory['ev'],
      const [-3, 3],
    );
    final lenses = SelectedCameraPanelModel.lensOptions(capInventory['lenses']);
    final selectedLens = SelectedCameraPanelModel.selectedLens(
      lenses,
      state['lens'],
    );
    final zoomRange = SelectedCameraPanelModel.capabilityRange(
      selectedLens?.zoom,
      const [1, 8],
    );
    final outputCapabilities = capInventory['outputs'] is Map
        ? Map<String, dynamic>.from(capInventory['outputs'] as Map)
        : const <String, dynamic>{};
    final outputStates = SelectedCameraPanelModel.decodeJson(
      widget.camera.outputJson,
    );
    final formatOptions = SelectedCameraPanelModel.formatOptions(
      capInventory['formats'],
    );
    final currentFormat = SelectedCameraPanelModel.decodeJson(
      widget.camera.formatJson,
    );
    final currentFormatValue = SelectedCameraPanelModel.selectedFormatValue(
      currentFormat,
      formatOptions,
    );
    final iso = SelectedCameraPanelModel.controlValue(
      state['iso'],
      800,
      isoRange,
    );
    final zoom = SelectedCameraPanelModel.controlValue(
      state['zoom'],
      1,
      zoomRange,
    );
    final shutterUs = SelectedCameraPanelModel.controlValue(
      state['shutter_us'],
      25000,
      shutterRange,
    );
    final wbKelvin = SelectedCameraPanelModel.controlValue(
      state['wb_kelvin'],
      5600,
      wbRange,
    );
    final exposure = SelectedCameraPanelModel.controlMode(
      state['exposure_mode'],
    );
    final whiteBalance = SelectedCameraPanelModel.controlMode(state['wb_mode']);
    final focus = SelectedCameraPanelModel.controlMode(state['focus_mode']);
    final exposureLocked = state['exposure_locked'] == true;
    final focusLocked = state['focus_locked'] == true;
    final wbLocked = state['wb_locked'] == true;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 280),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.tune),
                    const SizedBox(width: 8),
                    Text(
                      'Selected camera: ${widget.camera.name}',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (capabilities.isNotEmpty) ...[
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      const Text('Capabilities:'),
                      for (final capability in capabilities.toList()..sort())
                        Chip(label: Text(capability)),
                    ],
                  ),
                  const SizedBox(height: 12),
                ],
                CameraProfileControls(
                  controller: widget.controller,
                  camera: widget.camera,
                  profiles: widget.profiles,
                  selectedProfileId: _selectedProfileId,
                  onProfileSelected: (value) =>
                      setState(() => _selectedProfileId = value),
                ),
                CameraHealthPanel(
                  camera: widget.camera,
                  healthSummary: _healthSummary(),
                  healthColor: _healthColor(),
                ),
                const SizedBox(height: 12),
                CameraSwitcherControls(
                  controller: widget.controller,
                  camera: widget.camera,
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    if (capInventory.containsKey('iso'))
                      _MiniControl(
                        label: 'ISO',
                        value: iso,
                        min: isoRange.$1,
                        max: isoRange.$2,
                        onChanged: (value) => _set('iso', value),
                      ),
                    if (lenses.isNotEmpty)
                      _MiniControl(
                        label: 'Zoom',
                        value: zoom,
                        min: zoomRange.$1,
                        max: zoomRange.$2,
                        onChanged: (value) => _set('zoom', value),
                      ),
                    if (capInventory.containsKey('shutter_us'))
                      _MiniControl(
                        label: 'Shutter µs',
                        value: shutterUs,
                        min: shutterRange.$1,
                        max: shutterRange.$2,
                        onChanged: (value) => _set('shutter_us', value),
                      ),
                    if (capInventory.containsKey('wb_kelvin'))
                      _MiniControl(
                        label: 'WB K',
                        value: wbKelvin,
                        min: wbRange.$1,
                        max: wbRange.$2,
                        onChanged: (value) => _set('wb_kelvin', value),
                      ),
                    if (capInventory.containsKey('ev'))
                      _MiniControl(
                        label: 'EV',
                        value: SelectedCameraPanelModel.controlValue(
                          state['ev'],
                          0,
                          evRange,
                        ),
                        min: evRange.$1,
                        max: evRange.$2,
                        onChanged: (value) => _set('ev', value),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    CameraTelemetryRefreshButton(
                      controller: widget.controller,
                      cameraId: widget.camera.cameraId,
                      enabled: widget.camera.linkHandle != null,
                    ),
                    OutlinedButton.icon(
                      onPressed: widget.camera.linkHandle == null
                          ? null
                          : () async {
                              final result = await widget.controller
                                  .synchronizeCameraClock(
                                    widget.camera.cameraId,
                                  );
                              if (!context.mounted) return;
                              result.fold(
                                success: (_) {},
                                failure: (failure) =>
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(content: Text(failure.message)),
                                    ),
                              );
                            },
                      icon: const Icon(Icons.sync_alt),
                      label: const Text('Sync clock'),
                    ),
                    OutlinedButton.icon(
                      onPressed: widget.camera.stateJson == null
                          ? null
                          : () async {
                              await saveCameraProfileDialog(
                                context,
                                widget.controller,
                                widget.camera,
                              );
                            },
                      icon: const Icon(Icons.save_alt),
                      label: const Text('Save profile'),
                    ),
                  ],
                ),
                if (lenses.length > 1) ...[
                  DropdownButtonFormField<String>(
                    initialValue: SelectedCameraPanelModel.selectedLensValue(
                      lenses,
                      state['lens'],
                    ),
                    decoration: const InputDecoration(labelText: 'Lens'),
                    items: [
                      for (final lens in lenses)
                        DropdownMenuItem(
                          value: lens.id,
                          child: Text(lens.label),
                        ),
                    ],
                    onChanged: (value) {
                      if (value != null) _set('lens', value);
                    },
                  ),
                  const SizedBox(height: 12),
                ],
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (capInventory.containsKey('iso') ||
                        capInventory.containsKey('shutter_us')) ...[
                      ChoiceChip(
                        label: const Text('Auto exposure'),
                        selected: exposure == 'auto',
                        onSelected: (_) => _set('exposure_mode', 'auto'),
                      ),
                      ChoiceChip(
                        label: const Text('Manual exposure'),
                        selected: exposure == 'manual',
                        onSelected: (_) => _set('exposure_mode', 'manual'),
                      ),
                    ],
                    if (capInventory.containsKey('wb_kelvin')) ...[
                      ChoiceChip(
                        label: const Text('Auto WB'),
                        selected: whiteBalance == 'auto',
                        onSelected: (_) => _set('wb_mode', 'auto'),
                      ),
                      ChoiceChip(
                        label: const Text('Manual WB'),
                        selected: whiteBalance == 'manual',
                        onSelected: (_) => _set('wb_mode', 'manual'),
                      ),
                    ],
                    if (capInventory['manual_focus'] == true)
                      ChoiceChip(
                        label: const Text('Auto focus'),
                        selected: focus == 'auto',
                        onSelected: (_) => _set('focus_mode', 'auto'),
                      ),
                    if (capInventory['manual_focus'] == true)
                      ChoiceChip(
                        label: const Text('Manual focus'),
                        selected: focus == 'manual',
                        onSelected: (_) => _set('focus_mode', 'manual'),
                      ),
                    if (capInventory.containsKey('iso'))
                      FilterChip(
                        label: const Text('Exposure lock'),
                        selected: exposureLocked,
                        onSelected: (value) =>
                            _setCameraLock('exposure', value),
                      ),
                    if (capInventory['manual_focus'] == true)
                      FilterChip(
                        label: const Text('Focus lock'),
                        selected: focusLocked,
                        onSelected: (value) => _setCameraLock('focus', value),
                      ),
                    if (capInventory.containsKey('wb_kelvin'))
                      FilterChip(
                        label: const Text('WB lock'),
                        selected: wbLocked,
                        onSelected: (value) =>
                            _setCameraLock('white_balance', value),
                      ),
                  ],
                ),
                if (formatOptions.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: currentFormatValue,
                    decoration: const InputDecoration(
                      labelText: 'Resolution / frame rate',
                    ),
                    items: [
                      for (final option in formatOptions)
                        DropdownMenuItem(
                          value: option.value,
                          child: Text(option.label),
                        ),
                    ],
                    onChanged: widget.camera.linkHandle == null
                        ? null
                        : (value) {
                            if (value != null) unawaited(_selectFormat(value));
                          },
                  ),
                ],
                if (outputCapabilities.values.any(
                  (value) => value == true,
                )) ...[
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final entry in outputCapabilities.entries)
                        if (entry.value == true)
                          FilterChip(
                            label: Text(switch (entry.key) {
                              'ndi_hx' => 'NDI HX',
                              'usb_video' => 'USB video',
                              _ => 'NDI',
                            }),
                            selected:
                                outputStates[entry.key] == 'on' ||
                                outputStates[entry.key] == 'starting',
                            onSelected: (selected) async {
                              final result = await widget.controller
                                  .setCameraOutput(
                                    widget.camera.cameraId,
                                    entry.key,
                                    selected ? 'starting' : 'off',
                                  );
                              if (mounted) _showOperationFailure(result);
                            },
                          ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MiniControl extends StatelessWidget {
  const _MiniControl({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 220,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$label ${value.round()}'),
          Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            divisions: ((max - min) / 100).round().clamp(1, 200).toInt(),
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}
