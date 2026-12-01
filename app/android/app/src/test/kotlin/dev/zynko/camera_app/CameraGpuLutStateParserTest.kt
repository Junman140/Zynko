package dev.zynko.camera_app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

class CameraGpuLutStateParserTest {
    @Test
    fun parsesSupportedPayloadAndAppliesDefaults() {
        val payload = validPayload()

        val state = CameraGpuLutStateParser.parse(payload)

        assertNotNull(state)
        assertEquals(17, state!!.size)
        assertEquals(listOf(0.0, 0.0, 0.0), state.domainMin)
        assertEquals(listOf(1.0, 1.0, 1.0), state.domainMax)
        assertEquals(true, state.enabled)
        assertEquals(1.0, state.intensity, 0.0)
    }

    @Test
    fun acceptsOptionalSettingsAndClampsIntensity() {
        val payload = validPayload().apply {
            put("enabled", false)
            put("intensity", 1.5)
        }

        val state = CameraGpuLutStateParser.parse(payload)

        assertNotNull(state)
        assertEquals(false, state!!.enabled)
        assertEquals(1.0, state.intensity, 0.0)
    }

    @Test
    fun rejectsUnsupportedOrFractionalCubeSize() {
        assertNull(CameraGpuLutStateParser.parse(validPayload().apply { put("size", 16) }))
        assertNull(CameraGpuLutStateParser.parse(validPayload().apply { put("size", 17.5) }))
    }

    @Test
    fun rejectsTruncatedOrOversizedBinaryData() {
        val expectedSize = 17 * 17 * 17 * 4 * Float.SIZE_BYTES
        assertNull(
            CameraGpuLutStateParser.parse(
                validPayload().apply { put("rgba32f", ByteArray(expectedSize - 1)) },
            ),
        )
        assertNull(
            CameraGpuLutStateParser.parse(
                validPayload().apply { put("rgba32f", ByteArray(expectedSize + 1)) },
            ),
        )
    }

    @Test
    fun rejectsMalformedNonFiniteAndInvertedRgbDomains() {
        assertNull(
            CameraGpuLutStateParser.parse(
                validPayload().apply { put("domain_min", listOf(0.0, "bad", 0.0)) },
            ),
        )
        assertNull(
            CameraGpuLutStateParser.parse(
                validPayload().apply { put("domain_max", listOf(1.0, 1.0)) },
            ),
        )
        assertNull(
            CameraGpuLutStateParser.parse(
                validPayload().apply { put("domain_min", listOf(0.0, Double.NaN, 0.0)) },
            ),
        )
        assertNull(
            CameraGpuLutStateParser.parse(
                validPayload().apply { put("domain_min", listOf(0.0, 1.0, 0.0)) },
            ),
        )
    }

    @Test
    fun rejectsNonFiniteIntensity() {
        assertNull(
            CameraGpuLutStateParser.parse(validPayload().apply { put("intensity", Double.NaN) }),
        )
        assertNull(
            CameraGpuLutStateParser.parse(validPayload().apply { put("intensity", "high") }),
        )
        assertNull(
            CameraGpuLutStateParser.parse(validPayload().apply { put("enabled", "yes") }),
        )
    }

    private fun validPayload(): MutableMap<String, Any?> = mutableMapOf(
        "size" to 17,
        "rgba32f" to ByteArray(17 * 17 * 17 * 4 * Float.SIZE_BYTES),
        "domain_min" to listOf(0.0, 0.0, 0.0),
        "domain_max" to listOf(1.0, 1.0, 1.0),
    )
}
