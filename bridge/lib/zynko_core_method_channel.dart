import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'zynko_core_platform_interface.dart';

/// An implementation of [ZynkoCorePlatform] that uses method channels.
class MethodChannelZynkoCore extends ZynkoCorePlatform {
  /// The method channel used to interact with the native platform.
  @visibleForTesting
  final methodChannel = const MethodChannel('zynko_core');

  @override
  Future<String?> getPlatformVersion() async {
    final version = await methodChannel.invokeMethod<String>(
      'getPlatformVersion',
    );
    return version;
  }
}
