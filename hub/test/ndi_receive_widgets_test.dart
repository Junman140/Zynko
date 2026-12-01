import 'package:control_hub/ndi_source_monitor.dart';
import 'package:control_hub/ndi_source_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('source tile invokes preview, take, and remove actions', (
    tester,
  ) async {
    var previews = 0;
    var takes = 0;
    var removals = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NdiSourceTile(
            displayName: 'Studio NDI',
            isProgram: false,
            isPreview: false,
            image: null,
            status: null,
            framesPerSecond: 0,
            onPreview: () => previews++,
            onTake: () => takes++,
            onRemove: () => removals++,
          ),
        ),
      ),
    );

    await tester.tap(find.text('PREVIEW'));
    await tester.tap(find.text('TAKE'));
    await tester.tap(find.byTooltip('Remove input'));

    expect(previews, 1);
    expect(takes, 1);
    expect(removals, 1);
    expect(find.text('NO SIGNAL'), findsOneWidget);
  });

  testWidgets('monitor shows the empty input state and program label', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 280,
            child: NdiSourceMonitor(
              label: 'PROGRAM',
              sourceName: null,
              accent: Colors.red,
              image: null,
              status: null,
              transitionFromName: null,
              transitionFromImage: null,
              transitionToName: null,
              transitionToImage: null,
              transitionProgress: 0,
              onClear: _ignore,
            ),
          ),
        ),
      ),
    );

    expect(find.text('PROGRAM'), findsOneWidget);
    expect(find.text('Choose an input below'), findsOneWidget);
    expect(find.text('No source selected'), findsOneWidget);
    expect(find.byTooltip('Clear Program'), findsNothing);
  });
}

void _ignore() {}
