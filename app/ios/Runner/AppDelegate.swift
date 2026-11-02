import Flutter
import AVFoundation
import CoreImage
import CoreVideo
import Metal
import UIKit
import Foundation
import Darwin

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "CameraShellPlugin")
    CameraShellPlugin.register(with: registrar!)
  }
}

private final class CameraShellPlugin: NSObject, FlutterPlugin {
  private let channel: FlutterMethodChannel
  private let textureRegistry: FlutterTextureRegistry
  private let sessionQueue = DispatchQueue(label: "dev.zynko.camera.capture")
  private let videoQueue = DispatchQueue(label: "dev.zynko.camera.frames")
  private var captureSession: AVCaptureSession?
  private var videoOutput: AVCaptureVideoDataOutput?
  private var frameTexture: CameraFrameTexture?
  private var textureId: Int64?
  private var lastControlValues: [String: Any] = [:]
  private var flatMonitor = false
  private var currentLut: CameraLutState?
  private var observers: [NSObjectProtocol] = []
  private var audioEngine: AVAudioEngine?
  private var audioInputGain: Float = 1.0
  private var audioRunning = false
  private let ndiLock = NSLock()
  private var ndiSender: ZynkoNdiSender?
  private var ndiSourceName = "Zynko-Camera"
  private var ndiMode = "full"
  private var ndiClockOffsetMs = 0.0
  private var shouldResumeNdiAfterBackground = false

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "dev.zynko/camera_shell",
      binaryMessenger: registrar.messenger()
    )
    let instance = CameraShellPlugin(registrar: registrar, channel: channel)
    registrar.addMethodCallDelegate(instance, channel: channel)
  }

  private init(registrar: FlutterPluginRegistrar, channel: FlutterMethodChannel) {
    self.textureRegistry = registrar.textures()
    self.channel = channel
    super.init()
    observeCaptureLifecycle()
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "requestPermissions":
      requestPermissions(result: result)
    case "startPreview":
      startPreview(result: result)
    case "getCapabilities":
      getCapabilities(result: result)
    case "applyControls":
      applyControls(arguments: call.arguments, result: result)
    case "stopPreview":
      stopPreview(arguments: call.arguments, result: result)
    case "setKeepScreenOn":
      let arguments = call.arguments as? [String: Any]
      UIApplication.shared.isIdleTimerDisabled = arguments?["enabled"] as? Bool ?? false
      result(nil)
    case "setFlatMonitor":
      let arguments = call.arguments as? [String: Any]
      flatMonitor = arguments?["enabled"] as? Bool ?? false
      frameTexture?.setFlatMonitor(flatMonitor)
      result(nil)
    case "setCubeLut":
      setCubeLut(arguments: call.arguments, result: result)
    case "setLutEnabled":
      let arguments = call.arguments as? [String: Any]
      let enabled = arguments?["enabled"] as? Bool ?? false
      currentLut?.enabled = enabled
      frameTexture?.setLut(currentLut)
      result(nil)
    case "setLutIntensity":
      let arguments = call.arguments as? [String: Any]
      let intensity = (arguments?["intensity"] as? NSNumber)?.doubleValue ?? 1
      currentLut?.intensity = intensity.clamped(to: 0.0...1.0)
      frameTexture?.setLut(currentLut)
      result(nil)
    case "setOverlay":
      result(nil)
    case "getAudioDevices":
      result([
        ["id": -1, "name": "Default", "type": "default"]
      ])
    case "startAudio":
      startAudio(arguments: call.arguments, result: result)
    case "stopAudio":
      stopAudio(result: result)
    case "setAudioDevice":
      result(nil)
    case "setAudioGain":
      let arguments = call.arguments as? [String: Any]
      audioInputGain = Float((arguments?["gain"] as? NSNumber)?.doubleValue ?? 1.0)
      result(nil)
    case "getAudioStatus":
      result([
        "running": audioRunning,
        "sample_rate": 48000,
        "gain": Double(audioInputGain)
      ])
    case "startNdi":
      let args = call.arguments as? [String: Any]
      startNdi(name: args?["name"] as? String, mode: args?["mode"] as? String)
      result(ndiStatus())
    case "stopNdi":
      stopNdiSender()
      result(ndiStatus())
    case "setNdiClockOffset":
      let arguments = call.arguments as? [String: Any]
      guard let offsetMs = (arguments?["offset_ms"] as? NSNumber)?.doubleValue,
            offsetMs.isFinite,
            abs(offsetMs) <= 86400000 else {
        result(FlutterError(code: "invalid_clock_offset", message: "A finite NDI clock offset is required", details: nil))
        return
      }
      ndiLock.lock()
      let sender = ndiSender
      ndiLock.unlock()
      if let sender, !sender.setClockOffsetMs(offsetMs) {
        result(FlutterError(code: "invalid_clock_offset", message: "Could not apply the NDI clock offset", details: nil))
      } else {
        ndiClockOffsetMs = offsetMs
        result(nil)
      }
    case "getNdiStatus":
      result(ndiStatus())
    case "getUsbDisplay":
      let connected = UIScreen.screens.count > 1
      result(["available": false, "supported": false, "mode": "1080p", "connected": connected, "running": false, "reason": connected ? "External display detected, but the clean-output renderer is not integrated" : "No external display connected"])
    case "startUsbCleanOutput":
      let connected = UIScreen.screens.count > 1
      result(["running": false, "available": false, "supported": false, "mode": "1080p", "connected": connected, "reason": connected ? "External display detected, but the clean-output renderer is not integrated" : "No external display connected"])
    case "stopUsbCleanOutput":
      result(["running": false, "available": false, "supported": false, "connected": UIScreen.screens.count > 1])
    case "getHealth":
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
      result([
        "battery": ["percent": batteryPercent.map { NSNumber(value: $0) } ?? NSNull(), "charging": charging],
        "thermal": thermal,
        "low_power_mode": ProcessInfo.processInfo.isLowPowerModeEnabled,
        "network": ["type": "unknown", "quality": "unknown"],
        "storage_free_mb": freeBytes.map { NSNumber(value: Int($0 / (1024 * 1024))) } ?? NSNull(),
        "warnings": warnings
      ])
    case "setIdentify":
      let enabled = (call.arguments as? [String: Any])?["enabled"] as? Bool ?? false
      setIdentify(enabled: enabled, result: result)
    case "openAppSettings":
      openExternalURL(UIApplication.openSettingsURLString, errorCode: "settings_unavailable", result: result)
    case "openNdiWebsite":
      openExternalURL("https://ndi.video/", errorCode: "url_unavailable", result: result)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func setIdentify(enabled: Bool, result: @escaping FlutterResult) {
    sessionQueue.async {
      guard let device = self.captureSession?.inputs
        .compactMap({ $0 as? AVCaptureDeviceInput })
        .first?.device,
        device.hasTorch else {
        DispatchQueue.main.async {
          result(FlutterError(code: "identify_unavailable", message: "Camera torch is unavailable for identify", details: nil))
        }
        return
      }
      do {
        try device.lockForConfiguration()
        device.torchMode = enabled ? .on : .off
        device.unlockForConfiguration()
        DispatchQueue.main.async { result(nil) }
      } catch {
        DispatchQueue.main.async {
          result(FlutterError(code: "identify_failed", message: error.localizedDescription, details: nil))
        }
      }
    }
  }

  private func startAudio(arguments: Any?, result: @escaping FlutterResult) {
    do {
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.playAndRecord, mode: .videoRecording, options: [.defaultToSpeaker, .allowBluetooth])
      try session.setActive(true)
      let engine = AVAudioEngine()
      let input = engine.inputNode
      let format = input.inputFormat(forBus: 0)
      input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, when in
        guard let self else { return }
        let captureTimestampNs = self.audioCaptureTimestampNs(for: when)
        self.ndiLock.lock()
        let sender = self.ndiSender
        let gain = self.audioInputGain
        self.ndiLock.unlock()
        _ = sender?.sendAudioBuffer(
          buffer,
          gain: gain,
          captureTimestampNs: captureTimestampNs
        )
      }
      try engine.start()
      audioEngine = engine
      audioRunning = true
      result(["running": true, "sample_rate": Int(format.sampleRate), "gain": Double(audioInputGain)])
    } catch {
      result(FlutterError(code: "audio_error", message: error.localizedDescription, details: nil))
    }
  }

  private func stopAudio(result: @escaping FlutterResult) {
    audioEngine?.inputNode.removeTap(onBus: 0)
    audioEngine?.stop()
    audioEngine = nil
    audioRunning = false
    result(["running": false, "sample_rate": 48000, "gain": Double(audioInputGain)])
  }

  private func startNdi(name: String?, mode: String?) {
    stopNdiSender()
    let trimmedName = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let sourceName = trimmedName.isEmpty ? "Zynko-Camera" : trimmedName
    let selectedMode = mode == "hx" ? "hx" : "full"

    ndiLock.lock()
    ndiSourceName = sourceName
    ndiMode = selectedMode
    ndiLock.unlock()

    guard selectedMode == "full",
          let sender = ZynkoNdiSender(sourceName: sourceName) else { return }
    _ = sender.setClockOffsetMs(ndiClockOffsetMs)
    ndiLock.lock()
    ndiSender = sender
    ndiLock.unlock()
  }

  private func stopNdiSender() {
    ndiLock.lock()
    let sender = ndiSender
    ndiSender = nil
    shouldResumeNdiAfterBackground = false
    ndiLock.unlock()
    sender?.stop()
  }

  private func pauseNdiForBackground() {
    ndiLock.lock()
    let sender = ndiSender
    shouldResumeNdiAfterBackground = sender?.isRunning == true
    ndiSender = nil
    ndiLock.unlock()
    sender?.stop()
  }

  private func resumeNdiAfterBackground() {
    ndiLock.lock()
    let shouldResume = shouldResumeNdiAfterBackground
    let sourceName = ndiSourceName
    let mode = ndiMode
    shouldResumeNdiAfterBackground = false
    ndiLock.unlock()
    if shouldResume { startNdi(name: sourceName, mode: mode) }
  }

  private func ndiStatus() -> [String: Any] {
    ndiLock.lock()
    let sender = ndiSender
    let sourceName = ndiSourceName
    let mode = ndiMode
    ndiLock.unlock()

    let running = sender?.isRunning == true
    let reason: String
    if mode == "hx" {
      reason = "NDI HX requires the Advanced SDK, which is not part of this build"
    } else if !running {
      reason = "NDI sender is stopped or could not be initialized"
    } else {
      reason = ""
    }
    return [
      "running": running,
      "name": sourceName,
      "mode": mode,
      "has_sdk": true,
      "supported": mode == "full",
      "reason": reason,
      "audio_attached": sender?.audioAttached == true,
      "timestamps": running,
    ]
  }

  private func sendNdiVideo(_ pixelBuffer: CVPixelBuffer, captureTimestampNs: Int64) {
    ndiLock.lock()
    let sender = ndiSender
    ndiLock.unlock()
    _ = sender?.sendVideoPixelBuffer(
      pixelBuffer,
      frameRateNumerator: 30,
      frameRateDenominator: 1,
      captureTimestampNs: captureTimestampNs
    )
  }

  private func audioCaptureTimestampNs(for time: AVAudioTime) -> Int64 {
    let wallNow = Date().timeIntervalSince1970
    guard time.isHostTimeValid else {
      return Int64(wallNow * 1_000_000_000)
    }
    let hostDelta = AVAudioTime.seconds(forHostTime: time.hostTime) -
      AVAudioTime.seconds(forHostTime: mach_absolute_time())
    return Int64((wallNow + hostDelta) * 1_000_000_000)
  }

  private func openExternalURL(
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

  private func requestPermissions(result: @escaping FlutterResult) {
    requestAccess(for: .video) { cameraGranted in
      self.requestAccess(for: .audio) { microphoneGranted in
        DispatchQueue.main.async {
          result([
            "camera": cameraGranted,
            "microphone": microphoneGranted,
            "notifications": true,
          ])
        }
      }
    }
  }

  private func requestAccess(for mediaType: AVMediaType, completion: @escaping (Bool) -> Void) {
    switch AVCaptureDevice.authorizationStatus(for: mediaType) {
    case .authorized:
      completion(true)
    case .notDetermined:
      AVCaptureDevice.requestAccess(for: mediaType, completionHandler: completion)
    default:
      completion(false)
    }
  }

  private func startPreview(result: @escaping FlutterResult) {
    guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized,
          AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
      result(FlutterError(code: "permission_denied", message: "Camera and microphone permissions are required", details: nil))
      return
    }

    let texture = CameraFrameTexture()
    texture.setLut(currentLut)
    texture.setFlatMonitor(flatMonitor)
    let registeredTextureId = textureRegistry.register(texture)
    guard registeredTextureId != 0 else {
      result(FlutterError(code: "texture_unavailable", message: "Unable to register the camera preview texture", details: nil))
      return
    }

    sessionQueue.async {
      do {
        let session = try self.makeCaptureSession(texture: texture, textureId: registeredTextureId)
        self.frameTexture = texture
        self.textureId = registeredTextureId
        self.captureSession = session
        session.startRunning()
        DispatchQueue.main.async {
          UIApplication.shared.isIdleTimerDisabled = true
          result(registeredTextureId)
        }
      } catch {
        DispatchQueue.main.async {
          self.textureRegistry.unregisterTexture(registeredTextureId)
          result(FlutterError(code: "camera_start_failed", message: error.localizedDescription, details: nil))
        }
      }
    }
  }

  private func setCubeLut(arguments: Any?, result: @escaping FlutterResult) {
    guard let values = arguments as? [String: Any],
          let size = values["size"] as? NSNumber,
          let typedData = values["rgba32f"] as? FlutterStandardTypedData,
          let minimum = values["domain_min"] as? [NSNumber],
          let maximum = values["domain_max"] as? [NSNumber],
          minimum.count == 3, maximum.count == 3 else {
      result(FlutterError(code: "invalid_lut", message: "LUT size, data, and RGB domains are required", details: nil))
      return
    }
    let dimension = size.intValue
    guard [17, 33, 65].contains(dimension),
          typedData.data.count == dimension * dimension * dimension * 4 * MemoryLayout<Float>.size else {
      result(FlutterError(code: "invalid_lut", message: "LUT payload size does not match its 3D cube", details: nil))
      return
    }
    currentLut = CameraLutState(
      size: dimension,
      data: typedData.data,
      domainMin: minimum.map { $0.floatValue },
      domainMax: maximum.map { $0.floatValue },
      enabled: values["enabled"] as? Bool ?? true,
      intensity: ((values["intensity"] as? NSNumber)?.doubleValue ?? 1).clamped(to: 0.0...1.0)
    )
    frameTexture?.setLut(currentLut)
    result(nil)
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
          result(FlutterError(code: "capability_read_failed", message: error.localizedDescription, details: nil))
        }
      }
    }
  }

  private func applyControls(arguments: Any?, result: @escaping FlutterResult) {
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
          result(FlutterError(code: "camera_control_failed", message: error.localizedDescription, details: nil))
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

  private func makeCaptureSession(texture: CameraFrameTexture, textureId: Int64) throws -> AVCaptureSession {
    let session = AVCaptureSession()
    session.beginConfiguration()
    session.sessionPreset = .high

    guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
      ?? AVCaptureDevice.default(for: .video) else {
      session.commitConfiguration()
      throw CameraShellError.noCamera
    }
    let input = try AVCaptureDeviceInput(device: device)
    guard session.canAddInput(input) else {
      session.commitConfiguration()
      throw CameraShellError.inputUnavailable
    }
    session.addInput(input)

    let output = AVCaptureVideoDataOutput()
    output.videoSettings = [
      kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
    ]
    output.alwaysDiscardsLateVideoFrames = true
    guard session.canAddOutput(output) else {
      session.commitConfiguration()
      throw CameraShellError.outputUnavailable
    }
    session.addOutput(output)
    output.setSampleBufferDelegate(texture, queue: videoQueue)
    texture.onFrameAvailable = { [weak self] in
      self?.textureRegistry.textureFrameAvailable(textureId)
    }
    texture.onNdiFrameAvailable = { [weak self] pixelBuffer, captureTimestampNs in
      self?.sendNdiVideo(pixelBuffer, captureTimestampNs: captureTimestampNs)
    }
    session.commitConfiguration()
    videoOutput = output
    return session
  }

  private func stopPreview(arguments: Any?, result: @escaping FlutterResult) {
    let arguments = arguments as? [String: Any]
    let requestedId = (arguments?["textureId"] as? NSNumber)?.int64Value
    sessionQueue.async {
      self.videoOutput?.setSampleBufferDelegate(nil, queue: nil)
      self.captureSession?.stopRunning()
      self.captureSession = nil
      self.videoOutput = nil
      self.frameTexture = nil
      self.stopNdiSender()
      let id = requestedId ?? self.textureId
      self.textureId = nil
      DispatchQueue.main.async {
        UIApplication.shared.isIdleTimerDisabled = false
        if let id { self.textureRegistry.unregisterTexture(id) }
        result(nil)
      }
    }
  }

  private func observeCaptureLifecycle() {
    let center = NotificationCenter.default
    observers.append(center.addObserver(
      forName: UIApplication.didEnterBackgroundNotification,
      object: nil,
      queue: nil
    ) { [weak self] _ in
      self?.pauseNdiForBackground()
    })
    observers.append(center.addObserver(
      forName: UIApplication.didBecomeActiveNotification,
      object: nil,
      queue: nil
    ) { [weak self] _ in
      self?.resumeNdiAfterBackground()
    })
    observers.append(center.addObserver(
      forName: .AVCaptureSessionWasInterrupted,
      object: nil,
      queue: nil
    ) { [weak self] notification in
      guard let self else { return }
      self.sessionQueue.async {
        guard let session = self.captureSession,
              (notification.object as? AVCaptureSession) === session else { return }
        DispatchQueue.main.async {
          self.channel.invokeMethod("cameraNotice", arguments: "Camera use is temporarily interrupted. Preview will resume automatically.")
        }
      }
    })
    observers.append(center.addObserver(
      forName: .AVCaptureSessionInterruptionEnded,
      object: nil,
      queue: nil
    ) { [weak self] notification in
      guard let self else { return }
      self.sessionQueue.async {
        guard let session = self.captureSession,
              (notification.object as? AVCaptureSession) === session else { return }
        if !session.isRunning { session.startRunning() }
        DispatchQueue.main.async {
          self.channel.invokeMethod("cameraResumed", arguments: nil)
        }
      }
    })
    observers.append(center.addObserver(
      forName: .AVCaptureSessionRuntimeError,
      object: nil,
      queue: nil
    ) { [weak self] notification in
      guard let self else { return }
      let error = notification.userInfo?[AVCaptureSessionErrorKey] as? AVError
      DispatchQueue.main.async {
        self.channel.invokeMethod("cameraError", arguments: error?.localizedDescription ?? "Camera capture failed")
      }
    })
  }

  deinit {
    observers.forEach { NotificationCenter.default.removeObserver($0) }
  }
}

private struct CameraLutState {
  var size: Int
  var data: Data
  var domainMin: [Float]
  var domainMax: [Float]
  var enabled: Bool
  var intensity: Double
}

private final class CameraFrameTexture: NSObject, FlutterTexture, AVCaptureVideoDataOutputSampleBufferDelegate {
  private let lock = NSLock()
  private var latestPixelBuffer: CVPixelBuffer?
  private var lut: CameraLutState?
  private var flatMonitor = false
  private var outputPool: CVPixelBufferPool?
  private var outputPoolSize: CGSize = .zero
  private lazy var ciContext = CIContext(
    mtlDevice: MTLCreateSystemDefaultDevice()!,
    options: [.useSoftwareRenderer: false]
  )
  var onFrameAvailable: (() -> Void)?
  var onNdiFrameAvailable: ((CVPixelBuffer, Int64) -> Void)?

  func setLut(_ lut: CameraLutState?) {
    lock.lock()
    self.lut = lut
    lock.unlock()
  }

  func setFlatMonitor(_ enabled: Bool) {
    lock.lock()
    flatMonitor = enabled
    lock.unlock()
  }

  func captureOutput(
    _ output: AVCaptureOutput,
    didOutput sampleBuffer: CMSampleBuffer,
    from connection: AVCaptureConnection
  ) {
    guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
    let captureTimestampNs = captureWallTimestampNs(
      for: CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
    )
    lock.lock()
    let configuredLut = lut
    let useFlatMonitor = flatMonitor
    lock.unlock()

    let processed = process(pixelBuffer, lut: configuredLut, flatMonitor: useFlatMonitor)
    lock.lock()
    latestPixelBuffer = processed
    let notify = onFrameAvailable
    let ndiNotify = onNdiFrameAvailable
    lock.unlock()
    notify?()
    ndiNotify?(processed, captureTimestampNs)
  }

  private func captureWallTimestampNs(for presentationTime: CMTime) -> Int64 {
    let wallNowNs = Int64(Date().timeIntervalSince1970 * 1_000_000_000)
    guard presentationTime.isValid, !presentationTime.isIndefinite else {
      return wallNowNs
    }
    let hostTime = CMClockGetTime(CMClockGetHostTimeClock())
    let deltaNs = CMTimeConvertScale(
      CMTimeSubtract(presentationTime, hostTime),
      timescale: 1_000_000_000,
      method: .default
    )
    guard deltaNs.isValid, !deltaNs.isIndefinite else { return wallNowNs }
    return wallNowNs + deltaNs.value
  }

  private func process(
    _ pixelBuffer: CVPixelBuffer,
    lut: CameraLutState?,
    flatMonitor: Bool
  ) -> CVPixelBuffer {
    guard let lut, lut.enabled, !flatMonitor, lut.intensity > 0 else { return pixelBuffer }
    let source = CIImage(cvPixelBuffer: pixelBuffer)
    let scale = zip(lut.domainMin, lut.domainMax).map { 1.0 / max($0.1 - $0.0, 0.000001) }
    let bias = zip(lut.domainMin, scale).map { -$0.0 * $0.1 }
    let normalized = source.applyingFilter(
      "CIColorMatrix",
      parameters: [
        "inputRVector": CIVector(x: CGFloat(scale[0]), y: 0, z: 0, w: 0),
        "inputGVector": CIVector(x: 0, y: CGFloat(scale[1]), z: 0, w: 0),
        "inputBVector": CIVector(x: 0, y: 0, z: CGFloat(scale[2]), w: 0),
        "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
        "inputBiasVector": CIVector(x: CGFloat(bias[0]), y: CGFloat(bias[1]), z: CGFloat(bias[2]), w: 0),
      ]
    ).applyingFilter(
      "CIColorClamp",
      parameters: [
        "inputMinComponents": CIVector(x: 0, y: 0, z: 0, w: 0),
        "inputMaxComponents": CIVector(x: 1, y: 1, z: 1, w: 1),
      ]
    )
    let cube = CIFilter(name: "CIColorCube")!
    cube.setValue(normalized, forKey: kCIInputImageKey)
    cube.setValue(lut.size, forKey: "inputCubeDimension")
    cube.setValue(lut.data, forKey: "inputCubeData")
    cube.setValue(CGColorSpaceCreateDeviceRGB(), forKey: "inputColorSpace")
    guard let transformed = cube.outputImage else { return pixelBuffer }

    let outputImage: CIImage
    if lut.intensity >= 1 {
      outputImage = transformed
    } else {
      let dissolve = CIFilter(name: "CIDissolveTransition")!
      dissolve.setValue(source, forKey: kCIInputImageKey)
      dissolve.setValue(transformed, forKey: "inputTargetImage")
      dissolve.setValue(lut.intensity, forKey: "inputTime")
      guard let blended = dissolve.outputImage else { return pixelBuffer }
      outputImage = blended
    }

    guard let destination = makeOutputPixelBufferLike(pixelBuffer) else { return pixelBuffer }
    ciContext.render(
      outputImage,
      to: destination,
      bounds: source.extent,
      colorSpace: CGColorSpaceCreateDeviceRGB()
    )
    return destination
  }

  private func makeOutputPixelBufferLike(_ source: CVPixelBuffer) -> CVPixelBuffer? {
    let width = CVPixelBufferGetWidth(source)
    let height = CVPixelBufferGetHeight(source)
    if outputPool == nil || outputPoolSize != CGSize(width: width, height: height) {
      let attributes: [String: Any] = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: width,
        kCVPixelBufferHeightKey as String: height,
        kCVPixelBufferIOSurfacePropertiesKey as String: [:],
      ]
      var pool: CVPixelBufferPool?
      CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attributes as CFDictionary, &pool)
      outputPool = pool
      outputPoolSize = CGSize(width: width, height: height)
    }
    guard let outputPool else { return nil }
    var output: CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, outputPool, &output)
    return output
  }

  func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
    lock.lock()
    defer { lock.unlock() }
    guard let latestPixelBuffer else { return nil }
    return Unmanaged.passRetained(latestPixelBuffer)
  }
}

private enum CameraShellError: LocalizedError {
  case noCamera
  case inputUnavailable
  case outputUnavailable

  var errorDescription: String? {
    switch self {
    case .noCamera: return "No camera is available on this iPhone"
    case .inputUnavailable: return "The camera input could not be configured"
    case .outputUnavailable: return "The camera preview output could not be configured"
    }
  }
}

private extension Comparable {
  func clamped(to range: ClosedRange<Self>) -> Self {
    Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
  }
}
