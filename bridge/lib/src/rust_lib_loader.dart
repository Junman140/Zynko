import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;

import 'rust/frb_generated.dart';

/// Initializes the Rust bridge, locating the bundled library in Linux builds.
Future<void> initializeRustLib() async {
  if (Platform.isLinux) {
    final executableDirectory = Directory(
      Platform.resolvedExecutable,
    ).parent.path;
    final candidates = [
      '$executableDirectory/lib/libzynko_ffi.so',
      '$executableDirectory/libzynko_ffi.so',
    ];
    for (final candidate in candidates) {
      if (File(candidate).existsSync()) {
        await RustLib.init(externalLibrary: ExternalLibrary.open(candidate));
        return;
      }
    }
  }
  await RustLib.init();
}
