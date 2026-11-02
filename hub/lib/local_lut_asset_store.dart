import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

/// Hash-addressed local assets used by hub profiles for secure LUT delivery.
class LocalLutAssetStore {
  LocalLutAssetStore(this.directory);

  final Directory directory;

  static Future<LocalLutAssetStore> forApplication() async {
    final documents = await getApplicationDocumentsDirectory();
    final directory = Directory(
      '${documents.path}${Platform.pathSeparator}zynko${Platform.pathSeparator}luts',
    );
    await directory.create(recursive: true);
    return LocalLutAssetStore(directory);
  }

  Future<String> save(Uint8List bytes) async {
    final hash = sha256.convert(bytes).toString();
    await directory.create(recursive: true);
    final file = File(_path(hash));
    if (!await file.exists()) await file.writeAsBytes(bytes, flush: true);
    return hash;
  }

  Future<Uint8List?> load(String hash) async {
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(hash)) return null;
    final file = File(_path(hash));
    if (!await file.exists()) return null;
    final bytes = await file.readAsBytes();
    if (sha256.convert(bytes).toString() != hash) return null;
    return bytes;
  }

  String _path(String hash) =>
      '${directory.path}${Platform.pathSeparator}$hash.cube';
}
