import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:camera_app/local_look_asset_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('LUT assets are stored and resolved by content hash', () async {
    final directory = await Directory.systemTemp.createTemp('zynko-looks-');
    addTearDown(() => directory.delete(recursive: true));
    final store = LocalLookAssetStore(directory);
    final bytes = Uint8List.fromList(utf8.encode('LUT_3D_SIZE 17\nasset'));

    final hash = await store.save(bytes);

    expect(hash, matches(RegExp(r'^[0-9a-f]{64}$')));
    expect(await store.load(hash), bytes);
    expect(await store.load('../$hash'), isNull);

    await File('${directory.path}/$hash.cube').writeAsString('corrupt');
    expect(await store.load(hash), isNull);
  });
}
