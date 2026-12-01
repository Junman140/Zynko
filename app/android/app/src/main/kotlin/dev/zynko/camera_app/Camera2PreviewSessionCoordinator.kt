package dev.zynko.camera_app

import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CaptureRequest
import android.os.Handler
import android.view.Surface

internal enum class Camera2PreviewSessionFailure(val code: String, val safeMessage: String) {
    REQUEST("camera.preview_request_failed", "Unable to apply camera settings to the preview. Try again."),
    CONFIGURATION("camera.preview_configuration_failed", "Camera preview could not be configured. Try a different format."),
    CREATION("camera.preview_session_failed", "Unable to configure camera preview. Try again."),

}

/** Owns CameraCaptureSession setup and repeating preview request submission. */
internal class Camera2PreviewSessionCoordinator(
    private val requestFactory: Camera2PreviewRequestFactory,
) {
    fun create(
        camera: CameraDevice,
        previewSurface: Surface,
        ndiSurface: Surface?,
        handler: Handler,
        fps: Int?,
        characteristics: CameraCharacteristics?,
        savedControls: Map<String, Any?>,
        captureCallback: CameraCaptureSession.CaptureCallback,
        isCurrent: () -> Boolean,
        onReady: (CameraCaptureSession, CaptureRequest.Builder) -> Unit,
        onFailure: (String, Camera2PreviewSessionFailure) -> Unit,
    ) {
        val outputs = listOfNotNull(previewSurface, ndiSurface)
        try {
            camera.createCaptureSession(
                outputs,
                object : CameraCaptureSession.StateCallback() {
                    override fun onConfigured(session: CameraCaptureSession) {
                        if (!isCurrent()) {
                            session.close()
                            return
                        }
                        try {
                            val request = requestFactory.create(
                                camera = camera,
                                previewSurface = previewSurface,
                                ndiSurface = ndiSurface,
                                characteristics = characteristics
                                    ?: throw IllegalStateException("Camera characteristics are unavailable"),
                                savedControls = savedControls,
                                fps = fps,
                            )
                            session.setRepeatingRequest(request.build(), captureCallback, handler)
                            onReady(session, request)
                        } catch (error: Exception) {
                            session.close()
                            android.util.Log.e("ZynkoCamera", "camera_preview_request_failed", error)
                            onFailure(
                                Camera2PreviewSessionFailure.REQUEST.safeMessage,
                                Camera2PreviewSessionFailure.REQUEST,
                            )
                        }
                    }

                    override fun onConfigureFailed(session: CameraCaptureSession) {
                        session.close()
                        onFailure(
                            Camera2PreviewSessionFailure.CONFIGURATION.safeMessage,
                            Camera2PreviewSessionFailure.CONFIGURATION,
                        )
                    }
                },
                handler,
            )
        } catch (error: Exception) {
            android.util.Log.e("ZynkoCamera", "camera_preview_session_creation_failed", error)
            onFailure(
                Camera2PreviewSessionFailure.CREATION.safeMessage,
                Camera2PreviewSessionFailure.CREATION,
            )
        }
    }
}
