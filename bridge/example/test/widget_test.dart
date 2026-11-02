import 'package:flutter_test/flutter_test.dart';
import 'package:zynko_core/zynko_core.dart';
import 'package:zynko_core_example/main.dart';

class MockRustApi extends Fake implements RustLibApi {
  @override
  String crateApiSimpleGreet({required String name}) =>
      'Rust core v1 ready for $name';

  @override
  Future<void> crateApiSimpleInitApp() async {}

  @override
  int crateApiSimpleProtocolVersion() => 1;
}

void main() {
  testWidgets('bridge example displays Rust core status', (tester) async {
    RustLib.initMock(api: MockRustApi());
    await tester.pumpWidget(const BridgeExampleApp());

    expect(find.textContaining('Rust core v1 ready for Bridge example'), findsOneWidget);
    expect(find.textContaining('Protocol v1'), findsOneWidget);
  });
}
