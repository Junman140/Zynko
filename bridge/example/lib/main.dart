import 'package:flutter/material.dart';
import 'package:zynko_core/zynko_core.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await RustLib.init();
  runApp(const BridgeExampleApp());
}

class BridgeExampleApp extends StatelessWidget {
  const BridgeExampleApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        appBar: AppBar(title: const Text('Rust bridge smoke test')),
        body: Center(
          child: Text(
            '${greet(name: 'Bridge example')}\nProtocol v${protocolVersion()}',
            textAlign: TextAlign.center,
          ),
        ),
      ),
    );
  }
}
