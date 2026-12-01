package dev.zynko.camera_app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotSame
import org.junit.Test

class Camera2AppliedControlsProjectorTest {
    @Test
    fun addsActivePreviewAndRequestedWhiteBalanceToAppliedControls() {
        val applied = mapOf<String, Any>("iso" to 640, "shutter_us" to 8_000.0)
        val projected = Camera2AppliedControlsProjector.project(
            applied = applied,
            requested = mapOf("wb_kelvin" to 4_600),
            previewWidth = 1_920,
            previewHeight = 1_080,
            fps = 60,
            cameraId = "2",
        )

        assertEquals(640, projected["iso"])
        assertEquals(8_000.0, projected["shutter_us"])
        assertEquals(4_600.0, projected["wb_kelvin"])
        assertEquals(1_920, projected["format_w"])
        assertEquals(1_080, projected["format_h"])
        assertEquals(60, projected["fps"])
        assertEquals("camera-2", projected["lens_id"])
    }

    @Test
    fun omitsPreviewFieldsWhenConfigurationIsUnavailable() {
        val projected = Camera2AppliedControlsProjector.project(
            applied = mapOf("iso" to 200),
            requested = emptyMap(),
            previewWidth = null,
            previewHeight = 1_080,
            fps = null,
            cameraId = null,
        )

        assertEquals(mapOf("iso" to 200), projected)
        assertFalse(projected.containsKey("format_w"))
        assertFalse(projected.containsKey("format_h"))
        assertFalse(projected.containsKey("fps"))
        assertFalse(projected.containsKey("lens_id"))
    }

    @Test
    fun projectionCopiesAppliedValuesWithoutMutatingInput() {
        val applied = mapOf<String, Any>("iso" to 200)

        val projected = Camera2AppliedControlsProjector.project(
            applied = applied,
            requested = emptyMap(),
            previewWidth = 1_280,
            previewHeight = 720,
            fps = 30,
            cameraId = "0",
        )

        assertNotSame(applied, projected)
        assertEquals(mapOf("iso" to 200), applied)
    }
}
