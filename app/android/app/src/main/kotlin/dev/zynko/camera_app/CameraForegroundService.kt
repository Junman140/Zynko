package dev.zynko.camera_app

import android.Manifest
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.graphics.SurfaceTexture
import android.media.Image
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.display.DisplayManager
import android.view.Display
import android.hardware.camera2.CaptureResult
import android.hardware.camera2.CaptureRequest
import android.hardware.camera2.TotalCaptureResult
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.os.Looper
import android.util.Size
import android.view.Surface
import android.view.WindowManager
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch

/** Owns the Camera2 preview while the app is running a foreground capture task. */
class CameraForegroundService : Service() {
    private var cameraThread: HandlerThread? = null
    private var cameraHandler: Handler? = null
    private var cameraDevice: CameraDevice? = null
    private var captureSession: CameraCaptureSession? = null
    private var previewSurface: Surface? = null
    private val ndiFrameReader = CameraNdiFrameReader()
    private val ndiOutputSession = CameraNdiOutputSession(
        frameReader = ndiFrameReader,
        currentConfiguration = ::currentNdiPreviewConfiguration,
        pausePreview = ::pausePreviewForNdi,
        configurePreview = ::configureNdiPreviewSession,
        sendFrame = ::sendNdiImage,
        postResult = ::postResult,
        reportFailure = { operation, result, error, detail ->
            reportCameraFailure(operation, result, error, detail)
        },
    )
    @Volatile
    private var gpuRenderer: CameraGpuRenderer? = null
    private var cameraCharacteristics: CameraCharacteristics? = null
    private var previewRequestBuilder: CaptureRequest.Builder? = null
    private var previewTexture: SurfaceTexture? = null
    private var activeCameraId: String? = null
    internal var activePreviewSize: Size? = null
    internal var activeFps: Int? = null
    internal var ndiRotationDegrees = 0
    private val lastControls = mutableMapOf<String, Any?>()
    private val cameraControlMapper = Camera2ControlMapper { activeFps }
    private val appliedControlsCapture = Camera2AppliedControlsCapture(
        readAppliedValues = cameraControlMapper::readAppliedValues,
        readContext = {
            Camera2AppliedControlsContext(
                previewWidth = activePreviewSize?.width,
                previewHeight = activePreviewSize?.height,
                fps = activeFps,
                cameraId = activeCameraId,
            )
        },
        postResult = ::postResult,
    )
    private val previewRequestFactory = Camera2PreviewRequestFactory(cameraControlMapper)
    private val previewSessionCoordinator = Camera2PreviewSessionCoordinator(previewRequestFactory)
    private lateinit var gpuLookSession: CameraGpuLookSession<CameraGpuRenderer>
    private var cameraGeneration = 0
    private var focusRequestVersion = 0
    private data class PendingTapFocus(
        val session: CameraCaptureSession,
        val handler: Handler,
        val generation: Int,
        val focusVersion: Int,
        var resumeScheduled: Boolean = false,
    )
    private var pendingTapFocus: PendingTapFocus? = null
    @Volatile
    private var focusTelemetry: Map<String, Any> = mapOf("state" to "inactive", "mode" to "off")
    private val previewCaptureCallback = object : CameraCaptureSession.CaptureCallback() {
        override fun onCaptureCompleted(
            session: CameraCaptureSession,
            request: CaptureRequest,
            result: TotalCaptureResult,
        ) {
            if (captureSession !== session) return
            focusTelemetry = buildMap {
                put("state", Camera2AutofocusPolicy.stateLabel(result.get(CaptureResult.CONTROL_AF_STATE)))
                put("mode", Camera2AutofocusPolicy.modeLabel(result.get(CaptureResult.CONTROL_AF_MODE)))
                result.get(CaptureResult.LENS_FOCUS_DISTANCE)?.let { put("distance_diopters", it) }
            }
            val pending = pendingTapFocus
            val afState = result.get(CaptureResult.CONTROL_AF_STATE)
            if (pending?.session === session && !pending.resumeScheduled &&
                (afState == CaptureResult.CONTROL_AF_STATE_FOCUSED_LOCKED ||
                    afState == CaptureResult.CONTROL_AF_STATE_NOT_FOCUSED_LOCKED)
            ) {
                pending.resumeScheduled = true
                pending.handler.postDelayed({ resumeContinuousFocus(pending) }, 350L)
            }
        }
    }
    private var directPreviewMode = false
    private var lastDisplayRotation = -1
    private val mainHandler = Handler(Looper.getMainLooper())
    private val reconnectScheduler = CameraReconnectScheduler(
        postDelayed = { runnable, delayMs -> mainHandler.postDelayed(runnable, delayMs) },
        removeCallbacks = mainHandler::removeCallbacks,
    )
    private val usbOutputRequestSession = CameraUsbOutputRequestSession(
        initiallyRequested = CameraForegroundServiceApi.pendingUsbOutputRequested,
        onRequestedChanged = { CameraForegroundServiceApi.pendingUsbOutputRequested = it },
        syncPresentation = ::syncUsbPresentation,
        dismissPresentation = ::dismissUsbPresentation,
        isCameraRunning = { cameraHandler != null && cameraDevice != null },
        hasRenderer = { gpuRenderer != null },
        attachRenderer = { gpuRenderer?.let(usbOutputRendererSession::attachTo) },
        configurePreview = ::configureUsbOutputPreview,
        currentStatus = ::currentUsbDisplayStatus,
        postResult = ::postResult,
        reportFailure = { enabled, result, error, detail ->
            reportCameraFailure(
                if (enabled) CameraPlatformOperation.START_USB_OUTPUT
                else CameraPlatformOperation.STOP_USB_OUTPUT,
                result,
                error,
                detail,
                resultDetails = currentUsbDisplayStatus(),
            )
        },
        publishStatus = ::publishUsbOutputStatusChange,
    )
    private val usbOutputRequested get() = usbOutputRequestSession.requested
    private lateinit var usbPresentationSession: UsbPresentationSession
    private lateinit var usbOutputRendererSession: UsbOutputRendererSession<Surface, CameraGpuRenderer>

    override fun onCreate() {
        super.onCreate()
        CameraForegroundServiceApi.instance = this
        gpuLookSession = CameraGpuLookSession(CameraForegroundServiceApi.pendingGpuLook) {
            CameraForegroundServiceApi.pendingGpuLook = it
        }
        usbOutputRendererSession = UsbOutputRendererSession(
            isSurfaceValid = { surface -> surface.isValid },
            attach = { renderer, surface, width, height -> renderer.attachOutput(surface, width, height) },
            detach = { renderer, surface -> renderer.detachOutput(surface) },
            onStatusChanged = ::publishUsbOutputStatusChange,
            onFailure = CameraForegroundServiceApi::reportNotice,
            onDetachFailure = { error ->
                android.util.Log.d(
                    "ZynkoCamera",
                    "Could not detach external display from preview renderer",
                    error,
                )
            },
            onAttachFailure = { error ->
                android.util.Log.w("ZynkoCamera", "usb_output_renderer_attach_failed", error)
            },
        )
        usbPresentationSession = UsbPresentationSession(
            context = this,
            mainHandler = mainHandler,
            isOutputRequested = { usbOutputRequested },
            onOutputStatusChanged = ::publishUsbOutputStatusChange,
            onDefaultDisplayChanged = { updateDisplayRotation() },
            onSurfaceChanged = ::onUsbPresentationSurfaceChanged,
            onFailure = { CameraForegroundServiceApi.reportNotice(it) },
        )
        CameraForegroundNotification.createChannel(this)
        usbPresentationSession.startObserving()
        if (usbOutputRequested) syncUsbPresentation()
        updateDisplayRotation(emit = false)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == CameraForegroundServiceApi.ACTION_STOP) {
            stopCapture(startId)
            return START_NOT_STICKY
        }

        if (!startCaptureForeground()) return START_NOT_STICKY
        reconnectScheduler.reset()
        closeCamera()
        val texture = CameraForegroundServiceApi.pendingSurfaceTexture
        if (texture == null) {
            CameraForegroundServiceApi.reportError(
                "Camera preview texture was not created",
                "camera.texture_unavailable",
            )
            stopSelf(startId)
            return START_NOT_STICKY
        }
        openCamera(texture)
        return START_NOT_STICKY
    }

    private fun startCaptureForeground(): Boolean {
        val notification = CameraForegroundNotification.build(this)
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(
                    CameraForegroundServiceApi.NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA or
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE,
                )
            } else {
                startForeground(CameraForegroundServiceApi.NOTIFICATION_ID, notification)
            }
            return true
        } catch (error: Exception) {
            android.util.Log.e("ZynkoCamera", "camera_service_start_failed", error)
            CameraForegroundServiceApi.reportError(
                "Unable to start the camera service. Try again.",
                "camera.service_start_failed",
            )
            stopSelf()
            return false
        }
    }

    private fun openCamera(
        texture: SurfaceTexture,
        requestedCameraId: String? = null,
        requestedSize: Size? = null,
        requestedFps: Int? = null,
        onReady: (() -> Unit)? = null,
        onFailure: ((String) -> Unit)? = null,
    ) {
        if (checkSelfPermission(Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
            CameraForegroundServiceApi.reportError("Camera permission was revoked", "camera.permission_revoked")
            stopSelf()
            return
        }

        val thread = HandlerThread("ZynkoCameraThread").also { it.start() }
        cameraThread = thread
        val handler = Handler(thread.looper)
        cameraHandler = handler
        val generation = cameraGeneration

        try {
            val manager = getSystemService(Context.CAMERA_SERVICE) as CameraManager
            val cameraIds = manager.cameraIdList.toList()
            val cameraId = Camera2CameraSelectionPolicy.select(
                cameraIds = cameraIds,
                requestedCameraId = requestedCameraId,
                isBackFacing = { id ->
                    manager.getCameraCharacteristics(id)
                        .get(android.hardware.camera2.CameraCharacteristics.LENS_FACING) ==
                        android.hardware.camera2.CameraCharacteristics.LENS_FACING_BACK
                },
            )

            if (cameraId == null) {
                val message = "No camera is available on this device"
                onFailure?.invoke(message)
                CameraForegroundServiceApi.reportError(message, "camera.unavailable")
                stopSelf()
                return
            }

            val characteristics = manager.getCameraCharacteristics(cameraId)
            cameraCharacteristics = characteristics
            ndiRotationDegrees = cameraOutputRotation(characteristics)
            val sizes = characteristics
                .get(android.hardware.camera2.CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
                ?.getOutputSizes(SurfaceTexture::class.java)
                .orEmpty()
            val fpsRanges = cameraPreviewFpsRanges(characteristics)
            val size = requestedSize?.takeIf { wanted -> sizes.any { it.width == wanted.width && it.height == wanted.height } }
                ?: requestedSize?.let { throw IllegalArgumentException("Requested preview format is unsupported") }
                ?: Camera2PreviewFormatPolicy.chooseSize(
                    sizes.map { CameraPreviewSize(it.width, it.height) },
                ).let { Size(it.width, it.height) }
            if (requestedFps != null && !Camera2PreviewFormatPolicy.supportsExactFps(fpsRanges, requestedFps)) {
                throw IllegalArgumentException("Requested ${requestedFps}fps is unsupported for this camera format")
            }
            previewTexture = texture
            activeCameraId = cameraId
            val selectedFps = requestedFps ?: Camera2PreviewFormatPolicy.preferredFps(
                CameraPreviewSize(size.width, size.height),
                fpsRanges,
            )
            activePreviewSize = size
            activeFps = selectedFps
            val previewSurface: Surface
            val gpuDesired = gpuLookSession.state.requiresGpu || usbOutputRequested
            if (directPreviewMode || !gpuDesired) {
                texture.setDefaultBufferSize(size.width, size.height)
                previewSurface = Surface(texture)
                gpuRenderer = null
            } else {
                val renderer = CameraGpuRenderer(
                    texture,
                    size.width,
                    size.height,
                    selectedFps ?: 30,
                ) { rendererFailure ->
                    handleRendererFailure(rendererFailure)
                }
                gpuRenderer = renderer
                configureGpuRenderer(renderer)
                usbOutputRendererSession.attachTo(renderer)
                previewSurface = renderer.inputSurface
            }
            this.previewSurface = previewSurface

            manager.openCamera(cameraId, object : CameraDevice.StateCallback() {
                override fun onOpened(camera: CameraDevice) {
                    if (generation != cameraGeneration) {
                        camera.close()
                        return
                    }
                    cameraDevice = camera
                    createPreviewSession(
                        camera,
                        previewSurface,
                        handler,
                        generation,
                        size,
                        selectedFps,
                        {
                            if (onFailure != null) {
                                reconnectScheduler.reset()
                                CameraForegroundServiceApi.reportResumed()
                            }
                            onReady?.invoke()
                        },
                        onFailure,
                        fatalOnFailure = onFailure == null,
                    )
                }

                override fun onDisconnected(camera: CameraDevice) {
                    if (generation != cameraGeneration) {
                        camera.close()
                        return
                    }
                    camera.close()
                    scheduleCameraReconnect("Camera disconnected")
                }

                override fun onError(camera: CameraDevice, error: Int) {
                    if (generation != cameraGeneration) {
                        camera.close()
                        return
                    }
                    camera.close()
                    scheduleCameraReconnect("Camera stopped unexpectedly (error $error)")
                }
            }, handler)
        } catch (error: Exception) {
            val failure = CameraOperationFailureMapper.mapCameraOpen(error)
            android.util.Log.e("ZynkoCamera", failure.code, error)
            val message = failure.safeMessage
            if (!directPreviewMode && !usbOutputRequested && !gpuLookSession.state.requiresGpu && !CameraNdiManager.isRunning) {
                fallbackToDirectPreview(message, handler)
            } else if (onFailure != null) {
                onFailure.invoke(message)
            } else {
                CameraForegroundServiceApi.reportError(message, failure.code)
                stopSelf()
            }
        }
    }

    private fun scheduleCameraReconnect(reason: String) {
        val texture = previewTexture ?: CameraForegroundServiceApi.pendingSurfaceTexture
        val cameraId = activeCameraId
        val size = activePreviewSize
        val fps = activeFps
        if (texture == null || cameraId == null || size == null) {
            CameraForegroundServiceApi.reportError(reason, "camera.reconnect_unavailable")
            stopSelf()
            return
        }
        cameraGeneration++
        captureSession?.close()
        captureSession = null
        cameraDevice = null
        previewRequestBuilder = null
        usbOutputRendererSession.onRendererClosed()
        try {
            gpuRenderer?.close()
        } catch (error: Exception) {
            android.util.Log.w("ZynkoCamera", "Could not release the preview renderer before reconnect", error)
        }
        gpuRenderer = null
        try {
            previewSurface?.release()
        } catch (error: Exception) {
            android.util.Log.w("ZynkoCamera", "Could not release the preview surface before reconnect", error)
        }
        previewSurface = null
        cameraThread?.quitSafely()
        cameraThread = null
        cameraHandler = null

        val delayMs = reconnectScheduler.schedule {
            if (CameraForegroundServiceApi.instance !== this || previewTexture == null) return@schedule
            openCamera(texture, cameraId, size, fps, onFailure = { failure ->
                scheduleCameraReconnect(failure)
            })
        }
        CameraForegroundServiceApi.reportNotice("$reason — reconnecting in ${delayMs}ms")
    }

    private fun fallbackToDirectPreview(reason: String, handler: Handler) {
        if (CameraNdiManager.isRunning) {
            CameraForegroundServiceApi.reportError(
                "$reason — NDI video requires the GPU camera renderer",
                "camera.ndi_gpu_renderer_required",
            )
            stopSelf()
            return
        }
        if (directPreviewMode) {
            CameraForegroundServiceApi.reportError(reason, "camera.preview_unavailable")
            stopSelf()
            return
        }
        directPreviewMode = true
        CameraForegroundServiceApi.reportNotice("$reason — retrying with the direct preview path (GPU looks disabled)")
        handler.post {
            try {
                val texture = previewTexture
                closeCamera(clearTexture = false)
                if (texture == null) {
                    stopSelf()
                    return@post
                }
                openCamera(texture)
            } catch (retryError: Exception) {
                reportPreviewRestartFailure(retryError)
                stopSelf()
            }
        }
    }

    private fun handleRendererFailure(reason: String) {
        if (!directPreviewMode && !usbOutputRequested && !gpuLookSession.state.requiresGpu && !CameraNdiManager.isRunning) {
            val handler = cameraHandler ?: return
            directPreviewMode = true
            android.util.Log.w("ZynkoCamera", "GPU preview failed; retrying with direct preview: $reason")
            CameraForegroundServiceApi.reportNotice("GPU preview failed; switching to standard preview.")
            handler.post {
                try {
                    val texture = previewTexture
                    closeCamera(clearTexture = false)
                    if (texture == null) {
                        stopSelf()
                        return@post
                    }
                    openCamera(texture)
                } catch (retryError: Exception) {
                    reportPreviewRestartFailure(retryError)
                    stopSelf()
                }
            }
        } else {
            android.util.Log.e("ZynkoCamera", "GPU preview failed: $reason")
            CameraForegroundServiceApi.reportError(
                "GPU preview stopped unexpectedly. Restart the camera preview.",
                "camera.gpu_preview_failed",
            )
        }
    }

    private fun reportPreviewRestartFailure(error: Exception) {
        android.util.Log.e("ZynkoCamera", "camera_preview_restart_failed", error)
        CameraForegroundServiceApi.reportError(
            "Unable to restart camera preview. Close and reopen the preview to try again.",
            "camera.preview_restart_failed",
        )
    }

    private fun createPreviewSession(
        camera: CameraDevice,
        surface: Surface,
        handler: Handler,
        generation: Int,
        size: Size,
        fps: Int?,
        onReady: (() -> Unit)?,
        onFailure: ((String) -> Unit)?,
        fatalOnFailure: Boolean = true,
    ) {
        previewSessionCoordinator.create(
            camera = camera,
            previewSurface = surface,
            ndiSurface = ndiFrameReader.surface,
            handler = handler,
            fps = fps,
            characteristics = cameraCharacteristics,
            savedControls = lastControls,
            captureCallback = previewCaptureCallback,
            isCurrent = { cameraGeneration == generation && cameraDevice === camera },
            onReady = { session, request ->
                captureSession = session
                previewRequestBuilder = request
                activePreviewSize = size
                activeFps = fps
                onReady?.invoke()
            },
            onFailure = { message, failure ->
                if (failure == Camera2PreviewSessionFailure.CONFIGURATION) {
                    if (!fatalOnFailure) {
                        CameraForegroundServiceApi.reportNotice(message)
                        onFailure?.invoke(message)
                    } else if (!directPreviewMode && !usbOutputRequested && !CameraNdiManager.isRunning) {
                        fallbackToDirectPreview(message, handler)
                    } else {
                        CameraForegroundServiceApi.reportError(message, failure.code)
                        onFailure?.invoke(message)
                        stopSelf()
                    }
                } else {
                    if (fatalOnFailure) {
                        CameraForegroundServiceApi.reportError(message, failure.code)
                    } else {
                        CameraForegroundServiceApi.reportNotice(message)
                    }
                    onFailure?.invoke(message)
                    if (fatalOnFailure) stopSelf()
                }
            },
        )
    }

    private fun cameraPreviewFpsRanges(
        characteristics: CameraCharacteristics,
    ): List<CameraPreviewFpsRange> =
        characteristics.get(CameraCharacteristics.CONTROL_AE_AVAILABLE_TARGET_FPS_RANGES)
            ?.map { CameraPreviewFpsRange(it.lower, it.upper) }
            .orEmpty()

    private fun cameraOutputRotation(characteristics: CameraCharacteristics): Int {
        val sensor = characteristics.get(CameraCharacteristics.SENSOR_ORIENTATION) ?: 0
        val display = (getSystemService(Context.WINDOW_SERVICE) as WindowManager)
            .defaultDisplay.rotation * 90
        val frontFacing = characteristics.get(CameraCharacteristics.LENS_FACING) ==
            CameraCharacteristics.LENS_FACING_FRONT
        return Camera2DisplayRotationMapper.map(sensor, display, frontFacing)
    }

    private fun closeCamera(clearTexture: Boolean = true) {
        cameraGeneration++
        focusRequestVersion++
        pendingTapFocus = null
        focusTelemetry = mapOf("state" to "inactive", "mode" to "off")
        try {
            captureSession?.stopRepeating()
        } catch (error: Exception) {
            android.util.Log.d("ZynkoCamera", "Camera request was already stopped during shutdown", error)
        }
        captureSession?.close()
        captureSession = null
        ndiFrameReader.close()
        cameraDevice?.close()
        cameraDevice = null
        previewRequestBuilder = null
        cameraCharacteristics = null
        activeCameraId = null
        activePreviewSize = null
        activeFps = null
        usbOutputRendererSession.onRendererClosed()
        if (clearTexture) previewTexture = null
        try {
            gpuRenderer?.close()
        } catch (error: Exception) {
            android.util.Log.w("ZynkoCamera", "Could not release preview renderer during shutdown", error)
        }
        gpuRenderer = null
        previewSurface = null
        cameraThread?.quitSafely()
        cameraThread = null
        cameraHandler = null
    }

    internal fun stopCapture(startId: Int = 0) {
        closeCamera()
        directPreviewMode = false
        stopForeground(STOP_FOREGROUND_REMOVE)
        if (startId == 0) stopSelf() else stopSelf(startId)
    }

    internal fun applyControls(values: Map<String, Any?>, result: CameraOperationResult) {
        val handler = cameraHandler
        if (handler == null) {
            postResult { result.error("camera_not_running", "Start camera preview before applying controls", null) }
            return
        }
        handler.post {
            try {
                val hasTap = values.containsKey("tap_x") && values.containsKey("tap_y")
                val effectiveValues = if (hasTap && !values.containsKey("focus_mode")) {
                    values + ("focus_mode" to "auto")
                } else {
                    values
                }
                if (effectiveValues.containsKey("focus_mode") || hasTap) {
                    focusRequestVersion++
                    pendingTapFocus = null
                }
                val focusVersion = focusRequestVersion
                val characteristics = cameraCharacteristics
                    ?: throw IllegalStateException("Camera characteristics are unavailable")
                val session = captureSession
                    ?: throw IllegalStateException("Camera preview session is not ready")
                val request = previewRequestBuilder
                    ?: throw IllegalStateException("Camera request is not ready")
                rememberControls(effectiveValues)
                if (needsReconfiguration(effectiveValues)) {
                    reconfigurePreview(
                        effectiveValues,
                        handler,
                        onReady = {
                            val newSession = captureSession
                                ?: throw IllegalStateException("Reconfigured preview session is not ready")
                            val newRequest = previewRequestBuilder
                                ?: throw IllegalStateException("Reconfigured camera request is not ready")
                            val newCharacteristics = cameraCharacteristics
                                ?: throw IllegalStateException("Reconfigured camera characteristics are unavailable")
                            appliedControlsCapture.capture(
                                session = newSession,
                                handler = cameraHandler ?: handler,
                                request = newRequest,
                                characteristics = newCharacteristics,
                                values = effectiveValues,
                                result = result,
                                resetFocusTrigger = { resumeContinuous ->
                                    resetFocusTrigger(
                                        cameraHandler ?: handler, newSession,
                                        cameraGeneration, focusVersion, resumeContinuous,
                                    )
                                },
                            )
                        },
                        onFailure = { message ->
                            reportCameraFailure(
                                CameraPlatformOperation.RECONFIGURE_PREVIEW,
                                result,
                                detail = message,
                            )
                        },
                    )
                } else {
                    cameraControlMapper.applyToRequest(characteristics, request, effectiveValues)
                    session.setRepeatingRequest(request.build(), previewCaptureCallback, handler)
                    val generation = cameraGeneration
                    appliedControlsCapture.capture(
                        session = session,
                        handler = handler,
                        request = request,
                        characteristics = characteristics,
                        values = effectiveValues,
                        result = result,
                        resetFocusTrigger = { resumeContinuous ->
                            resetFocusTrigger(
                                handler, session, generation,
                                focusVersion, resumeContinuous,
                            )
                        },
                    )
                }
            } catch (error: Exception) {
                reportCameraFailure(CameraPlatformOperation.APPLY_CONTROLS, result, error)
            }
        }
    }

    private fun rememberControls(values: Map<String, Any?>) {
        val transientKeys = setOf("tap_x", "tap_y", "lens_id", "format_w", "format_h", "fps", "force")
        values.filterKeys { it !in transientKeys }.forEach { (key, value) ->
            lastControls[key] = value
        }
    }

    private fun needsReconfiguration(values: Map<String, Any?>): Boolean =
        values.containsKey("lens_id") || values.containsKey("format_w") ||
            values.containsKey("format_h") || values.containsKey("fps")

    private fun reconfigurePreview(
        values: Map<String, Any?>,
        handler: Handler,
        onReady: () -> Unit,
        onFailure: (String) -> Unit,
    ) {
        val texture = previewTexture
            ?: throw IllegalStateException("Preview texture is unavailable")
        val cameraManager = getSystemService(Context.CAMERA_SERVICE) as CameraManager
        val requestedId = (values["lens_id"] as? String)?.removePrefix("camera-")
            ?: activeCameraId
            ?: throw IllegalStateException("Active camera identity is unavailable")
        val characteristics = cameraManager.getCameraCharacteristics(requestedId)
        val validSizes = characteristics
            .get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
            ?.getOutputSizes(SurfaceTexture::class.java)
            ?.map { CameraPreviewSize(it.width, it.height) }
            .orEmpty()
        val configuration = Camera2PreviewReconfigurationPolicy.resolve(
            values = values,
            activeCameraId = activeCameraId,
            activeSize = activePreviewSize?.let { CameraPreviewSize(it.width, it.height) },
            activeFps = activeFps,
            supportedSizes = validSizes,
            supportedFpsRanges = cameraPreviewFpsRanges(characteristics),
        )
        val size = Size(configuration.size.width, configuration.size.height)
        val fps = configuration.fps

        if (configuration.changesCamera) {
            closeCamera(clearTexture = false)
            openCamera(texture, configuration.cameraId, size, fps, onReady, onFailure)
            return
        }

        val device = cameraDevice ?: throw IllegalStateException("Camera device is closed")
        try {
            captureSession?.stopRepeating()
        } catch (error: Exception) {
            android.util.Log.d("ZynkoCamera", "Camera request was already stopped before reconfiguration", error)
        }
        captureSession?.close()
        captureSession = null
        usbOutputRendererSession.onRendererClosed()
        gpuRenderer?.close()
        gpuRenderer = null
        val previewSurface: Surface
        val gpuDesired = gpuLookSession.state.requiresGpu || usbOutputRequested
        if (directPreviewMode || !gpuDesired) {
            texture.setDefaultBufferSize(size.width, size.height)
            previewSurface = Surface(texture)
        } else {
            val renderer = CameraGpuRenderer(texture, size.width, size.height)
            gpuRenderer = renderer
            configureGpuRenderer(renderer)
            usbOutputRendererSession.attachTo(renderer)
            previewSurface = renderer.inputSurface
        }
        cameraCharacteristics = characteristics
        activeCameraId = configuration.cameraId
        activePreviewSize = size
        activeFps = fps
        cameraGeneration++
        createPreviewSession(device, previewSurface, handler, cameraGeneration, size, fps, onReady, onFailure)
    }

    private fun resetFocusTrigger(
        handler: Handler,
        session: CameraCaptureSession,
        generation: Int,
        focusVersion: Int,
        resumeContinuous: Boolean,
    ) {
        if (cameraGeneration != generation || focusRequestVersion != focusVersion || captureSession !== session) return
        val builder = previewRequestBuilder ?: return
        builder.set(CaptureRequest.CONTROL_AF_TRIGGER, CaptureRequest.CONTROL_AF_TRIGGER_IDLE)
        try {
            session.setRepeatingRequest(builder.build(), previewCaptureCallback, handler)
        } catch (error: Exception) {
            android.util.Log.w("ZynkoCamera", "Unable to restore focus request after trigger", error)
            return
        }
        if (!resumeContinuous) return
        val pending = PendingTapFocus(session, handler, generation, focusVersion)
        pendingTapFocus = pending
        handler.postDelayed({ resumeContinuousFocus(pending) }, 3000L)
    }

    private fun resumeContinuousFocus(pending: PendingTapFocus) {
        if (pendingTapFocus !== pending || cameraGeneration != pending.generation ||
            focusRequestVersion != pending.focusVersion || captureSession !== pending.session
        ) return
        pendingTapFocus = null
        val builder = previewRequestBuilder ?: return
        val characteristics = cameraCharacteristics ?: return
        try {
            builder.set(CaptureRequest.CONTROL_AF_TRIGGER, CaptureRequest.CONTROL_AF_TRIGGER_CANCEL)
            pending.session.capture(builder.build(), null, pending.handler)
            builder.set(CaptureRequest.CONTROL_AF_MODE, Camera2AutofocusPolicy.continuousMode(characteristics))
            builder.set(CaptureRequest.CONTROL_AF_TRIGGER, CaptureRequest.CONTROL_AF_TRIGGER_IDLE)
            pending.session.setRepeatingRequest(builder.build(), previewCaptureCallback, pending.handler)
        } catch (error: Exception) {
            android.util.Log.w("ZynkoCamera", "Unable to resume continuous autofocus", error)
            builder.set(CaptureRequest.CONTROL_AF_TRIGGER, CaptureRequest.CONTROL_AF_TRIGGER_IDLE)
        }
    }

    internal fun focusStatus(): Map<String, Any> = focusTelemetry

    private fun postResult(action: () -> Unit) {
        Handler(Looper.getMainLooper()).post(action)
    }

    private fun reportCameraFailure(
        operation: CameraPlatformOperation,
        result: CameraOperationResult,
        error: Exception? = null,
        detail: String? = null,
        resultDetails: Any? = null,
    ) {
        val failure = CameraOperationFailureMapper.map(operation)
        if (error != null) {
            android.util.Log.w("ZynkoCamera", failure.code, error)
        } else if (detail != null) {
            android.util.Log.w("ZynkoCamera", "${failure.code}: $detail")
        }
        postResult { result.error(failure.code, failure.safeMessage, resultDetails) }
    }

    private fun configureGpuRenderer(renderer: CameraGpuRenderer) {
        gpuLookSession.applyTo(renderer)
    }

    internal fun installLut(state: GpuLutState, result: CameraOperationResult) {
        try {
            gpuLookSession.installLut(state, gpuRenderer)
            postResult { result.success(null) }
        } catch (error: Exception) {
            reportGpuLookFailure(CameraGpuLookOperation.INSTALL_LUT, error, result)
        }
    }

    internal fun setLutEnabled(enabled: Boolean, result: CameraOperationResult) {
        try {
            gpuLookSession.setLutEnabled(enabled, gpuRenderer)
            postResult { result.success(null) }
        } catch (error: Exception) {
            reportGpuLookFailure(CameraGpuLookOperation.UPDATE_LUT, error, result)
        }
    }

    internal fun setLutIntensity(intensity: Double, result: CameraOperationResult) {
        try {
            gpuLookSession.setLutIntensity(intensity, gpuRenderer)
            postResult { result.success(null) }
        } catch (error: Exception) {
            reportGpuLookFailure(CameraGpuLookOperation.UPDATE_LUT, error, result)
        }
    }

    internal fun setFlatMonitor(enabled: Boolean, result: CameraOperationResult) {
        try {
            gpuLookSession.setFlatMonitor(enabled, gpuRenderer)
            postResult { result.success(null) }
        } catch (error: Exception) {
            reportGpuLookFailure(CameraGpuLookOperation.UPDATE_PREVIEW, error, result)
        }
    }

    private fun reportGpuLookFailure(
        operation: CameraGpuLookOperation,
        error: Exception,
        result: CameraOperationResult,
    ) {
        val failure = CameraGpuLookFailureMapper.map(operation, error)
        android.util.Log.w("ZynkoCamera", "camera.gpu_look.${failure.code} failed", error)
        postResult { result.error(failure.code, failure.safeMessage, null) }
    }

    internal fun enableNdiVideo(result: CameraOperationResult) {
        ndiOutputSession.start(result)
    }

    internal fun disableNdiVideo(result: CameraOperationResult) {
        ndiOutputSession.stop(result)
    }

    private fun currentNdiPreviewConfiguration() = CameraNdiPreviewConfiguration(
        handler = cameraHandler,
        device = cameraDevice,
        previewSize = activePreviewSize,
        characteristics = cameraCharacteristics,
        fps = activeFps,
        rotationDegrees = ndiRotationDegrees,
        previewSurface = previewSurface,
        gpuFrameSourceActive = gpuRenderer != null,
        previewReady = captureSession != null && previewRequestBuilder != null,
    )

    private fun pausePreviewForNdi() {
        try {
            captureSession?.stopRepeating()
        } catch (error: Exception) {
            android.util.Log.d("ZynkoCamera", "Camera request was already stopped before NDI transition", error)
        }
        captureSession?.close()
        captureSession = null
    }

    private fun configureNdiPreviewSession(
        configuration: CameraNdiPreviewConfiguration,
        onReady: () -> Unit,
        onFailure: (String) -> Unit,
    ) {
        val device = configuration.device ?: throw IllegalStateException("Camera is unavailable")
        val surface = configuration.previewSurface ?: throw IllegalStateException("Preview surface is unavailable")
        val handler = configuration.handler ?: throw IllegalStateException("Camera handler is unavailable")
        val size = configuration.previewSize ?: Size(1280, 720)
        cameraGeneration++
        createPreviewSession(
            device,
            surface,
            handler,
            cameraGeneration,
            size,
            configuration.fps,
            onReady,
            onFailure,
            fatalOnFailure = false,
        )
    }

    private fun sendNdiImage(image: Image) {
        // The GPU path already sends LUT-processed program frames to the same sender.
        if (!CameraNdiManager.isRunning || gpuRenderer != null) return
        CameraNdiManager.sendYuvImage(
            image,
            ndiRotationDegrees,
            activeFps ?: 30,
        )
    }

    internal fun setUsbOutputRequested(enabled: Boolean, result: CameraOperationResult) {
        usbOutputRequestSession.setRequested(enabled, result)
    }

    private fun configureUsbOutputPreview(
        onReady: () -> Unit,
        onFailure: (Exception?, String?) -> Boolean,
    ) {
        val handler = cameraHandler
        if (handler == null) {
            onFailure(IllegalStateException("Camera thread is unavailable"), null)
            return
        }
        if (!handler.post {
            val previousDirectPreviewMode = directPreviewMode
            try {
                directPreviewMode = false
                reconfigurePreview(
                    emptyMap(),
                    handler,
                    onReady = onReady,
                    onFailure = { message ->
                        if (onFailure(null, message)) directPreviewMode = previousDirectPreviewMode
                    },
                )
            } catch (error: Exception) {
                if (onFailure(error, null)) directPreviewMode = previousDirectPreviewMode
            }
        }) onFailure(IllegalStateException("Camera thread is unavailable"), null)
    }

    private fun syncUsbPresentation() {
        usbPresentationSession.sync(usbOutputRequested)
    }

    private fun dismissUsbPresentation() {
        usbPresentationSession.dismiss()
    }

    private fun onUsbPresentationSurfaceChanged(surface: Surface?, width: Int, height: Int) {
        usbOutputRendererSession.onSurfaceChanged(surface, width, height, gpuRenderer)
    }

    private fun publishUsbOutputStatusChange() {
        CameraForegroundServiceApi.postCameraEvent(
            CameraShellEventPayload(
                kind = CameraShellEventKind.NOTICE,
                message = CameraForegroundServiceApi.USB_OUTPUT_STATUS_CHANGED,
            ),
        )
    }

    internal fun currentUsbDisplayStatus(): Map<String, Any?> {
        val size = activePreviewSize
        return CameraUsbOutputStatusProjector.project(
            displayConnected = usbPresentationSession.hasExternalDisplay(),
            requested = usbOutputRequested,
            cameraRunning = cameraDevice != null,
            outputAttached = usbOutputRendererSession.isAttached,
            previewWidth = size?.width,
            previewHeight = size?.height,
            failureReason = usbOutputRendererSession.failureReason
                ?: usbPresentationSession.failureReason,
        )
    }

    private fun updateDisplayRotation(emit: Boolean = true) {
        val rotation = (getSystemService(Context.WINDOW_SERVICE) as WindowManager)
            .defaultDisplay.rotation * 90
        if (rotation == lastDisplayRotation) return
        lastDisplayRotation = rotation
        cameraCharacteristics?.let { ndiRotationDegrees = cameraOutputRotation(it) }
        if (emit) {
            Handler(Looper.getMainLooper()).post {
                CameraForegroundServiceApi.postCameraEvent(
                    CameraShellEventPayload(
                        kind = CameraShellEventKind.DISPLAY_ROTATION,
                        displayRotationDegrees = rotation.toLong(),
                        previewRotationDegrees = ndiRotationDegrees.toLong(),
                    ),
                )
            }
        }
    }

    override fun onDestroy() {
        reconnectScheduler.cancel()
        usbPresentationSession.stopObserving()
        closeCamera()
        dismissUsbPresentation()
        if (CameraForegroundServiceApi.pendingSurfaceTexture != null) CameraForegroundServiceApi.pendingSurfaceTexture = null
        if (CameraForegroundServiceApi.instance === this) CameraForegroundServiceApi.instance = null
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null
}
