import 'package:flutter/material.dart';

import 'hub_controller.dart';

class CameraTelemetryRefreshButton extends StatelessWidget {
  const CameraTelemetryRefreshButton({
    super.key,
    required this.controller,
    required this.cameraId,
    required this.enabled,
  });

  final HubController controller;
  final String cameraId;
  final bool enabled;

  Future<void> _refresh(BuildContext context) async {
    final state = await controller.requestState(cameraId);
    final capabilities = await controller.requestCapabilities(cameraId);
    final health = await controller.requestHealth(cameraId);
    final output = await controller.requestOutput(cameraId);
    final failures = <String?>[
      state.fold<String?>(
        success: (_) => null,
        failure: (failure) => failure.message,
      ),
      capabilities.fold<String?>(
        success: (_) => null,
        failure: (failure) => failure.message,
      ),
      health.fold<String?>(
        success: (_) => null,
        failure: (failure) => failure.message,
      ),
      output.fold<String?>(
        success: (_) => null,
        failure: (failure) => failure.message,
      ),
    ].whereType<String>();
    if (!context.mounted || failures.isEmpty) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(failures.first)));
  }

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    onPressed: enabled ? () => _refresh(context) : null,
    icon: const Icon(Icons.refresh),
    label: const Text('Refresh telemetry'),
  );
}
