package dev.zynko.camera_app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class Camera2PreviewReconfigurationPolicyTest {
    private val supportedSizes = listOf(
        CameraPreviewSize(1280, 720),
        CameraPreviewSize(1920, 1080),
    )
    private val supportedFps = listOf(
        CameraPreviewFpsRange(30, 30),
        CameraPreviewFpsRange(60, 60),
    )

    @Test
    fun keepsActiveConfigurationWhenNoFormatControlsAreSpecified() {
        val result = Camera2PreviewReconfigurationPolicy.resolve(
            values = emptyMap(),
            activeCameraId = "0",
            activeSize = CameraPreviewSize(1280, 720),
            activeFps = 30,
            supportedSizes = supportedSizes,
            supportedFpsRanges = supportedFps,
        )

        assertEquals(Camera2PreviewConfiguration("0", CameraPreviewSize(1280, 720), 30, false), result)
    }

    @Test
    fun resolvesLensFormatAndFpsAndReportsCameraChange() {
        val result = Camera2PreviewReconfigurationPolicy.resolve(
            values = mapOf("lens_id" to "camera-1", "format_w" to 1920, "format_h" to 1080, "fps" to 60),
            activeCameraId = "0",
            activeSize = CameraPreviewSize(1280, 720),
            activeFps = 30,
            supportedSizes = supportedSizes,
            supportedFpsRanges = supportedFps,
        )

        assertEquals(Camera2PreviewConfiguration("1", CameraPreviewSize(1920, 1080), 60, true), result)
    }

    @Test
    fun rejectsIncompleteFormatRequest() {
        val error = assertThrows(IllegalArgumentException::class.java) {
            Camera2PreviewReconfigurationPolicy.requestedSize(mapOf("format_w" to 1280))
        }

        assertEquals("Both format width and height are required", error.message)
    }

    @Test
    fun rejectsUnsupportedFormatAndExactFrameRate() {
        val unsupportedSize = assertThrows(IllegalArgumentException::class.java) {
            Camera2PreviewReconfigurationPolicy.resolve(
                values = mapOf("format_w" to 640, "format_h" to 480),
                activeCameraId = "0",
                activeSize = CameraPreviewSize(1280, 720),
                activeFps = 30,
                supportedSizes = supportedSizes,
                supportedFpsRanges = supportedFps,
            )
        }
        assertTrue(unsupportedSize.message!!.contains("format is not supported"))

        val unsupportedFps = assertThrows(IllegalArgumentException::class.java) {
            Camera2PreviewReconfigurationPolicy.resolve(
                values = mapOf("fps" to 24),
                activeCameraId = "0",
                activeSize = CameraPreviewSize(1280, 720),
                activeFps = 30,
                supportedSizes = supportedSizes,
                supportedFpsRanges = supportedFps,
            )
        }
        assertEquals("Requested 24fps is unavailable for the selected camera", unsupportedFps.message)
    }

    @Test
    fun rejectsMissingActiveCameraOrFormat() {
        assertThrows(IllegalStateException::class.java) {
            Camera2PreviewReconfigurationPolicy.resolve(
                values = emptyMap(),
                activeCameraId = null,
                activeSize = CameraPreviewSize(1280, 720),
                activeFps = 30,
                supportedSizes = supportedSizes,
                supportedFpsRanges = supportedFps,
            )
        }
        assertThrows(IllegalStateException::class.java) {
            Camera2PreviewReconfigurationPolicy.resolve(
                values = emptyMap(),
                activeCameraId = "0",
                activeSize = null,
                activeFps = 30,
                supportedSizes = supportedSizes,
                supportedFpsRanges = supportedFps,
            )
        }
    }
}
