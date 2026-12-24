// Draws the hub app's screens to PNG files, with the real engine running
// (test pattern on), so they can be checked without a display.
//
//   flutter test tool/screens_test.dart
//
// Writes build/screens/*.png.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zynko_hub/src/camera_screen.dart';
import 'package:zynko_hub/src/channel_screen.dart';
import 'package:zynko_hub/src/controller.dart';
import 'package:zynko_hub/src/live_screen.dart';
import 'package:zynko_hub/src/model.dart';
import 'package:zynko_hub/src/native.dart';
import 'package:zynko_hub/src/outputs_sheet.dart';
import 'package:zynko_hub/src/pair_sheet.dart';
import 'package:zynko_hub/src/sound_panel.dart';
import 'package:zynko_hub/src/theme.dart';

Future<void> _loadFonts() async {
  // Real letters instead of the test font's blocks.
  final root = Platform.environment['FLUTTER_ROOT'] ??
      File(Platform.resolvedExecutable).parent.parent.parent.parent.parent.parent.path;
  final dir = Directory('$root/bin/cache/artifacts/material_fonts');
  if (!dir.existsSync()) return;
  final roboto = FontLoader('Roboto');
  for (final f in dir.listSync().whereType<File>()) {
    final n = f.uri.pathSegments.last;
    if (n.startsWith('Roboto-') && n.endsWith('.ttf')) {
      roboto.addFont(Future.value(ByteData.view(f.readAsBytesSync().buffer)));
    }
  }
  await roboto.load();
  final icons = File('$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  if (icons.existsSync()) {
    final l = FontLoader('MaterialIcons')
      ..addFont(Future.value(ByteData.view(icons.readAsBytesSync().buffer)));
    await l.load();
  }
}

Future<void> _shot(WidgetTester t, GlobalKey key, String name) async {
  await t.runAsync(() async {
    final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final img = await boundary.toImage(pixelRatio: 1);
    final png = await img.toByteData(format: ui.ImageByteFormat.png);
    Directory('build/screens').createSync(recursive: true);
    File('build/screens/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
  });
}

final _nav = GlobalKey<NavigatorState>();

Widget _frame(GlobalKey key, Widget child) => RepaintBoundary(
      key: key,
      child: MaterialApp(
          navigatorKey: _nav,
          debugShowCheckedModeBanner: false,
          theme: Z.theme().copyWith(textTheme: Z.theme().textTheme.apply(fontFamily: 'Roboto')),
          home: child),
    );

// ignore_for_file: use_build_context_synchronously

void main() {
  testWidgets('hub screens', (t) async {
    await _loadFonts();
    t.view.physicalSize = const Size(1600, 900);
    t.view.devicePixelRatio = 1;
    final engine = HubEngine.start(
        {'name': 'Zynko Hub', 'port': 9790, 'test_pattern': true, 'program_name': 'Zynko Test Program'});
    final hub = HubController(engine);
    final key = GlobalKey();

    await t.pumpWidget(_frame(key, LiveScreen(hub: hub)));
    // Let pictures arrive and decode.
    for (var i = 0; i < 20; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await t.pump(const Duration(milliseconds: 100));
    }
    await _shot(t, key, '1-live-real-engine');

    // A made-up church service: three phones, one live, a phone asking to join.
    hub.frozen = true;
    hub.snap = HubSnapshot({
      'name': 'Zynko Hub',
      'tracking_ready': true,
      'soundcard_supported': true,
      'sound_devices': [
        {'name': 'Line In (2- USB Audio CODEC )', 'channels': 2, 'sample_rate': 48000, 'in_use': true},
        {'name': 'Behringer UMC404HD', 'channels': 4, 'sample_rate': 48000},
      ],
      'addresses': ['192.168.1.20', '10.110.255.47'],
      'program': {'live': 1, 'next': 2, 'fps': 30, 'black': false, 'frames': 9000},
      'inputs': [
        {'id': 1, 'name': 'Pulpit', 'kind': 'phone', 'connected': true, 'live': true, 'fps': 30, 'height': 1080, 'battery_percent': 82, 'temperature_c': 36, 'zoom': 1.6, 'zoom_min': 1, 'zoom_max': 10,
          'tracking': {
            'settings': {'follow': 'person', 'person': 1, 'shot': 'medium', 'movement': 0.3},
            'people': [
              {'id': 1, 'label': 'Pastor', 'x': 0.42, 'y': 0.18, 'w': 0.14, 'h': 0.7, 'followed': true},
              {'id': 2, 'label': '', 'x': 0.72, 'y': 0.25, 'w': 0.12, 'h': 0.6},
            ],
            'frame': [0.24, 0.1, 0.5, 0.5],
            'status': 'Following Pastor',
            'rate': 8,
          }},
        {'id': 2, 'name': 'Wide shot', 'kind': 'phone', 'connected': true, 'next': true, 'fps': 30, 'height': 720, 'talking': true},
        {'id': 3, 'name': 'Choir', 'kind': 'phone', 'connected': false, 'fps': 0, 'height': 540},
        {'id': 99, 'name': 'Test pattern', 'kind': 'test_pattern', 'connected': true, 'fps': 30, 'height': 720},
      ],
      'available': [
        {'kind': 'capture', 'key': '0', 'name': 'USB3 HDMI capture', 'info': 'Plugged into this PC'},
        {'kind': 'ndi', 'key': 'SLIDES-PC (Slides)', 'name': 'Slides', 'info': 'NDI from SLIDES-PC'},
      ],
      'pairing': [
        {'device_id': 'd9', 'name': 'Samuel’s phone', 'model': 'V2419', 'code': '609180'},
      ],
      'sound': {
        'preset': 'Preaching',
        'master_db': 0,
        'master_peak_db': -9,
        'master_rms_db': -18,
        'channels': [
          {'id': 1, 'name': 'USB Audio CODEC 1-2', 'source': 'desk', 'fader_db': -2, 'peak_db': -8, 'high_pass_hz': 100, 'leveller': true, 'low_db': -2, 'mid_db': 1.5, 'mid_hz': 3000, 'delay_ms': 120},
          {'id': 2, 'name': 'Pulpit', 'input': 1, 'source': 'camera', 'fader_db': 0, 'mute': true, 'peak_db': -30},
          {'id': 3, 'name': 'Wide shot', 'input': 2, 'source': 'camera', 'fader_db': 0, 'mute': true, 'peak_db': -20},
        ],
      },
    });
    await t.pump(const Duration(milliseconds: 200));
    await t.pump(const Duration(milliseconds: 200));
    await _shot(t, key, '2-live-service');

    final ctx = _nav.currentContext!;
    showDialog<void>(context: ctx, builder: (_) => PairSheet(hub: hub));
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 60));
    }
    await _shot(t, key, '3-add-camera');
    _nav.currentState!.pop();
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 60));
    }

    _nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => CameraScreen(hub: hub, input: 1)));
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 60));
    }
    await _shot(t, key, '4-camera');
    _nav.currentState!.pop();
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 60));
    }

    showDialog<void>(context: ctx, builder: (_) => OutputsSheet(snap: hub.snap));
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 60));
    }
    await _shot(t, key, '5-outputs');
    _nav.currentState!.pop();
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 60));
    }

    _nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => ChannelScreen(hub: hub, channel: 1)));
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 60));
    }
    await _shot(t, key, '6-sound-channel');
    _nav.currentState!.pop();
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 60));
    }

    _nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => SoundScreen(hub: hub)));
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 60));
    }
    await _shot(t, key, '7-sound-page');
    _nav.currentState!.pop();
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 60));
    }

    await t.pumpWidget(const SizedBox());
    hub.dispose();
  });
}
