#include "include/zynko_core/zynko_core_plugin_c_api.h"

#include <flutter/plugin_registrar_windows.h>

#include "zynko_core_plugin.h"

void ZynkoCorePluginCApiRegisterWithRegistrar(
    FlutterDesktopPluginRegistrarRef registrar) {
  zynko_core::ZynkoCorePlugin::RegisterWithRegistrar(
      flutter::PluginRegistrarManager::GetInstance()
          ->GetRegistrar<flutter::PluginRegistrarWindows>(registrar));
}
