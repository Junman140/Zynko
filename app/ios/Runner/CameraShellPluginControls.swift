import Flutter
import AVFoundation
import CoreMedia
import CoreVideo

extension CameraShellPlugin {
  func applyControls(arguments: Any?, result: @escaping FlutterResult) {
    guard let values = arguments as? [String: Any] else {
      result(FlutterError(code: "invalid_controls", message: "Control payload must be a map", details: nil))
      return
    }
    sessionQueue.async {
      let controls = self.lastControlValues.merging(values) { _, newer in newer }
      guard let session = self.captureSession,
            let originalInput = session.inputs.compactMap({ $0 as? AVCaptureDeviceInput }).first else {
        DispatchQueue.main.async {
          result(FlutterError(code: "camera_not_running", message: "Start camera preview before applying controls", details: nil))
        }
        return
      }
      do {
        var device = originalInput.device
        if let requestedLens = controls["lens_id"] as? String, requestedLens != device.uniqueID {
          let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [
              .builtInWideAngleCamera,
              .builtInUltraWideCamera,
              .builtInTelephotoCamera,
              .builtInTrueDepthCamera,
              .builtInDualCamera,
              .builtInDualWideCamera,
              .builtInTripleCamera,
            ],
            mediaType: .video,
            position: .unspecified
          )
          guard let selectedDevice = discovery.devices.first(where: { $0.uniqueID == requestedLens }) else {
            throw CameraShellError.controlUnavailable("Selected lens is not available")
          }
          let selectedInput = try AVCaptureDeviceInput(device: selectedDevice)
          session.beginConfiguration()
          session.removeInput(originalInput)
          if session.canAddInput(selectedInput) {
            session.addInput(selectedInput)
            device = selectedDevice
          } else {
            session.addInput(originalInput)
            session.commitConfiguration()
            throw CameraShellError.controlUnavailable("Selected lens could not be configured")
          }
          session.commitConfiguration()
        }
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }

        let requestedWidth = (controls["format_w"] as? NSNumber)?.int32Value
        let requestedHeight = (controls["format_h"] as? NSNumber)?.int32Value
        let requestedFps = (controls["fps"] as? NSNumber)?.doubleValue
        if requestedWidth != nil || requestedHeight != nil {
          guard let requestedWidth, let requestedHeight else {
            throw CameraShellError.controlUnavailable("Both format width and height are required")
          }
          guard let selectedFormat = device.formats.first(where: { format in
            let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            guard dimensions.width == requestedWidth, dimensions.height == requestedHeight else { return false }
            guard let requestedFps else { return true }
            return format.videoSupportedFrameRateRanges.contains {
              requestedFps >= $0.minFrameRate && requestedFps <= $0.maxFrameRate
            }
          }) else {
            throw CameraShellError.controlUnavailable("Selected format/fps is not supported by this lens")
          }
          device.activeFormat = selectedFormat
        }
        if let requestedFps {
          let frameDuration = CMTime(value: 1, timescale: CMTimeScale(requestedFps.rounded()))
          device.activeVideoMinFrameDuration = frameDuration
          device.activeVideoMaxFrameDuration = frameDuration
        }

        let activeFormat = device.activeFormat
        let manualExposure = controls["exposure_mode"] as? String == "manual" ||
          controls["iso"] != nil || controls["shutter_us"] != nil
        if controls["exposure_mode"] as? String == "auto" {
          let mode: AVCaptureDevice.ExposureMode = device.isExposureModeSupported(.continuousAutoExposure)
            ? .continuousAutoExposure
            : .autoExpose
          device.exposureMode = mode
        } else if manualExposure {
          guard device.isExposureModeSupported(.custom) else {
            throw CameraShellError.controlUnavailable("Manual exposure is unavailable")
          }
          let isoRange = Double(activeFormat.minISO)...Double(activeFormat.maxISO)
          let iso = Float((controls["iso"] as? NSNumber)?.doubleValue ?? Double(device.iso))
            .clamped(to: Float(isoRange.lowerBound)...Float(isoRange.upperBound))
          let minimumDuration = CMTimeGetSeconds(activeFormat.minExposureDuration)
          let maximumDuration = CMTimeGetSeconds(activeFormat.maxExposureDuration)
          let requestedDuration = ((controls["shutter_us"] as? NSNumber)?.doubleValue ??
            CMTimeGetSeconds(device.exposureDuration) * 1_000_000) / 1_000_000
          let seconds = requestedDuration.clamped(to: minimumDuration...maximumDuration)
          let duration = CMTime(seconds: seconds, preferredTimescale: 1_000_000_000)
          device.setExposureModeCustom(duration: duration, iso: iso, completionHandler: nil)
        }

        if let bias = controls["ev"] as? NSNumber,
           device.exposureMode != .custom {
          device.setExposureTargetBias(
            Float(bias.doubleValue).clamped(
              to: device.minExposureTargetBias...device.maxExposureTargetBias
            ),
            completionHandler: nil
          )
        }
        if let exposureLock = controls["ae_lock"] as? Bool, exposureLock,
           device.isExposureModeSupported(.locked) {
          device.exposureMode = .locked
        }

        switch controls["focus_mode"] as? String {
        case "auto":
          if device.isFocusModeSupported(.continuousAutoFocus) {
            device.focusMode = .continuousAutoFocus
          } else if device.isFocusModeSupported(.autoFocus) {
            device.focusMode = .autoFocus
          }
        case "locked":
          if device.isFocusModeSupported(.locked) { device.focusMode = .locked }
        case "manual":
          guard device.isFocusModeSupported(.locked) else {
            throw CameraShellError.controlUnavailable("Manual focus is unavailable")
          }
          let position = Float((controls["focus_distance"] as? NSNumber)?.doubleValue ?? 0.5)
            .clamped(to: 0.0...1.0)
          device.setFocusModeLocked(lensPosition: position, completionHandler: nil)
        default:
          if let position = controls["focus_distance"] as? NSNumber,
             device.isFocusModeSupported(.locked) {
            device.setFocusModeLocked(
              lensPosition: Float(position.doubleValue).clamped(to: 0.0...1.0),
              completionHandler: nil
            )
          }
        }
        if let x = controls["tap_x"] as? NSNumber,
           let y = controls["tap_y"] as? NSNumber {
          if device.isFocusPointOfInterestSupported,
             device.isFocusModeSupported(.autoFocus) {
            device.focusPointOfInterest = CGPoint(
              x: x.doubleValue.clamped(to: 0.0...1.0),
              y: y.doubleValue.clamped(to: 0.0...1.0)
            )
            device.focusMode = .autoFocus
          }
          if device.isExposurePointOfInterestSupported {
            device.exposurePointOfInterest = CGPoint(
              x: x.doubleValue.clamped(to: 0.0...1.0),
              y: y.doubleValue.clamped(to: 0.0...1.0)
            )
          }
        }

        switch controls["white_balance_mode"] as? String {
        case "auto":
          if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
            device.whiteBalanceMode = .continuousAutoWhiteBalance
          } else if device.isWhiteBalanceModeSupported(.autoWhiteBalance) {
            device.whiteBalanceMode = .autoWhiteBalance
          }
        case "locked":
          if device.isWhiteBalanceModeSupported(.locked) { device.whiteBalanceMode = .locked }
        case "manual":
          guard device.isWhiteBalanceModeSupported(.locked) else {
            throw CameraShellError.controlUnavailable("Manual white balance is unavailable")
          }
          let temperature = Float((controls["wb_kelvin"] as? NSNumber)?.doubleValue ?? 5600)
          let target = AVCaptureDevice.WhiteBalanceTemperatureAndTintValues(
            temperature: temperature,
            tint: 0
          )
          let requestedGains = device.deviceWhiteBalanceGains(for: target)
          let maximum = device.maxWhiteBalanceGain
          let gains = AVCaptureDevice.WhiteBalanceGains(
            redGain: requestedGains.redGain.clamped(to: 1.0...maximum),
            greenGain: requestedGains.greenGain.clamped(to: 1.0...maximum),
            blueGain: requestedGains.blueGain.clamped(to: 1.0...maximum)
          )
          device.setWhiteBalanceModeLocked(with: gains, completionHandler: nil)
        default:
          break
        }

        if let zoom = controls["zoom"] as? NSNumber {
          device.videoZoomFactor = CGFloat(zoom.doubleValue).clamped(
            to: device.minAvailableVideoZoomFactor...device.maxAvailableVideoZoomFactor
          )
        }
        if let stabilize = controls["stabilization"] as? Bool,
           let connection = self.videoOutput?.connection(with: .video),
           connection.isVideoStabilizationSupported {
          connection.preferredVideoStabilizationMode = stabilize ? .standard : .off
        }

        let whiteBalance = device.temperatureAndTintValues(for: device.deviceWhiteBalanceGains)
        var applied: [String: Any] = [
          "iso": Double(device.iso),
          "shutter_us": CMTimeGetSeconds(device.exposureDuration) * 1_000_000,
          "ev": Double(device.exposureTargetBias),
          "focus_distance": Double(device.lensPosition),
          "wb_kelvin": Double(whiteBalance.temperature),
          "zoom": Double(device.videoZoomFactor),
          "lens_id": device.uniqueID,
        ]
        let outputDimensions = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
        applied["format_w"] = Int(outputDimensions.width)
        applied["format_h"] = Int(outputDimensions.height)
        if let requestedFps { applied["fps"] = Int(requestedFps.rounded()) }
        if let connection = self.videoOutput?.connection(with: .video) {
          applied["stabilization"] = connection.preferredVideoStabilizationMode != .off
        }
        self.lastControlValues = controls.filter { !["tap_x", "tap_y", "force"].contains($0.key) }
        DispatchQueue.main.async { result(applied) }
      } catch {
        DispatchQueue.main.async {
          result(self.operationFailure(
            code: "camera_control_failed",
            safeMessage: "Unable to apply camera controls. Check the values and try again.",
            error: error
          ))
        }
      }
    }
  }

}
