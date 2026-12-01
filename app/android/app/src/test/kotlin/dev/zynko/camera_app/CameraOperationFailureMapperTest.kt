package dev.zynko.camera_app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

class CameraOperationFailureMapperTest {
    @Test
    fun controlFailuresHaveStableSafeText() {
        val failure = CameraOperationFailureMapper.map(CameraPlatformOperation.APPLY_CONTROLS)

        assertEquals("camera_control_failed", failure.code)
        assertEquals(
            "Unable to apply camera controls. Check the values and try again.",
            failure.safeMessage,
        )
        assertFalse(failure.safeMessage.contains("CameraAccessException"))
    }

    @Test
    fun reconfigurationFailuresHaveStableSafeText() {
        val failure = CameraOperationFailureMapper.map(CameraPlatformOperation.RECONFIGURE_PREVIEW)

        assertEquals("camera_reconfigure_failed", failure.code)
        assertEquals("Unable to change the camera format. Try again.", failure.safeMessage)
    }

    @Test
    fun capabilityFailuresHaveStableSafeText() {
        val failure = CameraOperationFailureMapper.map(CameraPlatformOperation.READ_CAPABILITIES)

        assertEquals("capability_read_failed", failure.code)
        assertEquals("Unable to read camera capabilities. Try again.", failure.safeMessage)
    }

    @Test
    fun ndiStartAndStopFailuresHaveStableSafeText() {
        val start = CameraOperationFailureMapper.map(CameraPlatformOperation.START_NDI)
        val stop = CameraOperationFailureMapper.map(CameraPlatformOperation.STOP_NDI)

        assertEquals("ndi_video_unavailable", start.code)
        assertEquals(
            "Unable to start NDI video output. Check the camera format and try again.",
            start.safeMessage,
        )
        assertEquals("ndi_stop_reconfigure_failed", stop.code)
        assertEquals(
            "Unable to stop NDI output cleanly. Restart the preview if it remains unavailable.",
            stop.safeMessage,
        )
    }

    @Test
    fun usbOutputFailureHasStableSafeText() {
        val failure = CameraOperationFailureMapper.map(CameraPlatformOperation.START_USB_OUTPUT)
        val stop = CameraOperationFailureMapper.map(CameraPlatformOperation.STOP_USB_OUTPUT)

        assertEquals("usb_output_start_failed", failure.code)
        assertEquals(
            "Unable to start USB-C video output. Check the display connection and try again.",
            failure.safeMessage,
        )
        assertEquals("usb_output_stop_failed", stop.code)
        assertEquals(
            "Unable to stop USB-C video output. Check the display connection and try again.",
            stop.safeMessage,
        )
    }

    @Test
    fun cameraOpenFailureHidesSystemDetailsButPreservesUnsupportedFormatGuidance() {
        val systemFailure = CameraOperationFailureMapper.mapCameraOpen(
            IllegalStateException("CameraAccessException: service is down at /system/private"),
        )
        val formatFailure = CameraOperationFailureMapper.mapCameraOpen(
            IllegalArgumentException("Requested 60fps is unsupported for this camera format"),
        )

        assertEquals("camera_open_failed", systemFailure.code)
        assertEquals(
            "Unable to open the camera preview. Check camera permission and availability.",
            systemFailure.safeMessage,
        )
        assertFalse(systemFailure.safeMessage.contains("/system/private"))
        assertEquals("Requested 60fps is unsupported for this camera format", formatFailure.safeMessage)
    }

    @Test
    fun previewSessionFailuresUseSafeMessages() {
        assertEquals(
            "Unable to apply camera settings to the preview. Try again.",
            Camera2PreviewSessionFailure.REQUEST.safeMessage,
        )
        assertEquals(
            "Camera preview could not be configured. Try a different format.",
            Camera2PreviewSessionFailure.CONFIGURATION.safeMessage,
        )
        assertEquals(
            "Unable to configure camera preview. Try again.",
            Camera2PreviewSessionFailure.CREATION.safeMessage,
        )
    }

    @Test
    fun audioAndPlatformNavigationFailuresUseSafeMessages() {
        assertEquals(
            "Unable to start microphone capture. Check microphone access and try again.",
            CameraOperationFailureMapper.map(CameraPlatformOperation.START_AUDIO).safeMessage,
        )
        assertEquals(
            "Unable to stop microphone capture. Restart the preview and try again.",
            CameraOperationFailureMapper.map(CameraPlatformOperation.STOP_AUDIO).safeMessage,
        )
        assertEquals(
            "Unable to open app settings. Open Settings and find Zynko to change permissions.",
            CameraOperationFailureMapper.map(CameraPlatformOperation.OPEN_SETTINGS).safeMessage,
        )
        assertEquals(
            "Unable to open the NDI website on this device.",
            CameraOperationFailureMapper.map(CameraPlatformOperation.OPEN_NDI_WEBSITE).safeMessage,
        )
    }
}
