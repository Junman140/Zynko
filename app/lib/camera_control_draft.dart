/// Normalized, editable camera-control values for the control sheet.
///
/// This model keeps capability decoding, defaults, and returned native values
/// out of the widget while leaving transient form interaction in the UI.
class CameraControlDraft {
  CameraControlDraft._({
    required this.capabilities,
    required this.actualValues,
    required this.formatsByLens,
    required this.focusDistanceMax,
    required this.iso,
    required this.shutterUs,
    required this.ev,
    required this.focusDistance,
    required this.wbKelvin,
    required this.zoom,
    required this.stabilization,
    required this.exposureMode,
    required this.focusMode,
    required this.whiteBalanceMode,
    required this.aeLock,
    required this.selectedLensId,
    required this.selectedFormatKey,
  });

  factory CameraControlDraft.fromCapabilities({
    required Map<String, dynamic> capabilities,
    required Map<String, dynamic> actualValues,
    required Map<String, dynamic> formatsByLens,
    required double focusDistanceMax,
  }) {
    final draft = CameraControlDraft._(
      capabilities: capabilities,
      actualValues: actualValues,
      formatsByLens: formatsByLens,
      focusDistanceMax: focusDistanceMax,
      iso: 0,
      shutterUs: 0,
      ev: 0,
      focusDistance: 0,
      wbKelvin: 5600,
      zoom: 1,
      stabilization: actualValues['stabilization'] == true,
      exposureMode: actualValues['exposure_mode'] as String? ?? 'auto',
      focusMode: actualValues['focus_locked'] == true
          ? 'locked'
          : actualValues['focus_mode'] == 'manual'
          ? 'manual'
          : 'auto',
      whiteBalanceMode: actualValues['wb_locked'] == true
          ? 'locked'
          : actualValues['wb_mode'] as String? ?? 'auto',
      aeLock: actualValues['exposure_locked'] == true,
      selectedLensId: null,
      selectedFormatKey: null,
    );
    final isoRange = draft.range('iso', [0, 0]);
    final shutterRange = draft.range('shutter_us', [0, 0]);
    final evRange = draft.range('ev', [0, 0]);
    final whiteBalanceRange = draft.range('wb_kelvin', [5600, 5600]);
    final zoomRange = draft.zoomRange;
    final lensIds = draft.lenses
        .whereType<Map<String, dynamic>>()
        .map((lens) => lens['id'] as String)
        .toList(growable: false);
    final selectedLensId =
        actualValues['lens_id'] as String? ??
        actualValues['lens'] as String? ??
        (lensIds.isEmpty ? null : lensIds.first);
    final formats = draft.formatsForLens(selectedLensId);
    final matchingFormats = formats.where(
      (format) =>
          format['w'] == actualValues['format_w'] &&
          format['h'] == actualValues['format_h'] &&
          format['fps'] == actualValues['fps'],
    );

    return CameraControlDraft._(
      capabilities: capabilities,
      actualValues: actualValues,
      formatsByLens: formatsByLens,
      focusDistanceMax: focusDistanceMax,
      iso: draft.current('iso', (isoRange[0] + isoRange[1]) / 2),
      shutterUs: draft.current(
        'shutter_us',
        (shutterRange[0] + shutterRange[1]) / 2,
      ),
      ev: draft.current('ev', 0).clamp(evRange[0], evRange[1]).toDouble(),
      focusDistance: draft.current(
        'focus_distance',
        draft.current('focus_pos', 0) * focusDistanceMax,
      ),
      wbKelvin: draft.current(
        'wb_kelvin',
        (whiteBalanceRange[0] + whiteBalanceRange[1]) / 2,
      ),
      zoom: draft
          .current('zoom', zoomRange[0])
          .clamp(zoomRange[0], zoomRange[1])
          .toDouble(),
      stabilization: draft.stabilization,
      exposureMode: draft.exposureMode,
      focusMode: draft.focusMode,
      whiteBalanceMode: draft.whiteBalanceMode,
      aeLock: draft.aeLock,
      selectedLensId: selectedLensId,
      selectedFormatKey: formats.isEmpty
          ? null
          : draft.formatKey(
              matchingFormats.isEmpty ? formats.first : matchingFormats.first,
            ),
    );
  }

  final Map<String, dynamic> capabilities;
  final Map<String, dynamic> actualValues;
  final Map<String, dynamic> formatsByLens;
  final double focusDistanceMax;

  double iso;
  double shutterUs;
  double ev;
  double focusDistance;
  double wbKelvin;
  double zoom;
  bool stabilization;
  String exposureMode;
  String focusMode;
  String whiteBalanceMode;
  bool aeLock;
  int mainsHz = 50;
  String? selectedLensId;
  String? selectedFormatKey;

  List<double> range(String name, List<double> fallback) {
    final raw = capabilities[name];
    if (raw is! List || raw.length < 2) return fallback;
    return [(raw[0] as num).toDouble(), (raw[1] as num).toDouble()];
  }

  List<dynamic> get lenses =>
      capabilities['lenses'] as List<dynamic>? ?? const [];

  Map<String, dynamic>? get selectedLens {
    final requestedId =
        selectedLensId ??
        actualValues['lens_id'] as String? ??
        actualValues['lens'] as String?;
    for (final lens in lenses.whereType<Map<String, dynamic>>()) {
      if (lens['id'] == requestedId) return lens;
    }
    final first = lenses.isEmpty ? null : lenses.first;
    return first is Map<String, dynamic> ? first : null;
  }

  List<double> get zoomRange {
    final raw = selectedLens?['zoom'];
    if (raw is List && raw.length > 1) {
      return [(raw[0] as num).toDouble(), (raw[1] as num).toDouble()];
    }
    return [1, 1];
  }

  double current(String name, double fallback) =>
      (actualValues[name] as num?)?.toDouble() ?? fallback;

  String formatKey(Map<String, dynamic> format) =>
      '${format['w']}x${format['h']}@${format['fps']}';

  List<Map<String, dynamic>> formatsForLens(String? lensId) {
    final rawFormats = formatsByLens[lensId] ?? capabilities['formats'];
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

  void applyReturnedValues(Map<String, dynamic> applied) {
    iso = (applied['iso'] as num?)?.toDouble() ?? iso;
    shutterUs = (applied['shutter_us'] as num?)?.toDouble() ?? shutterUs;
    ev = (applied['ev'] as num?)?.toDouble() ?? ev;
    focusDistance =
        (applied['focus_distance'] as num?)?.toDouble() ?? focusDistance;
    wbKelvin = (applied['wb_kelvin'] as num?)?.toDouble() ?? wbKelvin;
    zoom = (applied['zoom'] as num?)?.toDouble() ?? zoom;
    stabilization = applied['stabilization'] as bool? ?? stabilization;
    selectedLensId = applied['lens_id'] as String? ?? selectedLensId;
    if (applied['format_w'] is num &&
        applied['format_h'] is num &&
        applied['fps'] is num) {
      selectedFormatKey = formatKey({
        'w': (applied['format_w'] as num).toInt(),
        'h': (applied['format_h'] as num).toInt(),
        'fps': (applied['fps'] as num).toInt(),
      });
    }
  }
}
