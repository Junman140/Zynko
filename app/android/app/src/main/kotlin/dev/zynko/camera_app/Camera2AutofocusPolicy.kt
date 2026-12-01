package dev.zynko.camera_app

import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CaptureRequest
import android.hardware.camera2.CaptureResult

/** Chooses the best supported AF mode for a video preview. */
internal object Camera2AutofocusPolicy {
    fun supportsSingleShot(characteristics: CameraCharacteristics): Boolean =
        (characteristics.get(CameraCharacteristics.CONTROL_AF_AVAILABLE_MODES) ?: intArrayOf())
            .contains(CaptureRequest.CONTROL_AF_MODE_AUTO)

    fun continuousMode(characteristics: CameraCharacteristics): Int {
        val modes = characteristics.get(CameraCharacteristics.CONTROL_AF_AVAILABLE_MODES)
            ?: intArrayOf()
        return when {
            modes.contains(CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_VIDEO) ->
                CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_VIDEO
            modes.contains(CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_PICTURE) ->
                CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_PICTURE
            modes.contains(CaptureRequest.CONTROL_AF_MODE_AUTO) ->
                CaptureRequest.CONTROL_AF_MODE_AUTO
            else -> CaptureRequest.CONTROL_AF_MODE_OFF
        }
    }

    fun stateLabel(state: Int?): String = when (state) {
        CaptureResult.CONTROL_AF_STATE_PASSIVE_SCAN,
        CaptureResult.CONTROL_AF_STATE_ACTIVE_SCAN -> "focusing"
        CaptureResult.CONTROL_AF_STATE_PASSIVE_FOCUSED,
        CaptureResult.CONTROL_AF_STATE_FOCUSED_LOCKED -> "focused"
        CaptureResult.CONTROL_AF_STATE_PASSIVE_UNFOCUSED,
        CaptureResult.CONTROL_AF_STATE_NOT_FOCUSED_LOCKED -> "unfocused"
        CaptureResult.CONTROL_AF_STATE_INACTIVE -> "inactive"
        else -> "unknown"
    }

    fun modeLabel(mode: Int?): String = when (mode) {
        CaptureResult.CONTROL_AF_MODE_CONTINUOUS_VIDEO -> "continuous_video"
        CaptureResult.CONTROL_AF_MODE_CONTINUOUS_PICTURE -> "continuous_picture"
        CaptureResult.CONTROL_AF_MODE_AUTO -> "auto"
        CaptureResult.CONTROL_AF_MODE_OFF -> "manual_or_fixed"
        else -> "unknown"
    }
}
