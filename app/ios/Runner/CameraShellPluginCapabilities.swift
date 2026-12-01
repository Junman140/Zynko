import AVFoundation
import Flutter
import UIKit

extension CameraShellPlugin {
  func getCapabilities() async throws -> [String: Any?] {
    try await withCheckedThrowingContinuation { continuation in
      getCapabilities { result in
        if let flutterError = result as? FlutterError {
          continuation.resume(
            throwing: PigeonError(
              code: flutterError.code,
              message: flutterError.message,
              details: nil
            )
          )
        } else if let values = result as? [String: Any?] {
          continuation.resume(returning: values)
        } else {
          continuation.resume(
            throwing: PigeonError(
              code: "invalid_capabilities",
              message: "Camera returned no capabilities",
              details: nil
            )
          )
        }
      }
    }
  }

  private func getCapabilities(result: @escaping FlutterResult) {
    guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
      result(FlutterError(code: "permission_denied", message: "Camera permission is required to inspect device capabilities", details: nil))
      return
    }
    sessionQueue.async {
      do {
        let inventory = try self.makeCapabilityInventory()
        DispatchQueue.main.async { result(inventory) }
      } catch {
        DispatchQueue.main.async {
          result(self.operationFailure(
            code: "capability_read_failed",
            safeMessage: "Unable to read camera capabilities. Try again.",
            error: error
          ))
        }
      }
    }
  }

  private func makeCapabilityInventory() throws -> [String: Any] {
    let types: [AVCaptureDevice.DeviceType] = [
      .builtInWideAngleCamera,
      .builtInUltraWideCamera,
      .builtInTelephotoCamera,
      .builtInTrueDepthCamera,
      .builtInDualCamera,
      .builtInDualWideCamera,
      .builtInTripleCamera,
    ]
    let discovery = AVCaptureDevice.DiscoverySession(
      deviceTypes: types,
      mediaType: .video,
      position: .unspecified
    )
    let devices = discovery.devices
    guard !devices.isEmpty else { throw CameraShellError.noCamera }
    let primary = devices.first(where: { $0.position == .back }) ?? devices[0]
    let orderedDevices = [primary] + devices.filter { $0.uniqueID != primary.uniqueID }

    let lenses: [[String: Any]] = orderedDevices.map { device in
      let facing: String
      switch device.position {
      case .back: facing = "back"
      case .front: facing = "front"
      default: facing = "external"
      }
      return [
        "id": device.uniqueID,
        "facing": facing,
        "zoom": [
          Double(device.minAvailableVideoZoomFactor),
          Double(device.maxAvailableVideoZoomFactor),
        ],
      ]
    }

    var formatBySize: [String: [String: Any]] = [:]
    var ratesBySize: [String: Set<Int>] = [:]
    var formatsByLens: [String: [[String: Any]]] = [:]
    var rawFrameRanges: [[String: Any]] = []
    let commonRates = [24, 25, 30, 50, 60]
    for device in orderedDevices {
      var lensFormatBySize: [String: [String: Any]] = [:]
      var lensRatesBySize: [String: Set<Int>] = [:]
      for format in device.formats {
        let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        let key = "\(dimensions.width)x\(dimensions.height)"
        lensFormatBySize[key] = ["w": Int(dimensions.width), "h": Int(dimensions.height)]
        formatBySize[key] = ["w": Int(dimensions.width), "h": Int(dimensions.height)]
        for range in format.videoSupportedFrameRateRanges {
          let minimum = range.minFrameRate
          let maximum = range.maxFrameRate
          rawFrameRanges.append([
            "camera_id": device.uniqueID,
            "w": Int(dimensions.width),
            "h": Int(dimensions.height),
            "min_fps": minimum,
            "max_fps": maximum,
          ])
          let available = commonRates.filter {
            Double($0) >= minimum && Double($0) <= maximum
          }
          lensRatesBySize[key, default: []].formUnion(
            available.isEmpty ? [Int(maximum.rounded())] : available
          )
          ratesBySize[key, default: []].formUnion(
            available.isEmpty ? [Int(maximum.rounded())] : available
          )
        }
      }
      formatsByLens[device.uniqueID] = lensFormatBySize.keys.sorted().compactMap { key in
        guard var format = lensFormatBySize[key] else { return nil }
        format["fps"] = (lensRatesBySize[key] ?? []).sorted()
        return format
      }
    }
    let formats: [[String: Any]] = formatBySize.keys.sorted().compactMap { key in
      guard var format = formatBySize[key] else { return nil }
      format["fps"] = (ratesBySize[key] ?? []).sorted()
      return format
    }

    let activeFormat = primary.activeFormat
    let exposureMinimum = CMTimeGetSeconds(activeFormat.minExposureDuration)
    let exposureMaximum = CMTimeGetSeconds(activeFormat.maxExposureDuration)
    let hasManualWhiteBalance = primary.isWhiteBalanceModeSupported(.locked)
    let kelvinRange: [Double] = hasManualWhiteBalance ? [2500.0, 10000.0] : [5600.0, 5600.0]
    let capabilityPayload: [String: Any] = [
      "lenses": lenses,
      "iso": [Double(activeFormat.minISO), Double(activeFormat.maxISO)],
      "shutter_us": [exposureMinimum * 1_000_000, exposureMaximum * 1_000_000],
      "ev": [Double(primary.minExposureTargetBias), Double(primary.maxExposureTargetBias), 0.1],
      "wb_kelvin": kelvinRange,
      "manual_focus": primary.isFocusModeSupported(.locked),
      "formats": formats,
      "outputs": ["ndi": true, "ndi_hx": false, "usb_video": false],
    ]
    return [
      "hardware_label": "AVFoundation",
      "platform": "ios",
      "device_model": UIDevice.current.model,
      "system_version": UIDevice.current.systemVersion,
      "primary_camera_id": primary.uniqueID,
      "frame_rate_ranges": rawFrameRanges,
      "formats_by_lens": formatsByLens,
      "manual_awb_gains": hasManualWhiteBalance,
      "focus_distance_max": 1.0,
      "ae_lock_available": primary.isExposureModeSupported(.locked),
      "awb_lock_available": primary.isWhiteBalanceModeSupported(.locked),
      "tap_to_focus_available": primary.isFocusPointOfInterestSupported,
      "stabilization_available": false,
      "capabilities": capabilityPayload,
    ]
  }

}
