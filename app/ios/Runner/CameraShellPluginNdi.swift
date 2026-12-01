import AVFoundation
import Foundation

extension CameraShellPlugin {
  func startNdi(name: String?, mode: String?) {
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

  func stopNdiSender() {
    ndiLock.lock()
    let sender = ndiSender
    ndiSender = nil
    shouldResumeNdiAfterBackground = false
    ndiLock.unlock()
    sender?.stop()
  }

  func pauseNdiForBackground() {
    ndiLock.lock()
    let sender = ndiSender
    shouldResumeNdiAfterBackground = sender?.isRunning == true
    ndiSender = nil
    ndiLock.unlock()
    sender?.stop()
  }

  func resumeNdiAfterBackground() {
    ndiLock.lock()
    let shouldResume = shouldResumeNdiAfterBackground
    let sourceName = ndiSourceName
    let mode = ndiMode
    shouldResumeNdiAfterBackground = false
    ndiLock.unlock()
    if shouldResume { startNdi(name: sourceName, mode: mode) }
  }

  func ndiStatus() -> [String: Any] {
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

  func sendNdiVideo(_ pixelBuffer: CVPixelBuffer, captureTimestampNs: Int64) {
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
}
