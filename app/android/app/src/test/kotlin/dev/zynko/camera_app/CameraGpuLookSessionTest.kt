package dev.zynko.camera_app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.assertThrows
import org.junit.Test

class CameraGpuLookSessionTest {
    @Test
    fun appliesDesiredLookToNewRenderer() {
        val lut = lut()
        val session = session(CameraGpuLookState(lut = lut, flatMonitorEnabled = true))
        val renderer = FakeRenderer()

        session.applyTo(renderer)

        assertEquals(lut, renderer.appliedLut)
        assertEquals(true, renderer.flatMonitorEnabled)
    }

    @Test
    fun updatesRendererAndPersistsLookState() {
        val persisted = mutableListOf<CameraGpuLookState>()
        val session = session(persisted = persisted)
        val renderer = FakeRenderer()

        session.installLut(lut(), renderer)
        session.setLutEnabled(false, renderer)
        session.setLutIntensity(0.4, renderer)
        session.setFlatMonitor(true, renderer)

        assertFalse(session.state.lut?.enabled ?: true)
        assertEquals(0.4, session.state.lut?.intensity)
        assertTrue(session.state.flatMonitorEnabled)
        assertEquals(4, persisted.size)
        assertEquals(session.state, persisted.last())
        assertEquals(false, renderer.lutEnabled)
        assertEquals(0.4, renderer.intensity)
        assertTrue(renderer.flatMonitorEnabled)
    }

    @Test
    fun failedRendererUpdateDoesNotCommitOrPersistState() {
        val persisted = mutableListOf<CameraGpuLookState>()
        val session = session(persisted = persisted)
        val renderer = FakeRenderer().apply { failOnIntensity = true }

        assertThrows(IllegalStateException::class.java) {
            session.setLutIntensity(0.6, renderer)
        }

        assertEquals(CameraGpuLookState(), session.state)
        assertTrue(persisted.isEmpty())
    }

    @Test
    fun lookCanBeStoredBeforePreviewRendererExists() {
        val session = session()

        session.installLut(lut(), renderer = null)
        session.setFlatMonitor(true, renderer = null)

        assertTrue(session.state.requiresGpu)
        assertEquals(true, session.state.flatMonitorEnabled)
    }

    private fun session(
        initial: CameraGpuLookState = CameraGpuLookState(),
        persisted: MutableList<CameraGpuLookState> = mutableListOf(),
    ) = CameraGpuLookSession<FakeRenderer>(initial, persisted::add)

    private fun lut() = GpuLutState(
        size = 17,
        rgba32f = ByteArray(17 * 17 * 17 * 4 * Float.SIZE_BYTES),
        domainMin = listOf(0.0, 0.0, 0.0),
        domainMax = listOf(1.0, 1.0, 1.0),
        enabled = true,
        intensity = 1.0,
    )

    private class FakeRenderer : CameraGpuLookTarget {
        var appliedLut: GpuLutState? = null
        var lutEnabled: Boolean? = null
        var intensity: Double? = null
        var flatMonitorEnabled = false
        var failOnIntensity = false

        override fun setLut(
            size: Int,
            rgba32f: ByteArray,
            minimum: List<Double>,
            maximum: List<Double>,
            enabled: Boolean,
            intensity: Double,
        ) {
            appliedLut = GpuLutState(size, rgba32f, minimum, maximum, enabled, intensity)
        }

        override fun setLutEnabled(enabled: Boolean) {
            lutEnabled = enabled
        }

        override fun setIntensity(value: Double) {
            if (failOnIntensity) throw IllegalStateException("renderer failed")
            intensity = value
        }

        override fun setFlatMonitor(enabled: Boolean) {
            flatMonitorEnabled = enabled
        }
    }
}
