import 'package:flutter/material.dart';

import 'camera_runtime_state.dart';

class CameraMonitorOverlay extends StatelessWidget {
  const CameraMonitorOverlay({super.key, required this.runtime});

  final CameraRuntimeState runtime;

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[];
    if (runtime.zebraEnabled) {
      children.add(
        Positioned.fill(
          child: IgnorePointer(child: CustomPaint(painter: _ZebraPainter())),
        ),
      );
    }
    if (runtime.gridEnabled) {
      children.add(
        Positioned.fill(
          child: IgnorePointer(child: CustomPaint(painter: _GridPainter())),
        ),
      );
    }
    if (runtime.peakingEnabled) {
      children.add(
        Positioned.fill(
          child: IgnorePointer(
            child: Center(
              child: Container(
                width: 140,
                height: 140,
                decoration: BoxDecoration(
                  border: Border.all(color: Colors.white70, width: 2),
                  shape: BoxShape.circle,
                ),
                child: Stack(
                  children: [
                    const Positioned.fill(
                      child: Center(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            border: Border(
                              top: BorderSide(color: Colors.white70, width: 2),
                              bottom: BorderSide(
                                color: Colors.white70,
                                width: 2,
                              ),
                            ),
                          ),
                          child: SizedBox(height: 0),
                        ),
                      ),
                    ),
                    const Positioned.fill(
                      child: Center(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            border: Border(
                              left: BorderSide(color: Colors.white70, width: 2),
                              right: BorderSide(
                                color: Colors.white70,
                                width: 2,
                              ),
                            ),
                          ),
                          child: SizedBox(width: 0),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }
    if (runtime.histogramEnabled) {
      children.add(
        Positioned(
          right: 12,
          bottom: 12,
          child: IgnorePointer(
            child: SizedBox(
              width: 160,
              height: 80,
              child: CustomPaint(painter: _HistogramPainter()),
            ),
          ),
        ),
      );
    }

    return IgnorePointer(child: Stack(children: children));
  }
}

class _ZebraPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final stripePaint = Paint()..color = Colors.yellow.withValues(alpha: 0.22);
    final highlightPaint = Paint()
      ..color = Colors.orange.withValues(alpha: 0.42);
    const stripeHeight = 14.0;
    for (var y = 0.0; y < size.height + stripeHeight; y += stripeHeight * 2) {
      canvas.drawRect(
        Rect.fromLTWH(0, y, size.width, stripeHeight),
        (y / stripeHeight).toInt().isEven ? stripePaint : highlightPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _GridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white.withValues(alpha: 0.2)
      ..strokeWidth = 1;
    for (var x = 0.0; x <= size.width; x += size.width / 8) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (var y = 0.0; y <= size.height; y += size.height / 6) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _HistogramPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final bg = Paint()..color = Colors.black.withValues(alpha: 0.32);
    final border = Paint()
      ..color = Colors.white.withValues(alpha: 0.5)
      ..style = PaintingStyle.stroke;
    final bars = List<Paint>.generate(
      24,
      (index) => Paint()
        ..color = HSLColor.fromAHSL(
          1.0,
          40 + index * 1.5,
          0.7,
          0.5 - (index / 48),
        ).toColor()
        ..style = PaintingStyle.fill,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(0, 0, size.width, size.height),
        const Radius.circular(8),
      ),
      bg,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(0, 0, size.width, size.height),
        const Radius.circular(8),
      ),
      border,
    );
    const gap = 3.0;
    final barWidth = (size.width - (gap * 23)) / 24;
    for (var i = 0; i < 24; i++) {
      final height = ((i % 7) + 1) * 8.0 + (i * 2.5);
      final rect = Rect.fromLTWH(
        i * (barWidth + gap),
        size.height - height,
        barWidth,
        height,
      );
      canvas.drawRect(rect, bars[i]);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
