import Flutter
import AVFoundation
import CoreImage
import CoreVideo
import Metal
import UIKit
import Foundation
import Darwin

final class CameraShellPlugin: NSObject, CameraInfoHostApi {
  private let eventApi: CameraShellFlutterApi
  private let textureRegistry: FlutterTextureRegistry
  let sessionQueue = DispatchQueue(label: "dev.zynko.camera.capture")
  private let videoQueue = DispatchQueue(label: "dev.zynko.camera.frames")
  var captureSession: AVCaptureSession?
  var videoOutput: AVCaptureVideoDataOutput?
  private var frameTexture: CameraFrameTexture?
  private var textureId: Int64?
  var lastControlValues: [String: Any] = [:]
  private var flatMonitor = false
  private var currentLut: CameraLutState?
  private var observers: [NSObjectProtocol] = []
  let audioCapture = CameraAudioCapture()
  let ndiLock = NSLock()
  var ndiSender: ZynkoNdiSender?
  var ndiSourceName = "Zynko-Camera"
  var ndiMode = "full"
  var ndiClockOffsetMs = 0.0
  var shouldResumeNdiAfterBackground = false

  static func register(with registrar: FlutterPluginRegistrar) {
    let instance = CameraShellPlugin(registrar: registrar)
    CameraInfoHostApiSetup.setUp(binaryMessenger: registrar.messenger(), api: instance)
  }

  private init(registrar: FlutterPluginRegistrar) {
    self.textureRegistry = registrar.textures()
    self.eventApi = CameraShellFlutterApi(binaryMessenger: registrar.messenger())
    super.init()
    observeCaptureLifecycle()
  }

  private func sendEvent(_ event: CameraShellEventPayload) {
    Task { @MainActor in
      do {
        try await eventApi.onEvent(event: event)
      } catch {
        NSLog("Could not send camera event: %@", error.localizedDescription)
      }
    }
  }

  func operationFailure(code: String, safeMessage: String, error: Error) -> FlutterError {
    NSLog("camera.native_failure code=%@ detail=%@", code, String(describing: error))
    return FlutterError(code: code, message: safeMessage, details: nil)
  }

  func getDeviceName() async throws -> String {
    UIDevice.current.model
  }

  func getApiVersion() async throws -> Int64 {
    2
  }

  func requestPermissions() async throws -> CameraPermissionStatus {
    try await withCheckedThrowingContinuation { continuation in
      requestPermissions { result in
        guard let values = result as? [String: Any] else {
          continuation.resume(
            throwing: PigeonError(
              code: "invalid_permissions",
              message: "Permission request returned no status",
              details: nil
            )
          )
          return
        }
        continuation.resume(
          returning: CameraPermissionStatus(
            camera: values["camera"] as? Bool ?? false,
            microphone: values["microphone"] as? Bool ?? false,
            notifications: values["notifications"] as? Bool ?? true
          )
        )
      }
    }
  }

  func applyControls(controls: [String: Any?]) async throws -> [String: Any?] {
    try await withCheckedThrowingContinuation { continuation in
      applyControls(arguments: controls, result: { result in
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
              code: "invalid_controls",
              message: "Camera returned no applied controls",
              details: nil
            )
          )
        }
      })
    }
  }

  func setCubeLut(payload: CameraLutPayload) async throws {
    try await withCheckedThrowingContinuation { continuation in
      setCubeLut(
        arguments: [
          "size": NSNumber(value: payload.size),
          "rgba32f": payload.rgba32f,
          "domain_min": payload.domainMin,
          "domain_max": payload.domainMax,
          "enabled": payload.enabled,
          "intensity": payload.intensity,
        ],
        result: { result in
          if let flutterError = result as? FlutterError {
            continuation.resume(
              throwing: PigeonError(
                code: flutterError.code,
                message: flutterError.message,
                details: nil
              )
            )
          } else {
            continuation.resume(returning: ())
          }
        }
      )
    }
  }

  func setLutEnabled(enabled: Bool) async throws {
    currentLut?.enabled = enabled
    frameTexture?.setLut(currentLut)
  }

  func setLutIntensity(intensity: Double) async throws {
    currentLut?.intensity = intensity.clamped(to: 0.0...1.0)
    frameTexture?.setLut(currentLut)
  }

  func setFlatMonitor(enabled: Bool) async throws {
    flatMonitor = enabled
    frameTexture?.setFlatMonitor(flatMonitor)
  }

  func setOverlay(name: String, enabled: Bool) async throws {}

  func startNdi(name: String?, mode: String?) async throws -> [String: Any?] {
    startNdi(name: name, mode: mode)
    return ndiStatus().mapValues { $0 as Any? }
  }

  func setNdiResolution(maxLongEdge: Int64) async throws {
    throw PigeonError(
      code: "ndi_resolution_unsupported",
      message: "NDI resolution selection is not implemented on iOS",
      details: maxLongEdge
    )
  }

  func stopNdi() async throws -> [String: Any?] {
    stopNdiSender()
    return ndiStatus().mapValues { $0 as Any? }
  }

  func setNdiClockOffset(offsetMs: Double) async throws {
    guard offsetMs.isFinite, abs(offsetMs) <= 86400000 else {
      throw PigeonError(
        code: "invalid_clock_offset",
        message: "A finite NDI clock offset is required",
        details: nil
      )
    }
    ndiLock.lock()
    let sender = ndiSender
    ndiLock.unlock()
    if let sender, !sender.setClockOffsetMs(offsetMs) {
      throw PigeonError(
        code: "invalid_clock_offset",
        message: "Could not apply the NDI clock offset",
        details: nil
      )
    }
    ndiClockOffsetMs = offsetMs
  }

  func getNdiStatus() async throws -> [String: Any?] {
    ndiStatus().mapValues { $0 as Any? }
  }

  func getUsbDisplay() async throws -> [String: Any?] {
    usbDisplayStatus().mapValues { $0 as Any? }
  }

  func startUsbCleanOutput() async throws -> [String: Any?] {
    let connected = UIScreen.screens.count > 1
    return ["running": false, "available": false, "supported": false, "mode": "1080p", "connected": connected, "reason": connected ? "External display detected, but the clean-output renderer is not integrated" : "No external display connected"]
  }

  func stopUsbCleanOutput() async throws -> [String: Any?] {
    ["running": false, "available": false, "supported": false, "connected": UIScreen.screens.count > 1]
  }

  func setIdentify(enabled: Bool) async throws {
    try await withCheckedThrowingContinuation { continuation in
      setIdentify(enabled: enabled) { result in
        if let flutterError = result as? FlutterError {
          continuation.resume(
            throwing: PigeonError(
              code: flutterError.code,
              message: flutterError.message,
              details: nil
            )
          )
        } else {
          continuation.resume(returning: ())
        }
      }
    }
  }

  func setKeepScreenOn(enabled: Bool) async throws {
    UIApplication.shared.isIdleTimerDisabled = enabled
  }

  func openAppSettings() async throws {
    try await openURL(UIApplication.openSettingsURLString, errorCode: "settings_unavailable")
  }

  func openNdiWebsite() async throws {
    try await openURL("https://ndi.video/", errorCode: "url_unavailable")
  }

  private func openURL(_ url: String, errorCode: String) async throws {
    try await withCheckedThrowingContinuation { continuation in
      openExternalURL(url, errorCode: errorCode) { result in
        if let flutterError = result as? FlutterError {
          continuation.resume(
            throwing: PigeonError(
              code: flutterError.code,
              message: flutterError.message,
              details: nil
            )
          )
        } else {
          continuation.resume(returning: ())
        }
      }
    }
  }

  func startPreview() async throws -> Int64 {
    try await withCheckedThrowingContinuation { continuation in
      startPreview { result in
        if let flutterError = result as? FlutterError {
          continuation.resume(
            throwing: PigeonError(
              code: flutterError.code,
              message: flutterError.message,
              details: nil
            )
          )
        } else if let textureId = (result as? NSNumber)?.int64Value {
          continuation.resume(returning: textureId)
        } else {
          continuation.resume(
            throwing: PigeonError(
              code: "texture_unavailable",
              message: "Camera preview returned no texture ID",
              details: nil
            )
          )
        }
      }
    }
  }

  func stopPreview(textureId: Int64?) async throws {
    try await withCheckedThrowingContinuation { continuation in
      stopPreview(arguments: ["textureId": textureId as Any? ?? NSNull()]) { result in
        if let flutterError = result as? FlutterError {
          continuation.resume(
            throwing: PigeonError(
              code: flutterError.code,
              message: flutterError.message,
              details: nil
            )
          )
        } else {
          continuation.resume(returning: ())
        }
      }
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
          result(self.operationFailure(
            code: "identify_failed",
            safeMessage: "Unable to activate the camera identification light.",
            error: error
          ))
        }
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
          result(self.operationFailure(
            code: "camera_start_failed",
            safeMessage: "Unable to start camera preview. Check permissions and try again.",
            error: error
          ))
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
          self.sendEvent(
            CameraShellEventPayload(
              kind: .notice,
              message: "Camera use is temporarily interrupted. Preview will resume automatically."
            )
          )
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
          self.sendEvent(CameraShellEventPayload(kind: .resumed))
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
      if let error {
        NSLog("camera.capture_runtime_failed detail=%@", String(describing: error))
      }
      DispatchQueue.main.async {
        self.sendEvent(
          CameraShellEventPayload(
            kind: .error,
            errorCode: "camera.capture_runtime_failed",
            message: "Camera capture stopped unexpectedly. Restart the preview to try again."
          )
        )
      }
    })
  }

  deinit {
    observers.forEach { NotificationCenter.default.removeObserver($0) }
  }
}

enum CameraShellError: LocalizedError {
  case noCamera
  case inputUnavailable
  case outputUnavailable
  case controlUnavailable(String)

  var errorDescription: String? {
    switch self {
    case .noCamera: return "No camera is available on this iPhone"
    case .inputUnavailable: return "The camera input could not be configured"
    case .outputUnavailable: return "The camera preview output could not be configured"
    case .controlUnavailable(let message): return message
    }
  }
}

extension Comparable {
  func clamped(to range: ClosedRange<Self>) -> Self {
    Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
  }
}
