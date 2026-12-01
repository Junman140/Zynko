import 'clock_sync.dart';

/// A camera the hub has discovered and/or connected to.
class HubCamera {
  HubCamera({
    required this.cameraId,
    required this.name,
    required this.host,
    required this.port,
    required this.source,
    required this.model,
    required this.platform,
    required this.proto,
    required this.paired,
    this.secure = false,
    this.batteryPercent,
    this.thermal,
    this.networkQuality,
    this.outputStatus,
    this.warning,
    this.profileResult,
    this.tally = 'off',
    this.identify = false,
    this.lastStateChangeAt,
    this.lastStateSource,
    this.capabilitiesJson,
    this.outputJson,
    this.formatJson,
    this.lutSha256,
    this.lutStatus,
    this.fingerprint,
    this.clockSync,
  });

  final String cameraId;
  final String name;
  final String host;
  final int port;
  final String source;
  final String model;
  final String platform;
  final int proto;
  final bool paired;
  final bool secure;
  final String? fingerprint;
  final ClockSyncEstimate? clockSync;
  final int? batteryPercent;
  final String? thermal;
  final String? networkQuality;
  final String? outputStatus;
  final String? warning;
  final String? profileResult;
  final String tally;
  final bool identify;
  final DateTime? lastStateChangeAt;
  final String? lastStateSource;
  String? capabilitiesJson;
  String? outputJson;
  String? formatJson;
  String? lutSha256;
  String? lutStatus;

  String get lastStateChangeLabel {
    if (lastStateChangeAt == null) return 'No state change yet';
    final time = lastStateChangeAt!.toLocal();
    return 'Updated ${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
  }

  String get telemetrySummary {
    final parts = <String>[];
    if (batteryPercent != null) parts.add('Battery $batteryPercent%');
    if (outputStatus != null) parts.add('Output $outputStatus');
    if (networkQuality != null) parts.add('Network $networkQuality');
    if (thermal != null) parts.add('Thermal $thermal');
    if (warning != null) parts.add(warning!);
    if (parts.isEmpty) return 'Waiting for telemetry';
    return parts.join(' • ');
  }

  BigInt? linkHandle;
  String? linkError;
  String? stateJson;
  String? token;
  String? pinnedFingerprint;

  String get endpoint => '$host:$port';

  /// True when the Hub supports this camera's protocol version. The Hub accepts
  /// its current wire version and the immediately previous numbered version.
  bool isProtocolCompatible(int hubProto) =>
      hubProto > 0 &&
      proto >= (hubProto - 1).clamp(1, hubProto) &&
      proto <= hubProto;

  HubCamera copyWith({
    BigInt? handle,
    bool clearHandle = false,
    String? error,
    bool clearError = false,
    String? state,
    bool clearState = false,
    String? capabilities,
    bool clearCapabilities = false,
    String? output,
    bool clearOutput = false,
    String? format,
    bool clearFormat = false,
    String? lutHash,
    String? newLutStatus,
    bool? paired,
    bool? secure,
    String? fingerprint,
    String? token,
    bool clearToken = false,
    String? pinnedFingerprint,
    bool clearPinnedFingerprint = false,
    int? proto,
    int? batteryPercent,
    bool clearBatteryPercent = false,
    String? thermal,
    bool clearThermal = false,
    String? networkQuality,
    bool clearNetworkQuality = false,
    String? outputStatus,
    bool clearOutputStatus = false,
    String? warning,
    bool clearWarning = false,
    String? profileResult,
    bool clearProfileResult = false,
    String? tally,
    bool clearTally = false,
    bool? identify,
    bool clearIdentify = false,
    DateTime? lastStateChangeAt,
    bool clearLastStateChangeAt = false,
    String? lastStateSource,
    bool clearLastStateSource = false,
    ClockSyncEstimate? clockSync,
    bool clearClockSync = false,
  }) =>
      HubCamera(
          cameraId: cameraId,
          name: name,
          host: host,
          port: port,
          source: source,
          model: model,
          platform: platform,
          proto: proto ?? this.proto,
          paired: paired ?? this.paired,
          secure: secure ?? this.secure,
          fingerprint: fingerprint ?? this.fingerprint,
          clockSync: clearClockSync ? null : clockSync ?? this.clockSync,
          batteryPercent: clearBatteryPercent
              ? batteryPercent
              : batteryPercent ?? this.batteryPercent,
          thermal: clearThermal ? thermal : thermal ?? this.thermal,
          networkQuality: clearNetworkQuality
              ? networkQuality
              : networkQuality ?? this.networkQuality,
          outputStatus: clearOutputStatus
              ? outputStatus
              : outputStatus ?? this.outputStatus,
          warning: clearWarning ? warning : warning ?? this.warning,
          profileResult: clearProfileResult
              ? profileResult
              : profileResult ?? this.profileResult,
          tally: clearTally ? tally ?? 'off' : tally ?? this.tally,
          identify: clearIdentify
              ? identify ?? false
              : identify ?? this.identify,
          lastStateChangeAt: clearLastStateChangeAt
              ? null
              : lastStateChangeAt ?? this.lastStateChangeAt,
          lastStateSource: clearLastStateSource
              ? null
              : lastStateSource ?? this.lastStateSource,
        )
        ..linkHandle = clearHandle ? null : handle ?? linkHandle
        ..linkError = clearError ? null : error ?? linkError
        ..stateJson = clearState ? null : state ?? stateJson
        ..capabilitiesJson = clearCapabilities
            ? null
            : capabilities ?? capabilitiesJson
        ..outputJson = clearOutput ? null : output ?? outputJson
        ..formatJson = clearFormat ? null : format ?? formatJson
        ..lutSha256 = lutHash ?? lutSha256
        ..lutStatus = newLutStatus ?? lutStatus
        ..token = clearToken ? null : token ?? this.token
        ..pinnedFingerprint = clearPinnedFingerprint
            ? null
            : pinnedFingerprint ?? this.pinnedFingerprint;
}
