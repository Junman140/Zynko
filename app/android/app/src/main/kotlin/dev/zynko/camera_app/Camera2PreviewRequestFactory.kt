package dev.zynko.camera_app

import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CaptureRequest
import android.util.Range
import android.view.Surface

/** Creates a preview request with camera defaults and the last saved control values applied. */
internal class Camera2PreviewRequestFactory(
    private val controlMapper: Camera2ControlMapper,
) {
    fun create(
        camera: CameraDevice,
        previewSurface: Surface,
        ndiSurface: Surface?,
        characteristics: CameraCharacteristics,
        savedControls: Map<String, Any?>,
        fps: Int?,
    ): CaptureRequest.Builder {
        val request = camera.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW)
        request.addTarget(previewSurface)
        if (ndiSurface != null) request.addTarget(ndiSurface)
        request.set(CaptureRequest.CONTROL_MODE, CaptureRequest.CONTROL_MODE_AUTO)
        request.set(CaptureRequest.CONTROL_AF_MODE, Camera2AutofocusPolicy.continuousMode(characteristics))
        request.set(CaptureRequest.CONTROL_AWB_MODE, CaptureRequest.CONTROL_AWB_MODE_AUTO)
        if (fps != null) {
            request.set(CaptureRequest.CONTROL_AE_TARGET_FPS_RANGE, Range(fps, fps))
        }
        if (savedControls.isNotEmpty()) {
            controlMapper.applyToRequest(characteristics, request, savedControls, targetFps = fps)
        }
        return request
    }
}
