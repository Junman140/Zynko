package dev.zynko.camera_app

import org.junit.Assert.assertEquals
import org.junit.Test

class CameraUsbOutputStatusProjectorTest {
    @Test
    fun reportsDisconnectedExternalDisplay() {
        val status = project(displayConnected = false)

        assertEquals(false, status["connected"])
        assertEquals(false, status["running"])
        assertEquals("No compatible external display connected", status["reason"])
    }

    @Test
    fun reportsConnectedDisplayWhenCleanOutputIsOff() {
        val status = project(displayConnected = true)

        assertEquals(true, status["available"])
        assertEquals(true, status["supported"])
        assertEquals(false, status["running"])
        assertEquals("External display detected; clean output is off", status["reason"])
    }

    @Test
    fun requestsOutputButWaitsForCameraPreview() {
        val status = project(displayConnected = true, requested = true)

        assertEquals(false, status["running"])
        assertEquals("Start camera preview to enable clean output", status["reason"])
    }

    @Test
    fun reportsOutputPreparingUntilRendererIsAttached() {
        val status = project(
            displayConnected = true,
            requested = true,
            cameraRunning = true,
        )

        assertEquals(false, status["running"])
        assertEquals("Preparing clean output on the external display", status["reason"])
    }

    @Test
    fun reportsRunningOutputWithActivePreviewDimensions() {
        val status = project(
            displayConnected = true,
            requested = true,
            cameraRunning = true,
            outputAttached = true,
            previewWidth = 1_920,
            previewHeight = 1_080,
        )

        assertEquals(true, status["running"])
        assertEquals("1920x1080", status["mode"])
        assertEquals("", status["reason"])
    }

    private fun project(
        displayConnected: Boolean,
        requested: Boolean = false,
        cameraRunning: Boolean = false,
        outputAttached: Boolean = false,
        previewWidth: Int? = null,
        previewHeight: Int? = null,
    ) = CameraUsbOutputStatusProjector.project(
        displayConnected = displayConnected,
        requested = requested,
        cameraRunning = cameraRunning,
        outputAttached = outputAttached,
        previewWidth = previewWidth,
        previewHeight = previewHeight,
    )
}
