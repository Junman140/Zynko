import 'dart:async';

import 'package:flutter/material.dart';
import 'package:zynko_core/zynko_core.dart';
import 'package:zynko_shared/zynko_shared.dart';

import 'hub_controller.dart';
import 'ndi_source_discovery_session.dart';

class AddInputDialog extends StatefulWidget {
  const AddInputDialog({
    super.key,
    required this.controller,
    required this.onAddNdiSource,
    this.onOpenCameraSettings,
  });

  final HubController controller;
  final Future<void> Function(NdiSource source) onAddNdiSource;
  final Future<void> Function(HubCamera camera)? onOpenCameraSettings;

  @override
  State<AddInputDialog> createState() => AddInputDialogState();
}

class AddInputDialogState extends State<AddInputDialog> {
  final _address = TextEditingController();
  final _port = TextEditingController(text: '9471');
  final _cameraId = TextEditingController();
  final Map<String, TextEditingController> _pins = {};
  StreamSubscription<List<HubCamera>>? _cameraSubscription;
  Timer? _refreshTimer;
  late final NdiSourceDiscoverySession _sourceDiscovery;
  List<NdiSource> _sources = const [];
  List<HubCamera> _cameras = const [];
  String? _error;
  String? _sourceError;
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    _sourceDiscovery = NdiSourceDiscoverySession(
      logger: ZynkoLogger(
        diagnostics: widget.controller.diagnostics,
        name: 'control_hub',
      ),
    );
    _cameras = widget.controller.cameraList;
    _cameraSubscription = widget.controller.cameras.listen((cameras) {
      if (mounted) setState(() => _cameras = cameras);
    });
    unawaited(_refreshSources());
    _refreshTimer = Timer.periodic(
      const Duration(seconds: 3),
      (_) => unawaited(_refreshSources()),
    );
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    _cameraSubscription?.cancel();
    _address.dispose();
    _port.dispose();
    _cameraId.dispose();
    for (final pin in _pins.values) {
      pin.dispose();
    }
    super.dispose();
  }

  Future<void> _refreshSources() async {
    if (_refreshing) return;
    _refreshing = true;
    try {
      final result = await _sourceDiscovery.refresh();
      result.fold(
        success: (sources) {
          if (mounted) {
            setState(() {
              _sources = sources;
              _sourceError = null;
            });
          }
        },
        failure: (failure) {
          if (mounted) setState(() => _sourceError = failure.message);
        },
      );
    } finally {
      _refreshing = false;
    }
  }

  Future<void> _pair(HubCamera camera) async {
    final pin = _pins
        .putIfAbsent(camera.cameraId, TextEditingController.new)
        .text
        .trim();
    if (!RegExp(r'^\d{6}$').hasMatch(pin)) {
      setState(() => _error = 'Enter the six-digit PIN shown on the camera.');
      return;
    }
    setState(() => _error = null);
    final result = await widget.controller.pair(camera.cameraId, pin);
    _applyCameraResult(camera, result);
  }

  Future<void> _connect(HubCamera camera) async {
    final result = await widget.controller.connect(camera.cameraId);
    _applyCameraResult(camera, result);
  }

  void _applyCameraResult(HubCamera camera, ZynkoResult<void> result) {
    if (!mounted) return;
    final cameras = widget.controller.cameraList;
    final failureMessage = result.fold<String?>(
      success: (_) => null,
      failure: (failure) => failure.message,
    );
    final cameraError = cameras
        .where((candidate) => candidate.cameraId == camera.cameraId)
        .firstOrNull
        ?.linkError;
    setState(() {
      _cameras = cameras;
      _error = failureMessage == cameraError ? null : failureMessage;
    });
  }

  void _addManualCamera() {
    final raw = _address.text.trim();
    if (raw.isEmpty) return;
    try {
      final endpoint = raw.startsWith('zynko:cam?')
          ? parseQrEndpoint(uri: raw)
          : null;
      final host = endpoint?.host ?? raw;
      final port = endpoint?.port ?? int.tryParse(_port.text.trim()) ?? 9471;
      final id = _cameraId.text.trim().isNotEmpty
          ? _cameraId.text.trim()
          : 'manual-${DateTime.now().microsecondsSinceEpoch}';
      widget.controller.addManual(
        id,
        host,
        port,
        secure: endpoint?.secure ?? false,
        fingerprint: endpoint?.fingerprint,
      );
      setState(() {
        _cameras = widget.controller.cameraList;
        _error = null;
      });
    } catch (error, stackTrace) {
      ZynkoLogger(
        diagnostics: widget.controller.diagnostics,
        name: 'control_hub',
      ).log(
        Level.WARNING,
        'camera.manual_address_parse_failed',
        error: error,
        stackTrace: stackTrace,
      );
      setState(
        () => _error = 'Could not read the connection address. Check the host, port, or QR text.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.sizeOf(context);
    final width = (media.width * .88).clamp(420.0, 900.0).toDouble();
    final height = (media.height * .84).clamp(420.0, 720.0).toDouble();
    return Dialog(
      child: SizedBox(
        width: width,
        height: height,
        child: DefaultTabController(
          length: 2,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 12, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Add input',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              const TabBar(
                tabs: [
                  Tab(icon: Icon(Icons.cast_connected), text: 'Video sources'),
                  Tab(icon: Icon(Icons.link), text: 'Camera connection'),
                ],
              ),
              Expanded(
                child: TabBarView(
                  children: [_buildNdiSources(), _buildCameraConnections()],
                ),
              ),
              if (_error != null || _sourceError != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                  child: Text(
                    _error ?? _sourceError!,
                    style: const TextStyle(color: Colors.orangeAccent),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildNdiSources() {
    if (_sources.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.wifi_tethering,
              size: 32,
              color: Color(0xFF89939D),
            ),
            const SizedBox(height: 8),
            const Text('Looking for cameras on the network'),
            const SizedBox(height: 12),
            TextButton.icon(
              onPressed: _refreshSources,
              icon: const Icon(Icons.refresh),
              label: const Text('Refresh'),
            ),
          ],
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.all(12),
      itemCount: _sources.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final source = _sources[index];
        final added = widget.controller.isNdiInput(
          HubController.ndiInputId(source.name),
        );
        return ListTile(
          leading: Icon(
            added ? Icons.check_circle : Icons.videocam_outlined,
            color: added ? const Color(0xFF83E3B1) : null,
          ),
          title: Text(source.name),
          subtitle: Text(
            added ? 'Already on the switcher' : 'Network video source',
          ),
          trailing: FilledButton.tonal(
            onPressed: () => widget.onAddNdiSource(source),
            child: Text(added ? 'Select' : 'Add'),
          ),
        );
      },
    );
  }

  Widget _buildCameraConnections() {
    return Column(
      children: [
        Expanded(
          child: _cameras.isEmpty
              ? const Center(
                  child: Text('No cameras found yet. Discovery is running.'),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: _cameras.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final camera = _cameras[index];
                    final pin = _pins.putIfAbsent(
                      camera.cameraId,
                      TextEditingController.new,
                    );
                    final connected = camera.linkHandle != null;
                    final paired = camera.paired && camera.token != null;
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                connected
                                    ? Icons.link
                                    : Icons.videocam_outlined,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      camera.name,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    Text(
                                      camera.endpoint,
                                      style: const TextStyle(
                                        color: Color(0xFF89939D),
                                        fontSize: 11,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (connected) ...[
                                const Chip(label: Text('CONNECTED')),
                                if (widget.onOpenCameraSettings != null)
                                  IconButton(
                                    tooltip: 'Camera settings',
                                    onPressed: () =>
                                        widget.onOpenCameraSettings!(camera),
                                    icon: const Icon(Icons.tune),
                                  ),
                              ] else if (paired)
                                FilledButton.tonal(
                                  onPressed: () => _connect(camera),
                                  child: const Text('Connect'),
                                )
                              else
                                SizedBox(
                                  width: 105,
                                  child: TextField(
                                    controller: pin,
                                    keyboardType: TextInputType.number,
                                    maxLength: 6,
                                    decoration: const InputDecoration(
                                      counterText: '',
                                      hintText: '6-digit PIN',
                                      isDense: true,
                                    ),
                                  ),
                                ),
                              if (!connected && !paired) ...[
                                const SizedBox(width: 8),
                                FilledButton(
                                  onPressed: () => _pair(camera),
                                  child: const Text('Pair'),
                                ),
                              ],
                            ],
                          ),
                          if (camera.linkError != null)
                            Padding(
                              padding: const EdgeInsets.only(left: 38, top: 4),
                              child: Text(
                                camera.linkError!,
                                style: const TextStyle(
                                  color: Colors.orangeAccent,
                                  fontSize: 11,
                                ),
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
        ),
        ExpansionTile(
          title: const Text('Enter connection address'),
          childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _address,
                    decoration: const InputDecoration(
                      labelText: 'IP address or camera QR text',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 100,
                  child: TextField(
                    controller: _port,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Port'),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: _addManualCamera,
                  child: const Text('Add'),
                ),
              ],
            ),
            TextField(
              controller: _cameraId,
              decoration: const InputDecoration(
                labelText: 'Camera ID (optional)',
              ),
            ),
          ],
        ),
      ],
    );
  }
}
