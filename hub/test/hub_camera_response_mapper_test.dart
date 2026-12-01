import 'dart:convert';

import 'package:control_hub/hub_camera_response_mapper.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('camera response envelope', () {
    test('accepts raw objects, payload objects, and nested JSON payloads', () {
      expect(HubCameraResponseMapper.decodePayload('{"iso":200}'), {
        'iso': 200,
      });
      expect(
        HubCameraResponseMapper.decodePayload(
          jsonEncode({
            'ok': true,
            'payload': {'iso': 400},
          }),
        ),
        {'iso': 400},
      );
      expect(
        HubCameraResponseMapper.decodePayload(
          jsonEncode({'payload': '{"iso":800}'}),
        ),
        {'iso': 800},
      );
    });

    test('rejects protocol errors and malformed response shapes', () {
      expect(
        () => HubCameraResponseMapper.decodePayload(
          jsonEncode({
            'ok': false,
            'error': {'detail': 'camera busy'},
          }),
        ),
        throwsA(
          isA<StateError>().having((e) => e.message, 'message', 'camera busy'),
        ),
      );
      expect(
        () => HubCameraResponseMapper.decodePayload('[]'),
        throwsFormatException,
      );
      expect(
        HubCameraResponseMapper.decodePayload('{"payload":"[]"}'),
        isEmpty,
      );
    });
  });

  group('camera health', () {
    test(
      'prioritizes safe native warning, then thermal, battery, and network',
      () {
        expect(
          HubCameraResponseMapper.health({
            'warnings': ['Low Power Mode enabled', 'Second warning'],
            'thermal': 'critical',
            'battery': {'percent': 5},
          }).warning,
          'Low Power Mode enabled',
        );
        expect(
          HubCameraResponseMapper.health({'thermal': 'serious'}).warning,
          'Thermal warning',
        );
        expect(
          HubCameraResponseMapper.health({
            'battery': {'percent': 8},
          }).warning,
          'Battery critical',
        );
        expect(
          HubCameraResponseMapper.health({
            'network': {'quality': 'poor'},
          }).warning,
          'Network unstable',
        );
      },
    );

    test(
      'redacts unknown peer warning and invalid network or battery data',
      () {
        final values = HubCameraResponseMapper.health({
          'warnings': ['/private/camera/secret-token'],
          'network': {'quality': '/private/network/secret-token'},
          'battery': {'percent': 999},
        });

        expect(values.warning, 'Camera reported a warning.');
        expect(values.networkQuality, isNull);
        expect(values.batteryPercent, isNull);
        expect(values.clearNetworkQuality, isTrue);
        expect(values.clearBatteryPercent, isTrue);
      },
    );

    test('sets normalized values and explicit clear flags', () {
      final values = HubCameraResponseMapper.health({
        'battery': {'percent': 19.6},
        'thermal': 'fair',
        'network': {'quality': 'good'},
      });
      expect(values.batteryPercent, 20);
      expect(values.thermal, 'warm');
      expect(values.networkQuality, 'good');
      expect(values.clearBatteryPercent, isFalse);
      expect(values.clearThermal, isTrue);
      expect(values.clearNetworkQuality, isTrue);

      final cleared = HubCameraResponseMapper.health({
        'battery': {'percent': 'unknown'},
        'thermal': 'unknown',
        'network': {},
      });
      expect(cleared.clearBatteryPercent, isTrue);
      expect(cleared.clearThermal, isTrue);
      expect(cleared.clearNetworkQuality, isTrue);
      expect(cleared.clearWarning, isTrue);
    });
  });

  test('normalizes output states with error taking precedence', () {
    expect(HubCameraResponseMapper.outputStatus({'ndi': 'off'}), 'idle');
    expect(HubCameraResponseMapper.outputStatus({'ndi': 'starting'}), 'live');
    expect(
      HubCameraResponseMapper.outputStatus({'ndi': 'on', 'usb_video': 'error'}),
      'error',
    );
  });
}
