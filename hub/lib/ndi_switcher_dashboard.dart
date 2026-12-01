import 'dart:io' as io;

import 'package:flutter/material.dart';
import 'package:zynko_core/zynko_core.dart';

/// Operator-facing switcher layout, supplied with prebuilt monitors and tiles.
class NdiSwitcherDashboard extends StatelessWidget {
  const NdiSwitcherDashboard({
    super.key,
    required this.sources,
    required this.previewMonitor,
    required this.programMonitor,
    required this.programOutputActive,
    required this.transitionInProgress,
    required this.outputReady,
    required this.sdkAvailable,
    required this.hasError,
    required this.onAddInput,
    required this.onShowAudioMixer,
    required this.onOpenLocalProgramMonitor,
    required this.onToggleProgramOutput,
    required this.onMixToProgram,
    required this.sourceTileBuilder,
  });

  final List<NdiSource> sources;
  final Widget previewMonitor;
  final Widget programMonitor;
  final bool programOutputActive;
  final bool transitionInProgress;
  final bool outputReady;
  final bool sdkAvailable;
  final bool hasError;
  final VoidCallback onAddInput;
  final VoidCallback onShowAudioMixer;
  final VoidCallback onOpenLocalProgramMonitor;
  final VoidCallback onToggleProgramOutput;
  final VoidCallback? onMixToProgram;
  final Widget Function(NdiSource source) sourceTileBuilder;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SizedBox(
        height: 42,
        child: Row(
          children: [
            Text(
              'Switcher',
              style: Theme.of(context).textTheme.titleLarge
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(width: 12),
            Text(
              '${sources.length} inputs',
              style: const TextStyle(color: Color(0xFF89939D), fontSize: 12),
            ),
            const SizedBox(width: 10),
            FilledButton.tonalIcon(
              onPressed: onAddInput,
              icon: const Icon(Icons.add, size: 17),
              label: const Text('Add input'),
            ),
            IconButton(
              onPressed: onShowAudioMixer,
              tooltip: 'Audio mixer',
              icon: const Icon(Icons.graphic_eq),
            ),
            const Spacer(),
            if (programOutputActive && io.Platform.isLinux)
              IconButton(
                tooltip: 'Open Program on a local or HDMI display',
                onPressed: onOpenLocalProgramMonitor,
                icon: const Icon(Icons.desktop_windows_outlined),
              ),
            if (programOutputActive)
              const Padding(
                padding: EdgeInsets.only(right: 8),
                child: Row(
                  children: [
                    Icon(Icons.circle, size: 8, color: Color(0xFFFF514A)),
                    SizedBox(width: 6),
                    Text(
                      'ON AIR',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1,
                      ),
                    ),
                  ],
                ),
              ),
            IconButton(
              tooltip: programOutputActive
                  ? 'Stop Program output'
                  : 'Start Program output',
              onPressed: programOutputActive
                  ? onToggleProgramOutput
                  : outputReady
                  ? onToggleProgramOutput
                  : null,
              icon: Icon(programOutputActive ? Icons.stop : Icons.cast),
            ),
          ],
        ),
      ),
      const SizedBox(height: 10),
      Expanded(
        flex: 6,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: previewMonitor),
            const SizedBox(width: 12),
            Expanded(child: programMonitor),
          ],
        ),
      ),
      const SizedBox(height: 10),
      SizedBox(
        height: 44,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            FilledButton.icon(
              onPressed: onMixToProgram,
              icon: const Icon(Icons.play_arrow, size: 18),
              label: const Text('AUTO'),
            ),
            const SizedBox(width: 12),
            Text(
              transitionInProgress
                  ? 'Transitioning'
                  : 'Select an input and take it to Program',
              style: const TextStyle(color: Color(0xFF89939D), fontSize: 11),
            ),
          ],
        ),
      ),
      const Divider(height: 1),
      SizedBox(
        height: 142,
        child: sources.isEmpty
            ? Center(
                child: Text(
                  sdkAvailable
                      ? 'No inputs yet. Select Add input to find cameras.'
                      : 'Network video is unavailable on this system.',
                  style: const TextStyle(color: Color(0xFF89939D)),
                ),
              )
            : ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(vertical: 10),
                itemCount: sources.length,
                separatorBuilder: (_, _) => const SizedBox(width: 10),
                itemBuilder: (context, index) =>
                    sourceTileBuilder(sources[index]),
              ),
      ),
      if (hasError)
        Padding(
          padding: const EdgeInsets.only(top: 3),
          child: Text(
            'An input needs attention. Check Settings for connection details.',
            style: TextStyle(color: Colors.orange.shade300, fontSize: 11),
          ),
        ),
    ],
  );
}
