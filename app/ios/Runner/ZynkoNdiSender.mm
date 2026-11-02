#import "ZynkoNdiSender.h"

#include <Processing.NDI.Lib.h>
#include <Processing.NDI.utilities.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <mutex>
#include <vector>

@implementation ZynkoNdiSender {
  NDIlib_send_instance_t _sender;
  NSString *_sourceName;
  BOOL _initialized;
  BOOL _audioAttached;
  BOOL _tallyKnown;
  BOOL _lastTallyProgram;
  BOOL _lastTallyPreview;
  double _clockOffsetMs;
  int64_t _lastVideoTimestampNs;
  int64_t _lastAudioTimestampNs;
  std::mutex _mutex;
}

static int64_t ZynkoSynchronizedTimestampNs(
    int64_t captureTimestampNs,
    double offsetMs,
    int64_t lastTimestampNs) {
  if (captureTimestampNs <= 0) return lastTimestampNs + 1;
  const int64_t offsetNs = static_cast<int64_t>(offsetMs * 1000000.0);
  return std::max<int64_t>(captureTimestampNs - offsetNs, lastTimestampNs + 1);
}

- (nullable instancetype)initWithSourceName:(NSString *)sourceName {
  self = [super init];
  if (self == nil) return nil;

  if (!NDIlib_initialize()) return nil;
  _initialized = YES;

  _sourceName = [sourceName copy];
  NDIlib_send_create_t settings{};
  settings.p_ndi_name = _sourceName.UTF8String;
  settings.p_groups = nullptr;
  settings.clock_video = true;
  settings.clock_audio = true;
  _sender = NDIlib_send_create(&settings);
  if (_sender == nullptr) {
    NDIlib_destroy();
    _initialized = NO;
    return nil;
  }
  static char productMetadata[] =
      "<ndi_product long_name=\"Zynko Broadcast Camera\" "
      "short_name=\"Zynko Camera\" manufacturer=\"Zynko\" "
      "model_name=\"Mobile Camera\" version=\"1.0\" />";
  NDIlib_metadata_frame_t product{};
  product.p_data = productMetadata;
  NDIlib_send_add_connection_metadata(_sender, &product);
  return self;
}

- (BOOL)isRunning {
  std::lock_guard<std::mutex> guard(_mutex);
  return _sender != nullptr;
}

- (BOOL)audioAttached {
  std::lock_guard<std::mutex> guard(_mutex);
  return _audioAttached;
}

- (BOOL)setClockOffsetMs:(double)offsetMs {
  if (!std::isfinite(offsetMs) || std::abs(offsetMs) > 86400000.0) return NO;
  std::lock_guard<std::mutex> guard(_mutex);
  _clockOffsetMs = offsetMs;
  return YES;
}

- (BOOL)sendVideoPixelBuffer:(CVPixelBufferRef)pixelBuffer
          frameRateNumerator:(NSInteger)frameRateNumerator
        frameRateDenominator:(NSInteger)frameRateDenominator
          captureTimestampNs:(int64_t)captureTimestampNs {
  if (pixelBuffer == nullptr || frameRateNumerator <= 0 || frameRateDenominator <= 0) return NO;
  if (CVPixelBufferLockBaseAddress(pixelBuffer, kCVPixelBufferLock_ReadOnly) != kCVReturnSuccess) return NO;
  void *baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer);
  const size_t width = CVPixelBufferGetWidth(pixelBuffer);
  const size_t height = CVPixelBufferGetHeight(pixelBuffer);
  const size_t stride = CVPixelBufferGetBytesPerRow(pixelBuffer);
  if (baseAddress == nullptr || width == 0 || height == 0 || stride == 0) {
    CVPixelBufferUnlockBaseAddress(pixelBuffer, kCVPixelBufferLock_ReadOnly);
    return NO;
  }

  std::lock_guard<std::mutex> guard(_mutex);
  if (_sender == nullptr) {
    CVPixelBufferUnlockBaseAddress(pixelBuffer, kCVPixelBufferLock_ReadOnly);
    return NO;
  }

  NDIlib_video_frame_v2_t frame{};
  frame.xres = static_cast<int>(width);
  frame.yres = static_cast<int>(height);
  frame.FourCC = NDIlib_FourCC_type_BGRA;
  frame.frame_rate_N = static_cast<int>(frameRateNumerator);
  frame.frame_rate_D = static_cast<int>(frameRateDenominator);
  frame.picture_aspect_ratio = static_cast<float>(width) / static_cast<float>(height);
  frame.frame_format_type = NDIlib_frame_format_type_progressive;
  _lastVideoTimestampNs = ZynkoSynchronizedTimestampNs(
      captureTimestampNs, _clockOffsetMs, _lastVideoTimestampNs);
  frame.timecode = _lastVideoTimestampNs / 100;
  frame.p_data = static_cast<uint8_t *>(baseAddress);
  frame.line_stride_in_bytes = static_cast<int>(stride);
  frame.p_metadata = nullptr;
  frame.timestamp = _lastVideoTimestampNs;
  NDIlib_send_send_video_v2(_sender, &frame);
  [self sendTallyEchoIfChanged];

  CVPixelBufferUnlockBaseAddress(pixelBuffer, kCVPixelBufferLock_ReadOnly);
  return YES;
}

- (void)sendTallyEchoIfChanged {
  NDIlib_tally_t tally{};
  if (!NDIlib_send_get_tally(_sender, &tally, 0)) return;
  if (_tallyKnown && _lastTallyProgram == tally.on_program && _lastTallyPreview == tally.on_preview) return;

  _lastTallyProgram = tally.on_program;
  _lastTallyPreview = tally.on_preview;
  _tallyKnown = YES;
  NSString *xml = [NSString stringWithFormat:
      @"<ndi_tally_echo on_program=\"%@\" on_preview=\"%@\"/>",
      tally.on_program ? @"true" : @"false",
      tally.on_preview ? @"true" : @"false"];
  NDIlib_metadata_frame_t metadata{};
  metadata.p_data = const_cast<char *>(xml.UTF8String);
  NDIlib_send_send_metadata(_sender, &metadata);
}

- (BOOL)sendAudioBuffer:(AVAudioPCMBuffer *)buffer
                   gain:(float)gain
      captureTimestampNs:(int64_t)captureTimestampNs {
  if (buffer == nil || buffer.frameLength == 0 || buffer.format.channelCount == 0) return NO;
  float *const *channelData = buffer.floatChannelData;
  if (channelData == nullptr) return NO;

  const uint32_t channelCount = buffer.format.channelCount;
  const uint32_t sampleCount = buffer.frameLength;
  std::vector<float> interleaved(static_cast<size_t>(channelCount) * sampleCount);
  for (uint32_t sample = 0; sample < sampleCount; ++sample) {
    for (uint32_t channel = 0; channel < channelCount; ++channel) {
      interleaved[static_cast<size_t>(sample) * channelCount + channel] =
          channelData[channel][sample] * gain;
    }
  }

  std::lock_guard<std::mutex> guard(_mutex);
  if (_sender == nullptr) return NO;

  NDIlib_audio_frame_interleaved_32f_t frame{};
  frame.sample_rate = static_cast<int>(buffer.format.sampleRate);
  frame.no_channels = static_cast<int>(channelCount);
  frame.no_samples = static_cast<int>(sampleCount);
  _lastAudioTimestampNs = ZynkoSynchronizedTimestampNs(
      captureTimestampNs, _clockOffsetMs, _lastAudioTimestampNs);
  frame.timecode = _lastAudioTimestampNs / 100;
  frame.p_data = interleaved.data();
  NDIlib_util_send_send_audio_interleaved_32f(_sender, &frame);
  _audioAttached = YES;
  return YES;
}

- (void)stop {
  std::lock_guard<std::mutex> guard(_mutex);
  if (_sender != nullptr) {
    NDIlib_send_destroy(_sender);
    _sender = nullptr;
  }
  if (_initialized) {
    NDIlib_destroy();
    _initialized = NO;
  }
  _audioAttached = NO;
}

- (void)dealloc {
  [self stop];
}

@end
