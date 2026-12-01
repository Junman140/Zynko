package dev.zynko.camera_app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class Camera2PreviewFormatPolicyTest {
    @Test
    fun emptyCameraFormatListUsesTheDefaultPreviewSize() {
        assertEquals(
            CameraPreviewSize(1_280, 720),
            Camera2PreviewFormatPolicy.chooseSize(emptyList()),
        )
    }

    @Test
    fun sizeSelectionPrefersBoundedSixteenByNineNearTheDefaultArea() {
        val chosen = Camera2PreviewFormatPolicy.chooseSize(
            listOf(
                CameraPreviewSize(1_920, 1_080),
                CameraPreviewSize(1_280, 720),
                CameraPreviewSize(1_024, 768),
            ),
        )

        assertEquals(CameraPreviewSize(1_280, 720), chosen)
    }

    @Test
    fun sizeSelectionUsesUnboundedCandidatesOnlyWhenNoBoundedSizeExists() {
        val chosen = Camera2PreviewFormatPolicy.chooseSize(
            listOf(
                CameraPreviewSize(3_840, 2_160),
                CameraPreviewSize(2_560, 1_440),
            ),
        )

        assertEquals(CameraPreviewSize(2_560, 1_440), chosen)
    }

    @Test
    fun exactFpsRequiresAFixedTargetRange() {
        val ranges = listOf(
            CameraPreviewFpsRange(15, 30),
            CameraPreviewFpsRange(60, 60),
        )

        assertTrue(Camera2PreviewFormatPolicy.supportsExactFps(ranges, 60))
        assertFalse(Camera2PreviewFormatPolicy.supportsExactFps(ranges, 30))
    }

    @Test
    fun smallPreviewPrefersSixtyFpsButFallsBackToThirty() {
        val size = CameraPreviewSize(1_280, 720)

        assertEquals(
            60,
            Camera2PreviewFormatPolicy.preferredFps(
                size,
                listOf(CameraPreviewFpsRange(30, 30), CameraPreviewFpsRange(60, 60)),
            ),
        )
        assertEquals(
            30,
            Camera2PreviewFormatPolicy.preferredFps(
                size,
                listOf(CameraPreviewFpsRange(30, 30)),
            ),
        )
    }

    @Test
    fun largerPreviewUsesThirtyFpsWhenBothRatesAreAvailable() {
        assertEquals(
            30,
            Camera2PreviewFormatPolicy.preferredFps(
                CameraPreviewSize(1_920, 1_080),
                listOf(CameraPreviewFpsRange(30, 30), CameraPreviewFpsRange(60, 60)),
            ),
        )
    }
}
