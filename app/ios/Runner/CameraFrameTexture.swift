import Flutter
import AVFoundation
import CoreImage
import CoreVideo
import Metal
import Foundation

struct CameraLutState {
  var size: Int
  var data: Data
  var domainMin: [Float]
  var domainMax: [Float]
  var enabled: Bool
  var intensity: Double
}

final class CameraFrameTexture: NSObject, FlutterTexture, AVCaptureVideoDataOutputSampleBufferDelegate {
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

