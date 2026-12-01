import Foundation
import UIKit

extension CameraShellPlugin {
  func getHealth() async throws -> [String: Any?] {
    healthStatus().mapValues { $0 as Any? }
  }

  private func healthStatus() -> [String: Any] {
    UIDevice.current.isBatteryMonitoringEnabled = true
    let level = UIDevice.current.batteryLevel
    let batteryPercent = level >= 0 ? Int((level * 100).rounded()) : nil
    let thermal = switch ProcessInfo.processInfo.thermalState {
    case .serious: "serious"
    case .critical: "critical"
    case .fair: "fair"
    default: "nominal"
    }
    let charging = UIDevice.current.batteryState == .charging || UIDevice.current.batteryState == .full
    let fileSystem = try? FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory())
    let freeBytes = (fileSystem?[.systemFreeSize] as? NSNumber)?.int64Value
    var warnings: [String] = []
    if !charging, let batteryPercent {
      if batteryPercent <= 10 { warnings.append("Battery critical") }
      else if batteryPercent <= 20 { warnings.append("Battery low") }
    }
    if thermal == "serious" || thermal == "critical" { warnings.append("Thermal \(thermal)") }
    if ProcessInfo.processInfo.isLowPowerModeEnabled { warnings.append("Low Power Mode enabled") }
    return [
      "battery": ["percent": batteryPercent.map { NSNumber(value: $0) } ?? NSNull(), "charging": charging],
      "thermal": thermal,
      "low_power_mode": ProcessInfo.processInfo.isLowPowerModeEnabled,
      "network": ["type": "unknown", "quality": "unknown"],
      "storage_free_mb": freeBytes.map { NSNumber(value: Int($0 / (1024 * 1024))) } ?? NSNull(),
      "warnings": warnings,
    ]
  }
}
