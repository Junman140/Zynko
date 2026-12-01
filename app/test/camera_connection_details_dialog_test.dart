import 'package:camera_app/camera_connection_details_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('pending camera link exposes retry and dismiss actions', (
    tester,
  ) async {
    var retries = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showCameraConnectionDetailsDialog(
                context: context,
                server: null,
                busy: false,
                running: true,
                onRetry: () async {
                  retries++;
                },
                connectionLabel: 'Pairing service is starting',
                ndiWidth: 0,
                ndiHeight: 0,
                ndiFps: 0,
                ndiSendError: null,
              ),
              child: const Text('Open details'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open details'));
    await tester.pumpAndSettle();
    expect(find.text('Connect to Hub'), findsOneWidget);
    expect(
      find.text(
        'Preparing the camera link. Keep the phone and Hub on the same Wi-Fi or LAN.',
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(retries, 1);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.text('Connect to Hub'), findsNothing);
  });

  testWidgets('retry is disabled while pairing is busy', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showCameraConnectionDetailsDialog(
                context: context,
                server: null,
                busy: true,
                running: true,
                onRetry: () async {},
                connectionLabel: 'Pairing service is starting',
                ndiWidth: 0,
                ndiHeight: 0,
                ndiFps: 0,
                ndiSendError: null,
              ),
              child: const Text('Open details'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open details'));
    await tester.pumpAndSettle();

    final retryButton = tester.widget<TextButton>(
      find.widgetWithText(TextButton, 'Retry'),
    );
    expect(retryButton.onPressed, isNull);
  });
}
