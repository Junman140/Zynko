class ProfileCameraTrim {
  const ProfileCameraTrim({this.evOffset = 0, this.wbKelvinOffset = 0});

  final double evOffset;
  final double wbKelvinOffset;

  bool get isZero => evOffset == 0 && wbKelvinOffset == 0;

  factory ProfileCameraTrim.fromJson(Map<String, dynamic> json) {
    final evOffset = (json['ev_offset'] as num?)?.toDouble() ?? 0;
    final wbKelvinOffset = (json['wb_kelvin_offset'] as num?)?.toDouble() ?? 0;
    return ProfileCameraTrim(
      evOffset: evOffset.isFinite ? evOffset.clamp(-3, 3).toDouble() : 0,
      wbKelvinOffset: wbKelvinOffset.isFinite
          ? wbKelvinOffset.clamp(-1500, 1500).toDouble()
          : 0,
    );
  }

  Map<String, dynamic> toJson() => {
    'ev_offset': evOffset,
    'wb_kelvin_offset': wbKelvinOffset,
  };
}

class HubProfile {
  const HubProfile({
    required this.id,
    required this.name,
    required this.fields,
    required this.updatedAt,
    this.lutSha256,
    this.cameraTrims = const {},
  });

  final String id;
  final String name;
  final Map<String, dynamic> fields;
  final DateTime updatedAt;
  final String? lutSha256;
  final Map<String, ProfileCameraTrim> cameraTrims;

  factory HubProfile.fromJson(Map<String, dynamic> json) => HubProfile(
    id:
        json['id']?.toString() ??
        'profile-${DateTime.now().microsecondsSinceEpoch}',
    name: json['name']?.toString() ?? 'Untitled profile',
    fields: Map<String, dynamic>.from(
      (json['fields'] as Map<String, dynamic>? ?? const <String, dynamic>{}),
    ),
    updatedAt:
        DateTime.tryParse(json['updatedAt']?.toString() ?? '') ??
        DateTime.now(),
    lutSha256: json['lutSha256']?.toString(),
    cameraTrims: {
      for (final entry
          in (json['cameraTrims'] as Map<String, dynamic>? ??
                  const <String, dynamic>{})
              .entries)
        if (entry.value is Map<String, dynamic>)
          entry.key: ProfileCameraTrim.fromJson(
            entry.value as Map<String, dynamic>,
          ),
    },
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'fields': fields,
    'updatedAt': updatedAt.toIso8601String(),
    if (lutSha256 != null) 'lutSha256': lutSha256,
    if (cameraTrims.isNotEmpty)
      'cameraTrims': {
        for (final entry in cameraTrims.entries)
          entry.key: entry.value.toJson(),
      },
  };
}
