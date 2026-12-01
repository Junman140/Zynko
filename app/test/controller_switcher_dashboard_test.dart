import 'package:camera_app/controller_switcher_dashboard.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('dashboard renders source state and forwards preview action', (
    tester,
  ) async {
    final actions = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ControllerSwitcherDashboard(
          connectionCard: const Card(child: Text('Connection form')),
          onSwitchToCamera: (_) {},
          busy: false,
          connected: true,
          error: null,
          owner: 'controller-a',
          controllerId: 'controller-a',
          lockout: false,
          readOnly: false,
          captureCard: null,
          lastActionLabel: 'You',
          lastControlRttMs: 12,
          thumbnailsSubscribed: false,
          armed: true,
          inputs: const [
            {
              'cameraId': 'camera-a',
              'name': 'Studio camera',
              'online': true,
              'tally': 'preview',
              'sourceType': 'camera',
              'controlConnected': true,
              'videoOutputStatus': 'on',
              'networkQuality': 'good',
            },
          ],
          thumbnails: const {},
          previewCameraId: 'camera-a',
          programCameraId: 'camera-b',
          inputDiagnostics: (_) => 'Control: up',
          thumbnailAgeLabel: (_) => null,
          onThumbnailsChanged: (_) {},
          onArmChanged: (_) {},
          onRequestControl: () {},
          onSwitch: (action, {inputId}) async =>
              actions.add('$action:$inputId'),
        ),
      ),
    );

    expect(find.text('Connection form'), findsOneWidget);
    expect(
      find.text('Preview: camera-a   •   Program: camera-b'),
      findsOneWidget,
    );
    expect(find.text('Studio camera'), findsOneWidget);
    expect(find.text('Switching rights granted'), findsOneWidget);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Preview'));
    await tester.pump();

    expect(actions, ['select_preview:camera-a']);
  });
}
