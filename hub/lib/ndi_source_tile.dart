import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:zynko_core/zynko_core.dart';

class NdiSourceTile extends StatelessWidget {
  const NdiSourceTile({
    super.key,
    required this.displayName,
    required this.isProgram,
    required this.isPreview,
    required this.image,
    required this.status,
    required this.framesPerSecond,
    required this.onRemove,
    required this.onPreview,
    required this.onTake,
    this.autoTracking = false,
    this.onAutoTrack,
  });

  final String displayName;
  final bool isProgram;
  final bool isPreview;
  final ui.Image? image;
  final NdiReceiveStatus? status;
  final int framesPerSecond;
  final VoidCallback onRemove;
  final VoidCallback onPreview;
  final VoidCallback? onTake;
  final bool autoTracking;

  /// Opens auto tracking for this input; `null` hides the button.
  final VoidCallback? onAutoTrack;

  @override
  Widget build(BuildContext context) {
    final color = isProgram
        ? const Color(0xFFFF514A)
        : isPreview
        ? const Color(0xFF4DDD9D)
        : const Color(0xFF3A424A);
    final online = status?.connected == true;
    return SizedBox(
      width: 220,
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xFF191E23),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: color,
            width: isPreview || isProgram ? 2 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 48,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ColoredBox(
                    color: const Color(0xFF050607),
                    child: !online || image == null
                        ? const Icon(
                            Icons.videocam_outlined,
                            color: Color(0xFF68737E),
                          )
                        : RawImage(
                            image: image,
                            fit: BoxFit.contain,
                            filterQuality: FilterQuality.low,
                          ),
                  ),
                  if (isProgram || isPreview)
                    Positioned(
                      left: 6,
                      top: 6,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: color,
                          borderRadius: BorderRadius.circular(3),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 3,
                          ),
                          child: Text(
                            isProgram ? 'PROGRAM' : 'PREVIEW',
                            style: const TextStyle(
                              color: Colors.black,
                              fontSize: 9,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (onAutoTrack != null)
                    Positioned(
                      right: 30,
                      top: 1,
                      child: IconButton(
                        tooltip: autoTracking
                            ? 'Auto track is on'
                            : 'Auto track',
                        visualDensity: VisualDensity.compact,
                        onPressed: onAutoTrack,
                        icon: Icon(
                          Icons.center_focus_strong,
                          size: 16,
                          color: autoTracking ? const Color(0xFF4DDD9D) : null,
                        ),
                      ),
                    ),
                  Positioned(
                    right: 1,
                    top: 1,
                    child: IconButton(
                      tooltip: 'Remove input',
                      visualDensity: VisualDensity.compact,
                      onPressed: onRemove,
                      icon: const Icon(Icons.close, size: 16),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 5),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Text(
                    online
                        ? '${status!.width}×${status!.height} · $framesPerSecond FPS'
                        : 'NO SIGNAL',
                    style: TextStyle(
                      color: online
                          ? const Color(0xFF83E3B1)
                          : Colors.orangeAccent,
                      fontSize: 9,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(5, 0, 5, 2),
              child: Row(
                children: [
                  Expanded(
                    child: TextButton(
                      onPressed: onPreview,
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 26),
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        visualDensity: VisualDensity.compact,
                      ),
                      child: Text(
                        isPreview ? 'PREVIEW' : 'PREVIEW',
                        style: const TextStyle(fontSize: 9),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: FilledButton(
                      onPressed: onTake,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 26),
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        backgroundColor: const Color(0xFFFF514A),
                        foregroundColor: Colors.white,
                        visualDensity: VisualDensity.compact,
                      ),
                      child: Text(
                        isProgram ? 'ON AIR' : 'TAKE',
                        style: const TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
