import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:zynko_core/zynko_core.dart';

class NdiSourceMonitor extends StatelessWidget {
  const NdiSourceMonitor({
    super.key,
    required this.label,
    required this.sourceName,
    required this.accent,
    required this.image,
    required this.status,
    required this.transitionFromName,
    required this.transitionFromImage,
    required this.transitionToName,
    required this.transitionToImage,
    required this.transitionProgress,
    required this.onClear,
  });

  final String label;
  final String? sourceName;
  final Color accent;
  final ui.Image? image;
  final NdiReceiveStatus? status;
  final String? transitionFromName;
  final ui.Image? transitionFromImage;
  final String? transitionToName;
  final ui.Image? transitionToImage;
  final double transitionProgress;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final isMixing = transitionFromImage != null && transitionToImage != null;
    return Card(
      clipBehavior: Clip.antiAlias,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: accent.withValues(alpha: 0.75), width: 2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 38,
            color: const Color(0xFF171B1F),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: accent,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  label,
                  style: TextStyle(
                    color: accent,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.2,
                  ),
                ),
                const Spacer(),
                if (label == 'PROGRAM' && sourceName != null)
                  IconButton(
                    tooltip: 'Clear Program',
                    visualDensity: VisualDensity.compact,
                    onPressed: onClear,
                    icon: const Icon(Icons.clear, size: 17),
                  ),
                Flexible(
                  child: Text(
                    isMixing
                        ? '$transitionFromName → $transitionToName'
                        : sourceName == null
                        ? 'No source selected'
                        : sourceName!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.right,
                    style: const TextStyle(
                      color: Color(0xFFAFB7BF),
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: Container(
              color: const Color(0xFF050607),
              alignment: Alignment.center,
              child: isMixing
                  ? Stack(
                      fit: StackFit.expand,
                      children: [
                        RawImage(
                          image: transitionFromImage,
                          fit: BoxFit.contain,
                          filterQuality: FilterQuality.low,
                        ),
                        Opacity(
                          opacity: transitionProgress.clamp(0, 1),
                          child: RawImage(
                            image: transitionToImage,
                            fit: BoxFit.contain,
                            filterQuality: FilterQuality.low,
                          ),
                        ),
                      ],
                    )
                  : image == null
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          status?.connected == false
                              ? Icons.signal_wifi_connected_no_internet_4
                              : Icons.videocam_outlined,
                          size: 30,
                          color: const Color(0xFF626D77),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          sourceName == null
                              ? 'Choose an input below'
                              : 'Waiting for picture',
                          style: const TextStyle(color: Color(0xFF78838D)),
                        ),
                      ],
                    )
                  : RawImage(
                      image: image,
                      fit: BoxFit.contain,
                      filterQuality: FilterQuality.low,
                    ),
            ),
          ),
        ],
      ),
    );
  }
}
