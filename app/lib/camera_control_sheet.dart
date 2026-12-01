import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:zynko_shared/zynko_shared.dart';

import 'camera_shell_platform.dart';
import 'camera_control_draft.dart';

class CameraControlSheet extends ConsumerStatefulWidget {
  const CameraControlSheet({
    super.key,
    this.asPage = false,
    this.logger,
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

  final bool asPage;
  final ZynkoLogger? logger;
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
  late CameraControlDraft _draft;
  bool _busy = false;

  double get _iso => _draft.iso;
  set _iso(double value) => _draft.iso = value;
  double get _shutterUs => _draft.shutterUs;
  set _shutterUs(double value) => _draft.shutterUs = value;
  double get _ev => _draft.ev;
  set _ev(double value) => _draft.ev = value;
  double get _focusDistance => _draft.focusDistance;
  set _focusDistance(double value) => _draft.focusDistance = value;
  double get _wbKelvin => _draft.wbKelvin;
  set _wbKelvin(double value) => _draft.wbKelvin = value;
  double get _zoom => _draft.zoom;
  set _zoom(double value) => _draft.zoom = value;
  String get _exposureMode => _draft.exposureMode;
  set _exposureMode(String value) => _draft.exposureMode = value;
  String get _focusMode => _draft.focusMode;
  set _focusMode(String value) => _draft.focusMode = value;
  String get _whiteBalanceMode => _draft.whiteBalanceMode;
  set _whiteBalanceMode(String value) => _draft.whiteBalanceMode = value;
  bool get _aeLock => _draft.aeLock;
  set _aeLock(bool value) => _draft.aeLock = value;
  bool get _stabilization => _draft.stabilization;
  set _stabilization(bool value) => _draft.stabilization = value;
  int get _mainsHz => _draft.mainsHz;
  set _mainsHz(int value) => _draft.mainsHz = value;
  String? get _selectedLensId => _draft.selectedLensId;
  set _selectedLensId(String? value) => _draft.selectedLensId = value;
  String? get _selectedFormatKey => _draft.selectedFormatKey;
  set _selectedFormatKey(String? value) => _draft.selectedFormatKey = value;
  List<double> _range(String name, List<double> fallback) =>
      _draft.range(name, fallback);
  List<dynamic> get _lenses => _draft.lenses;
  List<double> get _zoomRange => _draft.zoomRange;
  String _formatKey(Map<String, dynamic> format) => _draft.formatKey(format);
  List<Map<String, dynamic>> _formatsForLens(String? lensId) =>
      _draft.formatsForLens(lensId);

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
    _draft = CameraControlDraft.fromCapabilities(
      capabilities: widget.capabilities,
      actualValues: widget.actualValues,
      formatsByLens: widget.formatsByLens,
      focusDistanceMax: widget.focusDistanceMax,
    );
  }

  Future<void> _apply(Map<String, dynamic> controls) async {
    setState(() => _busy = true);
    try {
      final applied = await widget.platform.applyControls(controls);
      await widget.onApplied(applied, controls);
      if (!mounted) return;
      setState(() => _draft.applyReturnedValues(applied));
    } catch (error, stackTrace) {
      widget.logger?.log(
        Level.WARNING,
        'camera.control_apply_failed',
        fields: {'controls': controls.keys.toList(growable: false)},
        error: error,
        stackTrace: stackTrace,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Control was not applied. Check the camera connection and retry.',
            ),
          ),
        );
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

    final settingsList = ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      children: [
        if (!widget.asPage)
          Text(
            'Camera controls',
            style: Theme.of(context).textTheme.titleLarge,
          ),
        if (lenses.isNotEmpty)
          DropdownButtonFormField<String>(
            initialValue: _selectedLensId,
            decoration: const InputDecoration(labelText: 'Lens'),
            items: [
              for (final lens in lenses)
                DropdownMenuItem<String>(
                  value: lens['id'] as String,
                  child: Text('${lens['facing']} camera'),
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
              labelText: 'Resolution and frame rate',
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
                    if (formatKey != null && formatKey != _selectedFormatKey) {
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
              const DropdownMenuItem(value: 'manual', child: Text('Manual')),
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
              const DropdownMenuItem(value: 'manual', child: Text('Manual')),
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
          Text(
            defaultTargetPlatform == TargetPlatform.android
                ? 'Tap the preview to focus on a subject. Continuous focus resumes automatically.'
                : 'Tap the preview to focus on that area.',
          ),
        const Divider(),
        Text('White balance', style: Theme.of(context).textTheme.titleMedium),
        DropdownButtonFormField<String>(
          initialValue: _whiteBalanceMode,
          decoration: const InputDecoration(labelText: 'White-balance mode'),
          items: [
            const DropdownMenuItem(value: 'auto', child: Text('Auto')),
            if (widget.awbLockAvailable)
              const DropdownMenuItem(value: 'locked', child: Text('Locked')),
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
          'Zoom and stabilization',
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
      ],
    );
    if (widget.asPage) return SafeArea(child: settingsList);
    return FractionallySizedBox(
      heightFactor: 0.9,
      child: SafeArea(child: settingsList),
    );
  }
}
