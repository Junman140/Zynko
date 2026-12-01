package dev.zynko.camera_app

import android.content.Context
import android.content.Intent
import android.graphics.SurfaceTexture
import android.hardware.display.DisplayManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.Display
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch

internal object CameraForegroundServiceApi {
    internal const val ACTION_START = "dev.zynko.camera_app.action.START_CAMERA"
    internal const val ACTION_STOP = "dev.zynko.camera_app.action.STOP_CAMERA"
    internal const val CHANNEL_ID = "zynko_camera_capture"
    internal const val NOTIFICATION_ID = 4102
    const val USB_OUTPUT_STATUS_CHANGED = "zynko.usb_output_status_changed"

    @Volatile
    internal var pendingSurfaceTexture: SurfaceTexture? = null

    @Volatile
    internal var instance: CameraForegroundService? = null

    @Volatile
    internal var pendingGpuLook = CameraGpuLookState()

    @Volatile
    internal var pendingUsbOutputRequested = false

    @Volatile
    var eventApi: CameraShellFlutterApi? = null

    internal fun postCameraEvent(event: CameraShellEventPayload) {
        val api = eventApi ?: return
        CoroutineScope(Dispatchers.Main).launch {
            try {
                api.onEvent(event)
            } catch (error: Exception) {
                android.util.Log.w("zynko", "Could not send camera event: ${error.message}")
            }
        }
    }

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

    fun usbDisplayStatus(context: Context? = null): Map<String, Any?> =
        instance?.currentUsbDisplayStatus() ?: run {
            val connected = context
                ?.getSystemService(Context.DISPLAY_SERVICE)
                ?.let { it as DisplayManager }
                ?.getDisplays(DisplayManager.DISPLAY_CATEGORY_PRESENTATION)
                ?.any { it.displayId != Display.DEFAULT_DISPLAY } == true
            mapOf(
            "available" to true,
            "supported" to true,
            "connected" to connected,
            "running" to false,
            "mode" to "1080p",
            "reason" to if (connected) {
                "External display detected; start the camera to enable clean output"
            } else {
                "No compatible external display connected"
            },
        )
        }

    fun startUsbCleanOutput(context: Context, result: CameraOperationResult) {
        pendingUsbOutputRequested = true
        val active = instance
        if (active == null) {
            Handler(Looper.getMainLooper()).post { result.success(usbDisplayStatus(context)) }
        } else {
            active.setUsbOutputRequested(true, result)
        }
    }

    fun stopUsbCleanOutput(context: Context, result: CameraOperationResult) {
        pendingUsbOutputRequested = false
        val active = instance
        if (active == null) {
            Handler(Looper.getMainLooper()).post { result.success(usbDisplayStatus(context)) }
        } else {
            active.setUsbOutputRequested(false, result)
        }
    }

    fun applyControls(values: Map<String, Any?>, result: CameraOperationResult) {
        val active = instance
        if (active == null) {
            Handler(Looper.getMainLooper()).post {
                result.error("camera_not_running", "Start camera preview before applying controls", null)
            }
        } else {
            active.applyControls(values, result)
        }
    }

    fun activePreviewFormat(): Map<String, Int> {
        val active = instance ?: return emptyMap()
        val size = active.activePreviewSize ?: return emptyMap()
        return buildMap {
            put("w", size.width)
            put("h", size.height)
            put("rotation_degrees", active.ndiRotationDegrees)
            active.activeFps?.let { put("fps", it) }
        }
    }

    fun focusStatus(): Map<String, Any> = instance?.focusStatus()
        ?: mapOf("state" to "inactive", "mode" to "off")

    fun setNdiResolution(maxLongEdge: Int, result: CameraOperationResult) {
        val active = instance
        if (!CameraNdiManager.setMaxVideoLongEdge(maxLongEdge)) {
            Handler(Looper.getMainLooper()).post {
                result.error("invalid_ndi_resolution", "Choose 640, 1280, or 1920 pixels", null)
            }
            return
        }
        if (active == null || !CameraNdiManager.isRunning) {
            Handler(Looper.getMainLooper()).post { result.success(CameraNdiManager.status()) }
        } else {
            active.enableNdiVideo(result)
        }
    }

    fun setCubeLut(values: Map<*, *>, result: CameraOperationResult) {
        val state = CameraGpuLutStateParser.parse(values)
        if (state == null) {
            Handler(Looper.getMainLooper()).post {
                result.error(
                    "invalid_lut",
                    "Choose a supported LUT size and provide correctly sized binary data with valid RGB domains",
                    null,
                )
            }
            return
        }
        pendingGpuLook = pendingGpuLook.withLut(state)
        val active = instance
        if (active == null) {
            Handler(Looper.getMainLooper()).post {
                result.success(null)
            }
        } else {
            active.installLut(state, result)
        }
    }

    fun setLutEnabled(enabled: Boolean, result: CameraOperationResult) {
        val active = instance
        if (active == null) {
            pendingGpuLook = pendingGpuLook.copy(
                lut = pendingGpuLook.lut?.copy(enabled = enabled),
            )
            Handler(Looper.getMainLooper()).post { result.success(null) }
        } else {
            active.setLutEnabled(enabled, result)
        }
    }

    fun setLutIntensity(intensity: Double, result: CameraOperationResult) {
        if (!intensity.isFinite()) {
            Handler(Looper.getMainLooper()).post {
                result.error("lut_update_failed", "LUT intensity must be a finite value", null)
            }
            return
        }
        val active = instance
        if (active == null) {
            if (pendingGpuLook.lut != null) {
                pendingGpuLook = pendingGpuLook.withLutIntensity(intensity)
            }
            Handler(Looper.getMainLooper()).post { result.success(null) }
        } else {
            active.setLutIntensity(intensity, result)
        }
    }

    fun setFlatMonitor(enabled: Boolean, result: CameraOperationResult) {
        val active = instance
        if (active == null) {
            pendingGpuLook = pendingGpuLook.withFlatMonitor(enabled)
            Handler(Looper.getMainLooper()).post { result.success(null) }
        } else {
            active.setFlatMonitor(enabled, result)
        }
    }

    fun disableNdiVideo(result: CameraOperationResult) {
        val active = instance
        if (active == null) {
            Handler(Looper.getMainLooper()).post { result.success(null) }
        } else {
            active.disableNdiVideo(result)
        }
    }

    fun enableNdiVideo(result: CameraOperationResult) {
        val active = instance
        if (active == null) {
            Handler(Looper.getMainLooper()).post {
                result.error("camera_not_running", "Start camera preview before starting NDI video", null)
            }
        } else {
            active.enableNdiVideo(result)
        }
    }

    internal fun reportError(message: String, errorCode: String = "camera.runtime_failed") {
        android.util.Log.e("zynko", "$errorCode: $message")
        Handler(Looper.getMainLooper()).post {
            postCameraEvent(
                CameraShellEventPayload(
                    CameraShellEventKind.ERROR,
                    message = message,
                    errorCode = errorCode,
                ),
            )
        }
    }

    internal fun reportNotice(message: String) {
        android.util.Log.w("zynko", "cameraNotice: $message")
        Handler(Looper.getMainLooper()).post {
            postCameraEvent(CameraShellEventPayload(CameraShellEventKind.NOTICE, message = message))
        }
    }

    internal fun reportResumed() {
        Handler(Looper.getMainLooper()).post {
            postCameraEvent(CameraShellEventPayload(CameraShellEventKind.RESUMED))
        }
    }
}
