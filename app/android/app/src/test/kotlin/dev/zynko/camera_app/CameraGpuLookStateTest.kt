package dev.zynko.camera_app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class CameraGpuLookStateTest {
    @Test
    fun emptyAndFlatMonitorStatesExposeGpuRequirement() {
        assertFalse(CameraGpuLookState().requiresGpu)
        assertTrue(CameraGpuLookState().withFlatMonitor(true).requiresGpu)
    }

    @Test
    fun lutAndMonitorUpdatesPreserveIndependentState() {
        val initial = CameraGpuLookState().withLut(testLut())
        val updated = initial.withFlatMonitor(true)

        assertTrue(updated.requiresGpu)
        assertTrue(updated.flatMonitorEnabled)
        assertEquals(initial.lut, updated.lut)
        assertFalse(initial.flatMonitorEnabled)
    }

    @Test
    fun enabledStateUpdatesTheStoredLutOnly() {
        val initial = CameraGpuLookState().withLut(testLut())
        val updated = initial.withLutEnabled(false)

        assertEquals(false, updated.lut!!.enabled)
        assertEquals(0.5, updated.lut.intensity, 0.0)
        assertEquals(true, initial.lut!!.enabled)
    }

    @Test
    fun intensityStateClampsAndRejectsNonFiniteValues() {
        val initial = CameraGpuLookState().withLut(testLut())

        assertEquals(1.0, initial.withLutIntensity(2.0).lut!!.intensity, 0.0)
        assertEquals(0.0, initial.withLutIntensity(-1.0).lut!!.intensity, 0.0)
        assertThrows(IllegalArgumentException::class.java) {
            initial.withLutIntensity(Double.NaN)
        }
    }

    @Test
    fun lutControlsRequireAnInstalledLut() {
        assertThrows(IllegalStateException::class.java) {
            CameraGpuLookState().withLutEnabled(false)
        }
        assertThrows(IllegalStateException::class.java) {
            CameraGpuLookState().withLutIntensity(0.5)
        }
    }

    private fun testLut() = GpuLutState(
        size = 17,
        rgba32f = ByteArray(17 * 17 * 17 * 4 * Float.SIZE_BYTES),
        domainMin = listOf(0.0, 0.0, 0.0),
        domainMax = listOf(1.0, 1.0, 1.0),
        enabled = true,
        intensity = 0.5,
    )
}
