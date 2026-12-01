part of 'main.dart';

extension _CameraMonitorLookActions on _CameraMonitorScreenState {
  Future<void> _loadSavedLooks() async {
    final snapshot = await _lookLibrary.load();
    if (!mounted) return;
    _applySetState(() => _savedLooks = snapshot.profiles);
    final activeHash = snapshot.activeLutSha256;
    if (activeHash == null) return;
    switch (snapshot.restoreIssue) {
      case CameraLookRestoreIssue.assetUnavailable:
        _showNotice('The saved color look is unavailable.');
        return;
      case CameraLookRestoreIssue.invalidAsset:
        _showNotice('Could not restore the saved color look.');
        return;
      case null:
        break;
    }
    final lut = snapshot.activeLut;
    if (lut == null) return;
    _activeLutSha256 = activeHash;
    final runtime = ref.read(cameraRuntimeProvider.notifier);
    runtime.setCubeLut(lut, enabled: snapshot.lutEnabled);
    runtime.setLutIntensity(snapshot.lutIntensity);
  }

  void _showNotice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
      );
  }

  Future<void> _persistSavedLooks() async {
    await _lookLibrary.saveProfiles(_savedLooks);
  }

  Future<void> _saveCurrentLook() async {
    final current = ref.read(cameraRuntimeProvider);
    final controller = TextEditingController(
      text: 'Look ${_savedLooks.length + 1}',
    );
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Save current look'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Look name'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(null),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty || !mounted) return;
    final profile = CameraLookProfile(
      name: name,
      settings: {
        ...current.actualValues,
        'lut_enabled': current.lutEnabled,
        'lut_intensity': current.lutIntensity,
      },
      lutSha256: _activeLutSha256,
    );
    final next = [..._savedLooks];
    final index = next.indexWhere((entry) => entry.name == profile.name);
    if (index >= 0) {
      next[index] = profile;
    } else {
      next.add(profile);
    }
    _applySetState(() => _savedLooks = next);
    await _persistSavedLooks();
    _showNotice('Look saved.');
  }

  Future<void> _applySavedLook(CameraLookProfile profile) =>
      _lookApplication.apply(profile);

  Future<void> _deleteSavedLook(CameraLookProfile profile) async {
    final next = _savedLooks
        .where((entry) => entry.name != profile.name)
        .toList();
    _applySetState(() => _savedLooks = next);
    await _persistSavedLooks();
  }
}
