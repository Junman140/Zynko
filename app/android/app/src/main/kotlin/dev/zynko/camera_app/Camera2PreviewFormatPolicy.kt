package dev.zynko.camera_app

import kotlin.math.abs

internal data class CameraPreviewSize(val width: Int, val height: Int)

internal data class CameraPreviewFpsRange(val lower: Int, val upper: Int)

/** Pure preview-size and frame-rate policy used before Camera2 session creation. */
internal object Camera2PreviewFormatPolicy {
    fun chooseSize(sizes: Iterable<CameraPreviewSize>): CameraPreviewSize {
        val available = sizes.toList()
        if (available.isEmpty()) return CameraPreviewSize(DEFAULT_WIDTH, DEFAULT_HEIGHT)
        val bounded = available.filter { it.width <= MAX_WIDTH && it.height <= MAX_HEIGHT }
        val candidates = bounded.ifEmpty { available }
        return candidates.minByOrNull { size ->
            abs(size.width.toDouble() / size.height - TARGET_ASPECT_RATIO) * ASPECT_WEIGHT +
                abs(size.width.toLong() * size.height - TARGET_AREA).toDouble()
        } ?: available.first()
    }

    fun supportsExactFps(ranges: Iterable<CameraPreviewFpsRange>, fps: Int): Boolean =
        ranges.any { it.lower == fps && it.upper == fps }

    fun preferredFps(
        size: CameraPreviewSize,
        ranges: Iterable<CameraPreviewFpsRange>,
    ): Int? = when {
        size.width <= PREFERRED_60_FPS_MAX_WIDTH &&
            size.height <= PREFERRED_60_FPS_MAX_HEIGHT &&
            supportsExactFps(ranges, 60) -> 60
        supportsExactFps(ranges, 30) -> 30
        else -> null
    }

    private const val DEFAULT_WIDTH = 1_280
    private const val DEFAULT_HEIGHT = 720
    private const val MAX_WIDTH = 1_920
    private const val MAX_HEIGHT = 1_080
    private const val PREFERRED_60_FPS_MAX_WIDTH = 1_280
    private const val PREFERRED_60_FPS_MAX_HEIGHT = 720
    private const val TARGET_ASPECT_RATIO = 16.0 / 9.0
    private const val ASPECT_WEIGHT = 10_000.0
    private const val TARGET_AREA = 1_280L * 720L
}
