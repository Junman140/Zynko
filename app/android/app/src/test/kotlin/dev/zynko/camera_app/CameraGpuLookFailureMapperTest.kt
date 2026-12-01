package dev.zynko.camera_app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

class CameraGpuLookFailureMapperTest {
    @Test
    fun rendererFailureUsesSafeMessageAndStableCode() {
        val failure = CameraGpuLookFailureMapper.map(
            CameraGpuLookOperation.INSTALL_LUT,
            IllegalStateException("EGL driver path=/private/device failed"),
        )

        assertEquals("lut_upload_failed", failure.code)
        assertEquals("Unable to apply the LUT. Try loading it again.", failure.safeMessage)
        assertFalse(failure.safeMessage.contains("EGL"))
        assertFalse(failure.safeMessage.contains("/private/device"))
    }

    @Test
    fun missingLutHasSpecificActionableCode() {
        val failure = CameraGpuLookFailureMapper.map(
            CameraGpuLookOperation.UPDATE_LUT,
            IllegalStateException("Load a .cube LUT first"),
        )

        assertEquals("lut_not_loaded", failure.code)
        assertEquals("Load a LUT before changing its settings.", failure.safeMessage)
    }

    @Test
    fun previewFailureHidesNativeDetail() {
        val failure = CameraGpuLookFailureMapper.map(
            CameraGpuLookOperation.UPDATE_PREVIEW,
            RuntimeException("OpenGL error 0x502"),
        )

        assertEquals("preview_update_failed", failure.code)
        assertEquals("Unable to update preview settings. Try again.", failure.safeMessage)
        assertFalse(failure.safeMessage.contains("0x502"))
    }
}
