import Flutter
import UIKit

extension CameraShellPlugin {
  func usbDisplayStatus() -> [String: Any] {
    let connected = UIScreen.screens.count > 1
    return [
      "available": false,
      "supported": false,
      "mode": "1080p",
      "connected": connected,
      "running": false,
      "reason": connected ? "External display detected, but the clean-output renderer is not integrated" : "No external display connected",
    ]
  }

  func startUsbCleanOutputStatus() -> [String: Any] {
    var status = usbDisplayStatus()
    status["reason"] = status["connected"] as? Bool == true
      ? "External display detected, but the clean-output renderer is not integrated"
      : "No external display connected"
    return status
  }

  func stopUsbCleanOutputStatus() -> [String: Any] {
    ["running": false, "available": false, "supported": false, "connected": UIScreen.screens.count > 1]
  }

  func openExternalURL(
    _ value: String,
    errorCode: String,
    result: @escaping FlutterResult
  ) {
    guard let url = URL(string: value) else {
      result(FlutterError(code: errorCode, message: "The requested URL is invalid", details: nil))
      return
    }
    UIApplication.shared.open(url) { opened in
      if opened {
        result(nil)
      } else {
        result(FlutterError(code: errorCode, message: "Unable to open the requested URL", details: nil))
      }
    }
  }
}
