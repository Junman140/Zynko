import 'dart:async';

import 'package:camera_app/main.dart';
import 'package:camera_app/camera_shell_platform.dart';
import 'package:camera_app/lut/cube_lut.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zynko_shared/zynko_shared.dart';

class _FakeCameraPlatform implements CameraShellPlatform {
  _FakeCameraPlatform({this.granted = true, this.notificationsGranted = true});

  bool granted;
  final bool notificationsGranted;
  bool keepScreenOn = false;
  bool failStart = false;
  bool failStop = false;
  bool failTapToFocus = false;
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
  Future<String> getDeviceName() async => 'V2419';

  @override
  Future<int> startPreview() async {
    starts++;
    if (failStart) throw StateError('private native start detail');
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
    if (failTapToFocus && controls.containsKey('tap_x')) {
      throw StateError('private native focus detail');
    }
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
  Future<void> setNdiResolution(int maxLongEdge) async {}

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
    if (failStop) throw StateError('private native stop detail');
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
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  testWidgets('camera monitor reports the Rust bridge and camera state', (
    tester,
  ) async {
    final platform = _FakeCameraPlatform();
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: CameraMonitorScreen(
            coreStatus: 'Rust core v1 ready for Camera',
            platform: platform,
            normalizeCapabilitiesOverride: (json) => json,
            initialCameraStateOverride: (_) => '{"iso":100,"shutter_us":10000,"ev":0,"zoom":1,"wb_kelvin":5600,"focus_mode":"auto","focus_pos":0,"exposure_mode":"manual","wb_mode":"auto","tally":"off"}',
            normalizeStateOverride: (json) => json,
            stateStreamOverride: const Stream<String>.empty(),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pumpAndSettle();

    expect(platform.starts, 1);
    expect(find.text('PREVIEW'), findsOneWidget);
    expect(find.byTooltip('Camera settings'), findsOneWidget);
    expect(find.byTooltip('Phone connection details'), findsOneWidget);
    expect(find.byTooltip('Export support bundle'), findsOneWidget);
  });

  testWidgets('camera start asks permission then runs and stops preview', (
    tester,
  ) async {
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
    await tester.pump();
    await tester.pumpAndSettle();

    expect(platform.starts, 1);
    expect(platform.keepScreenOn, isTrue);
    expect(find.text('PREVIEW'), findsOneWidget);
    await tester.tap(find.byTooltip('Camera settings'));
    await tester.pumpAndSettle();
    expect(find.text('Settings'), findsOneWidget);

    platform.eventHandler?.call(
      const CameraShellEvent(
        CameraShellEventKind.notice,
        message: 'Camera use is temporarily interrupted.',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Camera preview updated.'), findsOneWidget);
    platform.eventHandler?.call(
      const CameraShellEvent(CameraShellEventKind.resumed),
    );
    await tester.pump();
    expect(platform.starts, 1);
    expect(platform.keepScreenOn, isTrue);

    await tester.tap(find.byTooltip('Stop camera'));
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
  });

  testWidgets('tap to focus maps rotated preview coordinates safely', (
    tester,
  ) async {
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
    await tester.pump();
    await tester.pumpAndSettle();

    platform.eventHandler?.call(
      const CameraShellEvent(
        CameraShellEventKind.displayRotation,
        displayRotationDegrees: 90,
        previewRotationDegrees: 90,
      ),
    );
    await tester.pumpAndSettle();

    final preview = find.byWidgetPredicate(
      (widget) =>
          widget is GestureDetector &&
          widget.onTapDown != null &&
          widget.key is GlobalKey,
    );
    expect(preview, findsOneWidget);
    final renderBox = tester.renderObject<RenderBox>(preview);
    final tapPosition = renderBox.localToGlobal(
      Offset(renderBox.size.width * 0.25, renderBox.size.height * 0.4),
    );
    await tester.tapAt(tapPosition);
    await tester.pumpAndSettle();

    expect(platform.appliedControls.last['tap_x'], closeTo(0.4, 0.001));
    expect(platform.appliedControls.last['tap_y'], closeTo(0.75, 0.001));

    platform.failTapToFocus = true;
    await tester.tapAt(tapPosition);
    await tester.pumpAndSettle();
    expect(
      find.text('Tap to focus could not be applied. Please retry.'),
      findsOneWidget,
    );
    expect(find.textContaining('private native focus detail'), findsNothing);
  });

  testWidgets('permission denial stays recoverable and offers settings', (
    tester,
  ) async {
    final platform = _FakeCameraPlatform(granted: false);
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
    await tester.pump();
    await tester.pumpAndSettle();

    expect(platform.starts, 0);
    expect(
      find.text(
        'Camera and microphone permissions are required to start preview.',
      ),
      findsOneWidget,
    );
    platform.granted = true;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(platform.starts, 1);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('preview startup reports safe operator text', (tester) async {
    final diagnostics = DiagnosticsService();
    final platform = _FakeCameraPlatform()..failStart = true;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: CameraMonitorScreen(
            coreStatus: 'ready',
            platform: platform,
            diagnostics: diagnostics,
            normalizeCapabilitiesOverride: (json) => json,
            initialCameraStateOverride: (_) => '{"iso":100,"shutter_us":10000,"ev":0,"zoom":1,"wb_kelvin":5600,"focus_mode":"auto","focus_pos":0,"exposure_mode":"manual","wb_mode":"auto","tally":"off"}',
            normalizeStateOverride: (json) => json,
            stateStreamOverride: const Stream<String>.empty(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.text(
        'Camera preview could not start. Check permissions and try again.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('private native start detail'), findsNothing);
    expect(
      diagnostics.events.map((event) => event.event),
      contains('camera.preview_start_failed'),
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('preview shutdown reports safe operator text', (tester) async {
    final diagnostics = DiagnosticsService();
    final platform = _FakeCameraPlatform()..failStop = true;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: CameraMonitorScreen(
            coreStatus: 'ready',
            platform: platform,
            diagnostics: diagnostics,
            normalizeCapabilitiesOverride: (json) => json,
            initialCameraStateOverride: (_) => '{"iso":100,"shutter_us":10000,"ev":0,"zoom":1,"wb_kelvin":5600,"focus_mode":"auto","focus_pos":0,"exposure_mode":"manual","wb_mode":"auto","tally":"off"}',
            normalizeStateOverride: (json) => json,
            stateStreamOverride: const Stream<String>.empty(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Camera settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Stop camera'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Stop camera'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(
      find.text('Camera preview could not stop cleanly. Please retry.'),
      findsOneWidget,
    );
    expect(find.textContaining('private native stop detail'), findsNothing);
    expect(
      diagnostics.events.map((event) => event.event),
      contains('camera.preview_stop_failed'),
    );
    platform.failStop = false;
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('camera still starts if notification permission is denied', (
    tester,
  ) async {
    final platform = _FakeCameraPlatform(notificationsGranted: false);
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
    await tester.pump();
    await tester.pumpAndSettle();

    expect(platform.starts, 1);
    expect(find.text('PREVIEW'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('camera settings show NDI status and resolution controls', (
    tester,
  ) async {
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
    await tester.pump();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byTooltip('Camera settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Output'));
    await tester.pumpAndSettle();
    expect(find.text('Network video'), findsOneWidget);
    expect(find.text('NDI resolution'), findsOneWidget);
    expect(find.text('Phone NDI output'), findsOneWidget);
    expect(find.text('Export support bundle'), findsOneWidget);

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
      await tester.pump();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Camera settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Image'));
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

      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getStringList('camera_saved_looks');
      expect(raw, isNotNull);
      expect(raw!.length, 1);
      expect(raw.single, contains('Wedding warm'));
      expect(find.text('Wedding warm'), findsOneWidget);

      platform.unsupportedControls.add('iso');
      await tester.ensureVisible(find.text('Wedding warm'));
      await tester.tap(find.text('Wedding warm'));
      await tester.pumpAndSettle();
      expect(platform.appliedControls, isNotEmpty);
      expect(
        find.text('Look applied with unsupported settings.'),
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
            initialCameraStateOverride: (_) => '{"lens":"camera-0","zoom":1.0,"focus_mode":"auto","focus_pos":0.0,"exposure_mode":"auto","iso":50.0,"shutter_us":1000000.0,"ev":0.0,"wb_mode":"auto","wb_kelvin":5600.0,"tint":0.0,"exposure_locked":false,"focus_locked":false,"wb_locked":false,"tally":"program"}',
            normalizeStateOverride: (json) => json,
            stateStreamOverride: stateUpdates.stream,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pumpAndSettle();

    expect(platform.starts, 1);
    stateUpdates.add(
      '{"lens":"camera-0","zoom":1.0,"focus_mode":"auto","focus_pos":0.0,"exposure_mode":"auto","iso":800.0,"shutter_us":1000000.0,"ev":0.0,"wb_mode":"auto","wb_kelvin":5600.0,"tint":0.0,"exposure_locked":false,"focus_locked":false,"wb_locked":false,"tally":"program"}',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Camera settings'));
    await tester.pumpAndSettle();
    expect(find.text('Exposure'), findsOneWidget);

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
