package dev.zynko.camera_app

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.graphics.Rect
import android.graphics.SurfaceTexture
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CaptureFailure
import android.hardware.camera2.CaptureResult
import android.hardware.camera2.CaptureRequest
import android.hardware.camera2.TotalCaptureResult
import android.hardware.camera2.params.MeteringRectangle
import android.hardware.camera2.params.RggbChannelVector
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.os.Looper
import android.util.Size
import android.view.Surface
import io.flutter.plugin.common.MethodChannel
import kotlin.math.abs
import kotlin.math.ln
import kotlin.math.pow
import kotlin.math.roundToInt

private data class GpuLutState(
    val size: Int,
    val rgba32f: ByteArray,
    val domainMin: List<Double>,
    val domainMax: List<Double>,
    val enabled: Boolean,
    val intensity: Double,
)

/** Owns the Camera2 preview while the app is running a foreground capture task. */
class CameraForegroundService : Service() {
    private var cameraThread: HandlerThread? = null
    private var cameraHandler: Handler? = null
    private var cameraDevice: CameraDevice? = null
    private var captureSession: CameraCaptureSession? = null
    private var previewSurface: Surface? = null
    private var gpuRenderer: CameraGpuRenderer? = null
    private var cameraCharacteristics: CameraCharacteristics? = null
    private var previewRequestBuilder: CaptureRequest.Builder? = null
    private var previewTexture: SurfaceTexture? = null
    private var activeCameraId: String? = null
    private var activePreviewSize: Size? = null
    private var activeFps: Int? = null
    private val lastControls = mutableMapOf<String, Any?>()
    private var lutState: GpuLutState? = null
    private var flatMonitorEnabled = false
    private var cameraGeneration = 0

    override fun onCreate() {
        super.onCreate()
        instance = this
        lutState = pendingLut
        flatMonitorEnabled = pendingFlatMonitor
        createNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            stopCapture(startId)
            return START_NOT_STICKY
        }

        if (!startCaptureForeground()) return START_NOT_STICKY
        closeCamera()
        val texture = pendingSurfaceTexture
        if (texture == null) {
            reportError("Camera preview texture was not created")
            stopSelf(startId)
            return START_NOT_STICKY
        }
        openCamera(texture)
        return START_NOT_STICKY
    }

    private fun startCaptureForeground(): Boolean {
        val notification = buildNotification()
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(
                    NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA or
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE,
                )
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
            return true
        } catch (error: Exception) {
            reportError(error.message ?: "Unable to start the foreground camera service")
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
            reportError("Camera permission was revoked")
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
            val cameraId = requestedCameraId?.takeIf { it in manager.cameraIdList }
                ?: manager.cameraIdList.firstOrNull { id ->
                manager.getCameraCharacteristics(id)
                    .get(android.hardware.camera2.CameraCharacteristics.LENS_FACING) ==
                    android.hardware.camera2.CameraCharacteristics.LENS_FACING_BACK
            } ?: manager.cameraIdList.firstOrNull()

            if (cameraId == null) {
                val message = "No camera is available on this device"
                onFailure?.invoke(message)
                reportError(message)
                stopSelf()
                return
            }

            val characteristics = manager.getCameraCharacteristics(cameraId)
            cameraCharacteristics = characteristics
            val sizes = characteristics
                .get(android.hardware.camera2.CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
                ?.getOutputSizes(SurfaceTexture::class.java)
                .orEmpty()
            val size = requestedSize?.takeIf { wanted -> sizes.any { it.width == wanted.width && it.height == wanted.height } }
                ?: requestedSize?.let { throw IllegalArgumentException("Requested preview format is unsupported") }
                ?: choosePreviewSize(sizes)
            if (requestedFps != null && !supportsExactFps(characteristics, requestedFps)) {
                throw IllegalArgumentException("Requested ${requestedFps}fps is unsupported for this camera format")
            }
            previewTexture = texture
            activeCameraId = cameraId
            activePreviewSize = size
            activeFps = requestedFps
            val renderer = CameraGpuRenderer(texture, size.width, size.height, requestedFps ?: 30)
            gpuRenderer = renderer
            renderer.setFlatMonitor(flatMonitorEnabled)
            lutState?.let { renderer.setLut(it.size, it.rgba32f, it.domainMin, it.domainMax, it.enabled, it.intensity) }
            val surface = renderer.inputSurface
            previewSurface = surface

            manager.openCamera(cameraId, object : CameraDevice.StateCallback() {
                override fun onOpened(camera: CameraDevice) {
                    if (generation != cameraGeneration) {
                        camera.close()
                        return
                    }
                    cameraDevice = camera
                    createPreviewSession(camera, surface, handler, generation, size, requestedFps, onReady, onFailure)
                }

                override fun onDisconnected(camera: CameraDevice) {
                    camera.close()
                    cameraDevice = null
                    reportError("Camera disconnected")
                    onFailure?.invoke("Camera disconnected during reconfiguration")
                    stopSelf()
                }

                override fun onError(camera: CameraDevice, error: Int) {
                    camera.close()
                    cameraDevice = null
                    reportError("Camera failed to open (error $error)")
                    onFailure?.invoke("Camera failed to open (error $error)")
                    stopSelf()
                }
            }, handler)
        } catch (error: Exception) {
            reportError(error.message ?: "Unable to open camera")
            onFailure?.invoke(error.message ?: "Unable to open camera")
            closeCamera()
            stopSelf()
        }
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
    ) {
        try {
            camera.createCaptureSession(
                listOf(surface),
                object : CameraCaptureSession.StateCallback() {
                    override fun onConfigured(session: CameraCaptureSession) {
                        if (cameraGeneration != generation || cameraDevice !== camera) {
                            session.close()
                            return
                        }
                        try {
                            val request = camera.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW)
                            request.addTarget(surface)
                            request.set(CaptureRequest.CONTROL_MODE, CaptureRequest.CONTROL_MODE_AUTO)
                            val afModes = cameraCharacteristics
                                ?.get(CameraCharacteristics.CONTROL_AF_AVAILABLE_MODES)
                                ?: intArrayOf()
                            val defaultFocus = if (afModes.contains(CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_PICTURE)) {
                                CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_PICTURE
                            } else {
                                CaptureRequest.CONTROL_AF_MODE_AUTO
                            }
                            request.set(CaptureRequest.CONTROL_AF_MODE, defaultFocus)
                            request.set(CaptureRequest.CONTROL_AWB_MODE, CaptureRequest.CONTROL_AWB_MODE_AUTO)
                            if (fps != null) {
                                request.set(
                                    CaptureRequest.CONTROL_AE_TARGET_FPS_RANGE,
                                    android.util.Range(fps, fps),
                                )
                            }
                            previewRequestBuilder = request
                            if (lastControls.isNotEmpty()) {
                                applyControlValues(cameraCharacteristics!!, request, lastControls)
                            }
                            session.setRepeatingRequest(request.build(), null, handler)
                            captureSession = session
                            activePreviewSize = size
                            activeFps = fps
                            onReady?.invoke()
                        } catch (error: Exception) {
                            val message = error.message ?: "Unable to start camera preview"
                            reportError(message)
                            onFailure?.invoke(message)
                            session.close()
                            stopSelf()
                        }
                    }

                    override fun onConfigureFailed(session: CameraCaptureSession) {
                        session.close()
                        val message = "Camera preview configuration failed"
                        reportError(message)
                        onFailure?.invoke(message)
                        stopSelf()
                    }
                },
                handler,
            )
        } catch (error: Exception) {
            val message = error.message ?: "Unable to configure camera preview"
            reportError(message)
            onFailure?.invoke(message)
            stopSelf()
        }
    }

    private fun choosePreviewSize(sizes: Array<out Size>): Size {
        if (sizes.isEmpty()) return Size(1280, 720)
        val bounded = sizes.filter { it.width <= 1920 && it.height <= 1080 }
        val candidates = if (bounded.isNotEmpty()) bounded else sizes.toList()
        return candidates.minByOrNull { size ->
            abs(size.width.toDouble() / size.height - 16.0 / 9.0) * 10000 +
                abs(size.width * size.height - 1280 * 720).toDouble()
        } ?: sizes[0]
    }

    private fun supportsExactFps(characteristics: CameraCharacteristics, fps: Int): Boolean =
        (characteristics.get(CameraCharacteristics.CONTROL_AE_AVAILABLE_TARGET_FPS_RANGES)
            ?: emptyArray()).any { it.lower == fps && it.upper == fps }

    private fun closeCamera(clearTexture: Boolean = true) {
        cameraGeneration++
        try {
            captureSession?.stopRepeating()
        } catch (_: Exception) {
            // The session may already have stopped during an interruption.
        }
        captureSession?.close()
        captureSession = null
        cameraDevice?.close()
        cameraDevice = null
        previewRequestBuilder = null
        cameraCharacteristics = null
        activeCameraId = null
        activePreviewSize = null
        activeFps = null
        if (clearTexture) previewTexture = null
        try {
            gpuRenderer?.close()
        } catch (_: Exception) {
            // The EGL context may already be torn down after a surface failure.
        }
        gpuRenderer = null
        previewSurface = null
        cameraThread?.quitSafely()
        cameraThread = null
        cameraHandler = null
    }

    private fun stopCapture(startId: Int = 0) {
        closeCamera()
        stopForeground(STOP_FOREGROUND_REMOVE)
        if (startId == 0) stopSelf() else stopSelf(startId)
    }

    private fun applyControls(values: Map<String, Any?>, result: MethodChannel.Result) {
        val handler = cameraHandler
        if (handler == null) {
            postResult { result.error("camera_not_running", "Start camera preview before applying controls", null) }
            return
        }
        handler.post {
            try {
                val characteristics = cameraCharacteristics
                    ?: throw IllegalStateException("Camera characteristics are unavailable")
                val session = captureSession
                    ?: throw IllegalStateException("Camera preview session is not ready")
                val request = previewRequestBuilder
                    ?: throw IllegalStateException("Camera request is not ready")
                rememberControls(values)
                if (needsReconfiguration(values)) {
                    reconfigurePreview(
                        values,
                        handler,
                        onReady = {
                            val newSession = captureSession
                                ?: throw IllegalStateException("Reconfigured preview session is not ready")
                            val newRequest = previewRequestBuilder
                                ?: throw IllegalStateException("Reconfigured camera request is not ready")
                            val newCharacteristics = cameraCharacteristics
                                ?: throw IllegalStateException("Reconfigured camera characteristics are unavailable")
                            captureAppliedControls(
                                newSession,
                                cameraHandler ?: handler,
                                newRequest,
                                newCharacteristics,
                                values,
                                result,
                            )
                        },
                        onFailure = { message ->
                            postResult { result.error("camera_reconfigure_failed", message, null) }
                        },
                    )
                } else {
                    applyControlValues(characteristics, request, values)
                    session.setRepeatingRequest(request.build(), null, handler)
                    captureAppliedControls(session, handler, request, characteristics, values, result)
                }
            } catch (error: Exception) {
                postResult {
                    result.error("camera_control_failed", error.message ?: "Unable to apply camera controls", null)
                }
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
        val size = requestedSize(values) ?: activePreviewSize
            ?: throw IllegalStateException("Active preview format is unavailable")
        val fps = (values["fps"] as? Number)?.toInt() ?: activeFps
        val validSizes = characteristics
            .get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
            ?.getOutputSizes(SurfaceTexture::class.java)
            .orEmpty()
        if (validSizes.none { it.width == size.width && it.height == size.height }) {
            throw IllegalArgumentException("Requested preview format is not supported by the selected lens")
        }
        if (fps != null && !supportsExactFps(characteristics, fps)) {
            throw IllegalArgumentException("Requested ${fps}fps is unavailable for the selected camera")
        }

        if (requestedId != activeCameraId) {
            closeCamera(clearTexture = false)
            openCamera(texture, requestedId, size, fps, onReady, onFailure)
            return
        }

        val device = cameraDevice ?: throw IllegalStateException("Camera device is closed")
        try {
            captureSession?.stopRepeating()
        } catch (_: Exception) {
            // The current session may already be closing during reconfiguration.
        }
        captureSession?.close()
        captureSession = null
        gpuRenderer?.close()
        gpuRenderer = null
        val renderer = CameraGpuRenderer(texture, size.width, size.height)
        gpuRenderer = renderer
        renderer.setFlatMonitor(flatMonitorEnabled)
        lutState?.let { renderer.setLut(it.size, it.rgba32f, it.domainMin, it.domainMax, it.enabled, it.intensity) }
        val surface = renderer.inputSurface
        previewSurface = surface
        cameraCharacteristics = characteristics
        activeCameraId = requestedId
        activePreviewSize = size
        activeFps = fps
        cameraGeneration++
        createPreviewSession(device, surface, handler, cameraGeneration, size, fps, onReady, onFailure)
    }

    private fun requestedSize(values: Map<String, Any?>): Size? {
        val width = (values["format_w"] as? Number)?.toInt()
        val height = (values["format_h"] as? Number)?.toInt()
        if (width == null && height == null) return null
        if (width == null || height == null) {
            throw IllegalArgumentException("Both format width and height are required")
        }
        return Size(width, height)
    }

    private fun captureAppliedControls(
        session: CameraCaptureSession,
        handler: Handler,
        request: CaptureRequest.Builder,
        characteristics: CameraCharacteristics,
        values: Map<String, Any?>,
        result: MethodChannel.Result,
    ) {
        val triggerFocus = (values.containsKey("tap_x") && values.containsKey("tap_y")) ||
            values["focus_mode"] == "locked"
        if (triggerFocus) request.set(CaptureRequest.CONTROL_AF_TRIGGER, CaptureRequest.CONTROL_AF_TRIGGER_START)
        session.capture(
            request.build(),
            object : CameraCaptureSession.CaptureCallback() {
                override fun onCaptureCompleted(
                    session: CameraCaptureSession,
                    request: CaptureRequest,
                    captureResult: TotalCaptureResult,
                ) {
                    if (triggerFocus) {
                        previewRequestBuilder?.set(CaptureRequest.CONTROL_AF_TRIGGER, CaptureRequest.CONTROL_AF_TRIGGER_IDLE)
                        this@CameraForegroundService.captureSession?.setRepeatingRequest(
                            previewRequestBuilder?.build() ?: request,
                            null,
                            handler,
                        )
                    }
                    val applied = appliedControls(captureResult, characteristics).toMutableMap()
                    activePreviewSize?.let {
                        applied["format_w"] = it.width
                        applied["format_h"] = it.height
                    }
                    activeFps?.let { applied["fps"] = it }
                    activeCameraId?.let { applied["lens_id"] = "camera-$it" }
                    (values["wb_kelvin"] as? Number)?.let { applied["wb_kelvin"] = it.toDouble() }
                    postResult { result.success(applied) }
                }

                override fun onCaptureFailed(
                    session: CameraCaptureSession,
                    request: CaptureRequest,
                    failure: CaptureFailure,
                ) {
                    postResult {
                        result.error("camera_control_failed", "Camera did not apply the control request", failure.reason)
                    }
                }
            },
            handler,
        )
    }

    private fun applyControlValues(
        characteristics: CameraCharacteristics,
        request: CaptureRequest.Builder,
        values: Map<String, Any?>,
    ) {
        val manualSensor = (
            characteristics.get(CameraCharacteristics.REQUEST_AVAILABLE_CAPABILITIES)
                ?: intArrayOf()
            ).contains(CameraCharacteristics.REQUEST_AVAILABLE_CAPABILITIES_MANUAL_SENSOR)
        val exposureMode = values["exposure_mode"] as? String
        val manualExposureRequested = exposureMode == "manual" || values.containsKey("iso") || values.containsKey("shutter_us")
        if (manualExposureRequested && !manualSensor) {
            throw UnsupportedOperationException("Manual ISO/shutter is not supported by this camera")
        }
        if (exposureMode == "auto") {
            request.set(CaptureRequest.CONTROL_AE_MODE, CaptureRequest.CONTROL_AE_MODE_ON)
        } else if (manualExposureRequested) {
            request.set(CaptureRequest.CONTROL_AE_MODE, CaptureRequest.CONTROL_AE_MODE_OFF)
            val isoRange = characteristics.get(CameraCharacteristics.SENSOR_INFO_SENSITIVITY_RANGE)
                ?: throw UnsupportedOperationException("ISO range is unavailable")
            val exposureRange = characteristics.get(CameraCharacteristics.SENSOR_INFO_EXPOSURE_TIME_RANGE)
                ?: throw UnsupportedOperationException("Shutter range is unavailable")
            if (!values.containsKey("iso")) request.set(CaptureRequest.SENSOR_SENSITIVITY, isoRange.lower)
            if (!values.containsKey("shutter_us")) {
                request.set(CaptureRequest.SENSOR_EXPOSURE_TIME, exposureRange.lower)
            }
        }

        (values["iso"] as? Number)?.toInt()?.let { requested ->
            val range = characteristics.get(CameraCharacteristics.SENSOR_INFO_SENSITIVITY_RANGE)
                ?: throw UnsupportedOperationException("ISO range is unavailable")
            request.set(CaptureRequest.SENSOR_SENSITIVITY, requested.coerceIn(range.lower, range.upper))
        }
        (values["shutter_us"] as? Number)?.toDouble()?.let { requestedUs ->
            val range = characteristics.get(CameraCharacteristics.SENSOR_INFO_EXPOSURE_TIME_RANGE)
                ?: throw UnsupportedOperationException("Shutter range is unavailable")
            val maxFrameDuration = characteristics.get(CameraCharacteristics.SENSOR_INFO_MAX_FRAME_DURATION)
                ?: range.upper
            val requestedNs = (requestedUs * 1000.0).toLong()
            val appliedNs = requestedNs.coerceIn(range.lower, minOf(range.upper, maxFrameDuration))
            request.set(CaptureRequest.SENSOR_EXPOSURE_TIME, appliedNs)
            val nominalFrameDuration = 1_000_000_000L / (activeFps ?: 30).toLong()
            request.set(
                CaptureRequest.SENSOR_FRAME_DURATION,
                maxOf(appliedNs, nominalFrameDuration).coerceAtMost(maxFrameDuration),
            )
        }
        (values["ev"] as? Number)?.toDouble()?.let { ev ->
            if (request.get(CaptureRequest.CONTROL_AE_MODE) == CaptureRequest.CONTROL_AE_MODE_OFF) {
                throw IllegalStateException("EV compensation is unavailable in manual exposure mode")
            }
            val range = characteristics.get(CameraCharacteristics.CONTROL_AE_COMPENSATION_RANGE)
                ?: throw UnsupportedOperationException("EV compensation is unavailable")
            val step = characteristics.get(CameraCharacteristics.CONTROL_AE_COMPENSATION_STEP)
                ?.let { it.numerator.toDouble() / it.denominator.toDouble() }
                ?.takeIf { it.isFinite() && it > 0.0 } ?: 1.0
            request.set(
                CaptureRequest.CONTROL_AE_EXPOSURE_COMPENSATION,
                (ev / step).roundToInt().coerceIn(range.lower, range.upper),
            )
        }
        (values["ae_lock"] as? Boolean)?.let { locked ->
            if (characteristics.get(CameraCharacteristics.CONTROL_AE_LOCK_AVAILABLE) == true) {
                request.set(CaptureRequest.CONTROL_AE_LOCK, locked)
            } else if (locked) {
                throw UnsupportedOperationException("Auto-exposure lock is unavailable")
            }
        }
        (values["identify"] as? Boolean)?.let { enabled ->
            if (characteristics.get(CameraCharacteristics.FLASH_INFO_AVAILABLE) != true) {
                throw UnsupportedOperationException("Camera flash is unavailable for identify")
            }
            request.set(
                CaptureRequest.FLASH_MODE,
                if (enabled) CaptureRequest.FLASH_MODE_TORCH else CaptureRequest.FLASH_MODE_OFF,
            )
        }

        when (values["focus_mode"] as? String) {
            "auto" -> {
                val afModes = characteristics.get(CameraCharacteristics.CONTROL_AF_AVAILABLE_MODES)
                    ?: intArrayOf()
                val mode = if (afModes.contains(CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_PICTURE)) {
                    CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_PICTURE
                } else {
                    CaptureRequest.CONTROL_AF_MODE_AUTO
                }
                request.set(CaptureRequest.CONTROL_AF_MODE, mode)
            }
            "locked" -> request.set(CaptureRequest.CONTROL_AF_MODE, CaptureRequest.CONTROL_AF_MODE_AUTO)
            "manual" -> {
                val minimumFocus = characteristics.get(CameraCharacteristics.LENS_INFO_MINIMUM_FOCUS_DISTANCE)
                    ?: throw UnsupportedOperationException("Manual focus is unavailable")
                request.set(CaptureRequest.CONTROL_AF_MODE, CaptureRequest.CONTROL_AF_MODE_OFF)
                val distance = (values["focus_distance"] as? Number)?.toFloat() ?: minimumFocus
                request.set(CaptureRequest.LENS_FOCUS_DISTANCE, distance.coerceIn(0f, minimumFocus))
            }
        }
        val focusDistance = values["focus_distance"] as? Number
        if (focusDistance != null && values["focus_mode"] != "manual") {
            val minimumFocus = characteristics.get(CameraCharacteristics.LENS_INFO_MINIMUM_FOCUS_DISTANCE)
                ?: throw UnsupportedOperationException("Manual focus is unavailable")
            request.set(CaptureRequest.CONTROL_AF_MODE, CaptureRequest.CONTROL_AF_MODE_OFF)
            request.set(CaptureRequest.LENS_FOCUS_DISTANCE, focusDistance.toFloat().coerceIn(0f, minimumFocus))
        }
        if (values.containsKey("tap_x") && values.containsKey("tap_y")) {
            val active = characteristics.get(CameraCharacteristics.SENSOR_INFO_ACTIVE_ARRAY_SIZE)
                ?: throw UnsupportedOperationException("Active sensor area is unavailable")
            if ((characteristics.get(CameraCharacteristics.CONTROL_MAX_REGIONS_AF) ?: 0) > 0) {
                val x = ((values["tap_x"] as Number).toDouble().coerceIn(0.0, 1.0) * active.width()).toInt() + active.left
                val y = ((values["tap_y"] as Number).toDouble().coerceIn(0.0, 1.0) * active.height()).toInt() + active.top
                val halfWidth = active.width() / 20
                val halfHeight = active.height() / 20
                val rect = Rect(
                    (x - halfWidth).coerceAtLeast(active.left),
                    (y - halfHeight).coerceAtLeast(active.top),
                    (x + halfWidth).coerceAtMost(active.right),
                    (y + halfHeight).coerceAtMost(active.bottom),
                )
                request.set(CaptureRequest.CONTROL_AF_REGIONS, arrayOf(MeteringRectangle(rect, MeteringRectangle.METERING_WEIGHT_MAX)))
                if ((characteristics.get(CameraCharacteristics.CONTROL_MAX_REGIONS_AE) ?: 0) > 0) {
                    request.set(CaptureRequest.CONTROL_AE_REGIONS, arrayOf(MeteringRectangle(rect, MeteringRectangle.METERING_WEIGHT_MAX)))
                }
                request.set(CaptureRequest.CONTROL_AF_MODE, CaptureRequest.CONTROL_AF_MODE_AUTO)
            } else {
                throw UnsupportedOperationException("Tap-to-focus regions are unavailable")
            }
        }

        when (values["white_balance_mode"] as? String) {
            "auto" -> {
                request.set(CaptureRequest.CONTROL_AWB_MODE, CaptureRequest.CONTROL_AWB_MODE_AUTO)
                request.set(CaptureRequest.CONTROL_AWB_LOCK, false)
            }
            "locked" -> {
                if (characteristics.get(CameraCharacteristics.CONTROL_AWB_LOCK_AVAILABLE) != true) {
                    throw UnsupportedOperationException("White-balance lock is unavailable")
                }
                request.set(CaptureRequest.CONTROL_AWB_MODE, CaptureRequest.CONTROL_AWB_MODE_AUTO)
                request.set(CaptureRequest.CONTROL_AWB_LOCK, true)
            }
            "manual" -> {
                val availableModes = characteristics.get(CameraCharacteristics.CONTROL_AWB_AVAILABLE_MODES)
                    ?: intArrayOf()
                if (!availableModes.contains(CaptureRequest.CONTROL_AWB_MODE_OFF)) {
                    throw UnsupportedOperationException("Manual white balance is unavailable")
                }
                val kelvin = (values["wb_kelvin"] as? Number)?.toDouble() ?: 5600.0
                val gains = whiteBalanceGains(kelvin)
                request.set(CaptureRequest.CONTROL_AWB_MODE, CaptureRequest.CONTROL_AWB_MODE_OFF)
                request.set(CaptureRequest.COLOR_CORRECTION_MODE, CaptureRequest.COLOR_CORRECTION_MODE_TRANSFORM_MATRIX)
                request.set(CaptureRequest.COLOR_CORRECTION_GAINS, gains)
            }
        }

        (values["zoom"] as? Number)?.toFloat()?.let { requestedZoom ->
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                val range = characteristics.get(CameraCharacteristics.CONTROL_ZOOM_RATIO_RANGE)
                if (range != null) {
                    request.set(CaptureRequest.CONTROL_ZOOM_RATIO, requestedZoom.coerceIn(range.lower, range.upper))
                } else {
                    applyCropZoom(characteristics, request, requestedZoom)
                }
            } else {
                applyCropZoom(characteristics, request, requestedZoom)
            }
        }

        (values["stabilization"] as? Boolean)?.let { enabled ->
            val modes = characteristics.get(CameraCharacteristics.CONTROL_AVAILABLE_VIDEO_STABILIZATION_MODES)
                ?: intArrayOf()
            val mode = if (enabled) CaptureRequest.CONTROL_VIDEO_STABILIZATION_MODE_ON else CaptureRequest.CONTROL_VIDEO_STABILIZATION_MODE_OFF
            if (modes.contains(mode)) request.set(CaptureRequest.CONTROL_VIDEO_STABILIZATION_MODE, mode)
            else if (enabled) throw UnsupportedOperationException("Video stabilization is unavailable")
        }
    }

    private fun applyCropZoom(
        characteristics: CameraCharacteristics,
        request: CaptureRequest.Builder,
        zoom: Float,
    ) {
        val active = characteristics.get(CameraCharacteristics.SENSOR_INFO_ACTIVE_ARRAY_SIZE)
            ?: throw UnsupportedOperationException("Sensor crop region is unavailable")
        val maximum = characteristics.get(CameraCharacteristics.SCALER_AVAILABLE_MAX_DIGITAL_ZOOM) ?: 1f
        val clamped = zoom.coerceIn(1f, maximum)
        val width = (active.width() / clamped).toInt()
        val height = (active.height() / clamped).toInt()
        val left = active.left + (active.width() - width) / 2
        val top = active.top + (active.height() - height) / 2
        request.set(CaptureRequest.SCALER_CROP_REGION, Rect(left, top, left + width, top + height))
    }

    private fun whiteBalanceGains(kelvin: Double): RggbChannelVector {
        val temperature = (kelvin / 100.0).coerceIn(10.0, 400.0)
        val red = if (temperature <= 66.0) 255.0 else 329.698727446 * (temperature - 60.0).pow(-0.1332047592)
        val green = if (temperature <= 66.0) {
            99.4708025861 * ln(temperature) - 161.1195681661
        } else {
            288.1221695283 * (temperature - 60.0).pow(-0.0755148492)
        }
        val blue = if (temperature >= 66.0) 255.0 else if (temperature <= 19.0) {
            0.0
        } else {
            138.5177312231 * ln(temperature - 10.0) - 305.044792731
        }
        val maxGain = 8f
        val normalizedGreen = green.coerceAtLeast(1.0)
        return RggbChannelVector(
            (normalizedGreen / red.coerceAtLeast(1.0)).toFloat().coerceIn(1f, maxGain),
            1f,
            1f,
            (normalizedGreen / blue.coerceAtLeast(1.0)).toFloat().coerceIn(1f, maxGain),
        )
    }

    private fun appliedControls(
        result: TotalCaptureResult,
        characteristics: CameraCharacteristics,
    ): Map<String, Any> {
        val applied = mutableMapOf<String, Any>()
        result.get(CaptureResult.SENSOR_SENSITIVITY)?.let { applied["iso"] = it }
        result.get(CaptureResult.SENSOR_EXPOSURE_TIME)?.let { applied["shutter_us"] = it / 1000.0 }
        result.get(CaptureResult.CONTROL_AE_EXPOSURE_COMPENSATION)?.let { index ->
            val step = characteristics.get(CameraCharacteristics.CONTROL_AE_COMPENSATION_STEP)
                ?.let { it.numerator.toDouble() / it.denominator.toDouble() } ?: 1.0
            applied["ev"] = index * step
        }
        result.get(CaptureResult.FLASH_MODE)?.let {
            applied["identify"] = it == CaptureRequest.FLASH_MODE_TORCH
        }
        result.get(CaptureResult.LENS_FOCUS_DISTANCE)?.let { applied["focus_distance"] = it }
        result.get(CaptureResult.CONTROL_AF_MODE)?.let { applied["focus_mode"] = it }
        result.get(CaptureResult.CONTROL_AWB_MODE)?.let { applied["white_balance_mode"] = it }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            result.get(CaptureResult.CONTROL_ZOOM_RATIO)?.let { applied["zoom"] = it }
        }
        return applied
    }

    private fun postResult(action: () -> Unit) {
        Handler(Looper.getMainLooper()).post(action)
    }

    private fun installLut(state: GpuLutState, result: MethodChannel.Result) {
        try {
            lutState = state
            pendingLut = state
            val renderer = gpuRenderer
            if (renderer != null) {
                renderer.setLut(
                    state.size,
                    state.rgba32f,
                    state.domainMin,
                    state.domainMax,
                    state.enabled,
                    state.intensity,
                )
            }
            postResult { result.success(null) }
        } catch (error: Exception) {
            postResult { result.error("lut_upload_failed", error.message ?: "Unable to upload the 3D LUT", null) }
        }
    }

    private fun setLutEnabled(enabled: Boolean, result: MethodChannel.Result) {
        try {
            val state = lutState ?: throw IllegalStateException("Load a .cube LUT first")
            val updated = state.copy(enabled = enabled)
            gpuRenderer?.setLutEnabled(enabled)
            lutState = updated
            pendingLut = updated
            postResult { result.success(null) }
        } catch (error: Exception) {
            postResult { result.error("lut_update_failed", error.message ?: "Unable to update LUT", null) }
        }
    }

    private fun setLutIntensity(intensity: Double, result: MethodChannel.Result) {
        try {
            val state = lutState ?: throw IllegalStateException("Load a .cube LUT first")
            val updated = state.copy(intensity = intensity.coerceIn(0.0, 1.0))
            gpuRenderer?.setIntensity(updated.intensity)
            lutState = updated
            pendingLut = updated
            postResult { result.success(null) }
        } catch (error: Exception) {
            postResult { result.error("lut_update_failed", error.message ?: "Unable to update LUT intensity", null) }
        }
    }

    private fun setFlatMonitor(enabled: Boolean, result: MethodChannel.Result) {
        try {
            flatMonitorEnabled = enabled
            gpuRenderer?.setFlatMonitor(enabled)
            pendingFlatMonitor = enabled
            postResult { result.success(null) }
        } catch (error: Exception) {
            postResult { result.error("preview_update_failed", error.message ?: "Unable to update preview", null) }
        }
    }

    private fun buildNotification(): Notification {
        val launchIntent = packageManager.getLaunchIntentForPackage(packageName)
        val pendingIntent = launchIntent?.let {
            PendingIntent.getActivity(
                this,
                0,
                it,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        return builder
            .setContentTitle("Zynko camera is active")
            .setContentText("Camera preview is running. Return to the app to stop it.")
            .setSmallIcon(android.R.drawable.ic_menu_camera)
            .setOngoing(true)
            .setCategory(Notification.CATEGORY_SERVICE)
            .setContentIntent(pendingIntent)
            .build()
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "Camera capture",
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = "Shows when the camera preview is running"
            }
            getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
        }
    }

    override fun onDestroy() {
        closeCamera()
        if (pendingSurfaceTexture != null) pendingSurfaceTexture = null
        if (instance === this) instance = null
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    companion object {
        private const val ACTION_START = "dev.zynko.camera_app.action.START_CAMERA"
        private const val ACTION_STOP = "dev.zynko.camera_app.action.STOP_CAMERA"
        private const val CHANNEL_ID = "zynko_camera_capture"
        private const val NOTIFICATION_ID = 4102

        @Volatile
        private var pendingSurfaceTexture: SurfaceTexture? = null

        @Volatile
        private var instance: CameraForegroundService? = null

        @Volatile
        private var pendingLut: GpuLutState? = null

        @Volatile
        private var pendingFlatMonitor = false

        @Volatile
        var methodChannel: MethodChannel? = null

        fun start(context: Context, surfaceTexture: SurfaceTexture) {
            pendingSurfaceTexture = surfaceTexture
            val intent = Intent(context, CameraForegroundService::class.java).setAction(ACTION_START)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun stop(context: Context) {
            val active = instance
            if (active != null) {
                active.stopCapture()
            } else {
                val intent = Intent(context, CameraForegroundService::class.java).setAction(ACTION_STOP)
                context.stopService(intent)
            }
        }

        fun applyControls(values: Map<String, Any?>, result: MethodChannel.Result) {
            val active = instance
            if (active == null) {
                Handler(Looper.getMainLooper()).post {
                    result.error("camera_not_running", "Start camera preview before applying controls", null)
                }
            } else {
                active.applyControls(values, result)
            }
        }

        fun setCubeLut(values: Map<*, *>, result: MethodChannel.Result) {
            val size = (values["size"] as? Number)?.toInt()
            val rgba = values["rgba32f"] as? ByteArray
            val minimum = (values["domain_min"] as? List<*>)
                ?.mapNotNull { (it as? Number)?.toDouble() }
            val maximum = (values["domain_max"] as? List<*>)
                ?.mapNotNull { (it as? Number)?.toDouble() }
            val enabled = values["enabled"] as? Boolean ?: true
            val intensity = (values["intensity"] as? Number)?.toDouble() ?: 1.0
            if (size == null || rgba == null || minimum == null || maximum == null) {
                Handler(Looper.getMainLooper()).post {
                    result.error("invalid_lut", "LUT size, binary data, and RGB domains are required", null)
                }
                return
            }
            val state = GpuLutState(size, rgba, minimum, maximum, enabled, intensity.coerceIn(0.0, 1.0))
            pendingLut = state
            val active = instance
            if (active == null) {
                Handler(Looper.getMainLooper()).post {
                    result.success(null)
                }
            } else {
                active.installLut(state, result)
            }
        }

        fun setLutEnabled(enabled: Boolean, result: MethodChannel.Result) {
            pendingLut = pendingLut?.copy(enabled = enabled)
            val active = instance
            if (active == null) {
                Handler(Looper.getMainLooper()).post { result.success(null) }
            } else {
                active.setLutEnabled(enabled, result)
            }
        }

        fun setLutIntensity(intensity: Double, result: MethodChannel.Result) {
            pendingLut = pendingLut?.copy(intensity = intensity.coerceIn(0.0, 1.0))
            val active = instance
            if (active == null) {
                Handler(Looper.getMainLooper()).post { result.success(null) }
            } else {
                active.setLutIntensity(intensity, result)
            }
        }

        fun setFlatMonitor(enabled: Boolean, result: MethodChannel.Result) {
            pendingFlatMonitor = enabled
            val active = instance
            if (active == null) {
                Handler(Looper.getMainLooper()).post { result.success(null) }
            } else {
                active.setFlatMonitor(enabled, result)
            }
        }

        private fun reportError(message: String) {
            Handler(Looper.getMainLooper()).post {
                methodChannel?.invokeMethod("cameraError", message)
            }
        }
    }
}
