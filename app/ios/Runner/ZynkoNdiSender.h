#import <AVFoundation/AVFoundation.h>
#import <Foundation/Foundation.h>

#include <stdint.h>

NS_ASSUME_NONNULL_BEGIN

@interface ZynkoNdiSender : NSObject

- (nullable instancetype)initWithSourceName:(NSString *)sourceName;

@property(nonatomic, readonly, getter=isRunning) BOOL running;
@property(nonatomic, readonly) BOOL audioAttached;

- (BOOL)setClockOffsetMs:(double)offsetMs;
- (BOOL)sendVideoPixelBuffer:(CVPixelBufferRef)pixelBuffer
          frameRateNumerator:(NSInteger)frameRateNumerator
        frameRateDenominator:(NSInteger)frameRateDenominator
          captureTimestampNs:(int64_t)captureTimestampNs;
- (BOOL)sendAudioBuffer:(AVAudioPCMBuffer *)buffer
                   gain:(float)gain
      captureTimestampNs:(int64_t)captureTimestampNs;
- (void)stop;

@end

NS_ASSUME_NONNULL_END
