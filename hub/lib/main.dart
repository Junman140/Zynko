import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zynko_core/zynko_core.dart';

import 'hub_controller.dart';
import 'local_lut_asset_store.dart';
import 'ndi_receive_view.dart';
import 'switcher_hotkeys.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await RustLib.init();
  runApp(ControlHubApp(coreStatus: greet(name: 'Hub')));
}

class ControlHubApp extends StatelessWidget {
  const ControlHubApp({super.key, required this.coreStatus});

  final String coreStatus;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Broadcast Control Hub',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF52D6A2),
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: HubDashboard(coreStatus: coreStatus),
    );
  }
}

class HubDashboard extends StatefulWidget {
  const HubDashboard({super.key, required this.coreStatus, this.controller});

  final String coreStatus;
  final HubController? controller;

  @override
  State<HubDashboard> createState() => _HubDashboardState();
}

class _HubDashboardState extends State<HubDashboard> {
  late final HubController _controller;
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
    _controller = widget.controller ?? HubController();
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
    unawaited(_controller.loadProfiles());
    unawaited(_controller.loadSwitcherState());
    if (_ownsController) {
      unawaited(_controller.startRemoteControllerEndpoint());
    }
    unawaited(_loadHotkeys());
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
    } catch (_) {
      // Invalid persisted mappings fall back to the safe defaults.
    }
  }

  Future<void> _configureHotkeys() async {
    final candidate = Map<String, String>.from(_hotkeys);
    String? validationError;
    final selected = await showDialog<Map<String, String>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Switcher hotkeys'),
          content: SizedBox(
            width: 480,
            height: 520,
            child: Column(
              children: [
                const Text(
                  'Use keys such as 1, Shift+1, Ctrl+K, Space, Enter, or B. Clear a field to disable it.',
                ),
                if (validationError != null)
                  Text(
                    validationError!,
                    style: const TextStyle(color: Colors.orangeAccent),
                  ),
                Expanded(
                  child: ListView(
                    children: [
                      for (final entry in switcherHotkeyActions.entries)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: TextFormField(
                            key: ValueKey('hotkey-${entry.key}'),
                            initialValue: candidate[entry.key] ?? '',
                            onChanged: (value) => candidate[entry.key] = value,
                            decoration: InputDecoration(
                              labelText: entry.value,
                              hintText: 'Unassigned',
                              isDense: true,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                try {
                  final normalized = <String, String>{
                    for (final entry in candidate.entries)
                      entry.key: normalizeHotkey(entry.value),
                  };
                  if (switcherHotkeysHaveCollisions(normalized)) {
                    setDialogState(
                      () => validationError =
                          'Each action needs a unique hotkey.',
                    );
                    return;
                  }
                  Navigator.of(dialogContext).pop(normalized);
                } on FormatException catch (error) {
                  setDialogState(() => validationError = error.message);
                }
              },
              child: const Text('Save hotkeys'),
            ),
          ],
        ),
      ),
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

  @override
  Widget build(BuildContext context) {
    final switcherState = _controller.snapshotSwitcherState();
    final controllerEndpoint = _controller.controllerServerInfo;
    final lastActionAt = _controller.lastActionAt?.toLocal();
    final lastActionLabel = switch (_controller.lastActionSource) {
      'keyboard' => 'Hub keyboard',
      'hub' => 'Hub',
      final actor => 'Controller $actor',
    };
    final lastActionTime = lastActionAt == null
        ? ''
        : ' • ${lastActionAt.hour.toString().padLeft(2, '0')}:${lastActionAt.minute.toString().padLeft(2, '0')}:${lastActionAt.second.toString().padLeft(2, '0')}';
    final recentSwitcherActions = _controller.switcherAuditLog.reversed
        .take(3)
        .toList(growable: false);
    final hotkeyBindings = _buildHotkeyBindings();

    return Focus(
      autofocus: true,
      child: CallbackShortcuts(
        bindings: hotkeyBindings,
        child: Scaffold(
          appBar: AppBar(
            title: const Text('Broadcast Control Hub'),
            actions: [
              if (_controller.previewCameraId != null ||
                  _controller.programCameraId != null)
                IconButton(
                  tooltip: 'Reset bus',
                  onPressed: _controller.clearBusSelection,
                  icon: const Icon(Icons.clear_all),
                ),
              IconButton(
                tooltip: 'Configure hotkeys',
                onPressed: _configureHotkeys,
                icon: const Icon(Icons.keyboard),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Center(
                  child: _ConnectionStatus(
                    scanning: _controller.isScanning,
                    error: _controller.lastDiscoveryError,
                  ),
                ),
              ),
            ],
          ),
          body: Column(
            children: [
              if (_tab != 3)
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            'Protocol v$_hubProto • ${widget.coreStatus}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      if (_controller.programCameraId != null ||
                          _controller.previewCameraId != null ||
                          _controller.lastActionAt != null)
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            if (_controller.previewCameraId != null)
                              Chip(
                                label: Text(
                                  'Preview: ${_controller.previewCameraId!}',
                                ),
                              ),
                            if (_controller.programCameraId != null)
                              Chip(
                                label: Text(
                                  'Program: ${_controller.programCameraId!}',
                                ),
                              ),
                            Chip(
                              label: Text('Mode: ${switcherState.modeLabel}'),
                            ),
                            Chip(
                              label: Text(
                                'Transition: ${switcherState.transitionLabel}',
                              ),
                            ),
                            Chip(
                              label: Text(
                                'Last action: $lastActionLabel$lastActionTime',
                              ),
                            ),
                            Chip(
                              label: Text(
                                'Controller: ${_controller.switcherControllerId ?? 'hub'}',
                              ),
                            ),
                            Chip(
                              label: Text(
                                'Output: ${switcherState.programOutputName} (${switcherState.programOutputFormat}, ${switcherState.programOutputPath})',
                              ),
                            ),
                          ],
                        ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilterChip(
                            label: const Text('Live control'),
                            selected: !_controller.controllerReadOnlyMode,
                            onSelected: (_) => _controller.setControllerRights(
                              readOnlyMode: false,
                            ),
                          ),
                          FilterChip(
                            label: const Text('Read-only'),
                            selected: _controller.controllerReadOnlyMode,
                            onSelected: (_) => _controller.setControllerRights(
                              readOnlyMode: true,
                            ),
                          ),
                          FilterChip(
                            label: const Text('Switch lockout'),
                            selected: _controller.controllerSwitchLockout,
                            onSelected: (_) => _controller.setControllerRights(
                              switchLockout:
                                  !_controller.controllerSwitchLockout,
                            ),
                          ),
                        ],
                      ),
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            Chip(
                              label: Text(
                                'Switching rights: '
                                '${_controller.switcherControllerId ?? 'Hub'}',
                              ),
                            ),
                            if (_controller.pendingSwitcherControllerId != null)
                              Text(
                                '${_controller.pendingSwitcherControllerId} requests control',
                              ),
                            if (_controller.pendingSwitcherControllerId != null)
                              FilledButton.tonal(
                                onPressed: _controller
                                    .approvePendingControllerSwitchingRights,
                                child: const Text('Approve controller'),
                              ),
                            if (_controller.pendingSwitcherControllerId != null)
                              TextButton(
                                onPressed: _controller
                                    .denyPendingControllerSwitchingRights,
                                child: const Text('Deny'),
                              ),
                            if (_controller.switcherControllerId != null)
                              TextButton(
                                onPressed: _controller
                                    .releaseControllerSwitchingRights,
                                child: const Text('Release control'),
                              ),
                          ],
                        ),
                      ),
                      if (recentSwitcherActions.isNotEmpty)
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            const Text('Recent actions:'),
                            for (final event in recentSwitcherActions)
                              Chip(
                                visualDensity: VisualDensity.compact,
                                label: Text(
                                  '${event.actor}: ${event.action}'
                                  '${event.inputId == null ? '' : ' ${event.inputId}'}',
                                ),
                              ),
                          ],
                        ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (controllerEndpoint != null) ...[
                            Chip(
                              avatar: const Icon(Icons.security, size: 16),
                              label: Text(
                                'Controller PIN: ${controllerEndpoint.pin}',
                              ),
                            ),
                            Chip(
                              label: Text(
                                'Controller endpoint on ${controllerEndpoint.host}:'
                                '${controllerEndpoint.port}',
                              ),
                            ),
                            SelectableText(controllerEndpoint.qrUri),
                            SelectableText(
                              'Pair: wss://${controllerEndpoint.host}:'
                              '${controllerEndpoint.port}/v1/pair',
                            ),
                            TextButton(
                              onPressed:
                                  _controller.stopRemoteControllerEndpoint,
                              child: const Text('Stop controller endpoint'),
                            ),
                          ] else ...[
                            if (_controller.controllerServerError != null)
                              Text(
                                'Controller endpoint: '
                                '${_controller.controllerServerError}',
                              ),
                            TextButton.icon(
                              onPressed:
                                  _controller.startRemoteControllerEndpoint,
                              icon: const Icon(Icons.phonelink_setup),
                              label: const Text('Start controller endpoint'),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        _hotkeySummary(),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: IndexedStack(
                    index: _tab,
                    children: [
                      _CamerasView(
                        controller: _controller,
                        cameras: _cameras,
                        profiles: _profiles,
                        hubProto: _hubProto,
                        onSelectCamera: (cameraId) =>
                            setState(() => _selectedCameraId = cameraId),
                        selectedCameraId: _selectedCameraId,
                      ),
                      _DiscoveryView(
                        controller: _controller,
                        cameras: _cameras,
                        onCameraListChanged: () =>
                            setState(() => _cameras = _controller.cameraList),
                      ),
                      _ProfilesView(
                        controller: _controller,
                        cameras: _cameras,
                        profiles: _profiles,
                        selectedCameraId: _selectedCameraId,
                        onSelectCamera: (cameraId) =>
                            setState(() => _selectedCameraId = cameraId),
                      ),
                      NdiReceiveView(controller: _controller),
                    ],
                  ),
                ),
              ),
            ],
          ),
          bottomNavigationBar: NavigationBar(
            selectedIndex: _tab,
            onDestinationSelected: (i) => setState(() => _tab = i),
            destinations: const [
              NavigationDestination(
                icon: Icon(Icons.videocam),
                label: 'Cameras',
              ),
              NavigationDestination(
                icon: Icon(Icons.radar),
                label: 'Discovery',
              ),
              NavigationDestination(icon: Icon(Icons.style), label: 'Profiles'),
              NavigationDestination(
                icon: Icon(Icons.live_tv),
                label: 'Switcher',
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CamerasView extends StatelessWidget {
  const _CamerasView({
    required this.controller,
    required this.cameras,
    required this.profiles,
    required this.hubProto,
    required this.onSelectCamera,
    required this.selectedCameraId,
  });

  final HubController controller;
  final List<HubCamera> cameras;
  final List<HubProfile> profiles;
  final int hubProto;
  final ValueChanged<String> onSelectCamera;
  final String? selectedCameraId;

  @override
  Widget build(BuildContext context) {
    if (cameras.isEmpty) {
      return const Center(
        child: Text('No cameras yet. Use Discovery to find or add a camera.'),
      );
    }

    final selected = selectedCameraId == null
        ? null
        : cameras.firstWhere(
            (cam) => cam.cameraId == selectedCameraId,
            orElse: () => cameras.first,
          );

    return SingleChildScrollView(
      child: Column(
        children: [
          if (selected != null) ...[
            _SelectedCameraPanel(
              controller: controller,
              camera: selected,
              profiles: profiles,
              hubProto: hubProto,
            ),
            const SizedBox(height: 16),
          ],
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              border: Border.all(color: Colors.white12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Text('Switcher'),
                    const Spacer(),
                    ChoiceChip(
                      label: const Text('Direct'),
                      selected: controller.switcherMode == 'direct',
                      onSelected: controller.switcherActionsBlocked
                          ? null
                          : (_) => controller.setSwitcherMode('direct'),
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: const Text('Preview'),
                      selected: controller.switcherMode == 'preview',
                      onSelected: controller.switcherActionsBlocked
                          ? null
                          : (_) => controller.setSwitcherMode('preview'),
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: const Text('Mix'),
                      selected: controller.switcherMode == 'mix',
                      onSelected: controller.switcherActionsBlocked
                          ? null
                          : (_) => controller.setSwitcherMode('mix'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.white.withAlpha(8),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.white12),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          controller.snapshotSwitcherState().summary,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Chip(
                        label: Text(
                          controller.snapshotSwitcherState().modeLabel,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Text('Transition: '),
                    Text(
                      controller.switcherTransition == 'mix'
                          ? 'Mix ${controller.transitionDurationMs.round()} ms'
                          : 'None',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
                if (controller.switcherTransition == 'mix' &&
                    controller.transitionToCameraId != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: TweenAnimationBuilder<double>(
                      key: ValueKey(
                        '${controller.transitionFromCameraId}>'
                        '${controller.transitionToCameraId}:'
                        '${controller.transitionDurationMs}',
                      ),
                      tween: Tween(begin: 0, end: 1),
                      duration: Duration(
                        milliseconds: controller.transitionDurationMs.round(),
                      ),
                      builder: (context, progress, _) => Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            'Mix ${controller.transitionFromCameraId ?? 'Black'} '
                            '→ ${controller.transitionToCameraId}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          const SizedBox(height: 4),
                          LinearProgressIndicator(value: progress),
                        ],
                      ),
                    ),
                  ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final cam in cameras)
                      ChoiceChip(
                        label: Text(
                          cam.cameraId,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        selected:
                            controller.isPreviewCamera(cam.cameraId) ||
                            controller.isProgramCamera(cam.cameraId),
                        onSelected:
                            cam.linkHandle == null ||
                                controller.switcherActionsBlocked
                            ? null
                            : (_) => controller.setPreviewOnly(cam.cameraId),
                        avatar: cam.tally == 'program'
                            ? const Icon(Icons.live_tv, size: 16)
                            : cam.tally == 'preview'
                            ? const Icon(Icons.visibility, size: 16)
                            : null,
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                const Text(
                  'Multiview',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    crossAxisSpacing: 8,
                    mainAxisSpacing: 8,
                    childAspectRatio: 1.8,
                  ),
                  itemCount: cameras.length,
                  itemBuilder: (context, index) {
                    final cam = cameras[index];
                    final onAir =
                        controller.isProgramCamera(cam.cameraId) ||
                        controller.isPreviewCamera(cam.cameraId);
                    final isOnline =
                        cam.linkHandle != null && cam.outputStatus != 'offline';
                    final status = cam.linkHandle == null
                        ? 'No signal'
                        : cam.warning != null || cam.outputStatus == 'offline'
                        ? 'Warning'
                        : 'Live';
                    final statusColor = cam.linkHandle == null
                        ? Colors.red.shade400
                        : cam.warning != null || cam.outputStatus == 'offline'
                        ? Colors.orange.shade400
                        : Colors.green.shade400;

                    return InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: controller.switcherActionsBlocked
                          ? null
                          : () => controller.selectSwitcherInput(cam.cameraId),
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: onAir ? Colors.cyanAccent : Colors.white12,
                            width: onAir ? 2 : 1,
                          ),
                          color: isOnline
                              ? Colors.white.withAlpha(8)
                              : Colors.red.withAlpha(25),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    cam.cameraId,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                if (controller.isProgramCamera(cam.cameraId))
                                  const Icon(Icons.live_tv, size: 16),
                                if (controller.isPreviewCamera(cam.cameraId) &&
                                    !controller.isProgramCamera(cam.cameraId))
                                  const Icon(Icons.visibility, size: 16),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              cam.cameraId,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            const Spacer(),
                            Row(
                              children: [
                                Container(
                                  width: 8,
                                  height: 8,
                                  decoration: BoxDecoration(
                                    color: statusColor,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  status,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  child: TextButton(
                                    onPressed:
                                        cam.linkHandle == null ||
                                            controller.switcherActionsBlocked
                                        ? null
                                        : () => controller.setPreviewCamera(
                                            cam.cameraId,
                                          ),
                                    child: const Text('Preview'),
                                  ),
                                ),
                                Expanded(
                                  child: TextButton(
                                    onPressed:
                                        cam.linkHandle == null ||
                                            controller.switcherActionsBlocked
                                        ? null
                                        : () => controller.setProgramCamera(
                                            cam.cameraId,
                                          ),
                                    child: const Text('Program'),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ChoiceChip(
                      label: const Text('500ms'),
                      selected: controller.transitionDurationMs == 500,
                      onSelected: controller.switcherActionsBlocked
                          ? null
                          : (_) => controller.setTransitionDuration(500),
                    ),
                    ChoiceChip(
                      label: const Text('1000ms'),
                      selected: controller.transitionDurationMs == 1000,
                      onSelected: controller.switcherActionsBlocked
                          ? null
                          : (_) => controller.setTransitionDuration(1000),
                    ),
                    ChoiceChip(
                      label: const Text('2000ms'),
                      selected: controller.transitionDurationMs == 2000,
                      onSelected: controller.switcherActionsBlocked
                          ? null
                          : (_) => controller.setTransitionDuration(2000),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: controller.switcherActionsBlocked
                          ? null
                          : () => controller.mixToProgram(
                              previewCamera:
                                  controller.previewCameraId ??
                                  (cameras.isNotEmpty
                                      ? cameras.first.cameraId
                                      : null),
                            ),
                      child: const Text('Mix to program'),
                    ),
                    if (controller.previewCameraId != null ||
                        controller.programCameraId != null)
                      OutlinedButton(
                        onPressed: controller.switcherActionsBlocked
                            ? null
                            : controller.clearBusSelection,
                        child: const Text('Reset bus'),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Text('Transition duration'),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Slider(
                        value: controller.transitionDurationMs,
                        min: 200,
                        max: 2000,
                        divisions: 18,
                        label: '${controller.transitionDurationMs.round()} ms',
                        onChanged: controller.switcherActionsBlocked
                            ? null
                            : controller.setTransitionDuration,
                      ),
                    ),
                    Text('${controller.transitionDurationMs.round()} ms'),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          ListView.separated(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: cameras.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              final cam = cameras[index];
              final compatible = cam.isProtocolCompatible(hubProto);
              return Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      GestureDetector(
                        onTap: () => onSelectCamera(cam.cameraId),
                        child: Row(
                          children: [
                            Icon(
                              cam.linkHandle != null
                                  ? Icons.link
                                  : Icons.link_off,
                              color: cam.linkHandle != null
                                  ? Colors.greenAccent
                                  : Colors.orange,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    cam.name,
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium,
                                  ),
                                  Text(
                                    '${cam.model} • ${cam.platform} • ${cam.endpoint} • ${cam.source}',
                                  ),
                                ],
                              ),
                            ),
                            if (selectedCameraId == cam.cameraId)
                              const Icon(
                                Icons.check_circle,
                                color: Colors.greenAccent,
                              ),
                          ],
                        ),
                      ),
                      if (!compatible) ...[
                        const SizedBox(height: 8),
                        Text(
                          'Protocol mismatch (hub v$hubProto / camera v${cam.proto}). Update the camera or hub to pair.',
                          style: const TextStyle(color: Colors.orange),
                        ),
                      ],
                      if (cam.warning != null ||
                          cam.thermal != null ||
                          cam.batteryPercent != null ||
                          cam.outputStatus != null ||
                          cam.tally != 'off' ||
                          cam.identify ||
                          controller.isPreviewCamera(cam.cameraId) ||
                          controller.isProgramCamera(cam.cameraId)) ...[
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            if (controller.isPreviewCamera(cam.cameraId))
                              const Chip(label: Text('Preview')),
                            if (controller.isProgramCamera(cam.cameraId))
                              const Chip(label: Text('Program')),
                            if (cam.linkHandle == null)
                              const Chip(label: Text('Offline')),
                            if (cam.batteryPercent != null)
                              Chip(
                                label: Text('Battery ${cam.batteryPercent}%'),
                              ),
                            if (cam.thermal != null)
                              Chip(label: Text('Thermal ${cam.thermal}')),
                            if (cam.networkQuality != null)
                              Chip(
                                label: Text('Network ${cam.networkQuality}'),
                              ),
                            if (cam.outputStatus != null)
                              Chip(label: Text('Output ${cam.outputStatus}')),
                            if (cam.tally != 'off')
                              Chip(label: Text('Tally ${cam.tally}')),
                            if (cam.identify)
                              const Chip(label: Text('Identify')),
                            if (cam.warning != null)
                              Chip(
                                label: Text(cam.warning!),
                                backgroundColor: Colors.orange.withAlpha(80),
                              ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          if (!cam.paired)
                            ElevatedButton.icon(
                              onPressed: compatible
                                  ? () async {
                                      final pin = await _requestPairingPin(
                                        context,
                                      );
                                      if (pin != null && context.mounted) {
                                        await controller.pair(
                                          cam.cameraId,
                                          pin,
                                        );
                                      }
                                    }
                                  : null,
                              icon: const Icon(Icons.key),
                              label: const Text('Pair'),
                            ),
                          if (cam.paired && cam.linkHandle == null)
                            ElevatedButton(
                              onPressed: () => controller.connect(cam.cameraId),
                              child: const Text('Connect'),
                            ),
                          if (cam.linkHandle != null) ...[
                            OutlinedButton(
                              onPressed: () =>
                                  controller.disconnect(cam.cameraId),
                              child: const Text('Disconnect'),
                            ),
                            TextButton(
                              onPressed: () => controller.unpair(cam.cameraId),
                              child: const Text('Unpair'),
                            ),
                            TextButton(
                              onPressed: () =>
                                  controller.requestState(cam.cameraId),
                              child: const Text('Refresh state'),
                            ),
                          ],
                          OutlinedButton(
                            onPressed: cam.linkHandle == null
                                ? null
                                : () =>
                                      controller.setPreviewCamera(cam.cameraId),
                            child: Text(
                              cam.linkHandle == null
                                  ? 'Preview offline'
                                  : controller.previewCameraId == cam.cameraId
                                  ? 'Preview active'
                                  : 'Set preview',
                            ),
                          ),
                          OutlinedButton(
                            onPressed: cam.linkHandle == null
                                ? null
                                : () =>
                                      controller.setProgramCamera(cam.cameraId),
                            child: Text(
                              cam.linkHandle == null
                                  ? 'Program offline'
                                  : controller.programCameraId == cam.cameraId
                                  ? 'Program active'
                                  : 'Set program',
                            ),
                          ),
                          OutlinedButton(
                            onPressed: cam.linkHandle == null
                                ? null
                                : () => controller.cutToProgram(
                                    previewCamera: cam.cameraId,
                                  ),
                            child: Text(
                              cam.linkHandle == null
                                  ? 'Source offline'
                                  : 'Cut to program',
                            ),
                          ),
                          OutlinedButton.icon(
                            onPressed: cam.linkHandle == null
                                ? null
                                : () => controller.identifyCamera(cam.cameraId),
                            icon: Icon(
                              cam.identify ? Icons.flash_off : Icons.flash_on,
                            ),
                            label: Text(
                              cam.identify ? 'Stop identify' : 'Identify',
                            ),
                          ),
                          if (cam.stateJson != null)
                            OutlinedButton.icon(
                              onPressed: () => _saveCameraProfileDialog(
                                context,
                                controller,
                                cam,
                              ),
                              icon: const Icon(Icons.save_alt),
                              label: const Text('Save profile'),
                            ),
                        ],
                      ),
                      if (cam.linkError != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          cam.linkError!,
                          style: const TextStyle(color: Colors.orange),
                        ),
                      ],
                      if (cam.stateJson != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          'State: ${cam.stateJson}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                      if (cam.linkHandle == null) ...[
                        const SizedBox(height: 8),
                        Text(
                          'QR: ${controller.qrUriFor(cam.cameraId)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _SelectedCameraPanel extends StatefulWidget {
  const _SelectedCameraPanel({
    required this.controller,
    required this.camera,
    required this.profiles,
    required this.hubProto,
  });

  final HubController controller;
  final HubCamera camera;
  final List<HubProfile> profiles;
  final int hubProto;

  @override
  State<_SelectedCameraPanel> createState() => _SelectedCameraPanelState();
}

class _SelectedCameraPanelState extends State<_SelectedCameraPanel> {
  Map<String, dynamic> _state = const {};
  String? _selectedProfileId;

  @override
  void initState() {
    super.initState();
    _state = _decodeState(widget.camera.stateJson);
    _selectedProfileId = widget.profiles.isNotEmpty
        ? widget.profiles.first.id
        : null;
  }

  @override
  void didUpdateWidget(covariant _SelectedCameraPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.camera.stateJson != widget.camera.stateJson) {
      _state = _decodeState(widget.camera.stateJson);
    }
    if (oldWidget.camera.cameraId != widget.camera.cameraId &&
        widget.camera.linkHandle != null) {
      unawaited(widget.controller.requestState(widget.camera.cameraId));
    }
    if (oldWidget.profiles != widget.profiles && widget.profiles.isNotEmpty) {
      if (_selectedProfileId == null ||
          !widget.profiles.any((profile) => profile.id == _selectedProfileId)) {
        _selectedProfileId = widget.profiles.first.id;
      }
    }
  }

  Future<void> _refreshState() async {
    if (!mounted) return;
    await widget.controller.requestState(widget.camera.cameraId);
  }

  Future<void> _selectFormat(String encoded) async {
    final messenger = ScaffoldMessenger.of(context);
    final values = encoded.split(':').map(int.tryParse).toList();
    if (values.length != 3 || values.any((value) => value == null)) return;
    final width = values[0]!;
    final height = values[1]!;
    final fps = values[2]!;
    if (widget.controller.isProgramCamera(widget.camera.cameraId)) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Change on-program format?'),
          content: const Text(
            'The camera is currently on program. Changing format may interrupt its output.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Change format'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    final accepted = await widget.controller.applyCameraFormat(
      widget.camera.cameraId,
      width: width,
      height: height,
      fps: fps,
      force: true,
    );
    if (mounted && !accepted) {
      messenger.showSnackBar(
        SnackBar(content: Text('Camera rejected $width×$height @ $fps fps')),
      );
    }
  }

  static Map<String, dynamic> _decodeState(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return Map<String, dynamic>.from(decoded);
      }
    } catch (_) {
      // Keep the remote-control panel resilient even if the camera state is
      // malformed or temporarily empty while the connection is resyncing.
    }
    return const {};
  }

  static (double, double) _capabilityRange(dynamic value, List<num> fallback) {
    if (value is List &&
        value.length >= 2 &&
        value[0] is num &&
        value[1] is num) {
      final minimum = (value[0] as num).toDouble();
      final maximum = (value[1] as num).toDouble();
      if (maximum > minimum) return (minimum, maximum);
    }
    return (fallback[0].toDouble(), fallback[1].toDouble());
  }

  Future<void> _set(String key, dynamic value) async {
    if (!mounted) return;
    final patch = <String, dynamic>{key: value};
    final applied = await widget.controller.applyCameraSettings(
      widget.camera.cameraId,
      patch,
    );
    if (!mounted || !applied) return;
  }

  String _healthSummary() {
    if (widget.camera.warning != null) {
      return widget.camera.warning!;
    }
    if (widget.camera.outputStatus == 'offline') {
      return 'Output offline';
    }
    if (widget.camera.thermal == 'high') {
      return 'Thermal limit reached';
    }
    if (widget.camera.thermal == 'warm') {
      return 'Running warm';
    }
    if (widget.camera.batteryPercent != null &&
        widget.camera.batteryPercent! <= 20) {
      return 'Battery low';
    }
    if (widget.camera.networkQuality == 'poor') {
      return 'Network unstable';
    }
    return 'Healthy';
  }

  Color _healthColor() {
    final summary = _healthSummary();
    if (summary == 'Healthy') return Colors.green.shade400;
    if (summary == 'Output offline' ||
        summary == 'Thermal limit reached' ||
        widget.camera.thermal == 'critical') {
      return Colors.red.shade400;
    }
    return Colors.orange.shade400;
  }

  Set<String> _capabilities(Map<String, dynamic> caps) {
    final capabilities = <String>{};
    if (caps.containsKey('iso') || caps.containsKey('shutter_us')) {
      capabilities.add('Exposure');
    }
    if (caps.containsKey('wb_kelvin')) {
      capabilities.add('White balance');
    }
    if (caps['manual_focus'] == true) {
      capabilities.add('Focus');
    }
    if (caps['outputs'] is Map &&
        (caps['outputs'] as Map).values.any((value) => value == true)) {
      capabilities.add('Output');
    }
    return capabilities;
  }

  @override
  Widget build(BuildContext context) {
    final messenger = ScaffoldMessenger.of(context);
    final state = _state;
    final capInventory = _decodeState(widget.camera.capabilitiesJson);
    final capabilities = _capabilities(capInventory);
    final isoRange = _capabilityRange(capInventory['iso'], const [50, 6400]);
    final shutterRange = _capabilityRange(capInventory['shutter_us'], const [
      1000,
      100000,
    ]);
    final wbRange = _capabilityRange(capInventory['wb_kelvin'], const [
      2500,
      10000,
    ]);
    final evRange = _capabilityRange(capInventory['ev'], const [-3, 3]);
    final lenses = capInventory['lenses'] is List
        ? (capInventory['lenses'] as List).whereType<Map>().toList()
        : const <Map>[];
    final selectedLens = lenses.cast<Map?>().firstWhere(
      (lens) => lens?['id'] == state['lens'],
      orElse: () => lenses.isEmpty ? null : lenses.first,
    );
    final zoomRange = _capabilityRange(selectedLens?['zoom'], const [1, 8]);
    final outputCapabilities = capInventory['outputs'] is Map
        ? Map<String, dynamic>.from(capInventory['outputs'] as Map)
        : const <String, dynamic>{};
    final outputStates = _decodeState(widget.camera.outputJson);
    final formats = capInventory['formats'] is List
        ? (capInventory['formats'] as List).whereType<Map>().toList()
        : const <Map>[];
    final currentFormat = _decodeState(widget.camera.formatJson);
    final currentFormatValue =
        currentFormat['w'] is num &&
            currentFormat['h'] is num &&
            currentFormat['fps_current'] is num
        ? '${(currentFormat['w'] as num).toInt()}:${(currentFormat['h'] as num).toInt()}:${(currentFormat['fps_current'] as num).toInt()}'
        : null;
    final iso = (state['iso'] as num?)?.toDouble() ?? 800.0;
    final zoom = (state['zoom'] as num?)?.toDouble() ?? 1.0;
    final shutterUs = (state['shutter_us'] as num?)?.toDouble() ?? 25000.0;
    final wbKelvin = (state['wb_kelvin'] as num?)?.toDouble() ?? 5600.0;
    final exposure = (state['exposure_mode'] as String?) ?? 'auto';
    final whiteBalance = (state['wb_mode'] as String?) ?? 'auto';
    final focus = (state['focus_mode'] as String?) ?? 'auto';
    final exposureLocked = state['exposure_locked'] == true;
    final focusLocked = state['focus_locked'] == true;
    final wbLocked = state['wb_locked'] == true;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 280),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.tune),
                    const SizedBox(width: 8),
                    Text(
                      'Selected camera: ${widget.camera.name}',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (capabilities.isNotEmpty) ...[
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      const Text('Capabilities:'),
                      for (final capability in capabilities.toList()..sort())
                        Chip(label: Text(capability)),
                    ],
                  ),
                  const SizedBox(height: 12),
                ],
                if (widget.profiles.isNotEmpty) ...[
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: _selectedProfileId,
                          decoration: const InputDecoration(
                            labelText: 'Saved profile',
                            isDense: true,
                          ),
                          items: [
                            for (final profile in widget.profiles)
                              DropdownMenuItem<String>(
                                value: profile.id,
                                child: Text(profile.name),
                              ),
                          ],
                          onChanged: (value) =>
                              setState(() => _selectedProfileId = value),
                        ),
                      ),
                      const SizedBox(width: 12),
                      FilledButton.tonal(
                        onPressed: _selectedProfileId == null
                            ? null
                            : () async {
                                final targets = await _confirmProfileTargets(
                                  context,
                                  [widget.camera],
                                  [widget.camera.cameraId],
                                );
                                if (!mounted ||
                                    targets == null ||
                                    targets.isEmpty) {
                                  return;
                                }
                                final applied = await widget.controller
                                    .applyProfile(
                                      _selectedProfileId!,
                                      cameraIds: targets,
                                    );
                                if (mounted) {
                                  messenger.showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        _profileResultSummary(
                                          widget.controller,
                                          targets,
                                          applied,
                                        ),
                                      ),
                                    ),
                                  );
                                }
                              },
                        child: const Text('Apply profile'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                ],
                if (widget.camera.batteryPercent != null ||
                    widget.camera.thermal != null ||
                    widget.camera.networkQuality != null ||
                    widget.camera.outputStatus != null ||
                    widget.camera.warning != null) ...[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: _healthColor().withAlpha(40),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: _healthColor()),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          _healthSummary() == 'Healthy'
                              ? Icons.check_circle
                              : Icons.warning_amber_rounded,
                          color: _healthColor(),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Health: ${_healthSummary()}',
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (widget.camera.batteryPercent != null)
                        Chip(
                          label: Text(
                            'Battery ${widget.camera.batteryPercent}%',
                          ),
                        ),
                      if (widget.camera.thermal != null)
                        Chip(label: Text('Thermal ${widget.camera.thermal}')),
                      if (widget.camera.networkQuality != null)
                        Chip(
                          label: Text(
                            'Network ${widget.camera.networkQuality}',
                          ),
                        ),
                      if (widget.camera.outputStatus != null)
                        Chip(
                          label: Text('Output ${widget.camera.outputStatus}'),
                        ),
                      if (widget.camera.warning != null)
                        Chip(
                          label: Text(widget.camera.warning!),
                          backgroundColor: Colors.orange.withAlpha(80),
                        ),
                      if (widget.camera.clockSync != null)
                        Chip(label: Text(widget.camera.clockSync!.summary)),
                    ],
                  ),
                  const SizedBox(height: 12),
                ],
                if (widget.camera.lastStateChangeAt != null ||
                    widget.camera.lastStateSource != null) ...[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.blue.withAlpha(18),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.blue.withAlpha(120)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.timeline, size: 18),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Telemetry: ${widget.camera.lastStateSource ?? 'hub'} • ${widget.camera.lastStateChangeLabel}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: widget.camera.linkHandle == null
                          ? null
                          : () => widget.controller.setPreviewCamera(
                              widget.camera.cameraId,
                            ),
                      icon: const Icon(Icons.visibility),
                      label: Text(
                        widget.camera.linkHandle == null
                            ? 'Preview offline'
                            : widget.controller.isPreviewCamera(
                                widget.camera.cameraId,
                              )
                            ? 'Preview active'
                            : 'Set preview',
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: widget.camera.linkHandle == null
                          ? null
                          : () => widget.controller.setProgramCamera(
                              widget.camera.cameraId,
                            ),
                      icon: const Icon(Icons.live_tv),
                      label: Text(
                        widget.camera.linkHandle == null
                            ? 'Program offline'
                            : widget.controller.isProgramCamera(
                                widget.camera.cameraId,
                              )
                            ? 'Program active'
                            : 'Set program',
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: widget.camera.linkHandle == null
                          ? null
                          : () => widget.controller.cutToProgram(
                              previewCamera: widget.camera.cameraId,
                            ),
                      icon: const Icon(Icons.swap_horiz),
                      label: const Text('Cut to program'),
                    ),
                    OutlinedButton.icon(
                      onPressed: widget.camera.linkHandle == null
                          ? null
                          : () => widget.controller.setPreviewOnly(
                              widget.camera.cameraId,
                            ),
                      icon: const Icon(Icons.visibility_off),
                      label: const Text('Preview only'),
                    ),
                    OutlinedButton.icon(
                      onPressed: widget.camera.linkHandle == null
                          ? null
                          : () => widget.controller.mixToProgram(
                              previewCamera: widget.camera.cameraId,
                              durationMs:
                                  widget.controller.transitionDurationMs,
                            ),
                      icon: const Icon(Icons.auto_awesome_motion),
                      label: const Text('Mix to program'),
                    ),
                    OutlinedButton.icon(
                      onPressed: widget.camera.linkHandle == null
                          ? null
                          : () => widget.controller.identifyCamera(
                              widget.camera.cameraId,
                            ),
                      icon: const Icon(Icons.flash_on),
                      label: const Text('Identify'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (widget.controller.previewCameraId ==
                        widget.camera.cameraId)
                      OutlinedButton(
                        onPressed: () => widget.controller.clearPreview(),
                        child: const Text('Clear preview'),
                      ),
                    if (widget.controller.programCameraId ==
                        widget.camera.cameraId)
                      OutlinedButton(
                        onPressed: () => widget.controller.clearProgram(),
                        child: const Text('Clear program'),
                      ),
                    if (widget.controller.previewCameraId != null ||
                        widget.controller.programCameraId != null)
                      OutlinedButton(
                        onPressed: () => widget.controller.clearBusSelection(),
                        child: const Text('Reset bus'),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ChoiceChip(
                      label: const Text('Off'),
                      selected: widget.camera.tally == 'off',
                      onSelected: (_) => widget.controller.setTally(
                        widget.camera.cameraId,
                        'off',
                      ),
                    ),
                    ChoiceChip(
                      label: const Text('Preview'),
                      selected: widget.camera.tally == 'preview',
                      onSelected: (_) => widget.controller.setTally(
                        widget.camera.cameraId,
                        'preview',
                      ),
                    ),
                    ChoiceChip(
                      label: const Text('Program'),
                      selected: widget.camera.tally == 'program',
                      onSelected: (_) => widget.controller.setTally(
                        widget.camera.cameraId,
                        'program',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    if (capInventory.containsKey('iso'))
                      _MiniControl(
                        label: 'ISO',
                        value: iso,
                        min: isoRange.$1,
                        max: isoRange.$2,
                        onChanged: (value) => _set('iso', value),
                      ),
                    if (lenses.isNotEmpty)
                      _MiniControl(
                        label: 'Zoom',
                        value: zoom,
                        min: zoomRange.$1,
                        max: zoomRange.$2,
                        onChanged: (value) => _set('zoom', value),
                      ),
                    if (capInventory.containsKey('shutter_us'))
                      _MiniControl(
                        label: 'Shutter µs',
                        value: shutterUs,
                        min: shutterRange.$1,
                        max: shutterRange.$2,
                        onChanged: (value) => _set('shutter_us', value),
                      ),
                    if (capInventory.containsKey('wb_kelvin'))
                      _MiniControl(
                        label: 'WB K',
                        value: wbKelvin,
                        min: wbRange.$1,
                        max: wbRange.$2,
                        onChanged: (value) => _set('wb_kelvin', value),
                      ),
                    if (capInventory.containsKey('ev'))
                      _MiniControl(
                        label: 'EV',
                        value: (state['ev'] as num?)?.toDouble() ?? 0,
                        min: evRange.$1,
                        max: evRange.$2,
                        onChanged: (value) => _set('ev', value),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: widget.camera.linkHandle == null
                          ? null
                          : () async {
                              await _refreshState();
                              await widget.controller.requestCapabilities(
                                widget.camera.cameraId,
                              );
                              await widget.controller.requestHealth(
                                widget.camera.cameraId,
                              );
                              await widget.controller.requestOutput(
                                widget.camera.cameraId,
                              );
                            },
                      icon: const Icon(Icons.refresh),
                      label: const Text('Refresh telemetry'),
                    ),
                    OutlinedButton.icon(
                      onPressed: widget.camera.linkHandle == null
                          ? null
                          : () => unawaited(
                              widget.controller.synchronizeCameraClock(
                                widget.camera.cameraId,
                              ),
                            ),
                      icon: const Icon(Icons.sync_alt),
                      label: const Text('Sync clock'),
                    ),
                    OutlinedButton.icon(
                      onPressed: widget.camera.stateJson == null
                          ? null
                          : () async {
                              await _saveCameraProfileDialog(
                                context,
                                widget.controller,
                                widget.camera,
                              );
                            },
                      icon: const Icon(Icons.save_alt),
                      label: const Text('Save profile'),
                    ),
                  ],
                ),
                if (lenses.length > 1) ...[
                  DropdownButtonFormField<String>(
                    initialValue: state['lens']?.toString(),
                    decoration: const InputDecoration(labelText: 'Lens'),
                    items: [
                      for (final lens in lenses)
                        DropdownMenuItem(
                          value: lens['id'].toString(),
                          child: Text('${lens['id']} (${lens['facing']})'),
                        ),
                    ],
                    onChanged: (value) {
                      if (value != null) _set('lens', value);
                    },
                  ),
                  const SizedBox(height: 12),
                ],
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (capInventory.containsKey('iso') ||
                        capInventory.containsKey('shutter_us')) ...[
                      ChoiceChip(
                        label: const Text('Auto exposure'),
                        selected: exposure == 'auto',
                        onSelected: (_) => _set('exposure_mode', 'auto'),
                      ),
                      ChoiceChip(
                        label: const Text('Manual exposure'),
                        selected: exposure == 'manual',
                        onSelected: (_) => _set('exposure_mode', 'manual'),
                      ),
                    ],
                    if (capInventory.containsKey('wb_kelvin')) ...[
                      ChoiceChip(
                        label: const Text('Auto WB'),
                        selected: whiteBalance == 'auto',
                        onSelected: (_) => _set('wb_mode', 'auto'),
                      ),
                      ChoiceChip(
                        label: const Text('Manual WB'),
                        selected: whiteBalance == 'manual',
                        onSelected: (_) => _set('wb_mode', 'manual'),
                      ),
                    ],
                    if (capInventory['manual_focus'] == true)
                      ChoiceChip(
                        label: const Text('Auto focus'),
                        selected: focus == 'auto',
                        onSelected: (_) => _set('focus_mode', 'auto'),
                      ),
                    if (capInventory['manual_focus'] == true)
                      ChoiceChip(
                        label: const Text('Manual focus'),
                        selected: focus == 'manual',
                        onSelected: (_) => _set('focus_mode', 'manual'),
                      ),
                    if (capInventory.containsKey('iso'))
                      FilterChip(
                        label: const Text('Exposure lock'),
                        selected: exposureLocked,
                        onSelected: (value) => widget.controller.setCameraLock(
                          widget.camera.cameraId,
                          'exposure',
                          value,
                        ),
                      ),
                    if (capInventory['manual_focus'] == true)
                      FilterChip(
                        label: const Text('Focus lock'),
                        selected: focusLocked,
                        onSelected: (value) => widget.controller.setCameraLock(
                          widget.camera.cameraId,
                          'focus',
                          value,
                        ),
                      ),
                    if (capInventory.containsKey('wb_kelvin'))
                      FilterChip(
                        label: const Text('WB lock'),
                        selected: wbLocked,
                        onSelected: (value) => widget.controller.setCameraLock(
                          widget.camera.cameraId,
                          'white_balance',
                          value,
                        ),
                      ),
                  ],
                ),
                if (formats.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue:
                        currentFormatValue != null &&
                            formats.any((format) {
                              final fpsValues = format['fps'];
                              return format['w'] is num &&
                                  format['h'] is num &&
                                  fpsValues is List &&
                                  fpsValues.any(
                                    (fps) =>
                                        '${(format['w'] as num).toInt()}:${(format['h'] as num).toInt()}:${(fps as num).toInt()}' ==
                                        currentFormatValue,
                                  );
                            })
                        ? currentFormatValue
                        : null,
                    decoration: const InputDecoration(
                      labelText: 'Resolution / frame rate',
                    ),
                    items: [
                      for (final format in formats)
                        if (format['w'] is num &&
                            format['h'] is num &&
                            format['fps'] is List)
                          for (final fps in format['fps'] as List)
                            if (fps is num)
                              DropdownMenuItem(
                                value:
                                    '${(format['w'] as num).toInt()}:${(format['h'] as num).toInt()}:${fps.toInt()}',
                                child: Text(
                                  '${(format['w'] as num).toInt()}×${(format['h'] as num).toInt()} @ ${fps.toInt()} fps',
                                ),
                              ),
                    ],
                    onChanged: widget.camera.linkHandle == null
                        ? null
                        : (value) {
                            if (value != null) unawaited(_selectFormat(value));
                          },
                  ),
                ],
                if (outputCapabilities.values.any(
                  (value) => value == true,
                )) ...[
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final entry in outputCapabilities.entries)
                        if (entry.value == true)
                          FilterChip(
                            label: Text(switch (entry.key) {
                              'ndi_hx' => 'NDI HX',
                              'usb_video' => 'USB video',
                              _ => 'NDI',
                            }),
                            selected:
                                outputStates[entry.key] == 'on' ||
                                outputStates[entry.key] == 'starting',
                            onSelected: (selected) =>
                                widget.controller.setCameraOutput(
                                  widget.camera.cameraId,
                                  entry.key,
                                  selected ? 'starting' : 'off',
                                ),
                          ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MiniControl extends StatelessWidget {
  const _MiniControl({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 220,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$label ${value.round()}'),
          Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            divisions: ((max - min) / 100).round().clamp(1, 200).toInt(),
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}

Future<void> _saveCameraProfileDialog(
  BuildContext context,
  HubController controller,
  HubCamera cam,
) async {
  final state = cam.stateJson == null
      ? <String, dynamic>{}
      : Map<String, dynamic>.from(jsonDecode(cam.stateJson!) as Map);
  if (state.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('No camera state to save yet.')),
    );
    return;
  }

  final nameController = TextEditingController(text: '${cam.name} profile');
  final selected = <String, bool>{
    for (final key in state.keys.toList()..sort()) key: true,
  };
  String? lutSha256;

  final result = await showDialog<_SavedProfileDraft?>(
    context: context,
    builder: (dialogContext) {
      return StatefulBuilder(
        builder: (context, setState) {
          return AlertDialog(
            title: const Text('Save profile'),
            content: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameController,
                    decoration: const InputDecoration(
                      labelText: 'Profile name',
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: Text('Fields to include'),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final key in state.keys.toList()..sort())
                        FilterChip(
                          label: Text(key),
                          selected: selected[key] ?? false,
                          onSelected: (value) => setState(() {
                            selected[key] = value;
                          }),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      onPressed: () async {
                        final file = await FilePicker.pickFile(
                          type: FileType.custom,
                          allowedExtensions: const ['cube'],
                        );
                        if (file == null) return;
                        final bytes = await file.readAsBytes();
                        final hash =
                            await (await LocalLutAssetStore.forApplication())
                                .save(bytes);
                        if (context.mounted) {
                          setState(() => lutSha256 = hash);
                        }
                      },
                      icon: const Icon(Icons.upload_file),
                      label: Text(
                        lutSha256 == null
                            ? 'Attach .cube LUT'
                            : 'LUT ${lutSha256!.substring(0, 12)} attached',
                      ),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () {
                  final chosen = <String, dynamic>{
                    for (final entry in state.entries)
                      if (selected[entry.key] ?? false) entry.key: entry.value,
                  };
                  if (chosen.isEmpty && lutSha256 == null) {
                    ScaffoldMessenger.of(dialogContext).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Select at least one field or attach a LUT.',
                        ),
                      ),
                    );
                    return;
                  }
                  Navigator.of(dialogContext).pop(
                    _SavedProfileDraft(
                      name: nameController.text,
                      fields: chosen,
                      lutSha256: lutSha256,
                    ),
                  );
                },
                child: const Text('Save'),
              ),
            ],
          );
        },
      );
    },
  );

  if (result == null) return;
  await controller.saveProfile(
    result.name,
    fields: result.fields,
    lutSha256: result.lutSha256,
  );
}

class _SavedProfileDraft {
  const _SavedProfileDraft({
    required this.name,
    required this.fields,
    this.lutSha256,
  });

  final String name;
  final Map<String, dynamic> fields;
  final String? lutSha256;
}

Future<String?> _requestPairingPin(BuildContext context) async {
  return showDialog<String>(
    context: context,
    builder: (context) => const _PairingPinDialog(),
  );
}

class _PairingPinDialog extends StatefulWidget {
  const _PairingPinDialog();

  @override
  State<_PairingPinDialog> createState() => _PairingPinDialogState();
}

class _PairingPinDialogState extends State<_PairingPinDialog> {
  final _pinController = TextEditingController();

  @override
  void dispose() {
    _pinController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Pair camera'),
    content: TextField(
      controller: _pinController,
      autofocus: true,
      keyboardType: TextInputType.number,
      maxLength: 6,
      decoration: const InputDecoration(
        labelText: 'Six-digit PIN',
        helperText: 'Enter the PIN shown on the camera.',
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () => Navigator.of(context).pop(_pinController.text),
        child: const Text('Pair'),
      ),
    ],
  );
}

class _DiscoveryView extends StatefulWidget {
  const _DiscoveryView({
    required this.controller,
    required this.cameras,
    required this.onCameraListChanged,
  });

  final HubController controller;
  final List<HubCamera> cameras;
  final VoidCallback onCameraListChanged;

  @override
  State<_DiscoveryView> createState() => _DiscoveryViewState();
}

class _DiscoveryViewState extends State<_DiscoveryView> {
  final _host = TextEditingController();
  final _port = TextEditingController(text: '9000');
  final _id = TextEditingController(text: 'manual-1');
  final _fingerprint = TextEditingController();

  @override
  void dispose() {
    _host.dispose();
    _port.dispose();
    _id.dispose();
    _fingerprint.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ElevatedButton.icon(
                onPressed: widget.controller.isScanning
                    ? () => widget.controller.stopDiscovery()
                    : () => widget.controller.startDiscovery(),
                icon: Icon(
                  widget.controller.isScanning ? Icons.stop : Icons.radar,
                ),
                label: Text(
                  widget.controller.isScanning
                      ? 'Stop discovery'
                      : 'Start discovery',
                ),
              ),
              const SizedBox(width: 16),
              if (widget.controller.lastDiscoveryError != null)
                Text(
                  widget.controller.lastDiscoveryError!,
                  style: const TextStyle(color: Colors.orange),
                ),
            ],
          ),
          const SizedBox(height: 24),
          Text(
            'Manual IP / Secure QR fallback',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const Text(
            'QR contains the endpoint and certificate fingerprint only; enter the six-digit PIN separately when pairing.',
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 200,
                child: TextField(
                  controller: _id,
                  decoration: const InputDecoration(labelText: 'Camera ID'),
                ),
              ),
              SizedBox(
                width: 380,
                child: TextField(
                  controller: _host,
                  decoration: const InputDecoration(
                    labelText: 'Host or zynko:cam QR payload',
                  ),
                ),
              ),
              SizedBox(
                width: 120,
                child: TextField(
                  controller: _port,
                  decoration: const InputDecoration(labelText: 'Port'),
                ),
              ),
              SizedBox(
                width: 380,
                child: TextField(
                  controller: _fingerprint,
                  decoration: const InputDecoration(
                    labelText: 'TLS SHA-256 fingerprint (optional)',
                  ),
                ),
              ),
              ElevatedButton(
                onPressed: () {
                  final address = _host.text.trim();
                  if (address.startsWith('zynko:cam?')) {
                    final endpoint = parseQrEndpoint(uri: address);
                    widget.controller.addManual(
                      _id.text,
                      endpoint.host,
                      endpoint.port,
                      secure: endpoint.secure,
                      fingerprint: endpoint.fingerprint,
                    );
                  } else {
                    final port = int.tryParse(_port.text) ?? 9000;
                    final fingerprint = _fingerprint.text.trim();
                    widget.controller.addManual(
                      _id.text,
                      address,
                      port,
                      secure: fingerprint.isNotEmpty,
                      fingerprint: fingerprint.isEmpty ? null : fingerprint,
                    );
                  }
                  widget.onCameraListChanged();
                },
                child: const Text('Add manual'),
              ),
            ],
          ),
          const SizedBox(height: 24),
          Text(
            'Discovered / Added',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          for (final cam in widget.cameras)
            ListTile(
              leading: const Icon(Icons.videocam),
              title: Text(cam.name),
              subtitle: Text(
                '${cam.endpoint} • ${cam.source} • paired: ${cam.paired}',
              ),
              trailing: Text('v${cam.proto}'),
            ),
        ],
      ),
    );
  }
}

String _profileResultSummary(
  HubController controller,
  Iterable<String> targets,
  List<String> applied,
) {
  final results = <String>[];
  for (final cameraId in targets) {
    final matches = controller.cameraList.where(
      (candidate) => candidate.cameraId == cameraId,
    );
    final camera = matches.isEmpty ? null : matches.first;
    final name = camera?.name ?? cameraId;
    final state = applied.contains(cameraId) ? 'Applied' : 'Not applied';
    final result = camera?.profileResult ?? state;
    results.add('$name: $result');
  }
  return results.isEmpty ? 'No cameras selected.' : results.join(' • ');
}

Future<List<String>?> _confirmProfileTargets(
  BuildContext context,
  List<HubCamera> cameras,
  List<String> targetIds,
) async {
  final targets = cameras
      .where((camera) => targetIds.contains(camera.cameraId))
      .toList(growable: false);
  final onProgram = targets.where((camera) => camera.tally == 'program');
  if (onProgram.isEmpty) return targetIds;
  if (targetIds.length == 1) {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Apply profile to program camera?'),
        content: Text(
          '${onProgram.first.name} is on program. Exposure and white-balance changes will be visible.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Apply'),
          ),
        ],
      ),
    );
    return confirmed == true ? targetIds : null;
  }

  final nonProgramIds = targets
      .where((camera) => camera.tally != 'program')
      .map((camera) => camera.cameraId)
      .toList(growable: false);
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Apply profile to selected cameras?'),
      content: Text(
        '${onProgram.map((camera) => camera.name).join(', ')} ${onProgram.length == 1 ? 'is' : 'are'} on program. Applying the profile may make visible changes.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('Cancel'),
        ),
        if (nonProgramIds.isNotEmpty)
          OutlinedButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Apply non-program only'),
          ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('Apply to all'),
        ),
      ],
    ),
  );
  if (confirmed == null) return null;
  return confirmed ? targetIds : nonProgramIds;
}

Future<void> _editProfileCameraTrims(
  BuildContext context,
  HubController controller,
  HubProfile profile,
  List<HubCamera> cameras,
) async {
  if (cameras.isEmpty) return;
  final edits = Map<String, ProfileCameraTrim>.from(profile.cameraTrims);
  var selectedCameraId = cameras.first.cameraId;
  var current = edits[selectedCameraId] ?? const ProfileCameraTrim();
  var evOffset = current.evOffset;
  var wbKelvinOffset = current.wbKelvinOffset;

  void saveCurrent() {
    final trim = ProfileCameraTrim(
      evOffset: evOffset,
      wbKelvinOffset: wbKelvinOffset,
    );
    if (trim.isZero) {
      edits.remove(selectedCameraId);
    } else {
      edits[selectedCameraId] = trim;
    }
  }

  final updated = await showDialog<Map<String, ProfileCameraTrim>>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: Text('${profile.name} camera trims'),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Offsets are added to this profile’s EV and white-balance values for the selected camera.',
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: selectedCameraId,
                decoration: const InputDecoration(
                  labelText: 'Camera',
                  isDense: true,
                ),
                items: [
                  for (final camera in cameras)
                    DropdownMenuItem(
                      value: camera.cameraId,
                      child: Text(camera.name),
                    ),
                ],
                onChanged: (value) {
                  if (value == null) return;
                  setState(() {
                    saveCurrent();
                    selectedCameraId = value;
                    current = edits[value] ?? const ProfileCameraTrim();
                    evOffset = current.evOffset;
                    wbKelvinOffset = current.wbKelvinOffset;
                  });
                },
              ),
              const SizedBox(height: 16),
              Text(
                'Exposure trim ${evOffset >= 0 ? '+' : ''}${evOffset.toStringAsFixed(1)} EV',
              ),
              Slider(
                value: evOffset,
                min: -3,
                max: 3,
                divisions: 60,
                onChanged: (value) => setState(() => evOffset = value),
              ),
              Text(
                'White-balance trim ${wbKelvinOffset >= 0 ? '+' : ''}${wbKelvinOffset.round()} K',
              ),
              Slider(
                value: wbKelvinOffset,
                min: -1500,
                max: 1500,
                divisions: 120,
                onChanged: (value) => setState(() => wbKelvinOffset = value),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              saveCurrent();
              Navigator.of(dialogContext).pop(edits);
            },
            child: const Text('Save trims'),
          ),
        ],
      ),
    ),
  );
  if (updated != null) {
    await controller.setProfileCameraTrims(profile.id, updated);
  }
}

class _ProfilesView extends StatelessWidget {
  const _ProfilesView({
    required this.controller,
    required this.cameras,
    required this.profiles,
    required this.selectedCameraId,
    required this.onSelectCamera,
  });

  final HubController controller;
  final List<HubCamera> cameras;
  final List<HubProfile> profiles;
  final String? selectedCameraId;
  final ValueChanged<String> onSelectCamera;

  @override
  Widget build(BuildContext context) {
    final target =
        selectedCameraId ?? (cameras.isEmpty ? null : cameras.first.cameraId);
    final fieldsSummary = target == null
        ? 'No camera selected'
        : 'Target: ${cameras.firstWhere((cam) => cam.cameraId == target).name}';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Saved profiles', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        if (target != null) Text(fieldsSummary),
        const SizedBox(height: 12),
        Expanded(
          child: profiles.isEmpty
              ? const Center(
                  child: Text(
                    'No saved profiles yet. Save a camera profile from the Cameras tab.',
                  ),
                )
              : ListView.separated(
                  itemCount: profiles.length,
                  separatorBuilder: (context, index) =>
                      const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final profile = profiles[index];
                    final fieldsText = profile.fields.keys.isEmpty
                        ? 'No fields selected'
                        : profile.fields.keys.join(', ');
                    final subtitleParts = <String>[fieldsText];
                    if (profile.lutSha256 != null) {
                      subtitleParts.add(
                        'LUT ${profile.lutSha256!.substring(0, 12)}',
                      );
                    }
                    if (profile.cameraTrims.isNotEmpty) {
                      subtitleParts.add(
                        '${profile.cameraTrims.length} camera trim${profile.cameraTrims.length == 1 ? '' : 's'}',
                      );
                    }
                    final profileSubtitle = subtitleParts.join(' • ');
                    return Card(
                      child: ListTile(
                        title: Text(profile.name),
                        subtitle: Text(profileSubtitle),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (cameras.isNotEmpty)
                              IconButton(
                                tooltip: 'Edit per-camera trims',
                                onPressed: () => _editProfileCameraTrims(
                                  context,
                                  controller,
                                  profile,
                                  cameras,
                                ),
                                icon: const Icon(Icons.tune),
                              ),
                            if (target != null)
                              TextButton(
                                onPressed: () async {
                                  final safeTargets =
                                      await _confirmProfileTargets(
                                        context,
                                        cameras,
                                        [target],
                                      );
                                  if (!context.mounted ||
                                      safeTargets == null ||
                                      safeTargets.isEmpty) {
                                    return;
                                  }
                                  final applied = await controller.applyProfile(
                                    profile.id,
                                    cameraIds: safeTargets,
                                  );
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          _profileResultSummary(
                                            controller,
                                            safeTargets,
                                            applied,
                                          ),
                                        ),
                                      ),
                                    );
                                  }
                                },
                                child: const Text('Apply'),
                              ),
                            if (cameras.length > 1)
                              TextButton(
                                onPressed: () async {
                                  final requestedTargets = cameras
                                      .map((cam) => cam.cameraId)
                                      .toList(growable: false);
                                  final safeTargets =
                                      await _confirmProfileTargets(
                                        context,
                                        cameras,
                                        requestedTargets,
                                      );
                                  if (!context.mounted ||
                                      safeTargets == null ||
                                      safeTargets.isEmpty) {
                                    return;
                                  }
                                  final applied = await controller.applyProfile(
                                    profile.id,
                                    cameraIds: safeTargets,
                                  );
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          _profileResultSummary(
                                            controller,
                                            safeTargets,
                                            applied,
                                          ),
                                        ),
                                      ),
                                    );
                                  }
                                },
                                child: const Text('Apply to all'),
                              ),
                            IconButton(
                              onPressed: () =>
                                  controller.deleteProfile(profile.id),
                              icon: const Icon(Icons.delete_outline),
                              tooltip: 'Delete profile',
                            ),
                          ],
                        ),
                        onTap: target == null
                            ? null
                            : () => onSelectCamera(target),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _ConnectionStatus extends StatelessWidget {
  const _ConnectionStatus({required this.scanning, this.error});

  final bool scanning;
  final String? error;

  @override
  Widget build(BuildContext context) {
    if (error != null) {
      return const Row(
        children: [
          Icon(Icons.warning, size: 16, color: Colors.orange),
          SizedBox(width: 8),
          Text('DISCOVERY DENIED'),
        ],
      );
    }
    return Row(
      children: [
        Icon(
          Icons.circle,
          size: 10,
          color: scanning ? Colors.greenAccent : const Color(0xFFFFB454),
        ),
        const SizedBox(width: 8),
        Text(scanning ? 'SCANNING' : 'DISCOVERY READY'),
      ],
    );
  }
}
