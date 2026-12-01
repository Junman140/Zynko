import 'package:control_hub/hub_camera.dart';
import 'package:control_hub/selected_camera_panel_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'decodes JSON objects and uses an empty snapshot for malformed input',
    () {
      expect(SelectedCameraPanelModel.decodeJson('{"iso":800}'), {'iso': 800});
      expect(SelectedCameraPanelModel.decodeJson('not json'), isEmpty);
      expect(SelectedCameraPanelModel.decodeJson('[]'), isEmpty);
    },
  );

  test('capability ranges reject malformed and inverted values', () {
    expect(
      SelectedCameraPanelModel.capabilityRange([100, 1600], const [50, 6400]),
      (100.0, 1600.0),
    );
    expect(
      SelectedCameraPanelModel.capabilityRange([1600, 100], const [50, 6400]),
      (50.0, 6400.0),
    );
    expect(
      SelectedCameraPanelModel.capabilityRange(['bad'], const [50, 6400]),
      (50.0, 6400.0),
    );
    expect(
      SelectedCameraPanelModel.capabilityRange(
        [double.nan, 1600],
        const [50, 6400],
      ),
      (50.0, 6400.0),
    );
    expect(
      SelectedCameraPanelModel.capabilityRange(
        [100, double.infinity],
        const [50, 6400],
      ),
      (50.0, 6400.0),
    );
  });

  test('control values and modes tolerate malformed peer state', () {
    const range = (50.0, 6400.0);
    expect(SelectedCameraPanelModel.controlValue('bad', 800, range), 800);
    expect(SelectedCameraPanelModel.controlValue(double.nan, 800, range), 800);
    expect(SelectedCameraPanelModel.controlValue(9000, 800, range), 6400);
    expect(SelectedCameraPanelModel.controlValue(-1, 800, range), 50);
    expect(SelectedCameraPanelModel.controlMode('manual'), 'manual');
    expect(SelectedCameraPanelModel.controlMode(123), 'auto');
    expect(SelectedCameraPanelModel.controlMode('/private/mode'), 'auto');
  });

  test('format options discard malformed rates and duplicate menu values', () {
    final options = SelectedCameraPanelModel.formatOptions([
      {
        'w': 1920,
        'h': 1080,
        'fps': [30, 'bad', double.nan, 29.97, 30],
      },
      {
        'w': 1920,
        'h': 1080,
        'fps': [30, 60],
      },
      {
        'w': -1,
        'h': 1080,
        'fps': [30],
      },
      {'w': 1280, 'h': 720, 'fps': 'not a list'},
    ]);

    expect(options.map((option) => option.value), [
      '1920:1080:30',
      '1920:1080:60',
    ]);
    expect(options.first.label, '1920×1080 @ 30 fps');
    expect(
      SelectedCameraPanelModel.selectedFormatValue({
        'w': 1920,
        'h': 1080,
        'fps_current': 60,
      }, options),
      '1920:1080:60',
    );
    expect(
      SelectedCameraPanelModel.selectedFormatValue({
        'w': 1920,
        'h': 1080,
        'fps_current': double.infinity,
      }, options),
      isNull,
    );
  });

  test('lens options reject duplicate IDs and a stale current selection', () {
    final options = SelectedCameraPanelModel.lensOptions([
      {
        'id': 'wide',
        'facing': 'back',
        'zoom': [1, 5],
      },
      {'id': 'wide', 'facing': 'front'},
      {'id': 'ultra', 'facing': '/private/device'},
      {'id': '', 'facing': 'back'},
      {'id': 7, 'facing': 'back'},
    ]);

    expect(options.map((option) => option.id), ['wide', 'ultra']);
    expect(options.last.label, 'ultra (unknown)');
    expect(SelectedCameraPanelModel.selectedLens(options, 'stale')?.id, 'wide');
    expect(
      SelectedCameraPanelModel.selectedLensValue(options, 'stale'),
      isNull,
    );
    expect(
      SelectedCameraPanelModel.selectedLensValue(options, 'ultra'),
      'ultra',
    );
  });

  test(
    'reports only camera capabilities supported by the supplied snapshot',
    () {
      expect(
        SelectedCameraPanelModel.capabilityLabels({
          'iso': [50, 6400],
          'wb_kelvin': [2500, 10000],
          'manual_focus': true,
          'outputs': {'ndi': true, 'usb_video': false},
        }),
        {'Exposure', 'White balance', 'Focus', 'Output'},
      );
      expect(SelectedCameraPanelModel.capabilityLabels({}), isEmpty);
    },
  );

  test('health summary follows warning and severity precedence', () {
    final camera = _camera(
      warning: 'Pairing is required',
      outputStatus: 'offline',
      thermal: 'high',
      batteryPercent: 10,
    );
    expect(
      SelectedCameraPanelModel.healthSummary(camera),
      'Pairing is required',
    );
    expect(
      SelectedCameraPanelModel.healthSummary(_camera(outputStatus: 'offline')),
      'Output offline',
    );
    expect(
      SelectedCameraPanelModel.healthSummary(_camera(thermal: 'high')),
      'Thermal limit reached',
    );
    expect(
      SelectedCameraPanelModel.healthSummary(_camera(thermal: 'warm')),
      'Running warm',
    );
    expect(
      SelectedCameraPanelModel.healthSummary(_camera(batteryPercent: 20)),
      'Battery low',
    );
    expect(
      SelectedCameraPanelModel.healthSummary(_camera(networkQuality: 'poor')),
      'Network unstable',
    );
    expect(SelectedCameraPanelModel.healthSummary(_camera()), 'Healthy');
  });
}

HubCamera _camera({
  String? warning,
  String? outputStatus,
  String? thermal,
  int? batteryPercent,
  String? networkQuality,
}) => HubCamera(
  cameraId: 'camera-1',
  name: 'Camera',
  host: '127.0.0.1',
  port: 9471,
  source: 'manual',
  model: 'Test camera',
  platform: 'test',
  proto: 1,
  paired: true,
  warning: warning,
  outputStatus: outputStatus,
  thermal: thermal,
  batteryPercent: batteryPercent,
  networkQuality: networkQuality,
);
