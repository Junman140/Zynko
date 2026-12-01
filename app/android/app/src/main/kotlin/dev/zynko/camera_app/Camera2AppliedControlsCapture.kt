package dev.zynko.camera_app

import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CaptureFailure
import android.hardware.camera2.CaptureRequest
import android.hardware.camera2.TotalCaptureResult
import android.util.Log

internal data class Camera2AppliedControlsContext(
    val previewWidth: Int?,
    val previewHeight: Int?,
    val fps: Int?,
    val cameraId: String?,
)

/** Runs a one-shot Camera2 capture and projects the applied controls for the Flutter caller. */
internal class Camera2AppliedControlsCapture(
    private val readAppliedValues: (TotalCaptureResult, CameraCharacteristics) -> Map<String, Any>,
    private val readContext: () -> Camera2AppliedControlsContext,
    private val postResult: (() -> Unit) -> Unit,
) {
    fun capture(
        session: CameraCaptureSession,
        handler: android.os.Handler,
        request: CaptureRequest.Builder,
        characteristics: CameraCharacteristics,
        values: Map<String, Any?>,
        result: CameraOperationResult,
        resetFocusTrigger: (Boolean) -> Unit,
    ) {
        val tapFocus = values.containsKey("tap_x") && values.containsKey("tap_y")
        val triggerFocus = tapFocus ||
            values["focus_mode"] == "locked"
        if (triggerFocus) {
            request.set(CaptureRequest.CONTROL_AF_TRIGGER, CaptureRequest.CONTROL_AF_TRIGGER_START)
        }
        session.capture(
            request.build(),
            object : CameraCaptureSession.CaptureCallback() {
                override fun onCaptureCompleted(
                    session: CameraCaptureSession,
                    request: CaptureRequest,
                    captureResult: TotalCaptureResult,
                ) {
                    if (triggerFocus) resetFocusTrigger(tapFocus)
                    val context = readContext()
                    val projected = Camera2AppliedControlsProjector.project(
                        applied = readAppliedValues(captureResult, characteristics),
                        requested = values,
                        previewWidth = context.previewWidth,
                        previewHeight = context.previewHeight,
                        fps = context.fps,
                        cameraId = context.cameraId,
                    )
                    postResult { result.success(projected) }
                }

                override fun onCaptureFailed(
                    session: CameraCaptureSession,
                    request: CaptureRequest,
                    failure: CaptureFailure,
                ) {
                    if (triggerFocus) resetFocusTrigger(tapFocus)
                    Log.w(
                        "ZynkoCamera",
                        "camera_control_failed capture request rejected; reason=${failure.reason}",
                    )
                    val mapped = CameraOperationFailureMapper.map(CameraPlatformOperation.APPLY_CONTROLS)
                    postResult { result.error(mapped.code, mapped.safeMessage, null) }
                }
            },
            handler,
        )
    }
}
