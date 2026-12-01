/// Pure translations between camera protocol controls and native camera
/// controls, plus merging applied controls into the public camera state.
class CameraControlStateMapper {
  const CameraControlStateMapper._();

  static Map<String, dynamic> toNativeControls(
    Map<String, dynamic> controls, {
    required double focusDistanceMax,
  }) {
    final nativeControls = Map<String, dynamic>.from(controls);
    if (nativeControls.containsKey('wb_mode')) {
      nativeControls['white_balance_mode'] = nativeControls.remove('wb_mode');
    }
    if (nativeControls.containsKey('lens')) {
      nativeControls['lens_id'] = nativeControls.remove('lens');
    }
    if (nativeControls['focus_pos'] is num) {
      nativeControls['focus_distance'] =
          (nativeControls.remove('focus_pos') as num).toDouble() *
          focusDistanceMax;
    }
    return nativeControls;
  }

  static Map<String, dynamic> mergeAppliedControls({
    required Map<String, dynamic> currentState,
    required Map<String, dynamic> applied,
    required Map<String, dynamic> requested,
    required double focusDistanceMax,
  }) {
    final state = Map<String, dynamic>.from(currentState);
    for (final field in ['iso', 'shutter_us', 'ev', 'zoom', 'wb_kelvin']) {
      final value = applied[field] ?? requested[field];
      if (value is num) state[field] = value;
    }
    if (applied['lens_id'] is String) state['lens'] = applied['lens_id'];
    final focusDistance =
        applied['focus_distance'] ?? requested['focus_distance'];
    if (focusDistance is num) {
      state['focus_pos'] = focusDistanceMax > 0
          ? focusDistance / focusDistanceMax
          : 0.0;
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
    return state;
  }
}
