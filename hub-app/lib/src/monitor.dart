// A live picture from the engine: Program or one input.

import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'native.dart';
import 'theme.dart';

class Monitor extends StatefulWidget {
  const Monitor({super.key, required this.engine, this.input, this.fps = 10, this.expand = false});

  final HubEngine engine;

  /// null for Program.
  final int? input;
  final int fps;

  /// Fill the space given instead of keeping 16:9 (the picture is cropped).
  final bool expand;

  @override
  State<Monitor> createState() => _MonitorState();
}

class _MonitorState extends State<Monitor> {
  Timer? _timer;
  ui.Image? _image;
  int _serial = 0;
  bool _decoding = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(Duration(milliseconds: 1000 ~/ widget.fps), (_) => _pull());
  }

  @override
  void didUpdateWidget(Monitor old) {
    super.didUpdateWidget(old);
    if (old.input != widget.input) _serial = 0;
  }

  void _pull() {
    if (_decoding) return;
    final p = widget.engine.picture(widget.input, after: _serial);
    if (p == null) return;
    _decoding = true;
    _serial = p.serial;
    ui.decodeImageFromPixels(p.rgba, p.width, p.height, ui.PixelFormat.rgba8888, (img) {
      _decoding = false;
      if (!mounted) {
        img.dispose();
        return;
      }
      setState(() {
        _image?.dispose();
        _image = img;
      });
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final box = ColoredBox(
        color: Colors.black,
        child: _image == null
            ? const Center(
                child: Text('No picture yet', style: TextStyle(color: Z.idle, fontSize: 12)))
            : RawImage(image: _image, fit: BoxFit.cover, filterQuality: FilterQuality.medium),
    );
    return widget.expand ? SizedBox.expand(child: box) : AspectRatio(aspectRatio: 16 / 9, child: box);
  }
}
