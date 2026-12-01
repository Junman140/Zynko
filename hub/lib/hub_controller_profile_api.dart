part of 'hub_controller.dart';

extension HubControllerProfileApi on HubController {
  Future<ZynkoResult<void>> _applyProfileLut(
    String cameraId,
    HubProfile profile,
    bool enabled,
    double intensity,
  ) async {
    final sha256 = profile.lutSha256;
    if (sha256 == null) return const ZynkoResult<void>.success(null);
    return _cameraLut.applyProfileLut(
      cameraId,
      sha256: sha256,
      enabled: enabled,
      intensity: intensity,
    );
  }

  Stream<List<HubProfile>> get profiles => _profileCatalog.changes;
  List<HubProfile> get profileList => _profileCatalog.profiles;

  Future<ZynkoResult<void>> loadProfiles() => _profileCatalog.load();

  Future<ZynkoResult<void>> saveProfile(
    String name, {
    required Map<String, dynamic> fields,
    String? id,
    String? lutSha256,
  }) =>
      _profileCatalog.save(name, fields: fields, id: id, lutSha256: lutSha256);

  Future<ZynkoResult<void>> setProfileCameraTrims(
    String profileId,
    Map<String, ProfileCameraTrim> cameraTrims,
  ) => _profileCatalog.setCameraTrims(profileId, cameraTrims);

  Future<ZynkoResult<void>> deleteProfile(String id) =>
      _profileCatalog.delete(id);

  Future<ZynkoResult<HubProfileApplicationReport>> applyProfile(
    String profileId, {
    Iterable<String>? cameraIds,
    Iterable<String>? fieldNames,
  }) => _profileApplication.apply(
    profileId,
    cameraIds: cameraIds,
    fieldNames: fieldNames,
  );

  String qrUriFor(String cameraId) {
    final camera = _cameras[cameraId];
    if (camera == null) return '';
    final address =
        'zynko:cam?h=${Uri.encodeComponent(camera.host)}&p=${camera.port}';
    final fingerprint = camera.fingerprint;
    return fingerprint == null
        ? address
        : '$address&fp=${Uri.encodeComponent(fingerprint)}';
  }
}
