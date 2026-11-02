import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:zynko_core/zynko_core.dart';

class MockRustApi extends Fake implements RustLibApi {
  @override
  String crateApiSimpleGreet({required String name}) =>
      'Rust core v1 ready for $name';

  @override
  Future<void> crateApiSimpleInitApp() async {}

  @override
  int crateApiSimpleProtocolVersion() => 1;

  @override
  EnvelopeSummary crateApiEnvelopeDecodeEnvelope({required String json}) {
    final decoded = jsonDecode(json) as Map<String, dynamic>;
    final error = decoded['error'] as Map<String, dynamic>?;
    return EnvelopeSummary(
      version: decoded['v'] as int,
      id: decoded['id'] as String,
      kind: decoded['type'] as String,
      name: decoded['name'] as String,
      ok: decoded['ok'] as bool?,
      errorCode: error?['code'] as String?,
    );
  }
}

void main() {
  setUpAll(() => RustLib.initMock(api: MockRustApi()));

  test('public Dart API reaches the Rust bridge API', () {
    expect(greet(name: 'Test'), 'Rust core v1 ready for Test');
    expect(protocolVersion(), 1);
  });

  test('Dart binding decodes the documented Part 6.3 envelope fixtures', () {
    final command = decodeEnvelope(
      json: '{"v":1,"id":"c1f2","type":"cmd","name":"camera.set",'
          '"ts":1761640000123,'
          '"payload":{"iso":400,"shutter_us":8333,"wb_kelvin":5600}}',
    );
    expect(command.version, 1);
    expect(command.id, 'c1f2');
    expect(command.kind, 'cmd');
    expect(command.name, 'camera.set');
    expect(command.ok, isNull);
    expect(command.errorCode, isNull);

    final errorReply = decodeEnvelope(
      json: '{"v":1,"id":"c1f2","type":"res","name":"camera.set",'
          '"ts":1761640000130,"ok":false,'
          '"error":{"code":"out_of_range","field":"iso","min":50,"max":3200}}',
    );
    expect(errorReply.kind, 'res');
    expect(errorReply.ok, isFalse);
    expect(errorReply.errorCode, 'out_of_range');
  });
}
