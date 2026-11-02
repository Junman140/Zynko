import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zynko_core/zynko_core.dart';

class ControllerModeScreen extends StatefulWidget {
  const ControllerModeScreen({super.key, required this.onSwitchToCamera});

  final ValueChanged<String> onSwitchToCamera;

  @override
  State<ControllerModeScreen> createState() => _ControllerModeScreenState();
}

class _ControllerModeScreenState extends State<ControllerModeScreen> {
  static const _hostKey = 'controller_hub_host';
  static const _portKey = 'controller_hub_port';
  static const _fingerprintKey = 'controller_hub_fingerprint';
  static const _deviceIdKey = 'controller_device_id';

  final _hostController = TextEditingController();
  final _portController = TextEditingController(text: '9471');
  final _pinController = TextEditingController();
  final _fingerprintController = TextEditingController();
  StreamSubscription<HubEvent>? _events;
  BigInt? _handle;
  String? _token;
  String? _controllerId;
  String _deviceId = 'controller-${DateTime.now().microsecondsSinceEpoch}';
  Map<String, dynamic> _state = const {};
  final Map<String, Uint8List> _thumbnails = {};
  final Map<String, DateTime> _thumbnailReceivedAt = {};
  bool _loadingPreferences = true;
  bool _busy = false;
  bool _armed = false;
  bool _connected = false;
  bool _thumbnailsSubscribed = false;
  int? _lastControlRttMs;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_loadEndpoint());
  }

  @override
  void dispose() {
    _events?.cancel();
    final handle = _handle;
    if (handle != null) unawaited(disconnectCamera(handle: handle));
    _hostController.dispose();
    _portController.dispose();
    _pinController.dispose();
    _fingerprintController.dispose();
    super.dispose();
  }

  Future<void> _loadEndpoint() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      _hostController.text = preferences.getString(_hostKey) ?? '';
      _portController.text = (preferences.getInt(_portKey) ?? 9471).toString();
      _fingerprintController.text =
          preferences.getString(_fingerprintKey) ?? '';
      _deviceId = preferences.getString(_deviceIdKey) ?? _deviceId;
    } catch (error) {
      _error = error.toString();
    } finally {
      if (mounted) setState(() => _loadingPreferences = false);
    }
  }

  Future<void> _saveEndpoint({required String fingerprint}) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(_hostKey, _hostController.text.trim());
    await preferences.setInt(_portKey, int.parse(_portController.text.trim()));
    await preferences.setString(_fingerprintKey, fingerprint);
    await preferences.setString(_deviceIdKey, _deviceId);
  }

  String get _controlUrl =>
      'wss://${_hostController.text.trim()}:${_portController.text.trim()}/v1';

  Future<void> _pairAndConnect() async {
    final port = int.tryParse(_portController.text.trim());
    final pin = _pinController.text.trim();
    final host = _hostController.text.trim();
    if (host.isEmpty || port == null || port < 1 || port > 65535) {
      setState(() => _error = 'Enter a valid Hub address and port.');
      return;
    }
    if (pin.length != 6 || int.tryParse(pin) == null) {
      setState(
        () => _error = 'Enter the six-digit pairing PIN shown by the Hub.',
      );
      return;
    }
    final fingerprint = _fingerprintController.text.trim();
    if (fingerprint.length != 64 ||
        !RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(fingerprint)) {
      setState(
        () => _error = 'Enter the Hub TLS fingerprint shown by the Hub.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _closeLink();
      final paired = await pairCamera(
        url: _controlUrl,
        hubId: _deviceId,
        pin: pin,
        pinnedFingerprint: fingerprint,
      );
      _controllerId = 'controller-${paired.token.substring(0, 8)}';
      _token = paired.token;
      _fingerprintController.text = paired.fingerprint;
      await _saveEndpoint(fingerprint: paired.fingerprint);
      await _connectWithToken(paired.token, paired.fingerprint);
      _pinController.clear();
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _connectWithToken(String token, String fingerprint) async {
    final handle = await connectCamera(
      url: _controlUrl,
      token: token,
      pinnedFingerprint: fingerprint,
    );
    _handle = handle;
    _events = subscribeCameraEvents(handle: handle).listen(
      _handleEvent,
      onError: (Object error) {
        if (mounted) setState(() => _error = error.toString());
      },
    );
    if (mounted) setState(() => _connected = true);
    await _refreshState();
    if (_thumbnailsSubscribed) {
      await _setThumbnailsSubscribed(true, force: true);
    }
  }

  Future<void> _closeLink() async {
    await _events?.cancel();
    _events = null;
    final handle = _handle;
    _handle = null;
    if (handle != null) {
      try {
        await disconnectCamera(handle: handle);
      } catch (_) {}
    }
    _connected = false;
  }

  Future<void> _reconnect() async {
    final token = _token;
    final fingerprint = _fingerprintController.text.trim();
    if (token == null || fingerprint.isEmpty) {
      setState(() => _error = 'Pair with the Hub to restore the secure link.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _closeLink();
      await _connectWithToken(token, fingerprint);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refreshState() async {
    final handle = _handle;
    if (handle == null) return;
    final started = DateTime.now();
    try {
      final raw = await cameraRequest(
        handle: handle,
        name: 'controller.state.get',
        payloadJson: '{}',
      );
      final state = _responsePayload(raw);
      if (!mounted) return;
      setState(() {
        _state = state;
        _lastControlRttMs = DateTime.now().difference(started).inMilliseconds;
      });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  Map<String, dynamic> _responsePayload(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return const {};
    final envelope = Map<String, dynamic>.from(decoded);
    if (envelope['ok'] == false) {
      throw StateError(envelope['error']?.toString() ?? 'Hub rejected request');
    }
    final payload = envelope['payload'];
    return payload is Map ? Map<String, dynamic>.from(payload) : envelope;
  }

  void _handleEvent(HubEvent event) {
    if (event is HubEvent_Connected) {
      if (mounted) {
        setState(() {
          _connected = true;
          _error = null;
        });
        unawaited(_refreshState());
        if (_thumbnailsSubscribed) {
          unawaited(_setThumbnailsSubscribed(true, force: true));
        }
      }
      return;
    }
    if (event is HubEvent_Disconnected) {
      if (mounted) setState(() => _connected = false);
      return;
    }
    if (event is HubEvent_StateSync) {
      try {
        final payload = _responsePayload(event.stateJson);
        if (mounted) setState(() => _state = payload);
      } catch (_) {}
      return;
    }
    if (event is HubEvent_Thumbnail) {
      _handleThumbnail(event.data);
      return;
    }
    if (event is! HubEvent_Message) return;
    try {
      final envelope = jsonDecode(event.json);
      if (envelope is! Map || envelope['name'] != 'switcher.state.changed') {
        return;
      }
      final payload = envelope['payload'];
      if (payload is Map && mounted) {
        setState(() {
          _state = Map<String, dynamic>.from(payload);
          _connected = true;
          final inputIds = ((_state['inputs'] as List<dynamic>?) ?? const [])
              .whereType<Map>()
              .map((input) => input['cameraId']?.toString())
              .whereType<String>()
              .toSet();
          _thumbnails.removeWhere((inputId, _) => !inputIds.contains(inputId));
          _thumbnailReceivedAt.removeWhere(
            (inputId, _) => !inputIds.contains(inputId),
          );
        });
      }
    } catch (_) {
      // Ignore malformed events; the next state.get resynchronizes the view.
    }
  }

  void _handleThumbnail(Uint8List bytes) {
    if (!_thumbnailsSubscribed || bytes.length < 3) return;
    final headerLength = bytes[0] | (bytes[1] << 8);
    final payloadStart = 2 + headerLength;
    if (headerLength <= 0 || payloadStart >= bytes.length) return;
    try {
      final header = jsonDecode(utf8.decode(bytes.sublist(2, payloadStart)));
      if (header is! Map || header['type'] != 'thumbnail') return;
      final inputId = header['inputId']?.toString();
      if (inputId == null) return;
      setState(() {
        _thumbnails[inputId] = Uint8List.sublistView(bytes, payloadStart);
        _thumbnailReceivedAt[inputId] = DateTime.now();
      });
    } catch (_) {
      // Ignore a malformed thumbnail; the next bounded frame can replace it.
    }
  }

  String _inputDiagnostics(Map<String, dynamic> input) {
    if (input['sourceType'] == 'camera') {
      return 'Control: ${input['controlConnected'] == true ? 'up' : 'down'} • '
          'Camera output: ${input['videoOutputStatus'] ?? 'unknown'} • '
          'Network: ${input['networkQuality'] ?? 'unknown'}';
    }
    final videoConnected = input['videoConnected'] == true;
    final width = (input['width'] as num?)?.toInt() ?? 0;
    final height = (input['height'] as num?)?.toInt() ?? 0;
    final rateN = (input['frameRateN'] as num?)?.toInt() ?? 0;
    final rateD = (input['frameRateD'] as num?)?.toInt() ?? 1;
    final framesReceived = input['framesReceived']?.toString();
    final rateLabel = rateN > 0 && rateD > 0
        ? ' @${(rateN / rateD).toStringAsFixed(0)} fps'
        : '';
    final parts = <String>[
      videoConnected && width > 0 && height > 0
          ? 'Video: ${width}×$height$rateLabel${framesReceived == null ? '' : ' • $framesReceived frames'}'
          : 'Video: no signal',
    ];
    if (input['audioConnected'] == true) {
      final sampleRate = (input['audioSampleRate'] as num?)?.toInt() ?? 0;
      final channels = (input['audioChannels'] as num?)?.toInt() ?? 0;
      final audioFrames = input['audioFramesReceived']?.toString();
      parts.add(
        'Audio: ${sampleRate ~/ 1000} kHz / $channels ch${audioFrames == null ? '' : ' • $audioFrames frames'}',
      );
    } else {
      parts.add('Audio: offline');
    }
    final error = input['lastError']?.toString();
    if (error != null && error.isNotEmpty) parts.add('Issue: $error');
    return parts.join(' • ');
  }

  String? _thumbnailAgeLabel(String inputId) {
    if (!_thumbnailsSubscribed) return null;
    final receivedAt = _thumbnailReceivedAt[inputId];
    if (receivedAt == null) return 'Hub preview: waiting';
    final ageMs = DateTime.now().difference(receivedAt).inMilliseconds;
    return 'Hub preview: ${ageMs < 1000 ? '${ageMs}ms' : '${(ageMs / 1000).toStringAsFixed(1)}s'} old';
  }

  Future<void> _setThumbnailsSubscribed(
    bool subscribed, {
    bool force = false,
  }) async {
    final handle = _handle;
    if (handle == null ||
        !_connected ||
        (!force && _thumbnailsSubscribed == subscribed)) {
      return;
    }
    setState(() => _busy = true);
    try {
      await cameraRequest(
        handle: handle,
        name: subscribed
            ? 'controller.thumbnails.subscribe'
            : 'controller.thumbnails.unsubscribe',
        payloadJson: '{}',
      );
      if (mounted) {
        setState(() {
          _thumbnailsSubscribed = subscribed;
          if (!subscribed) {
            _thumbnails.clear();
            _thumbnailReceivedAt.clear();
          }
        });
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _requestControl() async =>
      _sendCommand('controller.rights.request', const <String, dynamic>{});

  Future<void> _sendSwitch(String action, {String? inputId}) async {
    if (!_armed) {
      setState(() => _error = 'Arm switching before sending a take.');
      return;
    }
    HapticFeedback.selectionClick();
    await _sendCommand('controller.switch', {
      'action': action,
      if (inputId != null) 'inputId': inputId,
      if (action == 'mix') 'durationMs': 500,
      if (action == 'fade') 'active': _state['fadeToBlackActive'] != true,
    });
  }

  Future<void> _sendCommand(String name, Map<String, dynamic> payload) async {
    final handle = _handle;
    if (handle == null || !_connected) return;
    final started = DateTime.now();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await cameraRequest(
        handle: handle,
        name: name,
        payloadJson: jsonEncode(payload),
      );
      await _refreshState();
      if (mounted) {
        setState(
          () => _lastControlRttMs = DateTime.now()
              .difference(started)
              .inMilliseconds,
        );
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loadingPreferences) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final inputs = (_state['inputs'] as List<dynamic>? ?? const [])
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList(growable: false);
    final owner = _state['switcherControllerId']?.toString();
    final lockout = _state['controllerSwitchLockout'] == true;
    final readOnly = _state['controllerReadOnlyMode'] == true;
    final ownsSwitching = owner == _controllerId;
    final captureCard = _state['captureCardInput'];
    final lastActionSource = _state['lastActionSource']?.toString();
    final lastActionLabel = switch (lastActionSource) {
      null || '' => null,
      'hub' => 'Hub',
      'keyboard' => 'Hub keyboard',
      _ when lastActionSource == _controllerId => 'You',
      _ => 'Controller $lastActionSource',
    };
    return Scaffold(
      appBar: AppBar(
        title: const Text('Zynko Controller'),
        actions: [
          IconButton(
            tooltip: 'Switch to Camera mode',
            onPressed: () => widget.onSwitchToCamera('camera'),
            icon: const Icon(Icons.switch_camera),
          ),
        ],
      ),
      body: SafeArea(
        child: _busy && !_connected
            ? const Center(child: CircularProgressIndicator())
            : LayoutBuilder(
                builder: (context, constraints) {
                  final wide = constraints.maxWidth >= 720;
                  return SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _connectionCard(),
                        const SizedBox(height: 12),
                        if (_error != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Text(
                              _error!,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                          ),
                        if (_connected) ...[
                          Wrap(
                            spacing: 8,
                            children: [
                              Chip(
                                avatar: Icon(
                                  ownsSwitching ? Icons.lock_open : Icons.lock,
                                  size: 16,
                                ),
                                label: Text(
                                  ownsSwitching
                                      ? 'Switching rights granted'
                                      : owner == null
                                      ? 'No rights holder'
                                      : 'Held by $owner',
                                ),
                              ),
                              if (lockout)
                                const Chip(label: Text('Switching locked')),
                              if (readOnly)
                                const Chip(label: Text('Read-only mode')),
                              if (captureCard is Map &&
                                  captureCard['supported'] == false)
                                const Chip(
                                  label: Text('Capture-card input unavailable'),
                                ),
                              if (lastActionLabel != null)
                                Chip(
                                  label: Text('Last action: $lastActionLabel'),
                                ),
                              if (_lastControlRttMs != null)
                                Chip(
                                  label: Text(
                                    'Control ${_lastControlRttMs} ms',
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Live multiview thumbnails'),
                            subtitle: const Text(
                              'On-demand 320×180 JPEG previews over the LAN',
                            ),
                            value: _thumbnailsSubscribed,
                            onChanged: _busy
                                ? null
                                : (value) => _setThumbnailsSubscribed(value),
                          ),
                          Row(
                            children: [
                              Expanded(
                                child: SwitchListTile(
                                  contentPadding: EdgeInsets.zero,
                                  title: const Text('Arm switching'),
                                  subtitle: const Text(
                                    'Prevents accidental CUT/MIX/FTB actions',
                                  ),
                                  value: _armed,
                                  onChanged: (value) =>
                                      setState(() => _armed = value),
                                ),
                              ),
                              if (!ownsSwitching && !lockout && !readOnly)
                                FilledButton(
                                  onPressed: _busy ? null : _requestControl,
                                  child: const Text('Request control'),
                                ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Preview: ${_state['previewCameraId'] ?? 'none'}'
                            '   •   Program: ${_state['programCameraId'] ?? 'none'}',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 12),
                          LayoutBuilder(
                            builder: (context, _) {
                              final columns = wide ? 3 : 2;
                              return GridView.builder(
                                shrinkWrap: true,
                                physics: const NeverScrollableScrollPhysics(),
                                itemCount: inputs.length,
                                gridDelegate:
                                    SliverGridDelegateWithFixedCrossAxisCount(
                                      crossAxisCount: columns,
                                      childAspectRatio: wide ? 1.25 : 0.95,
                                      crossAxisSpacing: 8,
                                      mainAxisSpacing: 8,
                                    ),
                                itemBuilder: (context, index) {
                                  final input = inputs[index];
                                  final id =
                                      input['cameraId']?.toString() ?? '';
                                  return Card(
                                    color: input['online'] == true
                                        ? null
                                        : Colors.red.withAlpha(24),
                                    child: Padding(
                                      padding: const EdgeInsets.all(10),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: [
                                          Expanded(
                                            child: Center(
                                              child: _thumbnails[id] != null
                                                  ? Image.memory(
                                                      _thumbnails[id]!,
                                                      fit: BoxFit.contain,
                                                    )
                                                  : Icon(
                                                      input['online'] == true
                                                          ? Icons.videocam
                                                          : Icons.videocam_off,
                                                      size: 32,
                                                    ),
                                            ),
                                          ),
                                          Text(
                                            input['name']?.toString() ?? id,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            textAlign: TextAlign.center,
                                          ),
                                          Text(
                                            input['online'] == true
                                                ? '${input['tally'] ?? 'off'} • live'
                                                : 'NO SIGNAL',
                                            textAlign: TextAlign.center,
                                            style: Theme.of(context)
                                                .textTheme
                                                .bodySmall,
                                          ),
                                          Text(
                                            _inputDiagnostics(input),
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            textAlign: TextAlign.center,
                                            style: Theme.of(context)
                                                .textTheme
                                                .labelSmall,
                                          ),
                                          if (_thumbnailAgeLabel(id)
                                              case final ageLabel?)
                                            Text(
                                              ageLabel,
                                              textAlign: TextAlign.center,
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .labelSmall,
                                            ),
                                          const SizedBox(height: 4),
                                          Wrap(
                                            alignment: WrapAlignment.center,
                                            spacing: 4,
                                            children: [
                                              OutlinedButton(
                                                onPressed:
                                                    ownsSwitching &&
                                                        !lockout &&
                                                        !readOnly &&
                                                        input['online'] == true
                                                    ? () => _sendSwitch(
                                                        'select_preview',
                                                        inputId: id,
                                                      )
                                                    : null,
                                                child: const Text('Preview'),
                                              ),
                                              OutlinedButton(
                                                onPressed:
                                                    ownsSwitching &&
                                                        !lockout &&
                                                        !readOnly &&
                                                        input['online'] == true
                                                    ? () => _sendSwitch(
                                                        'select_program',
                                                        inputId: id,
                                                      )
                                                    : null,
                                                child: const Text('Program'),
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                  );
                                },
                              );
                            },
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              FilledButton(
                                onPressed:
                                    ownsSwitching &&
                                        _armed &&
                                        !lockout &&
                                        !readOnly &&
                                        _state['previewCameraId'] != null
                                    ? () => _sendSwitch(
                                        'cut',
                                        inputId: _state['previewCameraId']
                                            ?.toString(),
                                      )
                                    : null,
                                child: const Text('CUT'),
                              ),
                              FilledButton.tonal(
                                onPressed:
                                    ownsSwitching &&
                                        _armed &&
                                        !lockout &&
                                        !readOnly &&
                                        _state['previewCameraId'] != null
                                    ? () => _sendSwitch(
                                        'mix',
                                        inputId: _state['previewCameraId']
                                            ?.toString(),
                                      )
                                    : null,
                                child: const Text('MIX'),
                              ),
                              OutlinedButton(
                                onPressed: ownsSwitching && _armed && !readOnly
                                    ? () => _sendSwitch('fade')
                                    : null,
                                child: const Text('FTB'),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  );
                },
              ),
      ),
    );
  }

  Widget _connectionCard() => Card(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  _connected ? 'Connected to Hub' : 'Pair with Hub',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              if (_connected)
                IconButton(
                  tooltip: 'Refresh switcher state',
                  onPressed: _busy ? null : _refreshState,
                  icon: const Icon(Icons.refresh),
                ),
              if (_connected)
                IconButton(
                  tooltip: 'Disconnect',
                  onPressed: _closeLink,
                  icon: const Icon(Icons.link_off),
                ),
            ],
          ),
          if (!_connected) ...[
            TextField(
              controller: _hostController,
              decoration: const InputDecoration(labelText: 'Hub IP address'),
              keyboardType: TextInputType.url,
            ),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _portController,
                    decoration: const InputDecoration(labelText: 'Port'),
                    keyboardType: TextInputType.number,
                  ),
                ),
              ],
            ),
            TextField(
              controller: _fingerprintController,
              decoration: const InputDecoration(
                labelText: 'Hub TLS fingerprint (from Hub pairing panel)',
              ),
            ),
            TextField(
              controller: _pinController,
              decoration: const InputDecoration(labelText: 'Six-digit PIN'),
              keyboardType: TextInputType.number,
              maxLength: 6,
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (_token != null) ...[
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _reconnect,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Reconnect'),
                  ),
                  const SizedBox(width: 8),
                ],
                FilledButton.icon(
                  onPressed: _busy ? null : _pairAndConnect,
                  icon: const Icon(Icons.phonelink_lock),
                  label: Text(_busy ? 'Pairing…' : 'Pair and connect'),
                ),
              ],
            ),
          ],
        ],
      ),
    ),
  );
}
