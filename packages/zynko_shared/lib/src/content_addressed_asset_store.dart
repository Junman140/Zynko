import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

/// Stores immutable assets by their SHA-256 digest.
///
/// Callers choose a directory and extension so existing application data
/// layouts remain stable while the integrity and file operations stay shared.
class ContentAddressedAssetStore {
  ContentAddressedAssetStore(this.directory, {this.extension = 'bin'}) {
    if (!RegExp(r'^[a-zA-Z0-9]{1,10}$').hasMatch(extension)) {
      throw ArgumentError.value(
        extension,
        'extension',
        'Invalid file extension',
      );
    }
  }

  final Directory directory;
  final String extension;

  static Future<Directory> applicationDirectory(
    List<String> pathSegments,
  ) async {
    final documents = await getApplicationDocumentsDirectory();
    final path = pathSegments.fold<String>(documents.path, (base, segment) {
      if (segment.isEmpty || segment == '.' || segment == '..') {
        throw ArgumentError.value(segment, 'pathSegments', 'Invalid segment');
      }
      return '$base${Platform.pathSeparator}$segment';
    });
    final directory = Directory(path);
    await directory.create(recursive: true);
    return directory;
  }

  static Future<ContentAddressedAssetStore> forApplication({
    required List<String> pathSegments,
    String extension = 'bin',
  }) async => ContentAddressedAssetStore(
    await applicationDirectory(pathSegments),
    extension: extension,
  );

  Future<String> save(Uint8List bytes) async {
    final hash = sha256.convert(bytes).toString();
    await directory.create(recursive: true);
    final file = File(_path(hash));
    if (await file.exists()) {
      final existing = await file.readAsBytes();
      if (sha256.convert(existing).toString() == hash) return hash;
    }
    await file.writeAsBytes(bytes, flush: true);
    return hash;
  }

  Future<Uint8List?> load(String hash) async {
    if (!isSha256(hash)) return null;
    final file = File(_path(hash));
    if (!await file.exists()) return null;
    final bytes = await file.readAsBytes();
    return sha256.convert(bytes).toString() == hash ? bytes : null;
  }

  static bool isSha256(String value) =>
      RegExp(r'^[0-9a-f]{64}$').hasMatch(value);

  String _path(String hash) =>
      '${directory.path}${Platform.pathSeparator}$hash.$extension';
}
