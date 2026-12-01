import 'package:control_hub/hub_controller.dart';
import 'package:control_hub/ndi_receive_session.dart';
import 'package:control_hub/ndi_receive_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zynko_core/zynko_core.dart';

void main() {
  testWidgets('source refresh failure uses the typed safe feedback path', (
    tester,
  ) async {
    final controller = HubController(protocolVersionOverride: 1);
    final session = NdiReceiveSession(platform: _FailingSourcePlatform());

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 800,
            child: NdiReceiveView(
              controller: controller,
              receiveSession: session,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(
      find.text(
        'An input needs attention. Check Settings for connection details.',
      ),
      findsOneWidget,
    );
    expect(find.text('private source-discovery detail'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  });
}

class _FailingSourcePlatform implements NdiReceivePlatform {
  @override
  bool get isAvailable => true;

  @override
  String? get error => null;

  @override
  Future<List<NdiSource>> listSources({required int timeoutMs}) async {
    throw StateError('private source-discovery detail');
  }

  @override
  Future<BigInt> startReceive({required String sourceName}) async =>
      throw UnimplementedError();

  @override
  void stopReceive({required BigInt handle}) {}

  @override
  NdiReceiveStatus receiveStatus({required BigInt handle}) =>
      throw UnimplementedError();

  @override
  void setAudioControl({
    required BigInt handle,
    required double gain,
    required bool muted,
    required int delayMs,
  }) {}

  @override
  Future<NdiVideoFrame?> latestThumbnail({
    required BigInt handle,
    required int maxWidth,
    required int maxHeight,
  }) async => null;
}
