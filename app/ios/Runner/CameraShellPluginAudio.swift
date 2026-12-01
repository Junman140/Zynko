import AVFoundation
import Flutter

extension CameraShellPlugin {
  func getAudioDevices() async throws -> [[String: Any?]] {
    [["id": -1, "name": "Default", "type": "default"]]
  }

  func startAudio(deviceId: Int64?, gain: Double?) async throws -> [String: Any?] {
    if let gain { audioCapture.setGain(gain) }
    return try await withCheckedThrowingContinuation { continuation in
      startAudio(
        arguments: ["deviceId": deviceId as Any? ?? NSNull(), "gain": gain as Any? ?? NSNull()]
      ) { result in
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
          continuation.resume(returning: [:])
        }
      }
    }
  }

  func stopAudio() async throws -> [String: Any?] {
    try await withCheckedThrowingContinuation { continuation in
      stopAudio { result in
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
          continuation.resume(returning: [:])
        }
      }
    }
  }

  func setAudioDevice(deviceId: Int64?) async throws {}

  func setAudioGain(gain: Double) async throws {
    audioCapture.setGain(gain)
  }

  func getAudioStatus() async throws -> [String: Any?] {
    audioCapture.status.mapValues { $0 as Any? }
  }

  func startAudio(arguments: Any?, result: @escaping FlutterResult) {
    do {
      let status = try audioCapture.start { [weak self] buffer, captureTimestampNs, gain in
        guard let self else { return }
        self.ndiLock.lock()
        let sender = self.ndiSender
        self.ndiLock.unlock()
        _ = sender?.sendAudioBuffer(
          buffer,
          gain: gain,
          captureTimestampNs: captureTimestampNs
        )
      }
      result(status)
    } catch {
      result(operationFailure(
        code: "audio_error",
        safeMessage: "Unable to start microphone capture. Check microphone access and try again.",
        error: error
      ))
    }
  }

  func stopAudio(result: @escaping FlutterResult) {
    result(audioCapture.stop())
  }
}
