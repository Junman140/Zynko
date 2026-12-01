import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zynko_core/zynko_core.dart';
import 'package:zynko_shared/zynko_shared.dart';

typedef AppRoleScreenBuilder = Widget Function(
  ValueChanged<String> onRoleChange,
);

class AppRoleGate extends StatefulWidget {
  const AppRoleGate({
    super.key,
    required this.coreStatus,
    required this.coreReady,
    required this.diagnostics,
    required this.cameraScreenBuilder,
    required this.controllerScreenBuilder,
  });

  final String coreStatus;
  final bool coreReady;
  final DiagnosticsService diagnostics;
  final AppRoleScreenBuilder cameraScreenBuilder;
  final AppRoleScreenBuilder controllerScreenBuilder;

  @override
  State<AppRoleGate> createState() => _AppRoleGateState();
}

class _AppRoleGateState extends State<AppRoleGate> {
  static const _rolePreferenceKey = 'zynko_app_role';
  String? _role;
  bool _loading = true;
  late final _logger = ZynkoLogger(
    diagnostics: widget.diagnostics,
    name: 'app.role_gate',
  );

  @override
  void initState() {
    super.initState();
    unawaited(_loadRole());
  }

  Future<void> _loadRole() async {
    try {
      _role = (await SharedPreferences.getInstance()).getString(
        _rolePreferenceKey,
      );
    } catch (error, stackTrace) {
      _logger.log(
        Level.WARNING,
        'app_role.load_failed',
        error: error,
        stackTrace: stackTrace,
      );
      _role = null;
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _selectRole(String role) async {
    try {
      await (await SharedPreferences.getInstance()).setString(
        _rolePreferenceKey,
        role,
      );
    } catch (error, stackTrace) {
      _logger.log(
        Level.WARNING,
        'app_role.persist_failed',
        fields: {'role': role},
        error: error,
        stackTrace: stackTrace,
      );
    }
    if (mounted) setState(() => _role = role);
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_role == 'camera') {
      return KeyedSubtree(
        key: const ValueKey('camera-role'),
        child: widget.cameraScreenBuilder(_selectRole),
      );
    }
    if (_role == 'controller') {
      return KeyedSubtree(
        key: const ValueKey('controller-role'),
        child: widget.controllerScreenBuilder(_selectRole),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Choose Zynko mode')),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Use this device as a camera or as a show controller.',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: () => _selectRole('camera'),
              icon: const Icon(Icons.videocam),
              label: const Text('Camera mode'),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () => _selectRole('controller'),
              icon: const Icon(Icons.control_camera),
              label: const Text('Controller mode'),
            ),
            const Spacer(),
            Text(
              'Protocol v${widget.coreReady ? hubProtocolVersion() : 'n/a'} • ${widget.coreStatus}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}
