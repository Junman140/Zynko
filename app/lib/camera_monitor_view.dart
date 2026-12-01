import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'camera_monitor_overlay.dart';
import 'camera_runtime_state.dart';

class CameraMonitorView extends StatelessWidget {
  const CameraMonitorView({
    super.key,
    required this.runtime,
    required this.textureId,
    required this.previewKey,
    required this.running,
    required this.busy,
    required this.activeOutput,
    required this.ndiFps,
    required this.error,
    required this.hasConnection,
    required this.previewRotation,
    required this.onTapFocus,
    required this.onStartCamera,
    required this.onConnectionDetails,
    required this.onSettings,
    required this.onExportSupportBundle,
  });

  final CameraRuntimeState runtime;
  final int? textureId;
  final GlobalKey previewKey;
  final bool running;
  final bool busy;
  final String? activeOutput;
  final int ndiFps;
  final String? error;
  final bool hasConnection;
  final int previewRotation;
  final ValueChanged<TapDownDetails> onTapFocus;
  final VoidCallback onStartCamera;
  final VoidCallback onConnectionDetails;
  final VoidCallback onSettings;
  final VoidCallback onExportSupportBundle;

  @override
  Widget build(BuildContext context) {
    final rotation = previewRotation;
    final rawPreviewWidth =
        (runtime.actualValues['format_w'] as num?)?.toDouble() ?? 1920;
    final rawPreviewHeight =
        (runtime.actualValues['format_h'] as num?)?.toDouble() ?? 1080;
    final textureAspectRatio = rawPreviewWidth / rawPreviewHeight;
    final previewAspectRatio =
        defaultTargetPlatform == TargetPlatform.android || rotation % 180 == 0
        ? textureAspectRatio
        : 1 / textureAspectRatio;
    final outputOnAir = runtime.tally;
    final statusLabel = outputOnAir
        ? 'ON AIR'
        : activeOutput == 'NDI'
        ? ndiFps > 0
              ? 'NDI $ndiFps FPS'
              : 'NDI WAIT'
        : running
        ? 'PREVIEW'
        : busy
        ? 'STARTING'
        : 'OFF';
    final statusColor = outputOnAir
        ? const Color(0xFFFF514A)
        : activeOutput == 'NDI' && ndiFps > 0
        ? const Color(0xFF83E3B1)
        : activeOutput == 'NDI'
        ? const Color(0xFFFFC46B)
        : running
        ? const Color(0xFF83E3B1)
        : const Color(0xFF89939E);

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: Colors.black),
          if (textureId != null)
            Positioned.fill(
              child: Center(
                child: AspectRatio(
                  aspectRatio: previewAspectRatio,
                  child: GestureDetector(
                    key: previewKey,
                    onTapDown:
                        running &&
                            runtime.diagnostics['tap_to_focus_available'] ==
                                true
                        ? (details) => onTapFocus(details)
                        : null,
                    child: RotatedBox(
                      quarterTurns: rotation ~/ 90,
                      child: Texture(textureId: textureId!),
                    ),
                  ),
                ),
              ),
            )
          else
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    error == null
                        ? Icons.videocam_outlined
                        : Icons.warning_amber,
                    size: 30,
                    color: const Color(0xFFADB8C4),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    error ?? (busy ? 'Opening camera…' : 'Camera is off'),
                    style: const TextStyle(color: Color(0xFFADB8C4)),
                    textAlign: TextAlign.center,
                  ),
                  if (!busy && !running)
                    TextButton(
                      onPressed: onStartCamera,
                      child: const Text('Retry'),
                    ),
                ],
              ),
            ),
          if (running) CameraMonitorOverlay(runtime: runtime),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Row(
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.42),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: Colors.white24),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                color: statusColor,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              statusLabel,
                              style: TextStyle(
                                color: statusColor,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1.1,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const Spacer(),
                    IconButton.filledTonal(
                      tooltip: 'Phone connection details',
                      onPressed: onConnectionDetails,
                      icon: Icon(!hasConnection ? Icons.link_off : Icons.link),
                      style: IconButton.styleFrom(
                        backgroundColor: Colors.black.withValues(alpha: 0.52),
                        foregroundColor: Colors.white,
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filledTonal(
                      tooltip: 'Export support bundle',
                      onPressed: onExportSupportBundle,
                      icon: const Icon(Icons.support_agent_outlined),
                      style: IconButton.styleFrom(
                        backgroundColor: Colors.black.withValues(alpha: 0.52),
                        foregroundColor: Colors.white,
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filledTonal(
                      tooltip: 'Camera settings',
                      onPressed: busy || runtime.capabilities == null
                          ? null
                          : onSettings,
                      icon: const Icon(Icons.tune),
                      style: IconButton.styleFrom(
                        backgroundColor: Colors.black.withValues(alpha: 0.52),
                        foregroundColor: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (error != null && running)
            Positioned(
              bottom: 18,
              left: 16,
              right: 16,
              child: SafeArea(
                top: false,
                child: Center(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.55),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      child: Text(
                        error!,
                        style: const TextStyle(color: Colors.orangeAccent),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
