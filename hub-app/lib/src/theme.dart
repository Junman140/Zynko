// Zynko colours, from the Live Dot logo: ink black, paper white, and the
// tally colours. Amber only warns (too loud, signal lost).

import 'package:flutter/material.dart';

class Z {
  static const ink = Color(0xFF0E0E10);
  static const panel = Color(0xFF141416);
  static const surface = Color(0xFF17171A);
  static const raised = Color(0xFF1C1C20);
  static const line = Color(0xFF2E2E35);
  static const lineStrong = Color(0xFF3E3E46);
  static const paper = Color(0xFFFAFAF7);
  static const muted = Color(0xFF9A9AA3);
  static const live = Color(0xFFFF3B4A);
  static const next = Color(0xFF2BD576);
  static const idle = Color(0xFF6E6E78);
  static const warn = Color(0xFFF5A524);

  static ThemeData theme() {
    final base = ThemeData.dark(useMaterial3: true);
    return base.copyWith(
      scaffoldBackgroundColor: ink,
      colorScheme: base.colorScheme.copyWith(
        surface: surface,
        primary: paper,
        onPrimary: ink,
        error: live,
      ),
      textTheme: base.textTheme.apply(bodyColor: paper, displayColor: paper),
      dividerColor: line,
      dialogTheme: const DialogThemeData(backgroundColor: panel),
      tooltipTheme: const TooltipThemeData(
        decoration: BoxDecoration(color: raised),
        textStyle: TextStyle(color: paper, fontSize: 12),
      ),
    );
  }
}

/// The Zynko wordmark: the name with a ring and a red dot.
class Wordmark extends StatelessWidget {
  const Wordmark({super.key, this.size = 18});
  final double size;

  @override
  Widget build(BuildContext context) {
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: Z.paper, width: size * 0.14),
        ),
        alignment: Alignment.center,
        child: Container(
          width: size * 0.38,
          height: size * 0.38,
          decoration: const BoxDecoration(shape: BoxShape.circle, color: Z.live),
        ),
      ),
      SizedBox(width: size * 0.4),
      Text('zynko',
          style: TextStyle(
              fontSize: size, fontWeight: FontWeight.w800, letterSpacing: -0.5, color: Z.paper)),
    ]);
  }
}
