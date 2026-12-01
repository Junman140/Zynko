import AVFoundation
import Darwin
import Foundation

final class CameraAudioCapture {
  private var engine: AVAudioEngine?
  private(set) var inputGain: Float = 1.0
  private(set) var isRunning = false

  func setGain(_ gain: Double) {
    inputGain = Float(gain)
  }

  var status: [String: Any] {
    ["running": isRunning, "sample_rate": 48000, "gain": Double(inputGain)]
  }

  func start(
    onBuffer: @escaping (AVAudioPCMBuffer, Int64, Float) -> Void
  ) throws -> [String: Any] {
    let session = AVAudioSession.sharedInstance()
    try session.setCategory(
      .playAndRecord,
      mode: .videoRecording,
      options: [.defaultToSpeaker, .allowBluetooth]
    )
    try session.setActive(true)

    let newEngine = AVAudioEngine()
    let input = newEngine.inputNode
    let format = input.inputFormat(forBus: 0)
    input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, time in
      guard let self else { return }
      onBuffer(buffer, self.captureTimestampNs(for: time), self.inputGain)
    }
    try newEngine.start()
    engine = newEngine
    isRunning = true
    return ["running": true, "sample_rate": Int(format.sampleRate), "gain": Double(inputGain)]
  }

  func stop() -> [String: Any] {
    engine?.inputNode.removeTap(onBus: 0)
    engine?.stop()
    engine = nil
    isRunning = false
    return status
  }

  private func captureTimestampNs(for time: AVAudioTime) -> Int64 {
    let wallNow = Date().timeIntervalSince1970
    guard time.isHostTimeValid else {
      return Int64(wallNow * 1_000_000_000)
    }
    let hostDelta = AVAudioTime.seconds(forHostTime: time.hostTime) -
      AVAudioTime.seconds(forHostTime: mach_absolute_time())
    return Int64((wallNow + hostDelta) * 1_000_000_000)
  }
}
