import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

/// Stores imported .cube assets by content hash so looks remain portable and
/// references can be validated after an app restart.
class LocalLookAssetStore {
  LocalLookAssetStore(this.directory);

  final Directory directory;

  static Future<LocalLookAssetStore> forApplication() async {
    final documents = await getApplicationDocumentsDirectory();
    final directory = Directory(
      '${documents.path}${Platform.pathSeparator}zynko${Platform.pathSeparator}looks${Platform.pathSeparator}luts',
    );
    await directory.create(recursive: true);
    return LocalLookAssetStore(directory);
  }

  Future<String> save(Uint8List bytes) async {
    final hash = sha256.convert(bytes).toString();
    await directory.create(recursive: true);
    final file = File(_pathFor(hash));
    if (!await file.exists()) {
      await file.writeAsBytes(bytes, flush: true);
    }
    return hash;
  }

  Future<Uint8List?> load(String hash) async {
    if (!_isSha256(hash)) return null;
    final file = File(_pathFor(hash));
    if (!await file.exists()) return null;
    final bytes = await file.readAsBytes();
    if (sha256.convert(bytes).toString() != hash) return null;
    return bytes;
  }

  String _pathFor(String hash) =>
      '${directory.path}${Platform.pathSeparator}$hash.cube';

  bool _isSha256(String hash) => RegExp(r'^[0-9a-f]{64}$').hasMatch(hash);
}
