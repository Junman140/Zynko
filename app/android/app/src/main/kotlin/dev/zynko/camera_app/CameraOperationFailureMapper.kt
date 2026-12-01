package dev.zynko.camera_app

internal enum class CameraPlatformOperation {
    APPLY_CONTROLS,
    RECONFIGURE_PREVIEW,
    READ_CAPABILITIES,
    START_NDI,
    STOP_NDI,
    START_USB_OUTPUT,
    STOP_USB_OUTPUT,
    OPEN_CAMERA,
    START_AUDIO,
    STOP_AUDIO,
    OPEN_SETTINGS,
    OPEN_NDI_WEBSITE,
}

internal data class CameraPlatformFailure(
    val code: String,
    val safeMessage: String,
)

/** Stable operator-facing failures for Camera2 operations. */
internal object CameraOperationFailureMapper {
    fun map(operation: CameraPlatformOperation): CameraPlatformFailure = when (operation) {
        CameraPlatformOperation.APPLY_CONTROLS -> CameraPlatformFailure(
            code = "camera_control_failed",
            safeMessage = "Unable to apply camera controls. Check the values and try again.",
        )
        CameraPlatformOperation.RECONFIGURE_PREVIEW -> CameraPlatformFailure(
            code = "camera_reconfigure_failed",
            safeMessage = "Unable to change the camera format. Try again.",
        )
        CameraPlatformOperation.READ_CAPABILITIES -> CameraPlatformFailure(
            code = "capability_read_failed",
            safeMessage = "Unable to read camera capabilities. Try again.",
        )
        CameraPlatformOperation.START_NDI -> CameraPlatformFailure(
            code = "ndi_video_unavailable",
            safeMessage = "Unable to start NDI video output. Check the camera format and try again.",
        )
        CameraPlatformOperation.STOP_NDI -> CameraPlatformFailure(
            code = "ndi_stop_reconfigure_failed",
            safeMessage = "Unable to stop NDI output cleanly. Restart the preview if it remains unavailable.",
        )
        CameraPlatformOperation.START_USB_OUTPUT -> CameraPlatformFailure(
            code = "usb_output_start_failed",
            safeMessage = "Unable to start USB-C video output. Check the display connection and try again.",
        )
        CameraPlatformOperation.STOP_USB_OUTPUT -> CameraPlatformFailure(
            code = "usb_output_stop_failed",
            safeMessage = "Unable to stop USB-C video output. Check the display connection and try again.",
        )
        CameraPlatformOperation.OPEN_CAMERA -> CameraPlatformFailure(
            code = "camera_open_failed",
            safeMessage = "Unable to open the camera preview. Check camera permission and availability.",
        )
        CameraPlatformOperation.START_AUDIO -> CameraPlatformFailure(
            code = "audio_error",
            safeMessage = "Unable to start microphone capture. Check microphone access and try again.",
        )
        CameraPlatformOperation.STOP_AUDIO -> CameraPlatformFailure(
            code = "audio_error",
            safeMessage = "Unable to stop microphone capture. Restart the preview and try again.",
        )
        CameraPlatformOperation.OPEN_SETTINGS -> CameraPlatformFailure(
            code = "settings_unavailable",
            safeMessage = "Unable to open app settings. Open Settings and find Zynko to change permissions.",
        )
        CameraPlatformOperation.OPEN_NDI_WEBSITE -> CameraPlatformFailure(
            code = "url_unavailable",
            safeMessage = "Unable to open the NDI website on this device.",
        )
    }

    fun mapCameraOpen(error: Exception): CameraPlatformFailure {
        val message = error.message
        if (message == "Requested preview format is unsupported" ||
            message?.startsWith("Requested ") == true && message.endsWith(" is unsupported for this camera format")
        ) {
            return CameraPlatformFailure(
                code = "camera_open_failed",
                safeMessage = message,
            )
        }
        return map(CameraPlatformOperation.OPEN_CAMERA)
    }
}
