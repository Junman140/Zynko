import 'dart:async';

import 'package:camera_app/controller_credential_store.dart';
import 'package:camera_app/controller_mode_platform.dart';
import 'package:camera_app/controller_mode_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zynko_core/zynko_core.dart';

class _FakeControllerPlatform implements ControllerModePlatform {
  final eventsController = StreamController<HubEvent>.broadcast();
  final connectedTokens = <String>[];

  @override
  Future<PairingResult> pair({
    required String url,
    required String hubId,
    required String pin,
    required String pinnedFingerprint,
  }) async => PairingResult(
    token: 'issued-controller-token',
    fingerprint: pinnedFingerprint,
  );

  @override
  Future<BigInt> connect({
    required String url,
    required String token,
    required String pinnedFingerprint,
  }) async {
    connectedTokens.add(token);
    return BigInt.from(55);
  }

  @override
  Future<void> disconnect(BigInt handle) async {}

  @override
  Stream<HubEvent> events(BigInt handle) => eventsController.stream;

  @override
  Future<String> request({
    required BigInt handle,
    required String name,
    required String payloadJson,
  }) async => '{"ok":true,"payload":{}}';
}

void main() {
  testWidgets('restores the saved pairing token and reconnects on startup', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'controller_hub_host': '10.0.0.9',
      'controller_hub_port': 9471,
      'controller_hub_fingerprint': 'a' * 64,
      'controller_device_id': 'controller-device',
    });
    final credentials = MemoryControllerCredentialStore();
    await credentials.writeHubToken('a' * 64, 'restored-controller-token');
    final platform = _FakeControllerPlatform();

    await tester.pumpWidget(
      MaterialApp(
        home: ControllerModeScreen(
          onSwitchToCamera: (_) {},
          credentialStore: credentials,
          platform: platform,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(platform.connectedTokens, ['restored-controller-token']);
    expect(find.text('Connected to Hub'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await platform.eventsController.close();
  });

  testWidgets('pairing writes the issued token before connecting', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final credentials = MemoryControllerCredentialStore();
    final platform = _FakeControllerPlatform();
    final fingerprint = 'c' * 64;

    await tester.pumpWidget(
      MaterialApp(
        home: ControllerModeScreen(
          onSwitchToCamera: (_) {},
          credentialStore: credentials,
          platform: platform,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byWidgetPredicate(
        (widget) =>
            widget is TextField &&
            widget.decoration?.labelText == 'Hub IP address',
      ),
      '10.0.0.12',
    );
    await tester.enterText(
      find.byWidgetPredicate(
        (widget) =>
            widget is TextField &&
            widget.decoration?.labelText ==
                'Hub TLS fingerprint (from Hub pairing panel)',
      ),
      fingerprint,
    );
    await tester.enterText(
      find.byWidgetPredicate(
        (widget) =>
            widget is TextField &&
            widget.decoration?.labelText == 'Six-digit PIN',
      ),
      '123456',
    );
    await tester.tap(find.text('Pair and connect'));
    await tester.pumpAndSettle();

    expect(
      await credentials.readHubToken(fingerprint),
      'issued-controller-token',
    );
    expect(platform.connectedTokens, ['issued-controller-token']);

    await tester.pumpWidget(const SizedBox.shrink());
    await platform.eventsController.close();
  });

  testWidgets('event stream errors show safe copy without transport details', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'controller_hub_host': '10.0.0.9',
      'controller_hub_port': 9471,
      'controller_hub_fingerprint': 'b' * 64,
      'controller_device_id': 'controller-device',
    });
    final credentials = MemoryControllerCredentialStore();
    await credentials.writeHubToken('b' * 64, 'restored-controller-token');
    final platform = _FakeControllerPlatform();

    await tester.pumpWidget(
      MaterialApp(
        home: ControllerModeScreen(
          onSwitchToCamera: (_) {},
          credentialStore: credentials,
          platform: platform,
        ),
      ),
    );
    await tester.pumpAndSettle();
    platform.eventsController.addError(StateError('private transport detail'));
    await tester.pumpAndSettle();

    expect(find.text('The Hub event stream was interrupted.'), findsOneWidget);
    expect(find.textContaining('private transport detail'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await platform.eventsController.close();
  });
}
