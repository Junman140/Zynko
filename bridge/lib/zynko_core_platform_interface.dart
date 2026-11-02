import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import 'zynko_core_method_channel.dart';

abstract class ZynkoCorePlatform extends PlatformInterface {
  /// Constructs a ZynkoCorePlatform.
  ZynkoCorePlatform() : super(token: _token);

  static final Object _token = Object();

  static ZynkoCorePlatform _instance = MethodChannelZynkoCore();

  /// The default instance of [ZynkoCorePlatform] to use.
  ///
  /// Defaults to [MethodChannelZynkoCore].
  static ZynkoCorePlatform get instance => _instance;

  /// Platform-specific implementations should set this with their own
  /// platform-specific class that extends [ZynkoCorePlatform] when
  /// they register themselves.
  static set instance(ZynkoCorePlatform instance) {
    PlatformInterface.verifyToken(instance, _token);
    _instance = instance;
  }

  Future<String?> getPlatformVersion() {
    throw UnimplementedError('platformVersion() has not been implemented.');
  }
}
