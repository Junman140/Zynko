import 'dart:typed_data';

import 'package:flutter/material.dart';

typedef ControllerSwitchAction = Future<void> Function(
  String action, {
  String? inputId,
});

/// Renders the remote switcher state and forwards operator actions by callback.
class ControllerSwitcherDashboard extends StatelessWidget {
  const ControllerSwitcherDashboard({
    super.key,
    required this.connectionCard,
    required this.onSwitchToCamera,
    required this.busy,
    required this.connected,
    required this.error,
    required this.owner,
    required this.controllerId,
    required this.lockout,
    required this.readOnly,
    required this.captureCard,
    required this.lastActionLabel,
    required this.lastControlRttMs,
    required this.thumbnailsSubscribed,
    required this.armed,
    required this.inputs,
    required this.thumbnails,
    required this.previewCameraId,
    required this.programCameraId,
    required this.inputDiagnostics,
    required this.thumbnailAgeLabel,
    required this.onThumbnailsChanged,
    required this.onArmChanged,
    required this.onRequestControl,
    required this.onSwitch,
  });

  final Widget connectionCard;
  final ValueChanged<String> onSwitchToCamera;
  final bool busy;
  final bool connected;
  final String? error;
  final String? owner;
  final String? controllerId;
  final bool lockout;
  final bool readOnly;
  final Object? captureCard;
  final String? lastActionLabel;
  final int? lastControlRttMs;
  final bool thumbnailsSubscribed;
  final bool armed;
  final List<Map<String, dynamic>> inputs;
  final Map<String, Uint8List> thumbnails;
  final String? previewCameraId;
  final String? programCameraId;
  final String Function(Map<String, dynamic>) inputDiagnostics;
  final String? Function(String inputId) thumbnailAgeLabel;
  final ValueChanged<bool> onThumbnailsChanged;
  final ValueChanged<bool> onArmChanged;
  final VoidCallback onRequestControl;
  final ControllerSwitchAction onSwitch;

  @override
  Widget build(BuildContext context) {
    final ownsSwitching = owner == controllerId;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Zynko Controller'),
        actions: [
          IconButton(
            tooltip: 'Switch to Camera mode',
            onPressed: () => onSwitchToCamera('camera'),
            icon: const Icon(Icons.switch_camera),
          ),
        ],
      ),
      body: SafeArea(
        child: busy && !connected
            ? const Center(child: CircularProgressIndicator())
            : LayoutBuilder(
                builder: (context, constraints) {
                  final wide = constraints.maxWidth >= 720;
                  return SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        connectionCard,
                        const SizedBox(height: 12),
                        if (error != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Text(
                              error!,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                          ),
                        if (connected) ...[
                          Wrap(
                            spacing: 8,
                            children: [
                              Chip(
                                avatar: Icon(
                                  ownsSwitching ? Icons.lock_open : Icons.lock,
                                  size: 16,
                                ),
                                label: Text(
                                  ownsSwitching
                                      ? 'Switching rights granted'
                                      : owner == null
                                      ? 'No rights holder'
                                      : 'Held by $owner',
                                ),
                              ),
                              if (lockout)
                                const Chip(label: Text('Switching locked')),
                              if (readOnly)
                                const Chip(label: Text('Read-only mode')),
                              if (captureCard is Map &&
                                  (captureCard as Map)['supported'] == false)
                                const Chip(
                                  label: Text('Capture-card input unavailable'),
                                ),
                              if (lastActionLabel != null)
                                Chip(
                                  label: Text('Last action: $lastActionLabel'),
                                ),
                              if (lastControlRttMs != null)
                                Chip(
                                  label: Text('Control $lastControlRttMs ms'),
                                ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Live multiview thumbnails'),
                            subtitle: const Text(
                              'On-demand 320×180 JPEG previews over the LAN',
                            ),
                            value: thumbnailsSubscribed,
                            onChanged: busy ? null : onThumbnailsChanged,
                          ),
                          Row(
                            children: [
                              Expanded(
                                child: SwitchListTile(
                                  contentPadding: EdgeInsets.zero,
                                  title: const Text('Arm switching'),
                                  subtitle: const Text(
                                    'Prevents accidental CUT/MIX/FTB actions',
                                  ),
                                  value: armed,
                                  onChanged: onArmChanged,
                                ),
                              ),
                              if (!ownsSwitching && !lockout && !readOnly)
                                FilledButton(
                                  onPressed: busy ? null : onRequestControl,
                                  child: const Text('Request control'),
                                ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Preview: ${previewCameraId ?? 'none'}'
                            '   •   Program: ${programCameraId ?? 'none'}',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 12),
                          LayoutBuilder(
                            builder: (context, _) {
                              final columns = wide ? 3 : 2;
                              return GridView.builder(
                                shrinkWrap: true,
                                physics: const NeverScrollableScrollPhysics(),
                                itemCount: inputs.length,
                                gridDelegate:
                                    SliverGridDelegateWithFixedCrossAxisCount(
                                      crossAxisCount: columns,
                                      childAspectRatio: wide ? 1.25 : 0.95,
                                      crossAxisSpacing: 8,
                                      mainAxisSpacing: 8,
                                    ),
                                itemBuilder: (context, index) {
                                  final input = inputs[index];
                                  final id =
                                      input['cameraId']?.toString() ?? '';
                                  final online = input['online'] == true;
                                  return Card(
                                    color: online
                                        ? null
                                        : Colors.red.withAlpha(24),
                                    child: Padding(
                                      padding: const EdgeInsets.all(10),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: [
                                          Expanded(
                                            child: Center(
                                              child: thumbnails[id] != null
                                                  ? Image.memory(
                                                      thumbnails[id]!,
                                                      fit: BoxFit.contain,
                                                    )
                                                  : Icon(
                                                      online
                                                          ? Icons.videocam
                                                          : Icons.videocam_off,
                                                      size: 32,
                                                    ),
                                            ),
                                          ),
                                          Text(
                                            input['name']?.toString() ?? id,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            textAlign: TextAlign.center,
                                          ),
                                          Text(
                                            online
                                                ? '${input['tally'] ?? 'off'} • live'
                                                : 'NO SIGNAL',
                                            textAlign: TextAlign.center,
                                            style: Theme.of(context)
                                                .textTheme
                                                .bodySmall,
                                          ),
                                          Text(
                                            inputDiagnostics(input),
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            textAlign: TextAlign.center,
                                            style: Theme.of(context)
                                                .textTheme
                                                .labelSmall,
                                          ),
                                          if (thumbnailAgeLabel(id)
                                              case final ageLabel?)
                                            Text(
                                              ageLabel,
                                              textAlign: TextAlign.center,
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .labelSmall,
                                            ),
                                          const SizedBox(height: 4),
                                          Wrap(
                                            alignment: WrapAlignment.center,
                                            spacing: 4,
                                            children: [
                                              OutlinedButton(
                                                onPressed:
                                                    ownsSwitching &&
                                                        !lockout &&
                                                        !readOnly &&
                                                        online
                                                    ? () => onSwitch(
                                                        'select_preview',
                                                        inputId: id,
                                                      )
                                                    : null,
                                                child: const Text('Preview'),
                                              ),
                                              OutlinedButton(
                                                onPressed:
                                                    ownsSwitching &&
                                                        !lockout &&
                                                        !readOnly &&
                                                        online
                                                    ? () => onSwitch(
                                                        'select_program',
                                                        inputId: id,
                                                      )
                                                    : null,
                                                child: const Text('Program'),
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                  );
                                },
                              );
                            },
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              FilledButton(
                                onPressed:
                                    ownsSwitching &&
                                        armed &&
                                        !lockout &&
                                        !readOnly &&
                                        previewCameraId != null
                                    ? () => onSwitch(
                                        'cut',
                                        inputId: previewCameraId,
                                      )
                                    : null,
                                child: const Text('CUT'),
                              ),
                              FilledButton.tonal(
                                onPressed:
                                    ownsSwitching &&
                                        armed &&
                                        !lockout &&
                                        !readOnly &&
                                        previewCameraId != null
                                    ? () => onSwitch(
                                        'mix',
                                        inputId: previewCameraId,
                                      )
                                    : null,
                                child: const Text('MIX'),
                              ),
                              OutlinedButton(
                                onPressed: ownsSwitching && armed && !readOnly
                                    ? () => onSwitch('fade')
                                    : null,
                                child: const Text('FTB'),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  );
                },
              ),
      ),
    );
  }
}
