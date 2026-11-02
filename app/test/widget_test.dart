import 'dart:async';

import 'package:camera_app/main.dart';
import 'package:camera_app/camera_shell_platform.dart';
import 'package:camera_app/lut/cube_lut.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeCameraPlatform implements CameraShellPlatform {
  _FakeCameraPlatform({this.granted = true, this.notificationsGranted = true});

  final bool granted;
  final bool notificationsGranted;
  bool keepScreenOn = false;
  int starts = 0;
  int stops = 0;
  int settingsOpens = 0;
  final appliedControls = <Map<String, dynamic>>[];
  final unsupportedControls = <String>{};
  void Function(CameraShellEvent event)? eventHandler;
  bool ndiRunning = false;
  bool usbOutputRunning = false;
  String? startedNdiName;
  String? startedNdiMode;
  double? ndiClockOffsetMs;

  @override
  bool get supportsCapabilities => true;

  @override
  bool get supportsLut => true;

  @override
  bool get supportsAudio => true;

  @override
  bool get supportsNdi => true;

  @override
  Future<CameraPermissions> requestPermissions() async => CameraPermissions(
    camera: granted,
    microphone: granted,
    notifications: notificationsGranted,
  );

  @override
  Future<int> startPreview() async {
    starts++;
    return 7;
  }

  @override
  Future<Map<String, dynamic>> getCapabilities() async => {
    'camera2_level': 'FULL',
    'ae_lock_available': true,
    'awb_lock_available': true,
    'tap_to_focus_available': true,
    'focus_distance_max': 1.0,
    'capabilities': {
      'lenses': [
        {
          'id': 'camera-0',
          'facing': 'back',
          'zoom': [1.0, 4.0],
        },
      ],
      'iso': [50, 6400],
      'shutter_us': [100, 1000000],
      'ev': [-3.0, 3.0, 0.333333],
      'wb_kelvin': [2500, 10000],
      'manual_focus': true,
      'formats': [
        {
          'w': 1920,
          'h': 1080,
          'fps': [24, 25, 30],
        },
      ],
      'outputs': {'ndi': false, 'ndi_hx': false, 'usb_video': false},
    },
  };

  @override
  Future<Map<String, dynamic>> applyControls(
    Map<String, dynamic> controls,
  ) async {
    if (controls.keys.any(unsupportedControls.contains)) {
      throw StateError('Control is unsupported on this camera');
    }
    appliedControls.add(controls);
    return controls;
  }

  @override
  Future<void> setCubeLut(
    CubeLut lut, {
    required bool enabled,
    required double intensity,
  }) async {}

  @override
  Future<void> setFlatMonitor(bool enabled) async {}

  @override
  Future<void> setOverlay(String name, bool enabled) async {}

  @override
  Future<List<Map<String, dynamic>>> getAudioDevices() async => const [];

  @override
  Future<Map<String, dynamic>> startAudio({
    int? deviceId,
    double? gain,
  }) async => const {};

  @override
  Future<Map<String, dynamic>> stopAudio() async => const {};

  @override
  Future<void> setAudioDevice(int? deviceId) async {}

  @override
  Future<void> setAudioGain(double gain) async {}

  @override
  Future<Map<String, dynamic>> getAudioStatus() async => const {};

  @override
  Future<void> startNdi({String? name, String? mode}) async {
    startedNdiName = name;
    startedNdiMode = mode;
    ndiRunning = true;
  }

  @override
  Future<void> stopNdi() async {
    ndiRunning = false;
  }

  @override
  Future<void> setNdiClockOffsetMs(double offsetMs) async {
    ndiClockOffsetMs = offsetMs;
  }

  @override
  Future<Map<String, dynamic>> getNdiStatus() async => {
    'running': ndiRunning,
    'name': startedNdiName ?? 'Zynko-Camera',
    'mode': startedNdiMode ?? 'full',
    'has_sdk': true,
  };

  @override
  Future<Map<String, dynamic>> getUsbDisplay() async => {
    'available': true,
    'connected': true,
    'running': usbOutputRunning,
    'mode': '1080p',
  };

  @override
  Future<Map<String, dynamic>> startUsbCleanOutput() async {
    usbOutputRunning = true;
    return await getUsbDisplay();
  }

  @override
  Future<Map<String, dynamic>> stopUsbCleanOutput() async {
    usbOutputRunning = false;
    return await getUsbDisplay();
  }

  @override
  Future<Map<String, dynamic>> getHealth() async => const {};

  @override
  Future<void> setIdentify(bool enabled) async {}

  @override
  Future<void> setLutEnabled(bool enabled) async {}

  @override
  Future<void> setLutIntensity(double intensity) async {}

  @override
  Future<void> stopPreview(int textureId) async {
    stops++;
  }

  @override
  Future<void> setKeepScreenOn(bool enabled) async {
    keepScreenOn = enabled;
  }

  @override
  Future<void> openAppSettings() async {
    settingsOpens++;
  }

  @override
  Future<void> openNdiWebsite() async {}

  @override
  void setEventHandler(void Function(CameraShellEvent event)? handler) {
    eventHandler = handler;
  }
}

void main() {
  testWidgets('camera monitor reports the Rust bridge and camera state', (
    tester,
  ) async {
    await tester.pumpWidget(
      const CameraApp(coreStatus: 'Rust core v1 ready for Camera'),
    );

    expect(find.text('Broadcast Camera'), findsOneWidget);
    expect(find.text('CAMERA STANDBY'), findsOneWidget);
    expect(find.text('CAMERA PREVIEW'), findsOneWidget);
    expect(find.text('Native capture is not connected yet'), findsOneWidget);
    expect(find.text('Rust core v1 ready for Camera'), findsOneWidget);
    expect(find.text('HUB OFFLINE'), findsOneWidget);
  });

  testWidgets('camera start asks permission then runs and stops preview', (
    tester,
  ) async {
    final platform = _FakeCameraPlatform();
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: CameraMonitorScreen(coreStatus: 'ready', platform: platform),
        ),
      ),
    );

    await tester.tap(find.text('Start camera'));
    await tester.pumpAndSettle();
    expect(find.text('Camera and microphone access'), findsOneWidget);
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    expect(platform.starts, 1);
    expect(platform.keepScreenOn, isTrue);
    expect(find.text('CAMERA LIVE'), findsOneWidget);
    expect(find.text('Stop camera'), findsOneWidget);

    platform.eventHandler?.call(
      const CameraShellEvent(
        CameraShellEventKind.notice,
        message: 'Camera use is temporarily interrupted.',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Camera use is temporarily interrupted.'), findsOneWidget);
    platform.eventHandler?.call(
      const CameraShellEvent(CameraShellEventKind.resumed),
    );
    await tester.pump();
    expect(find.text('CAMERA LIVE'), findsOneWidget);
    expect(find.text('Camera use is temporarily interrupted.'), findsNothing);

    await tester.ensureVisible(find.text('Stop camera'));
    await tester.tap(find.text('Stop camera'));
    await tester.pumpAndSettle();
    expect(find.text('Stop camera?'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Stop camera'),
      ),
    );
    await tester.pumpAndSettle();
    expect(platform.stops, 1);
    expect(platform.keepScreenOn, isFalse);
    expect(find.text('CAMERA STANDBY'), findsOneWidget);
  });

  testWidgets('permission denial stays recoverable and offers settings', (
    tester,
  ) async {
    final platform = _FakeCameraPlatform(granted: false);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: CameraMonitorScreen(coreStatus: 'ready', platform: platform),
        ),
      ),
    );

    await tester.tap(find.text('Start camera'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    expect(platform.starts, 0);
    expect(
      find.text(
        'Camera and microphone permissions are required to start preview.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Open app settings'));
    expect(platform.settingsOpens, 1);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('camera still starts if notification permission is denied', (
    tester,
  ) async {
    final platform = _FakeCameraPlatform(notificationsGranted: false);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: CameraMonitorScreen(coreStatus: 'ready', platform: platform),
        ),
      ),
    );

    await tester.tap(find.text('Start camera'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    expect(platform.starts, 1);
    expect(find.textContaining('Notifications are disabled'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('production output paths are exclusive and report native state', (
    tester,
  ) async {
    final platform = _FakeCameraPlatform();
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: CameraMonitorScreen(coreStatus: 'ready', platform: platform),
        ),
      ),
    );
    await tester.tap(find.text('Start camera'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Start NDI'));
    expect(
      find.text('NDI® is a registered trademark of Vizrt NDI AB.'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'NDI website'))
          .onPressed,
      isNotNull,
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'NDI source name'),
      'stage-left',
    );
    final ndiModeField = find.widgetWithText(
      DropdownButtonFormField<String>,
      'Full NDI',
    );
    await tester.ensureVisible(ndiModeField);
    await tester.tap(ndiModeField);
    await tester.pumpAndSettle();
    final hxItem = find.text('NDI HX (requires Advanced SDK)').last;
    expect(hxItem, findsOneWidget);
    expect(
      tester
          .widget<DropdownMenuItem<String>>(
            find.ancestor(
              of: hxItem,
              matching: find.byType(DropdownMenuItem<String>),
            ),
          )
          .enabled,
      isFalse,
    );
    await tester.tap(find.text('Full NDI').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start NDI'));
    await tester.pumpAndSettle();
    expect(platform.startedNdiName, 'stage-left');
    expect(platform.startedNdiMode, 'full');
    expect(find.textContaining('Active output: NDI'), findsOneWidget);
    expect(
      tester
          .widget<OutlinedButton>(
            find.widgetWithText(OutlinedButton, 'Start USB-C clean output'),
          )
          .onPressed,
      isNull,
    );

    await tester.ensureVisible(find.text('Stop NDI'));
    await tester.tap(find.text('Stop NDI'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Start USB-C clean output'));
    await tester.tap(find.text('Start USB-C clean output'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Active output: USB-C'), findsOneWidget);
    expect(
      tester
          .widget<OutlinedButton>(
            find.widgetWithText(OutlinedButton, 'Start NDI'),
          )
          .onPressed,
      isNull,
    );

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'saved looks can be created and reapplied from the local library',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final platform = _FakeCameraPlatform();
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: CameraMonitorScreen(
              coreStatus: 'ready',
              platform: platform,
              normalizeCapabilitiesOverride: (json) => json,
              initialCameraStateOverride: (_) => '{"iso":100,"shutter_us":10000,"ev":0,"zoom":1,"wb_kelvin":5600,"focus_mode":"auto","focus_pos":0,"exposure_mode":"manual","wb_mode":"auto","tally":"off"}',
              normalizeStateOverride: (json) => json,
              stateStreamOverride: const Stream<String>.empty(),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Read device capabilities'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Start camera'));
      await tester.tap(find.text('Start camera'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Continue'));
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Save current look'));
      await tester.tap(find.text('Save current look'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Look name'),
        'Wedding warm',
      );
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(find.text('Wedding warm'), findsOneWidget);
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getStringList('camera_saved_looks');
      expect(raw, isNotNull);
      expect(raw!.length, 1);
      expect(raw.single, contains('Wedding warm'));

      platform.unsupportedControls.add('iso');
      await tester.ensureVisible(find.text('Wedding warm'));
      await tester.tap(find.text('Wedding warm'));
      await tester.pumpAndSettle();
      expect(platform.appliedControls, isNotEmpty);
      expect(
        find.textContaining('Applied look “Wedding warm”; skipped: iso'),
        findsOneWidget,
      );

      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('device inventory is normalized through the shared schema', (
    tester,
  ) async {
    final platform = _FakeCameraPlatform();
    final stateUpdates = StreamController<String>.broadcast();
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: CameraMonitorScreen(
            coreStatus: 'ready',
            platform: platform,
            normalizeCapabilitiesOverride: (json) => json,
            initialCameraStateOverride: (_) => '{"lens":"camera-0","zoom":1.0,"focus_mode":"auto","focus_pos":0.0,"exposure_mode":"auto","iso":50.0,"shutter_us":1000000.0,"ev":0.0,"wb_mode":"auto","wb_kelvin":5600.0,"tint":0.0,"exposure_locked":false,"focus_locked":false,"wb_locked":false,"tally":"off"}',
            normalizeStateOverride: (json) => json,
            stateStreamOverride: stateUpdates.stream,
          ),
        ),
      ),
    );

    await tester.tap(find.text('Read device capabilities'));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Camera2 FULL • 1 lenses • 1 formats'),
      findsOneWidget,
    );
    expect(find.textContaining('"manual_focus":true'), findsOneWidget);
    stateUpdates.add(
      '{"lens":"camera-0","zoom":1.0,"focus_mode":"auto","focus_pos":0.0,"exposure_mode":"auto","iso":800.0,"shutter_us":1000000.0,"ev":0.0,"wb_mode":"auto","wb_kelvin":5600.0,"tint":0.0,"exposure_locked":false,"focus_locked":false,"wb_locked":false,"tally":"off"}',
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('ISO 800.0'), findsOneWidget);

    await tester.ensureVisible(find.text('Camera controls'));
    await tester.tap(find.text('Program tally'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Camera controls'));
    await tester.pumpAndSettle();

    Future<void> chooseTwentyFiveFps() async {
      await tester.tap(find.byType(DropdownButtonFormField<String>).at(1));
      await tester.pumpAndSettle();
      await tester.tap(find.text('1920×1080 @ 25 fps').last);
      await tester.pumpAndSettle();
    }

    await chooseTwentyFiveFps();
    expect(find.text('Camera is on program'), findsOneWidget);
    expect(platform.appliedControls, isEmpty);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await chooseTwentyFiveFps();
    await tester.tap(find.text('Change anyway'));
    await tester.pumpAndSettle();
    expect(platform.appliedControls.single['fps'], 25);
    expect(platform.appliedControls.single['force'], isTrue);

    expect(find.text('Exposure'), findsOneWidget);
    await tester.drag(find.byType(ListView).last, const Offset(0, -500));
    await tester.pumpAndSettle();
    expect(find.text('Focus'), findsOneWidget);
    await tester.drag(find.byType(ListView).last, const Offset(0, -500));
    await tester.pumpAndSettle();
    expect(find.text('White balance'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await stateUpdates.close();
  });
}
