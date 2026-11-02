import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zynko_core/zynko_core.dart';

import 'camera_shell_platform.dart';
import 'camera_runtime_state.dart';
import 'controller_mode_screen.dart';
import 'local_look_asset_store.dart';
import 'lut/cube_lut.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await RustLib.init();
  runApp(CameraApp(coreStatus: greet(name: 'Camera')));
}

class CameraApp extends StatelessWidget {
  const CameraApp({super.key, required this.coreStatus});

  final String coreStatus;

  @override
  Widget build(BuildContext context) {
    const background = Color(0xFF101317);
    const surface = Color(0xFF1B2026);
    const accent = Color(0xFF52D6A2);

    return ProviderScope(
      child: MaterialApp(
        title: 'Broadcast Camera',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          brightness: Brightness.dark,
          scaffoldBackgroundColor: background,
          colorScheme: ColorScheme.fromSeed(
            seedColor: accent,
            brightness: Brightness.dark,
            surface: surface,
          ),
          useMaterial3: true,
        ),
        home: _AppRoleGate(coreStatus: coreStatus),
      ),
    );
  }
}

class _AppRoleGate extends StatefulWidget {
  const _AppRoleGate({required this.coreStatus});

  final String coreStatus;

  @override
  State<_AppRoleGate> createState() => _AppRoleGateState();
}

class _AppRoleGateState extends State<_AppRoleGate> {
  static const _rolePreferenceKey = 'zynko_app_role';
  String? _role;
  bool _loading = true;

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
    } catch (_) {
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
    } catch (_) {}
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
        child: CameraMonitorScreen(
          coreStatus: widget.coreStatus,
          onRoleChange: _selectRole,
        ),
      );
    }
    if (_role == 'controller') {
      return KeyedSubtree(
        key: const ValueKey('controller-role'),
        child: ControllerModeScreen(onSwitchToCamera: _selectRole),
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
              'Protocol v${hubProtocolVersion()} • ${widget.coreStatus}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

class CameraLookProfile {
  const CameraLookProfile({
    required this.name,
    required this.settings,
    this.lutSha256,
  });

  final String name;
  final Map<String, dynamic> settings;
  final String? lutSha256;

  Map<String, dynamic> toJson() => {
    'name': name,
    'settings': settings,
    if (lutSha256 != null) 'lutSha256': lutSha256,
  };

  factory CameraLookProfile.fromJson(Map<String, dynamic> json) {
    final settings = json['settings'];
    return CameraLookProfile(
      name: (json['name'] as String?) ?? 'Untitled look',
      settings: settings is Map
          ? Map<String, dynamic>.from(settings)
          : const {},
      lutSha256: json['lutSha256'] as String?,
    );
  }
}

class CameraMonitorScreen extends ConsumerStatefulWidget {
  const CameraMonitorScreen({
    super.key,
    required this.coreStatus,
    this.platform,
    this.normalizeCapabilitiesOverride,
    this.initialCameraStateOverride,
    this.normalizeStateOverride,
    this.stateStreamOverride,
    this.onRoleChange,
  });

  final String coreStatus;
  final CameraShellPlatform? platform;
  final String Function(String inputJson)? normalizeCapabilitiesOverride;
  final String Function(String capabilitiesJson)? initialCameraStateOverride;
  final String Function(String stateJson)? normalizeStateOverride;
  final Stream<String>? stateStreamOverride;
  final ValueChanged<String>? onRoleChange;

  @override
  ConsumerState<CameraMonitorScreen> createState() =>
      _CameraMonitorScreenState();
}

class _CameraMonitorScreenState extends ConsumerState<CameraMonitorScreen> {
  static const _allOrientations = [
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ];
  late final CameraShellPlatform _platform =
      widget.platform ?? const MethodChannelCameraShellPlatform();
  int? _textureId;
  bool _running = false;
  bool _busy = false;
  String? _error;
  String? _notice;
  String? _capabilityHardwareLabel;
  String? _availableFpsRanges;
  bool? _manualAwbGains;
  String? _capabilitiesJson;
  String? _cameraStateJson;
  bool _loadingCapabilities = false;
  StreamSubscription<String>? _stateSubscription;
  StreamSubscription<String>? _remoteCommandSubscription;
  Future<void> _remoteCommandQueue = Future<void>.value();
  Timer? _healthTimer;
  Timer? _remoteIdentifyTimer;
  List<CameraLookProfile> _savedLooks = const [];
  String? _activeLutSha256;
  CameraServerInfo? _cameraServerInfo;
  String _cameraId = 'camera-pending';
  final _ndiNameController = TextEditingController(text: 'Zynko-Camera');
  String _ndiMode = 'full';
  String _ndiStatus = 'Not checked';
  String _usbStatus = 'Not checked';
  String? _activeOutput;

  @override
  void initState() {
    super.initState();
    _platform.setEventHandler(_onNativeCameraEvent);
    unawaited(_loadSavedLooks());
    unawaited(_loadCameraIdentity());
  }

  Future<void> _loadCameraIdentity() async {
    final prefs = await SharedPreferences.getInstance();
    var cameraId = prefs.getString('camera_device_id');
    if (cameraId == null || cameraId.isEmpty) {
      cameraId = 'camera-${DateTime.now().microsecondsSinceEpoch}';
      await prefs.setString('camera_device_id', cameraId);
    }
    if (mounted) setState(() => _cameraId = cameraId!);
  }

  Future<void> _loadSavedLooks() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList('camera_saved_looks') ?? const [];
    final loaded = <CameraLookProfile>[];
    for (final entry in raw) {
      try {
        final decoded = jsonDecode(entry);
        if (decoded is Map) {
          loaded.add(
            CameraLookProfile.fromJson(Map<String, dynamic>.from(decoded)),
          );
        }
      } catch (_) {
        // Ignore invalid saved profiles and keep the rest intact.
      }
    }
    if (!mounted) return;
    setState(() => _savedLooks = loaded);

    final activeHash = prefs.getString('camera_active_lut_sha256');
    if (activeHash == null) return;
    try {
      final bytes = await (await LocalLookAssetStore.forApplication()).load(
        activeHash,
      );
      if (!mounted) return;
      if (bytes == null) {
        setState(
          () =>
              _notice = 'Saved LUT asset is missing or failed hash validation',
        );
        return;
      }
      final lut = CubeLut.parse(utf8.decode(bytes));
      if (!mounted) return;
      _activeLutSha256 = activeHash;
      final runtime = ref.read(cameraRuntimeProvider.notifier);
      runtime.setCubeLut(
        lut,
        enabled: prefs.getBool('camera_lut_enabled') ?? true,
      );
      runtime.setLutIntensity(prefs.getDouble('camera_lut_intensity') ?? 1.0);
    } catch (error) {
      if (mounted) {
        setState(() => _notice = 'Could not restore saved LUT: $error');
      }
    }
  }

  Future<void> _persistSavedLooks() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('camera_saved_looks', [
      for (final profile in _savedLooks) jsonEncode(profile.toJson()),
    ]);
  }

  Future<void> _saveCurrentLook() async {
    final current = ref.read(cameraRuntimeProvider);
    final controller = TextEditingController(
      text: 'Look ${_savedLooks.length + 1}',
    );
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Save current look'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Look name'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(null),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty || !mounted) return;
    final profile = CameraLookProfile(
      name: name,
      settings: {
        ...current.actualValues,
        'lut_enabled': current.lutEnabled,
        'lut_intensity': current.lutIntensity,
      },
      lutSha256: _activeLutSha256,
    );
    final next = [..._savedLooks];
    final index = next.indexWhere((entry) => entry.name == profile.name);
    if (index >= 0) {
      next[index] = profile;
    } else {
      next.add(profile);
    }
    setState(() => _savedLooks = next);
    await _persistSavedLooks();
    if (mounted) {
      setState(() => _notice = 'Saved look “${profile.name}”');
    }
  }

  Future<void> _applySavedLook(CameraLookProfile profile) async {
    final controls = Map<String, dynamic>.from(profile.settings)
      ..remove('lut_enabled')
      ..remove('lut_intensity');
    final applied = <String, dynamic>{};
    final appliedRequests = <String, dynamic>{};
    final skipped = <String>[];
    for (final entry in controls.entries) {
      try {
        final fieldResult = await _platform.applyControls({
          entry.key: entry.value,
        });
        if (fieldResult.containsKey(entry.key)) {
          applied.addAll(fieldResult);
          appliedRequests[entry.key] = entry.value;
        } else {
          skipped.add(entry.key);
        }
      } catch (_) {
        skipped.add(entry.key);
      }
    }
    if (!mounted) return;
    if (applied.isNotEmpty) {
      await _updateCameraState(applied, appliedRequests);
    }

    final lutHash = profile.lutSha256;
    if (lutHash != null) {
      try {
        final bytes = await (await LocalLookAssetStore.forApplication()).load(
          lutHash,
        );
        if (bytes == null) {
          skipped.add('LUT asset missing');
        } else {
          final lut = CubeLut.parse(utf8.decode(bytes));
          final enabled = profile.settings['lut_enabled'] as bool? ?? true;
          final intensity =
              (profile.settings['lut_intensity'] as num?)?.toDouble() ?? 1.0;
          if (_running) {
            await _platform.setCubeLut(
              lut,
              enabled: enabled,
              intensity: intensity,
            );
          }
          if (!mounted) return;
          final runtime = ref.read(cameraRuntimeProvider.notifier);
          runtime.setCubeLut(lut, enabled: enabled);
          runtime.setLutIntensity(intensity);
          _activeLutSha256 = lutHash;
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('camera_active_lut_sha256', lutHash);
          await prefs.setBool('camera_lut_enabled', enabled);
          await prefs.setDouble('camera_lut_intensity', intensity);
        }
      } catch (error) {
        skipped.add('LUT ($error)');
      }
    }

    if (!mounted) return;
    setState(() {
      _notice = skipped.isEmpty
          ? 'Applied look “${profile.name}”'
          : 'Applied look “${profile.name}”; skipped: ${skipped.join(', ')}';
    });
  }

  Future<void> _deleteSavedLook(CameraLookProfile profile) async {
    final next = _savedLooks
        .where((entry) => entry.name != profile.name)
        .toList();
    setState(() => _savedLooks = next);
    await _persistSavedLooks();
  }

  void _onNativeCameraEvent(CameraShellEvent event) {
    if (!mounted) return;
    if (event.kind == CameraShellEventKind.notice) {
      setState(() => _notice = event.message);
      ref.read(cameraRuntimeProvider.notifier).setError(event.message);
      return;
    }
    if (event.kind == CameraShellEventKind.resumed) {
      setState(() {
        _running = true;
        _notice = null;
        _error = null;
      });
      ref.read(cameraRuntimeProvider.notifier).setRunning(true);
      ref.read(cameraRuntimeProvider.notifier).setError(null);
      unawaited(_refreshOutputStatuses());
      return;
    }
    if (event.kind == CameraShellEventKind.histogram) {
      if (event.bins != null) {
        ref.read(cameraRuntimeProvider.notifier).setHistogramBins(event.bins!);
      }
      return;
    }
    final message = event.message ?? 'Camera stopped unexpectedly';
    final textureId = _textureId;
    setState(() {
      _error = message;
      _running = false;
      _textureId = null;
    });
    ref.read(cameraRuntimeProvider.notifier).setRunning(false);
    ref.read(cameraRuntimeProvider.notifier).setError(message);
    if (textureId != null) unawaited(_platform.stopPreview(textureId));
    unawaited(_stopHubPairing());
    unawaited(_platform.setKeepScreenOn(false));
    unawaited(_setPreferredOrientations(_allOrientations));
  }

  @override
  void dispose() {
    _platform.setEventHandler(null);
    _stateSubscription?.cancel();
    _ndiNameController.dispose();
    _healthTimer?.cancel();
    _remoteIdentifyTimer?.cancel();
    _remoteCommandSubscription?.cancel();
    if (_cameraServerInfo != null) unawaited(stopCameraServer());
    final textureId = _textureId;
    if (textureId != null) {
      unawaited(_platform.stopPreview(textureId));
      unawaited(_platform.setKeepScreenOn(false));
    }
    unawaited(_setPreferredOrientations(_allOrientations));
    super.dispose();
  }

  Future<void> _setPreferredOrientations(
    List<DeviceOrientation> orientations,
  ) async {
    if (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS) {
      try {
        await SystemChrome.setPreferredOrientations(orientations);
      } catch (_) {
        // Orientation is a best-effort platform hint, never a camera blocker.
      }
    }
  }

  Future<void> _startCamera() async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Camera and microphone access'),
        content: const Text(
          'Zynko needs camera access to show a live preview and microphone access for camera audio. You can change either permission later in Android Settings.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Not now'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    if (accepted != true || !mounted) return;

    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    int? textureId;
    try {
      final permissions = await _platform.requestPermissions();
      if (!permissions.granted) {
        if (mounted) {
          setState(() {
            _error = 'Camera and microphone permissions are required to start preview.';
          });
          ref.read(cameraRuntimeProvider.notifier).setError(_error);
        }
        return;
      }
      unawaited(
        _setPreferredOrientations(const [
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]),
      );
      if (!permissions.notifications && mounted) {
        setState(() {
          _notice = 'Notifications are disabled; Android may show the foreground service only in system active-apps.';
        });
      }
      textureId = await _platform.startPreview();
      if (!mounted) {
        await _platform.stopPreview(textureId);
        return;
      }
      await _platform.setKeepScreenOn(true);
      if (!mounted) {
        await _platform.stopPreview(textureId);
        await _platform.setKeepScreenOn(false);
        return;
      }
      final savedLut = ref.read(cameraRuntimeProvider);
      if (savedLut.cubeLut != null) {
        await _platform.setCubeLut(
          savedLut.cubeLut!,
          enabled: savedLut.lutEnabled,
          intensity: savedLut.lutIntensity,
        );
      }
      await _platform.setFlatMonitor(savedLut.flatMonitor);
      if (!mounted) {
        await _platform.stopPreview(textureId);
        await _platform.setKeepScreenOn(false);
        return;
      }
      setState(() {
        _textureId = textureId;
        _running = true;
      });
      ref.read(cameraRuntimeProvider.notifier).setRunning(true);
      unawaited(_refreshOutputStatuses());
    } catch (error) {
      if (textureId != null) {
        try {
          await _platform.stopPreview(textureId);
        } catch (_) {
          // Preserve the original start failure for the user.
        }
      }
      unawaited(_setPreferredOrientations(_allOrientations));
      if (mounted) setState(() => _error = error.toString());
      if (mounted) {
        ref.read(cameraRuntimeProvider.notifier).setError(error.toString());
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refreshOutputStatuses() async {
    try {
      final results = await Future.wait([
        _platform.getNdiStatus(),
        _platform.getUsbDisplay(),
      ]);
      final ndi = results[0];
      final usb = results[1];
      final ndiRunning = ndi['running'] == true;
      final usbRunning = usb['running'] == true;
      if (!mounted) return;
      setState(() {
        _ndiStatus = ndiRunning
            ? 'Running • ${ndi['name'] ?? 'Zynko-Camera'} (${ndi['mode'] ?? 'full'})'
            : (ndi['reason']?.toString() ??
                  (ndi['has_sdk'] == true ? 'Stopped' : 'NDI SDK unavailable'));
        _usbStatus = usbRunning
            ? 'Running • ${usb['mode'] ?? '1080p'}'
            : (usb['reason']?.toString() ??
                  (usb['connected'] == true
                      ? 'Display connected • output unavailable'
                      : 'No external display connected'));
        if (ndiRunning && usbRunning) {
          _activeOutput = 'conflict';
          _error = 'Both output paths report active. Stop outputs before continuing.';
        } else {
          _activeOutput = ndiRunning
              ? 'NDI'
              : usbRunning
              ? 'USB-C'
              : null;
        }
      });
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Could not read output status: $error');
      }
    }
  }

  Future<void> _startNdiOutput() async {
    if (_activeOutput != null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final sourceName = _ndiNameController.text.trim();
      await _platform.startNdi(
        name: sourceName.isEmpty ? 'Zynko-Camera' : sourceName,
        mode: _ndiMode,
      );
      final status = await _platform.getNdiStatus();
      if (!mounted) return;
      final running = status['running'] == true;
      setState(() {
        _activeOutput = running ? 'NDI' : null;
        _ndiStatus = running
            ? 'Running • ${status['name'] ?? sourceName} (${status['mode'] ?? _ndiMode})'
            : (status['reason']?.toString() ??
                  (status['has_sdk'] == true
                      ? 'Sender stopped'
                      : 'NDI SDK is not available in this build'));
        if (!running) {
          _error =
              status['reason']?.toString() ??
              'NDI sender did not start; no active output was reported.';
        }
      });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _stopNdiOutput() async {
    setState(() => _busy = true);
    try {
      await _platform.stopNdi();
      final status = await _platform.getNdiStatus();
      if (!mounted) return;
      setState(() {
        _activeOutput = status['running'] == true ? 'NDI' : null;
        _ndiStatus = status['running'] == true ? 'Still running' : 'Stopped';
        if (status['running'] == true) {
          _error = 'NDI sender is still active after the stop request.';
        }
      });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _startUsbOutput() async {
    if (_activeOutput != null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final display = await _platform.getUsbDisplay();
      if (display['connected'] != true) {
        if (mounted) {
          setState(() {
            _usbStatus =
                display['reason']?.toString() ??
                'No external display connected';
            _error = _usbStatus;
          });
        }
        return;
      }
      await _platform.startUsbCleanOutput();
      final status = await _platform.getUsbDisplay();
      if (!mounted) return;
      final running = status['running'] == true;
      setState(() {
        _activeOutput = running ? 'USB-C' : null;
        _usbStatus = running
            ? 'Running • ${status['mode'] ?? '1080p'}'
            : (status['reason']?.toString() ??
                  'Clean display output did not start');
        if (!running) _error = _usbStatus;
      });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _stopUsbOutput() async {
    setState(() => _busy = true);
    try {
      await _platform.stopUsbCleanOutput();
      final status = await _platform.getUsbDisplay();
      if (!mounted) return;
      setState(() {
        _activeOutput = status['running'] == true ? 'USB-C' : null;
        _usbStatus = status['running'] == true ? 'Still running' : 'Stopped';
        if (status['running'] == true) {
          _error = 'USB-C output is still active after the stop request.';
        }
      });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _startHubPairing() async {
    if (!_running || _busy) return;
    if (_cameraId == 'camera-pending') await _loadCameraIdentity();
    if (_capabilitiesJson == null || _cameraStateJson == null) {
      await _readCapabilities();
    }
    if (!mounted || _capabilitiesJson == null || _cameraStateJson == null) {
      if (mounted) {
        setState(
          () =>
              _error = 'Read camera capabilities before enabling hub pairing.',
        );
      }
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final server = await startCameraServer(
        cameraId: _cameraId,
        name: 'Zynko Camera',
        platform: defaultTargetPlatform == TargetPlatform.iOS
            ? 'ios'
            : 'android',
        model: _capabilityHardwareLabel ?? 'Mobile camera',
        capabilitiesJson: _capabilitiesJson!,
        stateJson: _cameraStateJson!,
        port: 9471,
      );
      if (!mounted) {
        await stopCameraServer();
        return;
      }
      _remoteCommandSubscription?.cancel();
      _remoteCommandSubscription = subscribeRemoteCameraCommands().listen(
        _queueRemoteCameraCommand,
        onError: (Object error) {
          if (mounted) {
            setState(() => _error = 'Remote control link failed: $error');
          }
        },
      );
      setState(() {
        _cameraServerInfo = server;
        _notice = 'Hub pairing ready at ${server.host}:${server.port}';
      });
      await _publishCameraHealth();
      await _publishOutputStatus();
      _healthTimer?.cancel();
      _healthTimer = Timer.periodic(
        const Duration(seconds: 5),
        (_) => unawaited(_publishCameraHealth()),
      );
    } catch (error) {
      try {
        await stopCameraServer();
      } catch (_) {
        // The endpoint may not have completed startup.
      }
      if (mounted) {
        setState(() => _error = 'Could not enable hub pairing: $error');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _stopHubPairing() async {
    if (_cameraServerInfo == null) return;
    _healthTimer?.cancel();
    _healthTimer = null;
    await _remoteCommandSubscription?.cancel();
    _remoteCommandSubscription = null;
    try {
      await stopCameraServer();
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
    if (mounted) setState(() => _cameraServerInfo = null);
  }

  Future<void> _handleRemoteCameraCommand(String raw) async {
    if (!mounted) return;
    String? name;
    try {
      final command = jsonDecode(raw) as Map<String, dynamic>;
      name = command['name']?.toString();
      final payload = command['payload'] is Map
          ? Map<String, dynamic>.from(command['payload'] as Map)
          : <String, dynamic>{};
      switch (name) {
        case 'camera.set':
          await _applyRemoteCameraControls(payload);
          break;
        case 'camera.lock':
          final lock = payload['lock']?.toString();
          final on = payload['on'] == true;
          final controls = switch (lock) {
            'exposure' => {'ae_lock': on},
            'focus' => {'focus_mode': on ? 'locked' : 'auto'},
            'white_balance' => {'white_balance_mode': on ? 'locked' : 'auto'},
            _ => throw StateError('Unsupported remote lock: $lock'),
          };
          await _applyRemoteCameraControls(controls);
          break;
        case 'camera.tally':
          final previous = _cameraStateJson;
          if (previous == null) return;
          final state = Map<String, dynamic>.from(jsonDecode(previous) as Map);
          final tally = payload['tally']?.toString() ?? 'off';
          state['tally'] = tally;
          await _publishActualCameraState(state);
          break;
        case 'camera.identify':
          final enabled = payload['on'] == true;
          try {
            await _platform.setIdentify(enabled);
            _remoteIdentifyTimer?.cancel();
            if (enabled) {
              _remoteIdentifyTimer = Timer(const Duration(seconds: 3), () {
                unawaited(_platform.setIdentify(false));
              });
            }
          } catch (error) {
            if (_cameraServerInfo != null) {
              final health = await _platform.getHealth();
              health['warnings'] = ['Identify unavailable: $error'];
              await publishCameraServerHealth(healthJson: jsonEncode(health));
            }
            rethrow;
          }
          break;
        case 'clock.offset.set':
          final offsetMs = payload['offset_ms'];
          if (offsetMs is! num || !offsetMs.isFinite) {
            throw const FormatException('Clock offset must be a finite number');
          }
          await _platform.setNdiClockOffsetMs(offsetMs.toDouble());
          break;
        case 'format.set':
          final width = (payload['w'] as num?)?.toInt();
          final height = (payload['h'] as num?)?.toInt();
          final fps = (payload['fps'] as num?)?.toInt();
          if (width == null || height == null || fps == null) {
            throw const FormatException(
              'Remote format requires width, height, and fps',
            );
          }
          final controls = {
            'format_w': width,
            'format_h': height,
            'fps': fps,
            'force': true,
          };
          final applied = await _platform.applyControls(controls);
          await _updateCameraState(applied, controls);
          await publishCameraServerFormat(
            formatJson: jsonEncode({
              'w': applied['format_w'] ?? width,
              'h': applied['format_h'] ?? height,
              'fps_current': applied['fps'] ?? fps,
            }),
          );
          break;
        case 'lut.install':
          await _installRemoteLut(payload);
          break;
        case 'lut.apply':
          await _applyRemoteLut(payload);
          break;
        case 'output.set':
          await _applyRemoteOutput(payload);
          break;
        case 'profile.apply':
          final fields = payload['fields'];
          if (fields is Map) {
            await _applyRemoteCameraControls(Map<String, dynamic>.from(fields));
          }
          break;
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Remote camera command failed: $error');
      }
      if (_cameraServerInfo != null &&
          (name == 'lut.install' || name == 'lut.apply')) {
        try {
          final health = await _platform.getHealth();
          health['warnings'] = ['LUT operation failed: $error'];
          await publishCameraServerHealth(healthJson: jsonEncode(health));
        } catch (_) {
          // Keep the failure visible locally if telemetry cannot be published.
        }
      }
    }
  }

  void _queueRemoteCameraCommand(String command) {
    _remoteCommandQueue = _remoteCommandQueue.then(
      (_) => _handleRemoteCameraCommand(command),
    );
  }

  Future<void> _applyRemoteCameraControls(Map<String, dynamic> controls) async {
    final nativeControls = Map<String, dynamic>.from(controls);
    if (nativeControls.containsKey('wb_mode')) {
      nativeControls['white_balance_mode'] = nativeControls.remove('wb_mode');
    }
    if (nativeControls.containsKey('lens')) {
      nativeControls['lens_id'] = nativeControls.remove('lens');
    }
    if (nativeControls['focus_pos'] is num) {
      final maxDistance =
          (ref.read(cameraRuntimeProvider).diagnostics['focus_distance_max']
                  as num?)
              ?.toDouble() ??
          1.0;
      nativeControls['focus_distance'] =
          (nativeControls.remove('focus_pos') as num).toDouble() * maxDistance;
    }
    final applied = await _platform.applyControls(nativeControls);
    if (!mounted) return;
    await _updateCameraState(applied, nativeControls);
  }

  Future<void> _publishActualCameraState(Map<String, dynamic> state) async {
    final candidate = jsonEncode(state);
    final normalized = widget.normalizeStateOverride != null
        ? widget.normalizeStateOverride!(candidate)
        : normalizeCameraState(stateJson: candidate);
    if (!mounted) return;
    setState(() => _cameraStateJson = normalized);
    ref.read(cameraRuntimeProvider.notifier).setStateJson(normalized);
    await publishCameraState(stateJson: normalized);
    if (_cameraServerInfo != null) {
      await publishCameraServerState(stateJson: normalized);
    }
  }

  Future<void> _publishCameraHealth() async {
    if (_cameraServerInfo == null) return;
    try {
      final health = await _platform.getHealth();
      await publishCameraServerHealth(healthJson: jsonEncode(health));
    } catch (error) {
      if (mounted) {
        setState(() => _notice = 'Health telemetry unavailable: $error');
      }
    }
  }

  Future<void> _publishOutputStatus() async {
    if (_cameraServerInfo == null) return;
    try {
      final ndi = await _platform.getNdiStatus();
      final usb = await _platform.getUsbDisplay();
      await publishCameraServerOutput(
        outputJson: jsonEncode({
          'ndi': ndi['running'] == true ? 'on' : 'off',
          'ndi_hx': 'off',
          'usb_video': usb['running'] == true ? 'on' : 'off',
        }),
      );
    } catch (_) {
      // Unsupported outputs remain off and do not prevent camera control.
    }
  }

  Future<void> _applyRemoteOutput(Map<String, dynamic> output) async {
    if (output['ndi_hx'] == 'starting' || output['ndi_hx'] == 'on') {
      throw UnsupportedError(
        'NDI HX is excluded from the selected Standard SDK path; use Full NDI or revisit the Advanced SDK choice.',
      );
    }
    if (output['ndi'] != null || output['ndi_hx'] != null) {
      if (output['ndi'] == 'off' && output['ndi_hx'] == 'off') {
        await _platform.stopNdi();
      } else {
        await _platform.startNdi(
          name: 'Zynko-Camera',
          mode: output['ndi_hx'] == 'on' ? 'hx' : 'full',
        );
      }
    }
    if (output['usb_video'] != null) {
      if (output['usb_video'] == 'off') {
        await _platform.stopUsbCleanOutput();
      } else {
        await _platform.startUsbCleanOutput();
      }
    }
    await _publishOutputStatus();
  }

  Future<void> _installRemoteLut(Map<String, dynamic> payload) async {
    final expectedHash = payload['sha256']?.toString();
    final encoded = payload['data_base64']?.toString();
    if (expectedHash == null || encoded == null) {
      throw const FormatException(
        'Remote LUT upload is missing its hash or bytes',
      );
    }
    final bytes = base64Decode(encoded);
    final lut = CubeLut.parse(utf8.decode(bytes));
    final actualHash = await (await LocalLookAssetStore.forApplication()).save(
      bytes,
    );
    if (actualHash != expectedHash) {
      throw StateError('Remote LUT bytes do not match the advertised SHA-256');
    }
    if (mounted) {
      setState(() {
        _notice = 'Received LUT ${lut.title ?? actualHash.substring(0, 12)}';
        _activeLutSha256 = actualHash;
      });
    }
  }

  Future<void> _applyRemoteLut(Map<String, dynamic> payload) async {
    final hash = payload['sha256']?.toString();
    if (hash == null) {
      throw const FormatException('Remote LUT apply requires a SHA-256');
    }
    try {
      final bytes = await (await LocalLookAssetStore.forApplication()).load(
        hash,
      );
      if (bytes == null) {
        throw StateError('Requested LUT asset $hash is not installed');
      }
      final lut = CubeLut.parse(utf8.decode(bytes));
      final enabled = payload['enabled'] as bool? ?? true;
      final intensity = (payload['intensity'] as num?)?.toDouble() ?? 1.0;
      if (_running) {
        await _platform.setCubeLut(lut, enabled: enabled, intensity: intensity);
      }
      if (!mounted) return;
      ref
          .read(cameraRuntimeProvider.notifier)
          .setCubeLut(lut, enabled: enabled);
      ref.read(cameraRuntimeProvider.notifier).setLutIntensity(intensity);
      _activeLutSha256 = hash;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('camera_active_lut_sha256', hash);
      await prefs.setBool('camera_lut_enabled', enabled);
      await prefs.setDouble('camera_lut_intensity', intensity);
      if (_cameraServerInfo != null) {
        await publishCameraServerLutStatus(
          lutJson: jsonEncode({
            'status': 'applied',
            'sha256': hash,
            'enabled': enabled,
            'intensity': intensity,
          }),
        );
      }
      if (mounted) {
        setState(() => _notice = 'Applied remote LUT ${hash.substring(0, 12)}');
      }
    } catch (error) {
      if (_cameraServerInfo != null) {
        try {
          await publishCameraServerLutStatus(
            lutJson: jsonEncode({
              'status': 'error',
              'sha256': hash,
              'detail': error.toString(),
            }),
          );
        } catch (_) {
          // Keep the error in the local UI if the camera endpoint has closed.
        }
      }
      rethrow;
    }
  }

  Future<void> _stopCamera() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Stop camera?'),
        content: const Text(
          'Stopping releases the camera and ends the active preview.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Keep running'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Stop camera'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    await _stopHubPairing();
    final textureId = _textureId;
    setState(() => _busy = true);
    try {
      if (_activeOutput == 'NDI') await _platform.stopNdi();
      if (_activeOutput == 'USB-C') {
        await _platform.stopUsbCleanOutput();
      }
      if (textureId != null) await _platform.stopPreview(textureId);
      await _platform.setKeepScreenOn(false);
      unawaited(_setPreferredOrientations(_allOrientations));
      if (mounted) {
        setState(() {
          _textureId = null;
          _running = false;
          _activeOutput = null;
          _ndiStatus = 'Not running';
          _usbStatus = 'Camera stopped';
          _error = null;
        });
        ref.read(cameraRuntimeProvider.notifier).setRunning(false);
        ref.read(cameraRuntimeProvider.notifier).setError(null);
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = error.toString());
        ref.read(cameraRuntimeProvider.notifier).setError(error.toString());
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _readCapabilities() async {
    setState(() {
      _loadingCapabilities = true;
      _error = null;
    });
    try {
      final inventory = await _platform.getCapabilities();
      final payload = inventory['capabilities'];
      if (payload is! Map<String, dynamic>) {
        throw const FormatException(
          'Native camera returned an invalid capability payload',
        );
      }
      final encoded = jsonEncode(payload);
      final normalized = widget.normalizeCapabilitiesOverride != null
          ? widget.normalizeCapabilitiesOverride!(encoded)
          : normalizeCameraCapabilities(inputJson: encoded);
      if (!mounted) return;
      final normalizedCapabilities =
          jsonDecode(normalized) as Map<String, dynamic>;
      final initialState = widget.initialCameraStateOverride != null
          ? widget.initialCameraStateOverride!(normalized)
          : initialCameraState(capabilitiesJson: normalized);
      setState(() {
        _capabilityHardwareLabel =
            inventory['hardware_label']?.toString() ??
            (inventory['camera2_level'] == null
                ? 'Camera hardware'
                : 'Camera2 ${inventory['camera2_level']}');
        _availableFpsRanges = jsonEncode(
          inventory['frame_rate_ranges'] ??
              inventory['camera2_fps_ranges'] ??
              const [],
        );
        _manualAwbGains = inventory['manual_awb_gains'] == true;
        _capabilitiesJson = normalized;
        _cameraStateJson = initialState;
      });
      final runtimeController = ref.read(cameraRuntimeProvider.notifier);
      runtimeController.setCapabilities(normalizedCapabilities, inventory);
      runtimeController.setStateJson(initialState);
      final stateStream = widget.stateStreamOverride ?? subscribeCameraState();
      _stateSubscription ??= stateStream.listen(
        _onCameraStateUpdate,
        onError: (Object error) {
          if (mounted) setState(() => _error = error.toString());
        },
      );
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _loadingCapabilities = false);
    }
  }

  void _onCameraStateUpdate(String stateJson) {
    if (!mounted) return;
    setState(() => _cameraStateJson = stateJson);
    ref.read(cameraRuntimeProvider.notifier).setStateJson(stateJson);
    if (_cameraServerInfo != null) {
      unawaited(publishCameraServerState(stateJson: stateJson));
    }
  }

  Future<void> _updateCameraState(
    Map<String, dynamic> applied,
    Map<String, dynamic> requested,
  ) async {
    final previous = _cameraStateJson;
    if (previous == null) return;
    final state = Map<String, dynamic>.from(jsonDecode(previous) as Map);
    for (final field in ['iso', 'shutter_us', 'ev', 'zoom', 'wb_kelvin']) {
      final value = applied[field] ?? requested[field];
      if (value is num) state[field] = value;
    }
    if (applied['lens_id'] is String) state['lens'] = applied['lens_id'];
    final focusDistance =
        applied['focus_distance'] ?? requested['focus_distance'];
    if (focusDistance is num) {
      final maximum =
          (ref.read(cameraRuntimeProvider).diagnostics['focus_distance_max']
                  as num?)
              ?.toDouble() ??
          1.0;
      state['focus_pos'] = maximum > 0 ? focusDistance / maximum : 0.0;
    }
    switch (requested['exposure_mode']) {
      case 'auto':
      case 'manual':
        state['exposure_mode'] = requested['exposure_mode'];
    }
    switch (requested['focus_mode']) {
      case 'manual':
        state['focus_mode'] = 'manual';
        state['focus_locked'] = false;
      case 'locked':
        state['focus_mode'] = 'auto';
        state['focus_locked'] = true;
      case 'auto':
        state['focus_mode'] = 'auto';
        state['focus_locked'] = false;
    }
    switch (requested['white_balance_mode']) {
      case 'manual':
        state['wb_mode'] = 'manual';
        state['wb_locked'] = false;
      case 'locked':
        state['wb_mode'] = 'auto';
        state['wb_locked'] = true;
      case 'auto':
        state['wb_mode'] = 'auto';
        state['wb_locked'] = false;
    }
    if (requested['ae_lock'] is bool) {
      state['exposure_locked'] = requested['ae_lock'];
    }

    final candidate = jsonEncode(state);
    final normalized = widget.normalizeStateOverride != null
        ? widget.normalizeStateOverride!(candidate)
        : normalizeCameraState(stateJson: candidate);
    if (!mounted) return;
    setState(() => _cameraStateJson = normalized);
    final runtimeController = ref.read(cameraRuntimeProvider.notifier);
    runtimeController.setStateJson(normalized);
    runtimeController.setActualValues(applied);
    if (widget.stateStreamOverride == null) {
      await publishCameraState(stateJson: normalized);
    }
    if (_cameraServerInfo != null) {
      await publishCameraServerState(stateJson: normalized);
    }
  }

  Future<void> _setProgramTally(bool enabled) async {
    final previous = _cameraStateJson;
    if (previous == null) {
      ref.read(cameraRuntimeProvider.notifier).setTally(enabled);
      return;
    }
    final state = Map<String, dynamic>.from(jsonDecode(previous) as Map);
    state['tally'] = enabled ? 'program' : 'off';
    final candidate = jsonEncode(state);
    final normalized = widget.normalizeStateOverride != null
        ? widget.normalizeStateOverride!(candidate)
        : normalizeCameraState(stateJson: candidate);
    if (!mounted) return;
    setState(() => _cameraStateJson = normalized);
    ref.read(cameraRuntimeProvider.notifier).setStateJson(normalized);
    if (widget.stateStreamOverride == null) {
      await publishCameraState(stateJson: normalized);
    }
  }

  Future<void> _loadLut() async {
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: const ['cube'],
      );
      if (file == null || !mounted) return;
      final bytes = await file.readAsBytes();
      final lut = CubeLut.parse(utf8.decode(bytes));
      final runtime = ref.read(cameraRuntimeProvider);
      if (!_running) {
        throw StateError('Start camera preview before loading a LUT');
      }
      final lutHash = await (await LocalLookAssetStore.forApplication()).save(
        bytes,
      );
      await _platform.setCubeLut(
        lut,
        enabled: true,
        intensity: runtime.lutIntensity,
      );
      if (!mounted) return;
      ref.read(cameraRuntimeProvider.notifier).setCubeLut(lut);
      _activeLutSha256 = lutHash;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('camera_active_lut_sha256', lutHash);
      await prefs.setBool('camera_lut_enabled', true);
      await prefs.setDouble('camera_lut_intensity', runtime.lutIntensity);
      if (mounted) {
        setState(
          () => _notice =
              '${file.name} loaded (${lut.size}³) • ${lutHash.substring(0, 12)}',
        );
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  Future<void> _setLutEnabled(bool enabled) async {
    try {
      if (_running) await _platform.setLutEnabled(enabled);
      if (mounted) {
        ref.read(cameraRuntimeProvider.notifier).setLutEnabled(enabled);
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool('camera_lut_enabled', enabled);
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  Future<void> _setLutIntensity(double intensity) async {
    ref.read(cameraRuntimeProvider.notifier).setLutIntensity(intensity);
    try {
      if (_running) await _platform.setLutIntensity(intensity);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble('camera_lut_intensity', intensity);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  Future<void> _setFlatMonitor(bool enabled) async {
    try {
      await _platform.setFlatMonitor(enabled);
      if (mounted) {
        ref.read(cameraRuntimeProvider.notifier).setFlatMonitor(enabled);
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  Future<void> _showControls() async {
    final runtime = ref.read(cameraRuntimeProvider);
    final capabilities = runtime.capabilities;
    if (capabilities == null) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => CameraControlSheet(
        platform: _platform,
        capabilities: capabilities,
        actualValues: runtime.actualValues,
        formatsByLens: Map<String, dynamic>.from(
          runtime.diagnostics['formats_by_lens'] as Map? ?? const {},
        ),
        isOnProgram: runtime.tally,
        stabilizationAvailable:
            runtime.diagnostics['stabilization_available'] == true,
        aeLockAvailable: runtime.diagnostics['ae_lock_available'] == true,
        awbLockAvailable: runtime.diagnostics['awb_lock_available'] == true,
        tapToFocusAvailable:
            runtime.diagnostics['tap_to_focus_available'] == true,
        focusDistanceMax:
            (runtime.diagnostics['focus_distance_max'] as num?)?.toDouble() ??
            1,
        onApplied: _updateCameraState,
      ),
    );
  }

  Future<void> _tapToFocus(
    BuildContext previewContext,
    TapDownDetails details,
  ) async {
    final renderBox = previewContext.findRenderObject()! as RenderBox;
    final local = details.localPosition;
    final controls = {
      'tap_x': (local.dx / renderBox.size.width).clamp(0.0, 1.0),
      'tap_y': (local.dy / renderBox.size.height).clamp(0.0, 1.0),
    };
    try {
      final applied = await _platform.applyControls(controls);
      if (mounted) {
        await _updateCameraState(applied, controls);
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = error.toString());
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final runtime = ref.watch(cameraRuntimeProvider);
    final formats =
        runtime.capabilities?['formats'] as List<dynamic>? ?? const [];
    final firstFormat = formats.isEmpty ? null : formats.first;
    final activeWidth = runtime.actualValues['format_w'];
    final activeHeight = runtime.actualValues['format_h'];
    final activeFps = runtime.actualValues['fps'];
    final formatStatus = activeWidth is num && activeHeight is num
        ? 'ACTIVE ${activeWidth.toInt()}×${activeHeight.toInt()}${activeFps is num ? ' • ${activeFps.toInt()} fps' : ''}'
        : firstFormat is Map<String, dynamic>
        ? 'AVAILABLE ${firstFormat['w']}×${firstFormat['h']} • ${(firstFormat['fps'] as List<dynamic>? ?? const []).join('/')} fps'
        : 'FORMAT —';
    return Scaffold(
      appBar: AppBar(
        title: const Text('Broadcast Camera'),
        actions: [
          if (widget.onRoleChange != null)
            PopupMenuButton<String>(
              tooltip: 'Switch app mode',
              onSelected: widget.onRoleChange,
              itemBuilder: (context) => const [
                PopupMenuItem(value: 'camera', child: Text('Camera mode')),
                PopupMenuItem(
                  value: 'controller',
                  child: Text('Controller mode'),
                ),
              ],
              icon: const Icon(Icons.switch_account),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Center(
              child: _StatusChip(
                label: _running ? 'CAMERA LIVE' : 'CAMERA STANDBY',
                color: Theme.of(context).colorScheme.primary,
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1100),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    flex: 3,
                    child: Builder(
                      builder: (previewContext) => GestureDetector(
                        onTapDown:
                            _running &&
                                runtime.diagnostics['tap_to_focus_available'] ==
                                    true
                            ? (details) => _tapToFocus(previewContext, details)
                            : null,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            border: runtime.tally
                                ? Border.all(color: Colors.red, width: 5)
                                : null,
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Stack(
                            children: [
                              Positioned.fill(
                                child: _textureId == null
                                    ? _PreviewPlaceholder(
                                        coreStatus: widget.coreStatus,
                                      )
                                    : ClipRRect(
                                        borderRadius: BorderRadius.circular(16),
                                        child: AspectRatio(
                                          aspectRatio: 16 / 9,
                                          child: Texture(
                                            textureId: _textureId!,
                                          ),
                                        ),
                                      ),
                              ),
                              if (_running) _MonitorOverlay(runtime: runtime),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    flex: 2,
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Wrap(
                            spacing: 12,
                            runSpacing: 12,
                            children: [
                              _StatusChip(
                                label: formatStatus,
                                color: Color(0xFF9AA7B5),
                              ),
                              _StatusChip(
                                label: 'OUTPUT OFF',
                                color: Color(0xFF9AA7B5),
                              ),
                              _StatusChip(
                                label: 'HUB OFFLINE',
                                color: Color(0xFF9AA7B5),
                              ),
                              _StatusChip(
                                label: _running ? 'BATTERY OK' : 'BATTERY —',
                                color: Color(0xFF9AA7B5),
                              ),
                              _StatusChip(
                                label: _running ? 'TEMP NOMINAL' : 'TEMP —',
                                color: Color(0xFF9AA7B5),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          Text(
                            _running
                                ? 'Preview is running in the foreground camera service.'
                                : 'Start preview to open the native camera.',
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(color: const Color(0xFF9AA7B5)),
                            textAlign: TextAlign.center,
                          ),
                          if (runtime.stateJson != null)
                            Text(
                              'ISO ${runtime.actualValues['iso']} • Shutter ${runtime.actualValues['shutter_us']}µs • EV ${runtime.actualValues['ev']} • WB ${runtime.actualValues['wb_kelvin']}K • Zoom ${runtime.actualValues['zoom']}×',
                              textAlign: TextAlign.center,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          if (_error != null) ...[
                            const SizedBox(height: 8),
                            Text(
                              _error!,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: Colors.orangeAccent,
                              ),
                            ),
                            TextButton(
                              onPressed: _platform.openAppSettings,
                              child: const Text('Open app settings'),
                            ),
                          ],
                          if (_notice != null) ...[
                            const SizedBox(height: 8),
                            Text(
                              _notice!,
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Colors.amberAccent),
                            ),
                          ],
                          const SizedBox(height: 12),
                          if (_platform.supportsCapabilities)
                            OutlinedButton.icon(
                              onPressed: _loadingCapabilities
                                  ? null
                                  : _readCapabilities,
                              icon: const Icon(Icons.tune),
                              label: Text(
                                _loadingCapabilities
                                    ? 'Reading capabilities…'
                                    : 'Read device capabilities',
                              ),
                            ),
                          if (_capabilitiesJson != null) ...[
                            const SizedBox(height: 12),
                            Text(
                              '$_capabilityHardwareLabel • ${_capabilitySummary(_capabilitiesJson!)}',
                              textAlign: TextAlign.center,
                            ),
                            Text(
                              'Available FPS ranges: $_availableFpsRanges • Manual AWB gains: ${_manualAwbGains == true ? 'available' : 'unavailable'}',
                              textAlign: TextAlign.center,
                            ),
                            SelectableText(
                              _capabilitiesJson!,
                              maxLines: 4,
                              textAlign: TextAlign.center,
                            ),
                          ],
                          if (runtime.capabilities != null) ...[
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                TextButton.icon(
                                  onPressed: _showControls,
                                  icon: const Icon(Icons.tune),
                                  label: const Text('Camera controls'),
                                ),
                                const SizedBox(width: 8),
                                TextButton(
                                  onPressed: () =>
                                      _setProgramTally(!runtime.tally),
                                  child: Text(
                                    runtime.tally
                                        ? 'Clear tally'
                                        : 'Program tally',
                                  ),
                                ),
                              ],
                            ),
                            SwitchListTile.adaptive(
                              contentPadding: EdgeInsets.zero,
                              title: const Text('Flat monitor'),
                              subtitle: const Text(
                                'Affects the local preview only.',
                              ),
                              value: runtime.flatMonitor,
                              onChanged: _running ? _setFlatMonitor : null,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Monitor aids',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                FilterChip(
                                  label: const Text('Zebra'),
                                  selected: runtime.zebraEnabled,
                                  onSelected: _running
                                      ? (value) => ref
                                            .read(
                                              cameraRuntimeProvider.notifier,
                                            )
                                            .setMonitorAid('zebra', value)
                                      : null,
                                ),
                                FilterChip(
                                  label: const Text('Peaking'),
                                  selected: runtime.peakingEnabled,
                                  onSelected: _running
                                      ? (value) => ref
                                            .read(
                                              cameraRuntimeProvider.notifier,
                                            )
                                            .setMonitorAid('peaking', value)
                                      : null,
                                ),
                                FilterChip(
                                  label: const Text('Grid'),
                                  selected: runtime.gridEnabled,
                                  onSelected: _running
                                      ? (value) => ref
                                            .read(
                                              cameraRuntimeProvider.notifier,
                                            )
                                            .setMonitorAid('grid', value)
                                      : null,
                                ),
                                FilterChip(
                                  label: const Text('Histogram'),
                                  selected: runtime.histogramEnabled,
                                  onSelected: _running
                                      ? (value) => ref
                                            .read(
                                              cameraRuntimeProvider.notifier,
                                            )
                                            .setMonitorAid('histogram', value)
                                      : null,
                                ),
                              ],
                            ),
                          ],
                          if (_running && _platform.supportsAudio)
                            Wrap(
                              spacing: 12,
                              runSpacing: 12,
                              alignment: WrapAlignment.center,
                              children: [
                                OutlinedButton.icon(
                                  onPressed: () async {
                                    try {
                                      await _platform.startAudio();
                                      if (mounted) {
                                        setState(
                                          () => _notice = 'Audio recording started (48 kHz)',
                                        );
                                      }
                                    } catch (error) {
                                      if (mounted) {
                                        setState(
                                          () => _error = error.toString(),
                                        );
                                      }
                                    }
                                  },
                                  icon: const Icon(Icons.mic),
                                  label: const Text('Start audio (48 kHz)'),
                                ),
                                OutlinedButton.icon(
                                  onPressed: () async {
                                    try {
                                      await _platform.stopAudio();
                                      if (mounted) {
                                        setState(
                                          () => _notice =
                                              'Audio recording stopped',
                                        );
                                      }
                                    } catch (error) {
                                      if (mounted) {
                                        setState(
                                          () => _error = error.toString(),
                                        );
                                      }
                                    }
                                  },
                                  icon: const Icon(Icons.mic_off),
                                  label: const Text('Stop audio'),
                                ),
                              ],
                            ),
                          if (_running && _platform.supportsNdi)
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(
                                  'Production output',
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleMedium,
                                ),
                                Text('Sender: $_ndiStatus'),
                                Wrap(
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    const Text(
                                      'NDI® is a registered trademark of Vizrt NDI AB.',
                                    ),
                                    TextButton.icon(
                                      onPressed: _platform.openNdiWebsite,
                                      icon: const Icon(Icons.open_in_new),
                                      label: const Text('NDI website'),
                                    ),
                                  ],
                                ),
                                TextField(
                                  controller: _ndiNameController,
                                  enabled: _activeOutput == null && !_busy,
                                  decoration: const InputDecoration(
                                    labelText: 'NDI source name',
                                  ),
                                ),
                                DropdownButtonFormField<String>(
                                  initialValue: _ndiMode,
                                  decoration: const InputDecoration(
                                    labelText: 'NDI mode',
                                  ),
                                  items: const [
                                    DropdownMenuItem(
                                      value: 'full',
                                      child: Text('Full NDI'),
                                    ),
                                    DropdownMenuItem(
                                      enabled: false,
                                      value: 'hx',
                                      child: Text(
                                        'NDI HX (requires Advanced SDK)',
                                      ),
                                    ),
                                  ],
                                  onChanged:
                                      _activeOutput == null ||
                                          _activeOutput == 'NDI'
                                      ? (value) {
                                          if (value != null) {
                                            setState(() => _ndiMode = value);
                                          }
                                        }
                                      : null,
                                ),
                                Wrap(
                                  spacing: 12,
                                  runSpacing: 12,
                                  alignment: WrapAlignment.center,
                                  children: [
                                    OutlinedButton.icon(
                                      onPressed: _busy || _activeOutput != null
                                          ? null
                                          : _startNdiOutput,
                                      icon: const Icon(Icons.cast),
                                      label: const Text('Start NDI'),
                                    ),
                                    OutlinedButton.icon(
                                      onPressed: _busy || _activeOutput != 'NDI'
                                          ? null
                                          : _stopNdiOutput,
                                      icon: const Icon(Icons.cast_connected),
                                      label: const Text('Stop NDI'),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Text('USB-C: $_usbStatus'),
                                Wrap(
                                  spacing: 12,
                                  runSpacing: 12,
                                  alignment: WrapAlignment.center,
                                  children: [
                                    OutlinedButton.icon(
                                      onPressed: _busy || _activeOutput != null
                                          ? null
                                          : _startUsbOutput,
                                      icon: const Icon(Icons.tv),
                                      label: const Text(
                                        'Start USB-C clean output',
                                      ),
                                    ),
                                    OutlinedButton.icon(
                                      onPressed:
                                          _busy || _activeOutput != 'USB-C'
                                          ? null
                                          : _stopUsbOutput,
                                      icon: const Icon(Icons.tv_off),
                                      label: const Text(
                                        'Stop USB-C clean output',
                                      ),
                                    ),
                                  ],
                                ),
                                if (_activeOutput != null)
                                  Text('Active output: $_activeOutput'),
                              ],
                            ),
                          if (_running) ...[
                            const SizedBox(height: 12),
                            Text(
                              'Hub pairing',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            if (_cameraServerInfo == null)
                              OutlinedButton.icon(
                                onPressed: _busy ? null : _startHubPairing,
                                icon: const Icon(Icons.qr_code_2),
                                label: const Text('Enable secure hub pairing'),
                              )
                            else ...[
                              Center(
                                child: QrImageView(
                                  data: _cameraServerInfo!.qrUri,
                                  size: 180,
                                  backgroundColor: Colors.white,
                                ),
                              ),
                              SelectableText(
                                'Pairing PIN: ${_cameraServerInfo!.pin}',
                                style: Theme.of(context).textTheme.titleLarge,
                              ),
                              SelectableText(
                                'WSS ${_cameraServerInfo!.host}:${_cameraServerInfo!.port}/v1 • TLS ${_cameraServerInfo!.fingerprint}',
                              ),
                              OutlinedButton.icon(
                                onPressed: _stopHubPairing,
                                icon: const Icon(Icons.link_off),
                                label: const Text('Stop hub pairing'),
                              ),
                            ],
                          ],
                          if (_running && _platform.supportsLut)
                            OutlinedButton.icon(
                              onPressed: _busy ? null : _loadLut,
                              icon: const Icon(Icons.color_lens_outlined),
                              label: Text(
                                runtime.cubeLut == null
                                    ? 'Load 3D LUT (.cube)'
                                    : 'Replace 3D LUT (.cube)',
                              ),
                            ),
                          if (runtime.cubeLut != null &&
                              _platform.supportsLut) ...[
                            Text(
                              '${runtime.cubeLut!.title ?? 'Custom LUT'} • ${runtime.cubeLut!.size}³',
                              textAlign: TextAlign.center,
                            ),
                            SwitchListTile.adaptive(
                              contentPadding: EdgeInsets.zero,
                              title: const Text('Apply LUT'),
                              value: runtime.lutEnabled,
                              onChanged: _busy ? null : _setLutEnabled,
                            ),
                            Text(
                              'LUT intensity ${(runtime.lutIntensity * 100).round()}%',
                            ),
                            Slider(
                              value: runtime.lutIntensity,
                              min: 0,
                              max: 1,
                              onChanged: (value) => ref
                                  .read(cameraRuntimeProvider.notifier)
                                  .setLutIntensity(value),
                              onChangeEnd: _setLutIntensity,
                            ),
                          ],
                          if (_savedLooks.isNotEmpty || _running) ...[
                            const SizedBox(height: 12),
                            Text(
                              'Local looks',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                for (final profile in _savedLooks)
                                  InputChip(
                                    label: Text(profile.name),
                                    onPressed: () => _applySavedLook(profile),
                                    onDeleted: () => _deleteSavedLook(profile),
                                  ),
                                ActionChip(
                                  label: const Text('Save current look'),
                                  onPressed: _saveCurrentLook,
                                ),
                              ],
                            ),
                          ],
                          const SizedBox(height: 12),
                          FilledButton.icon(
                            onPressed: _busy
                                ? null
                                : _running
                                ? _stopCamera
                                : _startCamera,
                            icon: Icon(_running ? Icons.stop : Icons.videocam),
                            label: Text(
                              _busy
                                  ? 'Please wait…'
                                  : _running
                                  ? 'Stop camera'
                                  : 'Start camera',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class CameraControlSheet extends ConsumerStatefulWidget {
  const CameraControlSheet({
    super.key,
    required this.platform,
    required this.capabilities,
    required this.actualValues,
    required this.formatsByLens,
    required this.isOnProgram,
    required this.stabilizationAvailable,
    required this.aeLockAvailable,
    required this.awbLockAvailable,
    required this.tapToFocusAvailable,
    required this.focusDistanceMax,
    required this.onApplied,
  });

  final CameraShellPlatform platform;
  final Map<String, dynamic> capabilities;
  final Map<String, dynamic> actualValues;
  final Map<String, dynamic> formatsByLens;
  final bool isOnProgram;
  final bool stabilizationAvailable;
  final bool aeLockAvailable;
  final bool awbLockAvailable;
  final bool tapToFocusAvailable;
  final double focusDistanceMax;
  final Future<void> Function(
    Map<String, dynamic> applied,
    Map<String, dynamic> requested,
  )
  onApplied;

  @override
  ConsumerState<CameraControlSheet> createState() => _CameraControlSheetState();
}

class _CameraControlSheetState extends ConsumerState<CameraControlSheet> {
  late double _iso;
  late double _shutterUs;
  late double _ev;
  late double _focusDistance;
  late double _wbKelvin;
  late double _zoom;
  String _exposureMode = 'auto';
  String _focusMode = 'auto';
  String _whiteBalanceMode = 'auto';
  bool _aeLock = false;
  bool _stabilization = false;
  bool _busy = false;
  int _mainsHz = 50;
  String? _selectedLensId;
  String? _selectedFormatKey;

  List<double> _range(String name, List<double> fallback) {
    final raw = widget.capabilities[name];
    if (raw is! List || raw.length < 2) return fallback;
    final lower = (raw[0] as num).toDouble();
    final upper = (raw[1] as num).toDouble();
    return [lower, upper];
  }

  List<dynamic> get _lenses =>
      widget.capabilities['lenses'] as List<dynamic>? ?? const [];

  Map<String, dynamic>? get _selectedLens {
    final requestedId =
        _selectedLensId ??
        widget.actualValues['lens_id'] as String? ??
        widget.actualValues['lens'] as String?;
    for (final lens in _lenses.whereType<Map<String, dynamic>>()) {
      if (lens['id'] == requestedId) return lens;
    }
    final first = _lenses.isEmpty ? null : _lenses.first;
    return first is Map<String, dynamic> ? first : null;
  }

  List<double> get _zoomRange {
    final lens = _selectedLens;
    final raw = lens?['zoom'];
    if (raw is List && raw.length > 1) {
      return [(raw[0] as num).toDouble(), (raw[1] as num).toDouble()];
    }
    return [1, 1];
  }

  double _current(String name, double fallback) =>
      (widget.actualValues[name] as num?)?.toDouble() ?? fallback;

  String _formatKey(Map<String, dynamic> format) =>
      '${format['w']}x${format['h']}@${format['fps']}';

  List<Map<String, dynamic>> _formatsForLens(String? lensId) {
    final rawFormats =
        widget.formatsByLens[lensId] ?? widget.capabilities['formats'];
    if (rawFormats is! List) return const [];
    const allowedSizes = {'1280x720', '1920x1080', '3840x2160', '4096x2160'};
    const allowedRates = {24, 25, 30, 50, 60};
    return [
      for (final raw in rawFormats)
        if (raw is Map && allowedSizes.contains('${raw['w']}x${raw['h']}'))
          for (final fps in (raw['fps'] as List<dynamic>? ?? const []).where(
            (rate) => allowedRates.contains((rate as num).toInt()),
          ))
            {
              'w': (raw['w'] as num).toInt(),
              'h': (raw['h'] as num).toInt(),
              'fps': (fps as num).toInt(),
            },
    ];
  }

  Future<bool> _confirmReconfiguration() async {
    if (!widget.isOnProgram) return true;
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Camera is on program'),
            content: const Text(
              'Changing the active lens or format can interrupt the program image.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('Change anyway'),
              ),
            ],
          ),
        ) ??
        false;
  }

  @override
  void initState() {
    super.initState();
    final iso = _range('iso', [0, 0]);
    final shutter = _range('shutter_us', [0, 0]);
    final ev = _range('ev', [0, 0]);
    final wb = _range('wb_kelvin', [5600, 5600]);
    final zoom = _zoomRange;
    _iso = _current('iso', (iso[0] + iso[1]) / 2);
    _shutterUs = _current('shutter_us', (shutter[0] + shutter[1]) / 2);
    _ev = _current('ev', 0).clamp(ev[0], ev[1]).toDouble();
    _focusDistance = _current(
      'focus_distance',
      _current('focus_pos', 0) * widget.focusDistanceMax,
    );
    _wbKelvin = _current('wb_kelvin', (wb[0] + wb[1]) / 2);
    _zoom = _current('zoom', zoom[0]).clamp(zoom[0], zoom[1]).toDouble();
    _stabilization = widget.actualValues['stabilization'] == true;
    _exposureMode = widget.actualValues['exposure_mode'] as String? ?? 'auto';
    _focusMode = widget.actualValues['focus_locked'] == true
        ? 'locked'
        : widget.actualValues['focus_mode'] == 'manual'
        ? 'manual'
        : 'auto';
    _whiteBalanceMode = widget.actualValues['wb_locked'] == true
        ? 'locked'
        : widget.actualValues['wb_mode'] as String? ?? 'auto';
    _aeLock = widget.actualValues['exposure_locked'] == true;
    final lensIds = _lenses
        .whereType<Map<String, dynamic>>()
        .map((lens) => lens['id'] as String)
        .toList(growable: false);
    _selectedLensId =
        widget.actualValues['lens_id'] as String? ??
        widget.actualValues['lens'] as String? ??
        (lensIds.isEmpty ? null : lensIds.first);
    final formats = _formatsForLens(_selectedLensId);
    final actualFormats = formats.where(
      (format) =>
          format['w'] == widget.actualValues['format_w'] &&
          format['h'] == widget.actualValues['format_h'] &&
          format['fps'] == widget.actualValues['fps'],
    );
    _selectedFormatKey = formats.isEmpty
        ? null
        : _formatKey(
            actualFormats.isEmpty ? formats.first : actualFormats.first,
          );
  }

  Future<void> _apply(Map<String, dynamic> controls) async {
    setState(() => _busy = true);
    try {
      final applied = await widget.platform.applyControls(controls);
      await widget.onApplied(applied, controls);
      if (!mounted) return;
      setState(() {
        _iso = (applied['iso'] as num?)?.toDouble() ?? _iso;
        _shutterUs = (applied['shutter_us'] as num?)?.toDouble() ?? _shutterUs;
        _ev = (applied['ev'] as num?)?.toDouble() ?? _ev;
        _focusDistance =
            (applied['focus_distance'] as num?)?.toDouble() ?? _focusDistance;
        _wbKelvin = (applied['wb_kelvin'] as num?)?.toDouble() ?? _wbKelvin;
        _zoom = (applied['zoom'] as num?)?.toDouble() ?? _zoom;
        _stabilization = applied['stabilization'] as bool? ?? _stabilization;
        _selectedLensId = applied['lens_id'] as String? ?? _selectedLensId;
        if (applied['format_w'] is num &&
            applied['format_h'] is num &&
            applied['fps'] is num) {
          _selectedFormatKey = _formatKey({
            'w': (applied['format_w'] as num).toInt(),
            'h': (applied['format_h'] as num).toInt(),
            'fps': (applied['fps'] as num).toInt(),
          });
        }
      });
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Control not applied: $error')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _selectLens(String lensId) async {
    if (!await _confirmReconfiguration() || !mounted) return;
    final formats = _formatsForLens(lensId);
    final targetFormat = formats.isEmpty
        ? null
        : formats.firstWhere(
            (format) => _formatKey(format) == _selectedFormatKey,
            orElse: () => formats.first,
          );
    setState(() {
      _selectedLensId = lensId;
      _selectedFormatKey = targetFormat == null
          ? null
          : _formatKey(targetFormat);
    });
    _apply({
      'lens_id': lensId,
      'force': widget.isOnProgram,
      if (targetFormat != null) 'format_w': targetFormat['w'],
      if (targetFormat != null) 'format_h': targetFormat['h'],
      if (targetFormat != null) 'fps': targetFormat['fps'],
    });
  }

  Future<void> _selectFormat(String formatKey) async {
    final options = _formatsForLens(_selectedLensId);
    Map<String, dynamic>? format;
    for (final option in options) {
      if (_formatKey(option) == formatKey) {
        format = option;
        break;
      }
    }
    if (format == null) return;
    if (!await _confirmReconfiguration() || !mounted) return;
    setState(() => _selectedFormatKey = formatKey);
    _apply({
      'lens_id': _selectedLensId,
      'format_w': format['w'],
      'format_h': format['h'],
      'fps': format['fps'],
      'force': widget.isOnProgram,
    });
  }

  Widget _slider({
    required String label,
    required double value,
    required List<double> range,
    required String field,
    required ValueChanged<double> update,
    String? modeField,
    Object? modeValue,
    bool enabled = true,
  }) {
    if (range[1] <= range[0]) {
      return ListTile(
        title: Text(label),
        subtitle: const Text('Not available'),
      );
    }
    final clamped = value.clamp(range[0], range[1]).toDouble();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('$label: ${clamped.toStringAsFixed(1)}'),
        Slider(
          value: clamped,
          min: range[0],
          max: range[1],
          onChanged: _busy || !enabled ? null : update,
          onChangeEnd: (value) => _apply({
            ...?(modeField == null ? null : {modeField: modeValue}),
            field: value,
          }),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final iso = _range('iso', [0, 0]);
    final shutter = _range('shutter_us', [0, 0]);
    final evRaw = widget.capabilities['ev'];
    final ev = evRaw is List && evRaw.length > 1
        ? [(evRaw[0] as num).toDouble(), (evRaw[1] as num).toDouble()]
        : [0.0, 0.0];
    final wb = _range('wb_kelvin', [5600, 5600]);
    final zoom = _zoomRange;
    final manualExposureSupported = iso[1] > iso[0] && shutter[1] > shutter[0];
    final manualFocus = widget.capabilities['manual_focus'] == true;
    final formats =
        widget.capabilities['formats'] as List<dynamic>? ?? const [];
    final lenses = _lenses.whereType<Map<String, dynamic>>().toList();
    final formatOptions = _formatsForLens(_selectedLensId);

    return FractionallySizedBox(
      heightFactor: 0.9,
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          children: [
            Text(
              'Camera controls',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            if (lenses.isNotEmpty)
              DropdownButtonFormField<String>(
                initialValue: _selectedLensId,
                decoration: const InputDecoration(labelText: 'Camera lens'),
                items: [
                  for (final lens in lenses)
                    DropdownMenuItem<String>(
                      value: lens['id'] as String,
                      child: Text('${lens['facing']} • ${lens['id']}'),
                    ),
                ],
                onChanged: _busy
                    ? null
                    : (lensId) {
                        if (lensId != null && lensId != _selectedLensId) {
                          _selectLens(lensId);
                        }
                      },
              ),
            if (formatOptions.isNotEmpty)
              DropdownButtonFormField<String>(
                initialValue: _selectedFormatKey,
                decoration: const InputDecoration(
                  labelText: 'Preview format / fps',
                ),
                items: [
                  for (final format in formatOptions)
                    DropdownMenuItem<String>(
                      value: _formatKey(format),
                      child: Text(
                        '${format['w']}×${format['h']} @ ${format['fps']} fps',
                      ),
                    ),
                ],
                onChanged: _busy
                    ? null
                    : (formatKey) {
                        if (formatKey != null &&
                            formatKey != _selectedFormatKey) {
                          _selectFormat(formatKey);
                        }
                      },
              )
            else
              const ListTile(
                title: Text('Preview formats'),
                subtitle: Text('No fixed frame-rate combinations reported.'),
              ),
            Text('${formats.length} shared preview formats'),
            const Divider(),
            Text('Exposure', style: Theme.of(context).textTheme.titleMedium),
            DropdownButtonFormField<String>(
              initialValue: _exposureMode,
              decoration: const InputDecoration(labelText: 'Exposure mode'),
              items: [
                const DropdownMenuItem(value: 'auto', child: Text('Auto')),
                if (manualExposureSupported)
                  const DropdownMenuItem(
                    value: 'manual',
                    child: Text('Manual'),
                  ),
              ],
              onChanged: _busy
                  ? null
                  : (mode) {
                      if (mode == null) return;
                      setState(() => _exposureMode = mode);
                      _apply({
                        'exposure_mode': mode,
                        if (mode == 'manual') 'iso': _iso,
                        if (mode == 'manual') 'shutter_us': _shutterUs,
                      });
                    },
            ),
            _slider(
              label: 'ISO',
              value: _iso,
              range: iso,
              field: 'iso',
              modeField: 'exposure_mode',
              modeValue: 'manual',
              update: (value) => setState(() => _iso = value),
            ),
            _slider(
              label: 'Shutter (µs)',
              value: _shutterUs,
              range: shutter,
              field: 'shutter_us',
              modeField: 'exposure_mode',
              modeValue: 'manual',
              update: (value) => setState(() => _shutterUs = value),
            ),
            const Text('Flicker-free shutter helper'),
            SegmentedButton<int>(
              segments: const [
                ButtonSegment(value: 50, label: Text('50 Hz')),
                ButtonSegment(value: 60, label: Text('60 Hz')),
              ],
              selected: {_mainsHz},
              onSelectionChanged: _busy
                  ? null
                  : (selection) => setState(() => _mainsHz = selection.first),
            ),
            Wrap(
              spacing: 8,
              children: [
                for (final divisor in [1, 2])
                  OutlinedButton(
                    onPressed: _busy
                        ? null
                        : () {
                            final shutterUs = (1_000_000 / (_mainsHz * divisor))
                                .clamp(shutter[0], shutter[1]);
                            setState(() => _shutterUs = shutterUs);
                            _apply({
                              'exposure_mode': 'manual',
                              'iso': _iso,
                              'shutter_us': shutterUs,
                            });
                          },
                    child: Text('1/${_mainsHz * divisor}'),
                  ),
              ],
            ),
            _slider(
              label: 'Exposure compensation (EV)',
              value: _ev,
              range: ev,
              field: 'ev',
              enabled: _exposureMode == 'auto',
              update: (value) => setState(() => _ev = value),
            ),
            if (widget.aeLockAvailable)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Lock auto exposure'),
                value: _aeLock,
                onChanged: _busy
                    ? null
                    : (value) {
                        setState(() => _aeLock = value);
                        _apply({'ae_lock': value});
                      },
              ),
            const Divider(),
            Text('Focus', style: Theme.of(context).textTheme.titleMedium),
            DropdownButtonFormField<String>(
              initialValue: _focusMode,
              decoration: const InputDecoration(labelText: 'Focus mode'),
              items: [
                const DropdownMenuItem(value: 'auto', child: Text('Auto')),
                const DropdownMenuItem(value: 'locked', child: Text('Locked')),
                if (manualFocus)
                  const DropdownMenuItem(
                    value: 'manual',
                    child: Text('Manual'),
                  ),
              ],
              onChanged: _busy
                  ? null
                  : (mode) {
                      if (mode == null) return;
                      setState(() => _focusMode = mode);
                      _apply({
                        'focus_mode': mode,
                        if (mode == 'manual') 'focus_distance': _focusDistance,
                      });
                    },
            ),
            if (manualFocus)
              _slider(
                label: 'Focus distance',
                value: _focusDistance,
                range: [0, widget.focusDistanceMax],
                field: 'focus_distance',
                modeField: 'focus_mode',
                modeValue: 'manual',
                update: (value) => setState(() => _focusDistance = value),
              ),
            if (widget.tapToFocusAvailable)
              const Text('Tap the preview to focus on that area.'),
            const Divider(),
            Text(
              'White balance',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            DropdownButtonFormField<String>(
              initialValue: _whiteBalanceMode,
              decoration: const InputDecoration(
                labelText: 'White-balance mode',
              ),
              items: [
                const DropdownMenuItem(value: 'auto', child: Text('Auto')),
                if (widget.awbLockAvailable)
                  const DropdownMenuItem(
                    value: 'locked',
                    child: Text('Locked'),
                  ),
                if (wb[1] > wb[0])
                  const DropdownMenuItem(
                    value: 'manual',
                    child: Text('Manual Kelvin'),
                  ),
              ],
              onChanged: _busy
                  ? null
                  : (mode) {
                      if (mode == null) return;
                      setState(() => _whiteBalanceMode = mode);
                      _apply({
                        'white_balance_mode': mode,
                        if (mode == 'manual') 'wb_kelvin': _wbKelvin,
                      });
                    },
            ),
            if (wb[1] > wb[0])
              _slider(
                label: 'Color temperature (K)',
                value: _wbKelvin,
                range: wb,
                field: 'wb_kelvin',
                modeField: 'white_balance_mode',
                modeValue: 'manual',
                update: (value) => setState(() => _wbKelvin = value),
              ),
            const Divider(),
            Text(
              'Lens / output',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            _slider(
              label: 'Zoom',
              value: _zoom,
              range: zoom,
              field: 'zoom',
              update: (value) => setState(() => _zoom = value),
            ),
            if (widget.stabilizationAvailable)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Stabilization'),
                value: _stabilization,
                onChanged: _busy
                    ? null
                    : (value) {
                        setState(() => _stabilization = value);
                        _apply({'stabilization': value});
                      },
              ),
            if (widget.actualValues.isNotEmpty)
              SelectableText('Applied: ${jsonEncode(widget.actualValues)}'),
          ],
        ),
      ),
    );
  }
}

class _MonitorOverlay extends StatelessWidget {
  const _MonitorOverlay({required this.runtime});

  final CameraRuntimeState runtime;

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[];
    if (runtime.zebraEnabled) {
      children.add(
        Positioned.fill(
          child: IgnorePointer(child: CustomPaint(painter: _ZebraPainter())),
        ),
      );
    }
    if (runtime.gridEnabled) {
      children.add(
        Positioned.fill(
          child: IgnorePointer(child: CustomPaint(painter: _GridPainter())),
        ),
      );
    }
    if (runtime.peakingEnabled) {
      children.add(
        Positioned.fill(
          child: IgnorePointer(
            child: Center(
              child: Container(
                width: 140,
                height: 140,
                decoration: BoxDecoration(
                  border: Border.all(color: Colors.white70, width: 2),
                  shape: BoxShape.circle,
                ),
                child: Stack(
                  children: [
                    const Positioned.fill(
                      child: Center(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            border: Border(
                              top: BorderSide(color: Colors.white70, width: 2),
                              bottom: BorderSide(
                                color: Colors.white70,
                                width: 2,
                              ),
                            ),
                          ),
                          child: SizedBox(height: 0),
                        ),
                      ),
                    ),
                    const Positioned.fill(
                      child: Center(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            border: Border(
                              left: BorderSide(color: Colors.white70, width: 2),
                              right: BorderSide(
                                color: Colors.white70,
                                width: 2,
                              ),
                            ),
                          ),
                          child: SizedBox(width: 0),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }
    if (runtime.histogramEnabled) {
      children.add(
        Positioned(
          right: 12,
          bottom: 12,
          child: IgnorePointer(
            child: SizedBox(
              width: 160,
              height: 80,
              child: CustomPaint(painter: _HistogramPainter()),
            ),
          ),
        ),
      );
    }

    return IgnorePointer(child: Stack(children: children));
  }
}

class _ZebraPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final stripePaint = Paint()..color = Colors.yellow.withValues(alpha: 0.22);
    final highlightPaint = Paint()
      ..color = Colors.orange.withValues(alpha: 0.42);
    const stripeHeight = 14.0;
    for (var y = 0.0; y < size.height + stripeHeight; y += stripeHeight * 2) {
      canvas.drawRect(
        Rect.fromLTWH(0, y, size.width, stripeHeight),
        (y / stripeHeight).toInt().isEven ? stripePaint : highlightPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _GridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white.withValues(alpha: 0.2)
      ..strokeWidth = 1;
    for (var x = 0.0; x <= size.width; x += size.width / 8) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (var y = 0.0; y <= size.height; y += size.height / 6) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _HistogramPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final bg = Paint()..color = Colors.black.withValues(alpha: 0.32);
    final border = Paint()
      ..color = Colors.white.withValues(alpha: 0.5)
      ..style = PaintingStyle.stroke;
    final bars = List<Paint>.generate(
      24,
      (index) => Paint()
        ..color = HSLColor.fromAHSL(
          1.0,
          40 + index * 1.5,
          0.7,
          0.5 - (index / 48),
        ).toColor()
        ..style = PaintingStyle.fill,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(0, 0, size.width, size.height),
        const Radius.circular(8),
      ),
      bg,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(0, 0, size.width, size.height),
        const Radius.circular(8),
      ),
      border,
    );
    const gap = 3.0;
    final barWidth = (size.width - (gap * 23)) / 24;
    for (var i = 0; i < 24; i++) {
      final height = ((i % 7) + 1) * 8.0 + (i * 2.5);
      final rect = Rect.fromLTWH(
        i * (barWidth + gap),
        size.height - height,
        barWidth,
        height,
      );
      canvas.drawRect(rect, bars[i]);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _PreviewPlaceholder extends StatelessWidget {
  const _PreviewPlaceholder({required this.coreStatus});

  final String coreStatus;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xFF080A0D),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF303740)),
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.videocam_off_outlined,
              size: 48,
              color: Color(0xFF71808E),
            ),
            const SizedBox(height: 12),
            const Text(
              'CAMERA PREVIEW',
              style: TextStyle(
                color: Color(0xFF9AA7B5),
                fontSize: 13,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.4,
              ),
            ),
            const SizedBox(height: 6),
            const Text('Native capture is not connected yet'),
            const SizedBox(height: 12),
            Text(
              coreStatus,
              style: TextStyle(color: Theme.of(context).colorScheme.primary),
            ),
          ],
        ),
      ),
    );
  }
}

String _capabilitySummary(String capabilitiesJson) {
  final capabilities = jsonDecode(capabilitiesJson) as Map<String, dynamic>;
  final lenses = (capabilities['lenses'] as List<dynamic>).length;
  final formats = (capabilities['formats'] as List<dynamic>).length;
  return '$lenses lenses • $formats formats';
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.7,
        ),
      ),
    );
  }
}
