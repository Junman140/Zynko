package dev.zynko.camera_app

import kotlin.math.abs

internal data class CameraNdiOutputFormat(val width: Int, val height: Int) {
    val longEdge: Int get() = maxOf(width, height)
    val shortEdge: Int get() = minOf(width, height)
}

/** Filters and ranks camera YUV outputs for NDI encoding. */
internal object CameraNdiFormatSelector {
    fun select(
        formats: Iterable<CameraNdiOutputFormat>,
        maxLongEdge: Int,
        swapsAxes: Boolean,
    ): List<CameraNdiOutputFormat> = formats
        .filter { it.longEdge <= maxLongEdge && it.shortEdge >= MIN_SHORT_EDGE }
        .distinctBy { it.width to it.height }
        .sortedWith(
            compareBy<CameraNdiOutputFormat> { format ->
                val orientedWidth = if (swapsAxes) format.height else format.width
                val orientedHeight = if (swapsAxes) format.width else format.height
                abs(orientedWidth.toDouble() / orientedHeight - TARGET_ASPECT_RATIO)
            }.thenBy { abs(it.longEdge - PREFERRED_LONG_EDGE) }
                .thenByDescending { it.width.toLong() * it.height },
        )

    private const val MIN_SHORT_EDGE = 240
    private const val PREFERRED_LONG_EDGE = 1_920
    private const val TARGET_ASPECT_RATIO = 16.0 / 9.0
}
