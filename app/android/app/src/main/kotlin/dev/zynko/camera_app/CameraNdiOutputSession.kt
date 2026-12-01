package dev.zynko.camera_app

import android.graphics.ImageFormat
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.media.Image
import android.os.Handler
import android.util.Log
import android.util.Size
import android.view.Surface

internal data class CameraNdiPreviewConfiguration(
    val handler: Handler?,
    val device: CameraDevice?,
    val previewSize: Size?,
    val characteristics: CameraCharacteristics?,
    val fps: Int?,
    val rotationDegrees: Int,
    val previewSurface: Surface?,
    val gpuFrameSourceActive: Boolean = false,
    val previewReady: Boolean = false,
)

internal enum class CameraNdiFrameSource {
    GPU,
    GPU_PREVIEW_NOT_READY,
    YUV_READER,
}

internal fun CameraNdiPreviewConfiguration.ndiFrameSource(): CameraNdiFrameSource = when {
    gpuFrameSourceActive && previewReady -> CameraNdiFrameSource.GPU
    gpuFrameSourceActive -> CameraNdiFrameSource.GPU_PREVIEW_NOT_READY
    else -> CameraNdiFrameSource.YUV_READER
}

/** Owns NDI frame-reader setup and retries while the service owns Camera2 resources. */
internal class CameraNdiOutputSession(
    private val frameReader: CameraNdiFrameReader,
    private val currentConfiguration: () -> CameraNdiPreviewConfiguration,
    private val pausePreview: () -> Unit,
    private val configurePreview: (
        CameraNdiPreviewConfiguration,
        onReady: () -> Unit,
        onFailure: (String) -> Unit,
    ) -> Unit,
    private val sendFrame: (Image) -> Unit,
    private val postResult: (() -> Unit) -> Unit,
    private val reportFailure: (CameraPlatformOperation, CameraOperationResult, Exception?, String?) -> Unit,
) {
    fun start(result: CameraOperationResult) {
        val initial = currentConfiguration()
        val handler = initial.handler
        val device = initial.device
        if (handler == null || device == null) {
            postResult {
                result.error("camera_not_running", "Start camera preview before starting NDI video", null)
            }
            return
        }
        handler.post {
            try {
                val configuration = currentConfiguration()
                if (configuration.handler !== handler || configuration.device !== device) {
                    postResult {
                        result.error("camera_not_running", "Start camera preview before starting NDI video", null)
                    }
                    return@post
                }
                when (configuration.ndiFrameSource()) {
                    CameraNdiFrameSource.GPU -> {
                        // The active renderer already sends clean program frames to NDI.
                        // Adding a YUV surface here can exceed Camera2 stream limits.
                        postResult { result.success(CameraNdiManager.status()) }
                    }
                    CameraNdiFrameSource.GPU_PREVIEW_NOT_READY -> {
                        postResult {
                            result.error("preview_not_ready", "Wait for camera preview before starting NDI video", null)
                        }
                    }
                    CameraNdiFrameSource.YUV_READER ->
                        startOnCameraThread(configuration, device, handler, result)
                }
            } catch (error: Exception) {
                frameReader.close()
                reportFailure(CameraPlatformOperation.START_NDI, result, error, null)
            }
        }
    }

    fun stop(result: CameraOperationResult) {
        val handler = currentConfiguration().handler
        if (handler == null || !frameReader.isRunning) {
            postResult { result.success(null) }
            return
        }
        handler.post {
            try {
                val configuration = currentConfiguration()
                pausePreview()
                frameReader.close()
                if (configuration.device == null || configuration.previewSurface == null) {
                    postResult { result.success(null) }
                    return@post
                }
                val restoreConfiguration = configuration.copy(
                    previewSize = configuration.previewSize ?: Size(1280, 720),
                )
                configurePreview(
                    restoreConfiguration,
                    { postResult { result.success(null) } },
                    { message -> reportFailure(CameraPlatformOperation.STOP_NDI, result, null, message) },
                )
            } catch (error: Exception) {
                frameReader.close()
                reportFailure(CameraPlatformOperation.STOP_NDI, result, error, null)
            }
        }
    }

    private fun startOnCameraThread(
        configuration: CameraNdiPreviewConfiguration,
        device: CameraDevice,
        handler: Handler,
        result: CameraOperationResult,
    ) {
        val size = configuration.previewSize
            ?: throw IllegalStateException("Active preview format is unavailable")
        val characteristics = configuration.characteristics
            ?: throw IllegalStateException("Camera characteristics are unavailable")
        val outputSizes = characteristics
            .get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
            ?.getOutputSizes(ImageFormat.YUV_420_888)
            .orEmpty()
        val swapsAxes = configuration.rotationDegrees.mod(180) != 0
        val ndiMaxLongEdge = CameraNdiManager.status()["video_max_long_edge"] as? Int ?: 1920
        CameraNdiManager.setVideoDimensions(0, 0)
        val ndiFormats = CameraNdiFormatSelector.select(
            outputSizes.map { CameraNdiOutputFormat(it.width, it.height) },
            maxLongEdge = ndiMaxLongEdge,
            swapsAxes = swapsAxes,
        ).map { Size(it.width, it.height) }
        if (ndiFormats.isEmpty()) {
            throw IllegalStateException("This camera has no compatible YUV output for NDI")
        }
        pausePreview()

        CameraNdiFormatRetryCoordinator(
            candidates = ndiFormats,
            attempt = { ndiSize, onSuccess, onFailure ->
                try {
                    frameReader.start(
                        ndiSize,
                        onFrame = sendFrame,
                        onFrameFailure = { error ->
                            Log.w("ZynkoCamera", "Could not acquire or send NDI camera frame", error)
                        },
                    )
                    val surface = configuration.previewSurface
                        ?: throw IllegalStateException("Preview surface is unavailable")
                    val attemptConfiguration = configuration.copy(previewSurface = surface)
                    configurePreview(
                        attemptConfiguration,
                        {
                            val axisSwap = configuration.rotationDegrees.mod(180) != 0
                            CameraNdiManager.setVideoDimensions(
                                if (axisSwap) ndiSize.height else ndiSize.width,
                                if (axisSwap) ndiSize.width else ndiSize.height,
                            )
                            onSuccess()
                        },
                        { message ->
                            Log.i(
                                "ZynkoCamera",
                                "NDI camera format ${ndiSize.width}×${ndiSize.height} unavailable: $message",
                            )
                            onFailure(message)
                        },
                    )
                } catch (error: Exception) {
                    onFailure(error.message ?: "Unable to create NDI camera output")
                }
            },
            onSucceeded = {
                postResult { result.success(CameraNdiManager.status()) }
            },
            onExhausted = { lastError ->
                frameReader.close()
                val message = lastError ?: "No supported camera output combination was found for NDI"
                if (configuration.previewSurface == null) {
                    reportFailure(CameraPlatformOperation.START_NDI, result, null, message)
                } else {
                    configurePreview(
                        configuration,
                        { reportFailure(CameraPlatformOperation.START_NDI, result, null, message) },
                        { fallbackMessage ->
                            reportFailure(
                                CameraPlatformOperation.START_NDI,
                                result,
                                null,
                                "$message; preview restore failed: $fallbackMessage",
                            )
                        },
                    )
                }
            },
        ).start()
    }
}
