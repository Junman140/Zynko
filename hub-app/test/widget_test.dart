import 'package:flutter_test/flutter_test.dart';
import 'package:zynko_hub/src/model.dart';

void main() {
  test('reads the engine snapshot', () {
    final s = HubSnapshot({
      'name': 'Church hub',
      'addresses': ['10.0.0.5'],
      'program': {'live': 1, 'next': 99, 'fps': 30, 'black': false},
      'inputs': [
        {'id': 1, 'name': 'V2419', 'kind': 'phone', 'connected': true, 'live': true, 'fps': 29.8, 'height': 540},
        {'id': 99, 'name': 'Test pattern', 'kind': 'test_pattern', 'connected': true, 'next': true},
      ],
      'pairing': [
        {'device_id': 'd1', 'name': 'Pixel', 'model': 'Pixel 8', 'code': '926605'},
      ],
      'sound': {
        'preset': 'Preaching',
        'channels': [
          {'id': 3, 'name': 'V2419', 'input': 1, 'fader_db': -6, 'mute': false, 'peak_db': -12},
        ],
      },
    });
    expect(s.input(s.live)!.name, 'V2419');
    expect(s.input(1)!.health, '540p · 30 fps');
    expect(s.input(99)!.kindLabel, 'Test pattern');
    expect(s.pairing.first.spaced, '926 605');
    expect(s.channelFor(1)!.faderDb, -6);
    expect(HubSnapshot.empty().inputs, isEmpty);
  });
}
