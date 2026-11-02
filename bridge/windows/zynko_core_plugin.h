#ifndef FLUTTER_PLUGIN_ZYNKO_CORE_PLUGIN_H_
#define FLUTTER_PLUGIN_ZYNKO_CORE_PLUGIN_H_

#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>

#include <memory>

namespace zynko_core {

class ZynkoCorePlugin : public flutter::Plugin {
 public:
  static void RegisterWithRegistrar(flutter::PluginRegistrarWindows *registrar);

  ZynkoCorePlugin();

  virtual ~ZynkoCorePlugin();

  // Disallow copy and assign.
  ZynkoCorePlugin(const ZynkoCorePlugin&) = delete;
  ZynkoCorePlugin& operator=(const ZynkoCorePlugin&) = delete;

  // Called when a method is called on this plugin's channel from Dart.
  void HandleMethodCall(
      const flutter::MethodCall<flutter::EncodableValue> &method_call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
};

}  // namespace zynko_core

#endif  // FLUTTER_PLUGIN_ZYNKO_CORE_PLUGIN_H_
