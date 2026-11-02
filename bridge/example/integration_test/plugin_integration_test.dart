import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:zynko_core/zynko_core.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Rust core initializes and answers through Dart FFI', (
    tester,
  ) async {
    await RustLib.init();

    expect(protocolVersion(), 1);
    expect(greet(name: 'Integration test'), 'Rust core v1 ready for Integration test');
  });
}
