import 'dart:async';
import 'dart:convert';
import 'dart:io' as io;
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zynko_core/zynko_core.dart';
import 'package:zynko_shared/zynko_shared.dart';

import 'hub_controller.dart';
import 'hub_settings_view.dart';
import 'hub_camera_settings_dialog.dart';
import 'hub_dashboard_shell.dart';
import 'hub_hotkey_editor_dialog.dart';
import 'profile_library_view.dart';
import 'ndi_receive_view.dart';
import 'switcher_hotkeys.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final diagnostics = DiagnosticsService();
  await diagnostics.initializePersistentLogs();
  final logger = ZynkoLogger(diagnostics: diagnostics, name: 'control_hub');
  var coreStatus = 'Core unavailable';
  try {
    await initializeRustLib();
    coreStatus = greet(name: 'Hub');
  } catch (error, stackTrace) {
    logger.log(
      Level.SEVERE,
      'core.initialize_failed',
      error: error,
      stackTrace: stackTrace,
    );
  }
  runApp(ControlHubApp(coreStatus: coreStatus, diagnostics: diagnostics));
}

class ControlHubApp extends StatelessWidget {
  const ControlHubApp({
    super.key,
    required this.coreStatus,
    required this.diagnostics,
  });

  final String coreStatus;
  final DiagnosticsService diagnostics;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Broadcast Control Hub',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF0C0F12),
        cardColor: const Color(0xFF171B1F),
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF52D6A2),
          brightness: Brightness.dark,
          surface: const Color(0xFF14181C),
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF101418),
          foregroundColor: Color(0xFFF1F4F6),
          elevation: 0,
        ),
        useMaterial3: true,
      ),
      home: HubDashboard(coreStatus: coreStatus, diagnostics: diagnostics),
    );
  }
}

class HubDashboard extends StatefulWidget {
  const HubDashboard({
    super.key,
    required this.coreStatus,
    this.controller,
    this.diagnostics,
  });

  final String coreStatus;
  final HubController? controller;
  final DiagnosticsService? diagnostics;

  @override
  State<HubDashboard> createState() => _HubDashboardState();
}

class _HubDashboardState extends State<HubDashboard> {
  late final HubController _controller;
  late final DiagnosticsService _diagnostics;
  late final ZynkoLogger _logger = ZynkoLogger(
    diagnostics: _diagnostics,
    name: 'control_hub',
  );
  late final bool _ownsController;
  StreamSubscription<List<HubCamera>>? _sub;
  StreamSubscription<List<HubProfile>>? _profileSub;
  List<HubCamera> _cameras = [];
  List<HubProfile> _profiles = const [];
  int _tab = 0;
  int _hubProto = 1;
  String? _selectedCameraId;
  Map<String, String> _hotkeys = defaultSwitcherHotkeys();

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _diagnostics = widget.diagnostics ?? DiagnosticsService();
    _controller = widget.controller ?? HubController(diagnostics: _diagnostics);
    _hubProto = _controller.protocolVersion;
    _cameras = _controller.cameraList;
    _profiles = _controller.profileList;
    if (_cameras.isNotEmpty) {
      _selectedCameraId = _cameras.first.cameraId;
    }
    _sub = _controller.cameras.listen((cameras) {
      if (!mounted) return;
      final nextSelection = _selectedCameraId;
      if (nextSelection != null &&
          !cameras.any((cam) => cam.cameraId == nextSelection)) {
        _selectedCameraId = null;
      }
      if (_selectedCameraId == null && cameras.isNotEmpty) {
        _selectedCameraId = cameras.first.cameraId;
      }
      setState(() => _cameras = cameras);
    });
    _profileSub = _controller.profiles.listen((profiles) {
      if (!mounted) return;
      setState(() => _profiles = profiles);
    });
    unawaited(_loadProfiles());
    unawaited(_loadSwitcherState());
    if (_ownsController) {
      unawaited(_controller.startRemoteControllerEndpoint().then<void>((_) {}));
    }
    unawaited(_loadHotkeys());
  }

  Future<void> _loadProfiles() async {
    final result = await _controller.loadProfiles();
    if (!mounted) return;
    result.fold<void>(
      success: (_) {},
      failure: (failure) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(failure.message)));
      },
    );
  }

  Future<void> _loadSwitcherState() async {
    final result = await _controller.loadSwitcherState();
    if (!mounted) return;
    result.fold<void>(
      success: (_) {},
      failure: (failure) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(failure.message)));
      },
    );
  }

  @override
  void dispose() {
    _sub?.cancel();
    _profileSub?.cancel();
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  void _cutToProgramHotkey() {
    final target = _controller.previewCameraId ?? _controller.programCameraId;
    if (target == null) return;
    _controller.cutToProgram(previewCamera: target);
  }

  void _mixToProgramHotkey() {
    final target = _controller.previewCameraId ?? _controller.programCameraId;
    if (target == null) return;
    _controller.mixToProgram(
      previewCamera: target,
      durationMs: _controller.transitionDurationMs,
    );
  }

  void _toggleFadeToBlackHotkey() {
    _controller.setFadeToBlack(active: !_controller.fadeToBlackActive);
  }

  Future<void> _loadHotkeys() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('hub_switcher_hotkeys');
    if (raw == null) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final candidate = defaultSwitcherHotkeys();
      for (final entry in decoded.entries) {
        if (candidate.containsKey(entry.key) && entry.value is String) {
          candidate[entry.key.toString()] = normalizeHotkey(
            entry.value as String,
          );
        }
      }
      if (switcherHotkeysHaveCollisions(candidate)) return;
      if (mounted) setState(() => _hotkeys = candidate);
    } catch (error, stackTrace) {
      _logger.log(
        Level.WARNING,
        'hub.hotkeys_restore_failed',
        error: error,
        stackTrace: stackTrace,
      );
      // Invalid persisted mappings fall back to the safe defaults.
    }
  }

  Future<void> _exportSupportBundle() async {
    final bundle = _diagnostics.exportSupportBundle(
      product: 'Zynko Hub',
      appVersion: '1.0.0+1',
      platform: io.Platform.operatingSystem,
      protocolVersion: _controller.protocolVersion,
      deviceInfo: {'platform': io.Platform.operatingSystem},
      configuration: {
        'cameraCount': _cameras.length,
        'onlineCameraCount': _cameras
            .where((camera) => camera.linkHandle != null)
            .length,
        'ndiInputCount': _controller.rememberedNdiSourceNames.length,
        'readOnlyMode': _controller.controllerReadOnlyMode,
        'switchLockout': _controller.controllerSwitchLockout,
        'links': _controller.supportLinkStatuses,
      },
    );
    try {
      final saved = await FilePicker.saveFile(
        fileName: 'zynko-hub-support-bundle.json',
        bytes: Uint8List.fromList(utf8.encode(bundle)),
        mimeType: 'application/json',
        dialogTitle: 'Export support bundle',
      );
      if (saved != null && mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Support bundle saved.')));
      }
    } catch (error, stackTrace) {
      _logger.log(
        Level.WARNING,
        'support_bundle.export_failed',
        error: error,
        stackTrace: stackTrace,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not export support bundle.')),
        );
      }
    }
  }

  Future<void> _configureHotkeys() async {
    final selected = await showHubHotkeyEditor(
      context,
      currentHotkeys: _hotkeys,
    );
    if (selected == null || !mounted) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('hub_switcher_hotkeys', jsonEncode(selected));
    if (mounted) setState(() => _hotkeys = selected);
  }

  Map<ShortcutActivator, VoidCallback> _buildHotkeyBindings() {
    final bindings = <ShortcutActivator, VoidCallback>{};
    for (final entry in _hotkeys.entries) {
      final activator = shortcutForHotkey(entry.value);
      if (activator != null) {
        bindings[activator] = () => _runHotkey(entry.key);
      }
    }
    return bindings;
  }

  void _runHotkey(String action) {
    if (FocusManager.instance.primaryFocus?.context?.widget is EditableText) {
      return;
    }
    _controller.runWithSwitcherActionSource('keyboard', () {
      if (action.startsWith('program:') || action.startsWith('preview:')) {
        final parts = action.split(':');
        final input = int.tryParse(parts.last);
        if (input != null) {
          _controller.selectCameraByHotkey(
            input,
            preview: parts.first == 'preview',
          );
        }
        return;
      }
      switch (action) {
        case 'cut':
          _cutToProgramHotkey();
        case 'mix':
          _mixToProgramHotkey();
        case 'fade':
          _toggleFadeToBlackHotkey();
      }
    });
  }

  String _hotkeySummary() {
    String value(String action) {
      final hotkey = _hotkeys[action] ?? '';
      if (hotkey.isEmpty) return 'off';
      return hotkey
          .split('+')
          .map(
            (part) => switch (part) {
              'shift' => 'Shift',
              'ctrl' => 'Ctrl',
              'alt' => 'Alt',
              'meta' => 'Meta',
              'space' => 'Space',
              'enter' => 'Enter',
              _ => part.toUpperCase(),
            },
          )
          .join('+');
    }

    final programKeys = [
      for (var input = 1; input <= 9; input++) value('program:$input'),
    ].join('/');
    final previewKeys = [
      for (var input = 1; input <= 9; input++) value('preview:$input'),
    ].join('/');
    return 'Hotkeys — Program $programKeys • Preview $previewKeys • ${value('cut')} CUT • ${value('mix')} MIX • ${value('fade')} FTB';
  }

  Future<void> _showCameraSettings(HubCamera camera) async {
    final stateResult = await _controller.requestState(camera.cameraId);
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (_) => HubCameraSettingsDialog(
        controller: _controller,
        camera: camera,
        profiles: _profiles,
        hubProto: _hubProto,
      ),
    );
    if (!mounted) return;
    final failureMessage = stateResult.fold<String?>(
      success: (_) => null,
      failure: (failure) => failure.message,
    );
    if (failureMessage != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(failureMessage)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final hotkeyBindings = _buildHotkeyBindings();
    return HubDashboardShell(
      hotkeyBindings: hotkeyBindings,
      isScanning: _controller.isScanning,
      hasDiscoveryIssue: _controller.lastDiscoveryError != null,
      selectedTab: _tab,
      onTabSelected: (index) => setState(() => _tab = index),
      switcher: NdiReceiveView(
        controller: _controller,
        onOpenCameraSettings: _showCameraSettings,
      ),
      profiles: ProfileLibraryView(
        controller: _controller,
        cameras: _cameras,
        profiles: _profiles,
        selectedCameraId: _selectedCameraId,
        onSelectCamera: (cameraId) =>
            setState(() => _selectedCameraId = cameraId),
      ),
      settings: HubSettingsView(
        controller: _controller,
        coreStatus: widget.coreStatus,
        protocolVersion: _hubProto,
        hotkeySummary: _hotkeySummary(),
        onConfigureHotkeys: _configureHotkeys,
        onExportSupportBundle: _exportSupportBundle,
      ),
    );
  }
}
