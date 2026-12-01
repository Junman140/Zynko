package dev.zynko.camera_app

import org.junit.Assert.assertEquals
import org.junit.Test

class Camera2ExposureTimingMapperTest {
    @Test
    fun targetFrameRateSetsMinimumFrameDuration() {
        val atSixtyFps = mapShutter(5_000.0, fps = 60)
        val atTwentyFourFps = mapShutter(5_000.0, fps = 24)

        assertEquals(5_000_000L, atSixtyFps.exposureTimeNs)
        assertEquals(16_666_666L, atSixtyFps.frameDurationNs)
        assertEquals(41_666_666L, atTwentyFourFps.frameDurationNs)
    }

    @Test
    fun longExposureKeepsFrameDurationAtLeastAsLongAsExposure() {
        val timing = mapShutter(25_000.0, fps = 60)

        assertEquals(25_000_000L, timing.exposureTimeNs)
        assertEquals(25_000_000L, timing.frameDurationNs)
    }

    @Test
    fun exposureAndFrameDurationRespectMaximumFrameDuration() {
        val timing = Camera2ExposureTimingMapper.map(
            requestedMicroseconds = 100_000.0,
            exposureRangeLowerNs = 10_000L,
            exposureRangeUpperNs = 120_000_000L,
            maximumFrameDurationNs = 40_000_000L,
            targetFps = 24,
        )

        assertEquals(40_000_000L, timing.exposureTimeNs)
        assertEquals(40_000_000L, timing.frameDurationNs)
    }

    @Test
    fun exposureRespectsSensorMinimumAndDefaultsToThirtyFps() {
        val timing = Camera2ExposureTimingMapper.map(
            requestedMicroseconds = 1.0,
            exposureRangeLowerNs = 10_000L,
            exposureRangeUpperNs = 100_000_000L,
            maximumFrameDurationNs = 100_000_000L,
            targetFps = null,
        )

        assertEquals(10_000L, timing.exposureTimeNs)
        assertEquals(33_333_333L, timing.frameDurationNs)
    }

    private fun mapShutter(
        requestedMicroseconds: Double,
        fps: Int,
    ): Camera2ExposureTiming = Camera2ExposureTimingMapper.map(
        requestedMicroseconds = requestedMicroseconds,
        exposureRangeLowerNs = 10_000L,
        exposureRangeUpperNs = 120_000_000L,
        maximumFrameDurationNs = 120_000_000L,
        targetFps = fps,
    )
}
