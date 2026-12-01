import 'dart:convert';

typedef CameraRemoteMapCommand = Future<void> Function(
  Map<String, dynamic> payload,
);

/// Decodes the camera control protocol and dispatches each command by domain.
class CameraRemoteCommandRouter {
  const CameraRemoteCommandRouter({
    required this.isActive,
    required this.applyControls,
    required this.applyTally,
    required this.setIdentify,
    required this.setClockOffset,
    required this.applyFormat,
    required this.installLut,
    required this.applyLut,
    required this.applyOutput,
    required this.onError,
  });

  final bool Function() isActive;
  final CameraRemoteMapCommand applyControls;
  final CameraRemoteMapCommand applyTally;
  final Future<void> Function(bool enabled) setIdentify;
  final Future<void> Function(double offsetMs) setClockOffset;
  final Future<void> Function(int width, int height, int fps) applyFormat;
  final CameraRemoteMapCommand installLut;
  final CameraRemoteMapCommand applyLut;
  final CameraRemoteMapCommand applyOutput;
  final Future<void> Function(String? commandName, Object error) onError;

  Future<void> handle(String raw) async {
    if (!isActive()) return;
    String? name;
    try {
      final command = jsonDecode(raw) as Map<String, dynamic>;
      name = command['name']?.toString();
      final payload = command['payload'] is Map
          ? Map<String, dynamic>.from(command['payload'] as Map)
          : <String, dynamic>{};
      switch (name) {
        case 'camera.set':
          await applyControls(payload);
        case 'camera.lock':
          final lock = payload['lock']?.toString();
          final enabled = payload['on'] == true;
          final controls = switch (lock) {
            'exposure' => {'ae_lock': enabled},
            'focus' => {'focus_mode': enabled ? 'locked' : 'auto'},
            'white_balance' => {
              'white_balance_mode': enabled ? 'locked' : 'auto',
            },
            _ => throw StateError('Unsupported remote lock: $lock'),
          };
          await applyControls(controls);
        case 'camera.tally':
          await applyTally(payload);
        case 'camera.identify':
          await setIdentify(payload['on'] == true);
        case 'clock.offset.set':
          final offset = payload['offset_ms'];
          if (offset is! num || !offset.isFinite) {
            throw const FormatException('Clock offset must be a finite number');
          }
          await setClockOffset(offset.toDouble());
        case 'format.set':
          final width = _positivePlatformInteger(payload['w']);
          final height = _positivePlatformInteger(payload['h']);
          final fps = _positivePlatformInteger(payload['fps']);
          if (width == null || height == null || fps == null) {
            throw const FormatException(
              'Remote format requires positive whole-number width, height, and fps',
            );
          }
          await applyFormat(width, height, fps);
        case 'lut.install':
          await installLut(payload);
        case 'lut.apply':
          await applyLut(payload);
        case 'output.set':
          await applyOutput(payload);
        case 'profile.apply':
          final fields = payload['fields'];
          if (fields is Map) {
            await applyControls(Map<String, dynamic>.from(fields));
          }
      }
    } catch (error) {
      await onError(name, error);
    }
  }

  static int? _positivePlatformInteger(Object? value) {
    if (value is! num ||
        !value.isFinite ||
        value <= 0 ||
        value > 0x7fffffff ||
        value != value.roundToDouble()) {
      return null;
    }
    return value.toInt();
  }
}
