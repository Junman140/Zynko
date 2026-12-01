/// Owns program-output configuration and its switcher state notifications.
class HubProgramOutputService {
  HubProgramOutputService({
    required String initialName,
    String initialFormat = '720p30',
    String initialPath = 'NDI + localhost',
    required this.canAct,
    required this.recordAction,
    required this.emit,
    required this.broadcast,
  }) : name = initialName,
       format = initialFormat,
       path = initialPath;

  final bool Function(String? controllerId) canAct;
  final void Function(String source, {required String action}) recordAction;
  final void Function() emit;
  final void Function(String source) broadcast;

  String name;
  String format;
  String path;
  bool requested = false;

  void resetDefaults(String hostName) {
    name = hostName;
    format = '720p30';
    path = 'NDI + localhost';
  }

  void setRequested(bool value) {
    if (requested == value) return;
    requested = value;
    broadcast('hub');
  }

  void update({
    String? name,
    String? format,
    String? path,
    String? controllerId,
  }) {
    if (!canAct(controllerId)) return;
    this.name = _nonEmpty(name) ?? this.name;
    this.format = _nonEmpty(format) ?? this.format;
    this.path = _nonEmpty(path) ?? this.path;
    recordAction(controllerId ?? 'hub', action: 'program-output-settings');
    emit();
    broadcast(controllerId ?? 'hub');
  }

  String? _nonEmpty(String? value) {
    final trimmed = value?.trim();
    return trimmed == null || trimmed.isEmpty ? null : trimmed;
  }
}
