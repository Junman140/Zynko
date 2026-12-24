// Zynko hub: the cameras, the switcher and the sound mixer on one screen.

import 'package:flutter/material.dart';

import 'src/controller.dart';
import 'src/live_screen.dart';
import 'src/native.dart';
import 'src/theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ZynkoHubApp());
}

class ZynkoHubApp extends StatefulWidget {
  const ZynkoHubApp({super.key});

  @override
  State<ZynkoHubApp> createState() => _ZynkoHubAppState();
}

class _ZynkoHubAppState extends State<ZynkoHubApp> {
  HubController? _hub;
  String? _error;

  @override
  void initState() {
    super.initState();
    _start();
  }

  void _start() {
    try {
      final engine = HubEngine.start({'name': 'Zynko Hub', 'test_pattern': true});
      setState(() {
        _hub = HubController(engine);
        _error = null;
      });
    } on HubStartError catch (e) {
      setState(() => _error = e.message);
    }
  }

  @override
  void dispose() {
    _hub?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Zynko Hub',
      debugShowCheckedModeBanner: false,
      theme: Z.theme(),
      home: _hub != null
          ? LiveScreen(hub: _hub!)
          : _StartProblem(message: _error ?? 'Starting…', onRetry: _start),
    );
  }
}

class _StartProblem extends StatelessWidget {
  const _StartProblem({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Wordmark(size: 28),
            const SizedBox(height: 24),
            const Text("The hub didn't start", style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            Text(message, style: const TextStyle(color: Z.muted)),
            const SizedBox(height: 18),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Z.paper, foregroundColor: Z.ink),
              onPressed: onRetry,
              child: const Text('Try again'),
            ),
          ]),
        ),
      ),
    );
  }
}
