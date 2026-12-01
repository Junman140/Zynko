import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:zynko_core/zynko_core.dart';
import 'package:zynko_shared/zynko_shared.dart';

import 'controller_connection_card.dart';
import 'controller_input_diagnostics.dart';
import 'controller_credential_store.dart';
import 'controller_endpoint_repository.dart';
import 'controller_mode_event_projector.dart';
import 'controller_mode_pairing_session.dart';
import 'controller_mode_platform.dart';
import 'controller_mode_request_session.dart';
import 'controller_link_session.dart';
import 'controller_switcher_dashboard.dart';

class ControllerModeScreen extends StatefulWidget {
  const ControllerModeScreen({
    super.key,
    required this.onSwitchToCamera,
    this.diagnostics,
    this.credentialStore,
    this.platform,
  });

  final ValueChanged<String> onSwitchToCamera;
  final DiagnosticsService? diagnostics;
  final ControllerCredentialStore? credentialStore;
  final ControllerModePlatform? platform;

  @override
  State<ControllerModeScreen> createState() => _ControllerModeScreenState();
}

class _ControllerModeScreenState extends State<ControllerModeScreen> {
  late final DiagnosticsService _diagnostics =
      widget.diagnostics ?? DiagnosticsService();
  late final ZynkoLogger _logger = ZynkoLogger(
    diagnostics: _diagnostics,
    name: 'camera.controller_mode',
  );
  late final ControllerCredentialStore _credentialStore =
      widget.credentialStore ?? FlutterSecureControllerCredentialStore();
  late final ControllerEndpointRepository _endpointRepository =
      ControllerEndpointRepository(
        credentialStore: _credentialStore,
        diagnostics: _diagnostics,
      );
  late final ControllerModePlatform _platform =
      widget.platform ?? const ZynkoControllerModePlatform();
  late final ControllerModeEventProjector _eventProjector =
      ControllerModeEventProjector(diagnostics: _diagnostics);
  late final ControllerModeRequestSession _requestSession =
      ControllerModeRequestSession(
        platform: _platform,
        diagnostics: _diagnostics,
      );
  late final ControllerModePairingSession _pairingSession =
      ControllerModePairingSession(
        platform: _platform,
        diagnostics: _diagnostics,
      );
  late final ControllerLinkSession _linkSession = ControllerLinkSession(
    platform: _platform,
    diagnostics: _diagnostics,
    onEvent: _handleEvent,
    onEventError: (_) {
      if (mounted) {
        setState(() => _error = 'The Hub event stream was interrupted.');
      }
    },
  );

  final _hostController = TextEditingController();
  final _portController = TextEditingController(text: '9471');
  final _pinController = TextEditingController();
  final _fingerprintController = TextEditingController();
  BigInt? get _handle => _linkSession.handle;
  String? _token;
  String? _tokenFingerprint;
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
    unawaited(_linkSession.dispose());
    _hostController.dispose();
    _portController.dispose();
    _pinController.dispose();
    _fingerprintController.dispose();
    super.dispose();
  }

  Future<void> _loadEndpoint() async {
    final result = await _endpointRepository.load(generatedDeviceId: _deviceId);
    if (!mounted) return;
    String? restoredToken;
    result.fold(
      success: (settings) {
        _hostController.text = settings.host;
        _portController.text = settings.port.toString();
        _fingerprintController.text = settings.fingerprint;
        _deviceId = settings.deviceId;
        restoredToken = settings.token;
      },
      failure: (failure) => _error = failure.message,
    );
    final token = restoredToken;
    setState(() {
      _loadingPreferences = false;
      _token = token;
      if (token != null) {
        _tokenFingerprint = _fingerprintController.text.trim().toLowerCase();
        _controllerId = 'controller-${token.substring(0, 8)}';
      }
    });
    final fingerprint = _fingerprintController.text.trim();
    if (token != null && fingerprint.isNotEmpty) {
      unawaited(_reconnect());
    }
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
      final pairResult = await _pairingSession.pair(
        url: _controlUrl,
        hubId: _deviceId,
        pin: pin,
        pinnedFingerprint: fingerprint,
      );
      if (pairResult case ZynkoFailureResult<PairingResult>(:final failure)) {
        if (mounted) setState(() => _error = failure.message);
        return;
      }
      final paired = (pairResult as ZynkoSuccess<PairingResult>).value;
      final tokenSaveFailure = await _endpointRepository
          .storeToken(fingerprint: paired.fingerprint, token: paired.token)
          .then(
            (result) => result.fold(
              success: (_) => null,
              failure: (failure) => failure.message,
            ),
          );
      if (tokenSaveFailure != null) {
        if (mounted) setState(() => _error = tokenSaveFailure);
        return;
      }
      _controllerId = 'controller-${paired.token.substring(0, 8)}';
      _token = paired.token;
      _tokenFingerprint = paired.fingerprint.trim().toLowerCase();
      _fingerprintController.text = paired.fingerprint;
      final endpointSaveFailure = await _endpointRepository
          .save(
            host: host,
            port: port,
            fingerprint: paired.fingerprint,
            deviceId: _deviceId,
          )
          .then(
            (result) => result.fold(
              success: (_) => null,
              failure: (failure) => failure.message,
            ),
          );
      if (endpointSaveFailure != null) {
        if (mounted) setState(() => _error = endpointSaveFailure);
        return;
      }
      await _connectWithToken(paired.token, paired.fingerprint);
      _pinController.clear();
    } catch (error, stackTrace) {
      _logger.log(
        Level.WARNING,
        'controller.pair_workflow_failed',
        error: error,
        stackTrace: stackTrace,
      );
      if (mounted) setState(() => _error = 'Could not complete Hub pairing.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _connectWithToken(String token, String fingerprint) async {
    final result = await _linkSession.connect(
      url: _controlUrl,
      token: token,
      pinnedFingerprint: fingerprint,
    );
    final failure = result.fold(
      success: (_) => null,
      failure: (failure) => failure,
    );
    if (failure != null) throw StateError(failure.message);
    if (mounted) setState(() => _connected = true);
    await _refreshState();
    if (_thumbnailsSubscribed) {
      await _setThumbnailsSubscribed(true, force: true);
    }
  }

  Future<void> _closeLink() async {
    await _linkSession.disconnect();
    _connected = false;
  }

  Future<void> _reconnect() async {
    final token = _token;
    final fingerprint = _fingerprintController.text.trim();
    if (token == null ||
        fingerprint.isEmpty ||
        fingerprint.trim().toLowerCase() != _tokenFingerprint) {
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
    } catch (error, stackTrace) {
      _logger.log(
        Level.WARNING,
        'controller.reconnect_failed',
        error: error,
        stackTrace: stackTrace,
      );
      if (mounted) {
        setState(() => _error = 'Could not reconnect to the Hub.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refreshState() async {
    final handle = _handle;
    if (handle == null) return;
    final started = DateTime.now();
    try {
      final requestResult = await _requestSession.request(
        handle: handle,
        name: 'controller.state.get',
        payloadJson: '{}',
      );
      if (requestResult case ZynkoFailureResult<String>(:final failure)) {
        if (mounted) setState(() => _error = failure.message);
        return;
      }
      final raw = (requestResult as ZynkoSuccess<String>).value;
      final responseResult = _eventProjector.responsePayloadResult(raw);
      if (responseResult case ZynkoFailureResult<Map<String, dynamic>>(
        :final failure,
      )) {
        if (mounted) setState(() => _error = failure.message);
        return;
      }
      final state =
          (responseResult as ZynkoSuccess<Map<String, dynamic>>).value;
      if (!mounted) return;
      setState(() {
        _state = state;
        _lastControlRttMs = DateTime.now().difference(started).inMilliseconds;
      });
    } catch (error, stackTrace) {
      _logger.log(
        Level.WARNING,
        'controller.state_refresh_failed',
        error: error,
        stackTrace: stackTrace,
      );
      if (mounted) {
        setState(() => _error = 'Could not refresh Hub status.');
      }
    }
  }

  void _handleEvent(HubEvent event) {
    final projection = _eventProjector.project(
      event,
      thumbnailsEnabled: _thumbnailsSubscribed,
    );
    if (!mounted) return;
    switch (projection.kind) {
      case ControllerModeEventKind.connected:
        setState(() {
          _connected = true;
          if (projection.clearError) _error = null;
        });
        unawaited(_refreshState());
        if (_thumbnailsSubscribed) {
          unawaited(_setThumbnailsSubscribed(true, force: true));
        }
      case ControllerModeEventKind.disconnected:
        setState(() => _connected = false);
      case ControllerModeEventKind.state:
        setState(() {
          _state = projection.state!;
          if (projection.connected != null) {
            _connected = projection.connected!;
          }
          final inputIds = projection.inputIds;
          if (inputIds != null) {
            _thumbnails.removeWhere(
              (inputId, _) => !inputIds.contains(inputId),
            );
            _thumbnailReceivedAt.removeWhere(
              (inputId, _) => !inputIds.contains(inputId),
            );
          }
        });
      case ControllerModeEventKind.thumbnail:
        setState(() {
          _thumbnails[projection.inputId!] = projection.thumbnail!;
          _thumbnailReceivedAt[projection.inputId!] = DateTime.now();
        });
      case ControllerModeEventKind.ignored:
        break;
    }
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
      final requestResult = await _requestSession.request(
        handle: handle,
        name: subscribed
            ? 'controller.thumbnails.subscribe'
            : 'controller.thumbnails.unsubscribe',
        payloadJson: '{}',
      );
      if (requestResult case ZynkoFailureResult<String>(:final failure)) {
        if (mounted) setState(() => _error = failure.message);
        return;
      }
      if (mounted) {
        setState(() {
          _thumbnailsSubscribed = subscribed;
          if (!subscribed) {
            _thumbnails.clear();
            _thumbnailReceivedAt.clear();
          }
        });
      }
    } catch (error, stackTrace) {
      _logger.log(
        Level.WARNING,
        'controller.thumbnail_subscription_failed',
        error: error,
        stackTrace: stackTrace,
      );
      if (mounted) {
        setState(() => _error = 'Could not update Hub previews.');
      }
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
      'inputId': ?inputId,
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
      final requestResult = await _requestSession.request(
        handle: handle,
        name: name,
        payloadJson: jsonEncode(payload),
      );
      if (requestResult case ZynkoFailureResult<String>(:final failure)) {
        if (mounted) setState(() => _error = failure.message);
        return;
      }
      await _refreshState();
      if (mounted) {
        setState(
          () => _lastControlRttMs = DateTime.now()
              .difference(started)
              .inMilliseconds,
        );
      }
    } catch (error, stackTrace) {
      _logger.log(
        Level.WARNING,
        'controller.command_failed',
        error: error,
        stackTrace: stackTrace,
        fields: {'command': name},
      );
      if (mounted) {
        setState(() => _error = 'Could not send the command to the Hub.');
      }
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
    final captureCard = _state['captureCardInput'];
    final lastActionSource = _state['lastActionSource']?.toString();
    final lastActionLabel = switch (lastActionSource) {
      null || '' => null,
      'hub' => 'Hub',
      'keyboard' => 'Hub keyboard',
      _ when lastActionSource == _controllerId => 'You',
      _ => 'Controller $lastActionSource',
    };
    return ControllerSwitcherDashboard(
      connectionCard: ControllerConnectionCard(
        connected: _connected,
        busy: _busy,
        hasSavedToken: _token != null,
        hostController: _hostController,
        portController: _portController,
        fingerprintController: _fingerprintController,
        pinController: _pinController,
        onRefresh: _refreshState,
        onDisconnect: _closeLink,
        onReconnect: _reconnect,
        onPair: _pairAndConnect,
      ),
      onSwitchToCamera: widget.onSwitchToCamera,
      busy: _busy,
      connected: _connected,
      error: _error,
      owner: owner,
      controllerId: _controllerId,
      lockout: _state['controllerSwitchLockout'] == true,
      readOnly: _state['controllerReadOnlyMode'] == true,
      captureCard: captureCard,
      lastActionLabel: lastActionLabel,
      lastControlRttMs: _lastControlRttMs,
      thumbnailsSubscribed: _thumbnailsSubscribed,
      armed: _armed,
      inputs: inputs,
      thumbnails: _thumbnails,
      previewCameraId: _state['previewCameraId']?.toString(),
      programCameraId: _state['programCameraId']?.toString(),
      inputDiagnostics: ControllerInputDiagnostics.describe,
      thumbnailAgeLabel: _thumbnailAgeLabel,
      onThumbnailsChanged: _setThumbnailsSubscribed,
      onArmChanged: (value) => setState(() => _armed = value),
      onRequestControl: _requestControl,
      onSwitch: _sendSwitch,
    );
  }
}
