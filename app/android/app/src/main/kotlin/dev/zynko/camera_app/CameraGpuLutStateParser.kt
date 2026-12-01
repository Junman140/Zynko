package dev.zynko.camera_app

internal data class GpuLutState(
    val size: Int,
    val rgba32f: ByteArray,
    val domainMin: List<Double>,
    val domainMax: List<Double>,
    val enabled: Boolean,
    val intensity: Double,
)

/** Validates native LUT channel payloads before storing or applying them. */
internal object CameraGpuLutStateParser {
    private val supportedSizes = setOf(17, 33, 65)

    fun parse(values: Map<*, *>): GpuLutState? {
        val sizeValue = (values["size"] as? Number)?.toDouble() ?: return null
        if (!sizeValue.isFinite() || sizeValue % 1.0 != 0.0) return null
        val size = sizeValue.toInt()
        if (size !in supportedSizes) return null

        val rgba32f = values["rgba32f"] as? ByteArray ?: return null
        val expectedByteCount = size * size * size * 4 * Float.SIZE_BYTES
        if (rgba32f.size != expectedByteCount) return null

        val domainMin = parseDomain(values["domain_min"]) ?: return null
        val domainMax = parseDomain(values["domain_max"]) ?: return null
        if (domainMin.indices.any { domainMin[it] >= domainMax[it] }) return null

        val intensity = if (values.containsKey("intensity")) {
            (values["intensity"] as? Number)?.toDouble() ?: return null
        } else {
            1.0
        }
        if (!intensity.isFinite()) return null
        val enabled = if (values.containsKey("enabled")) {
            values["enabled"] as? Boolean ?: return null
        } else {
            true
        }

        return GpuLutState(
            size = size,
            rgba32f = rgba32f,
            domainMin = domainMin,
            domainMax = domainMax,
            enabled = enabled,
            intensity = intensity.coerceIn(0.0, 1.0),
        )
    }

    private fun parseDomain(value: Any?): List<Double>? {
        val values = value as? List<*> ?: return null
        if (values.size != 3) return null
        val domain = values.map { (it as? Number)?.toDouble() ?: return null }
        return domain.takeIf { components -> components.all(Double::isFinite) }
    }
}
