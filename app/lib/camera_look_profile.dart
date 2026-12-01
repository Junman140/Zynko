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
