package dev.zynko.camera_app

import android.Manifest
import android.content.IntentFilter
import android.content.Intent
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.BatteryManager
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import android.os.StatFs
import android.graphics.SurfaceTexture
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.util.Range
import android.util.Log
import android.util.Size
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.view.TextureRegistry
import kotlinx.coroutines.suspendCancellableCoroutine
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

class MainActivity : FlutterActivity() {
    private var pendingPermissionResult: CameraOperationResult? = null
    private val previewEntries = mutableMapOf<Long, TextureRegistry.SurfaceTextureEntry>()
    private val audioManager by lazy { CameraAudioManager(this) }
    private val ndiManager = CameraNdiManager
    private val ndiStartCoordinator by lazy {
        CameraNdiStartCoordinator(
            startSender = { name, mode -> ndiManager.start(name ?: deviceName(), mode) },
            configureVideo = {
                awaitSuccess { CameraForegroundServiceApi.enableNdiVideo(it) }
            },
            stopSender = { ndiManager.stop() },
            readStatus = ndiManager::status,
        )
    }

    private fun safeFlutterError(operation: CameraPlatformOperation, error: Throwable): FlutterError {
        val failure = CameraOperationFailureMapper.map(operation)
        android.util.Log.w("ZynkoCamera", failure.code, error)
        return FlutterError(failure.code, failure.safeMessage, null)
    }

    private suspend fun <T> safeNdiCall(operation: CameraPlatformOperation, action: suspend () -> T): T = try {
        action()
    } catch (error: FlutterError) {
        throw error
    } catch (error: Exception) {
        throw safeFlutterError(operation, error)
    } catch (error: LinkageError) {
        throw safeFlutterError(operation, error)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        CameraForegroundServiceApi.eventApi = CameraShellFlutterApi(flutterEngine.dartExecutor.binaryMessenger)
        CameraInfoHostApi.setUp(
            flutterEngine.dartExecutor.binaryMessenger,
            object : CameraInfoHostApi {
                override suspend fun getApiVersion(): Long = 2

                override suspend fun requestPermissions(): CameraPermissionStatus =
                    suspendCancellableCoroutine { continuation ->
                        requestCameraPermissions(object : CameraOperationResult {
                            override fun success(result: Any?) {
                                val values = result as? Map<*, *>
                                continuation.resume(
                                    CameraPermissionStatus(
                                        camera = values?.get("camera") == true,
                                        microphone = values?.get("microphone") == true,
                                        notifications = values?.get("notifications") != false,
                                    ),
                                )
                            }

                            override fun error(code: String, message: String?, details: Any?) {
                                continuation.resumeWithException(FlutterError(code, message, details))
                            }

                            override fun notImplemented() {
                                continuation.resumeWithException(FlutterError("not_implemented", "Camera permissions are unavailable"))
                            }
                        })
                    }

                override suspend fun getDeviceName(): String = deviceName()

                override suspend fun startPreview(): Long =
                    suspendCancellableCoroutine { continuation ->
                        startPreview(object : CameraOperationResult {
                            override fun success(result: Any?) {
                                val textureId = (result as? Number)?.toLong()
                                if (textureId == null) {
                                    continuation.resumeWithException(
                                        FlutterError("texture_unavailable", "Camera preview returned no texture ID"),
                                    )
                                } else {
                                    continuation.resume(textureId)
                                }
                            }

                            override fun error(code: String, message: String?, details: Any?) {
                                continuation.resumeWithException(FlutterError(code, message, details))
                            }

                            override fun notImplemented() {
                                continuation.resumeWithException(FlutterError("not_implemented", "Camera preview is unavailable"))
                            }
                        })
                    }

                override suspend fun stopPreview(textureId: Long?) {
                    suspendCancellableCoroutine { continuation ->
                        releasePreview(textureId, object : CameraOperationResult {
                            override fun success(result: Any?) = continuation.resume(Unit)
                            override fun error(code: String, message: String?, details: Any?) {
                                continuation.resumeWithException(FlutterError(code, message, details))
                            }
                            override fun notImplemented() {
                                continuation.resumeWithException(FlutterError("not_implemented", "Camera preview shutdown is unavailable"))
                            }
                        })
                    }
                }

                override suspend fun getCapabilities(): Map<String, Any?> =
                    suspendCancellableCoroutine { continuation ->
                        getCameraCapabilities(object : CameraOperationResult {
                            override fun success(result: Any?) {
                                val values = result as? Map<*, *>
                                if (values == null) {
                                    continuation.resumeWithException(
                                        FlutterError("invalid_capabilities", "Camera returned no capabilities"),
                                    )
                                } else {
                                    continuation.resume(values.entries.associate { it.key.toString() to it.value })
                                }
                            }

                            override fun error(code: String, message: String?, details: Any?) {
                                continuation.resumeWithException(FlutterError(code, message, details))
                            }

                            override fun notImplemented() {
                                continuation.resumeWithException(FlutterError("not_implemented", "Camera capabilities are unavailable"))
                            }
                        })
                    }

                override suspend fun applyControls(controls: Map<String, Any?>): Map<String, Any?> =
                    suspendCancellableCoroutine { continuation ->
                        CameraForegroundServiceApi.applyControls(controls, object : CameraOperationResult {
                            override fun success(result: Any?) {
                                val values = result as? Map<*, *>
                                if (values == null) {
                                    continuation.resumeWithException(
                                        FlutterError("invalid_controls", "Camera returned no applied controls"),
                                    )
                                } else {
                                    continuation.resume(values.entries.associate { it.key.toString() to it.value })
                                }
                            }

                            override fun error(code: String, message: String?, details: Any?) {
                                continuation.resumeWithException(FlutterError(code, message, details))
                            }

                            override fun notImplemented() {
                                continuation.resumeWithException(FlutterError("not_implemented", "Camera controls are unavailable"))
                            }
                        })
                    }

                override suspend fun setCubeLut(payload: CameraLutPayload) {
                    awaitSuccess { result ->
                        CameraForegroundServiceApi.setCubeLut(
                            mapOf(
                                "size" to payload.size,
                                "rgba32f" to payload.rgba32f,
                                "domain_min" to payload.domainMin,
                                "domain_max" to payload.domainMax,
                                "enabled" to payload.enabled,
                                "intensity" to payload.intensity,
                            ),
                            result,
                        )
                    }
                }

                override suspend fun setLutEnabled(enabled: Boolean) {
                    awaitSuccess { CameraForegroundServiceApi.setLutEnabled(enabled, it) }
                }

                override suspend fun setLutIntensity(intensity: Double) {
                    awaitSuccess { CameraForegroundServiceApi.setLutIntensity(intensity, it) }
                }

                override suspend fun setFlatMonitor(enabled: Boolean) {
                    awaitSuccess { CameraForegroundServiceApi.setFlatMonitor(enabled, it) }
                }

                override suspend fun setOverlay(name: String, enabled: Boolean) {
                    awaitSuccess { it.success(null) }
                }

                override suspend fun getAudioDevices(): List<Map<String, Any?>> =
                    audioManager.listDevices().map {
                        mapOf("id" to it.id, "name" to it.name, "type" to it.type)
                    }

                override suspend fun startAudio(deviceId: Long?, gain: Double?): Map<String, Any?> {
                    if (deviceId != null) audioManager.setDevice(deviceId.toInt())
                    if (gain != null) audioManager.setGain(gain)
                    return try {
                        audioManager.start()
                    } catch (error: Exception) {
                        throw this@MainActivity.safeFlutterError(CameraPlatformOperation.START_AUDIO, error)
                    }
                }

                override suspend fun stopAudio(): Map<String, Any?> = try {
                    audioManager.stop()
                } catch (error: Exception) {
                    throw this@MainActivity.safeFlutterError(CameraPlatformOperation.STOP_AUDIO, error)
                }

                override suspend fun setAudioDevice(deviceId: Long?) {
                    audioManager.setDevice(deviceId?.toInt())
                }

                override suspend fun setAudioGain(gain: Double) {
                    audioManager.setGain(gain)
                }

                override suspend fun getAudioStatus(): Map<String, Any?> = audioManager.status()

                override suspend fun startNdi(name: String?, mode: String?): Map<String, Any?> =
                    safeNdiCall(CameraPlatformOperation.START_NDI) {
                        if (CameraForegroundServiceApi.pendingUsbOutputRequested) {
                            throw FlutterError(
                                "output_conflict",
                                "Stop USB-C output before starting network video.",
                            )
                        }
                        ndiStartCoordinator.start(name, mode)
                    }

                override suspend fun setNdiResolution(maxLongEdge: Long) {
                    awaitSuccess { CameraForegroundServiceApi.setNdiResolution(maxLongEdge.toInt(), it) }
                }

                override suspend fun stopNdi(): Map<String, Any?> =
                    safeNdiCall(CameraPlatformOperation.STOP_NDI) {
                        ndiManager.stop()
                        awaitSuccess { CameraForegroundServiceApi.disableNdiVideo(it) }
                        ndiManager.status()
                    }

                override suspend fun setNdiClockOffset(offsetMs: Double) {
                    if (!ndiManager.setClockOffsetMs(offsetMs)) {
                        throw FlutterError("invalid_clock_offset", "A finite NDI clock offset is required")
                    }
                }

                override suspend fun getNdiStatus(): Map<String, Any?> = ndiManager.status()

                override suspend fun getUsbDisplay(): Map<String, Any?> =
                    CameraForegroundServiceApi.usbDisplayStatus(this@MainActivity)

                override suspend fun startUsbCleanOutput(): Map<String, Any?> {
                    if (ndiManager.isRunning) {
                        throw FlutterError(
                            "output_conflict",
                            "Stop network video before starting USB-C output.",
                        )
                    }
                    return awaitValue { CameraForegroundServiceApi.startUsbCleanOutput(this@MainActivity, it) }
                }

                override suspend fun stopUsbCleanOutput(): Map<String, Any?> =
                    awaitValue { CameraForegroundServiceApi.stopUsbCleanOutput(this@MainActivity, it) }

                override suspend fun getHealth(): Map<String, Any?> = healthStatus().mapValues { it.value }

                override suspend fun setIdentify(enabled: Boolean) {
                    awaitSuccess { CameraForegroundServiceApi.applyControls(mapOf("identify" to enabled), it) }
                }

                override suspend fun setKeepScreenOn(enabled: Boolean) {
                    if (enabled) {
                        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    } else {
                        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    }
                }

                override suspend fun openAppSettings() {
                    try {
                        startActivity(
                            Intent(
                                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                Uri.fromParts("package", packageName, null),
                            ),
                        )
                    } catch (error: Exception) {
                        throw this@MainActivity.safeFlutterError(CameraPlatformOperation.OPEN_SETTINGS, error)
                    }
                }

                override suspend fun openNdiWebsite() {
                    try {
                        startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://ndi.video/")))
                    } catch (error: Exception) {
                        throw this@MainActivity.safeFlutterError(CameraPlatformOperation.OPEN_NDI_WEBSITE, error)
                    }
                }
            },
        )

    }

    private fun deviceName(): String {
        val configured = Settings.Global.getString(contentResolver, "device_name")?.trim()
        if (!configured.isNullOrEmpty()) return configured
        val manufacturer = Build.MANUFACTURER?.trim().orEmpty()
        val model = Build.MODEL?.trim().orEmpty()
        return listOf(manufacturer, model).filter { it.isNotEmpty() }.distinct().joinToString(" ")
            .ifEmpty { "Android Camera" }
    }

    private suspend fun awaitSuccess(action: (CameraOperationResult) -> Unit) {
        suspendCancellableCoroutine { continuation ->
            val delivered = AtomicBoolean(false)
            action(object : CameraOperationResult {
                override fun success(result: Any?) {
                    if (delivered.compareAndSet(false, true)) continuation.resume(Unit)
                    else Log.w("ZynkoCamera", "Ignoring duplicate camera operation completion")
                }
                override fun error(code: String, message: String?, details: Any?) {
                    if (delivered.compareAndSet(false, true)) {
                        continuation.resumeWithException(FlutterError(code, message, details))
                    } else Log.w("ZynkoCamera", "Ignoring duplicate camera operation error: $code")
                }
                override fun notImplemented() {
                    if (delivered.compareAndSet(false, true)) {
                        continuation.resumeWithException(FlutterError("not_implemented", "Camera operation is unavailable"))
                    }
                }
            })
        }
    }

    private suspend fun <T> awaitValue(action: (CameraOperationResult) -> Unit): T =
        suspendCancellableCoroutine { continuation ->
            val delivered = AtomicBoolean(false)
            action(object : CameraOperationResult {
                @Suppress("UNCHECKED_CAST")
                override fun success(result: Any?) {
                    if (delivered.compareAndSet(false, true)) continuation.resume(result as T)
                    else Log.w("ZynkoCamera", "Ignoring duplicate camera operation completion")
                }

                override fun error(code: String, message: String?, details: Any?) {
                    if (delivered.compareAndSet(false, true)) {
                        continuation.resumeWithException(FlutterError(code, message, details))
                    } else Log.w("ZynkoCamera", "Ignoring duplicate camera operation error: $code")
                }

                override fun notImplemented() {
                    if (delivered.compareAndSet(false, true)) {
                        continuation.resumeWithException(
                            FlutterError("not_implemented", "Camera operation is unavailable"),
                        )
                    }
                }
            })
        }

    private fun requestCameraPermissions(result: CameraOperationResult) {
        val required = mutableListOf(Manifest.permission.CAMERA, Manifest.permission.RECORD_AUDIO)
        if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.TIRAMISU) {
            required.add(Manifest.permission.POST_NOTIFICATIONS)
        }
        val missing = required.filter {
            checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED
        }
        if (missing.isEmpty()) {
            result.success(permissionResults())
            return
        }
        if (pendingPermissionResult != null) {
            result.error("permission_request_active", "A permission request is already active", null)
            return
        }
        pendingPermissionResult = result
        requestPermissions(missing.toTypedArray(), REQUEST_CAMERA_PERMISSIONS)
    }

    private fun healthStatus(): Map<String, Any> {
        val batteryManager = getSystemService(BATTERY_SERVICE) as BatteryManager
        val rawLevel = batteryManager.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY)
        val level = rawLevel.takeIf { it in 0..100 }
        val batteryIntent = registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        val batteryState = batteryIntent?.getIntExtra(BatteryManager.EXTRA_STATUS, -1) ?: -1
        val charging = batteryState == BatteryManager.BATTERY_STATUS_CHARGING ||
            batteryState == BatteryManager.BATTERY_STATUS_FULL
        val thermal = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val powerManager = getSystemService(POWER_SERVICE) as PowerManager
            when (powerManager.currentThermalStatus) {
                PowerManager.THERMAL_STATUS_CRITICAL -> "critical"
                PowerManager.THERMAL_STATUS_SEVERE -> "serious"
                PowerManager.THERMAL_STATUS_MODERATE -> "fair"
                else -> "nominal"
            }
        } else {
            "unknown"
        }
        val connectivity = getSystemService(CONNECTIVITY_SERVICE) as ConnectivityManager
        val capabilities = connectivity.activeNetwork?.let(connectivity::getNetworkCapabilities)
        val networkType = when {
            capabilities?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true -> "wifi"
            capabilities?.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) == true -> "cellular"
            capabilities?.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) == true -> "ethernet"
            else -> "offline"
        }
        val freeMb = StatFs(filesDir.absolutePath).availableBytes / (1024 * 1024)
        val warnings = buildList {
            if (!charging && level != null && level <= 10) add("Battery critical")
            else if (!charging && level != null && level <= 20) add("Battery low")
            if (thermal == "serious" || thermal == "critical") add("Thermal $thermal")
        }
        return mapOf(
            "battery" to mapOf("percent" to level, "charging" to charging),
            "thermal" to thermal,
            "network" to mapOf("type" to networkType, "quality" to "unknown"),
            "storage_free_mb" to freeMb,
            "focus" to CameraForegroundServiceApi.focusStatus(),
            "warnings" to warnings,
        )
    }

    private fun startPreview(result: CameraOperationResult) {
        val cameraGranted = checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED
        val microphoneGranted = checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
        android.util.Log.i("zynko", "startPreview camera=$cameraGranted microphone=$microphoneGranted")
        if (!cameraGranted || !microphoneGranted) {
            result.error("permission_denied", "Camera and microphone permissions are required", null)
            return
        }
        val entry = flutterEngine?.renderer?.createSurfaceTexture()
        if (entry == null) {
            result.error("texture_unavailable", "Flutter preview texture is unavailable", null)
            return
        }
        previewEntries[entry.id()] = entry
        CameraForegroundServiceApi.start(this, entry.surfaceTexture())
        result.success(entry.id())
    }

    private fun releasePreview(textureId: Long?, result: CameraOperationResult) {
        CameraForegroundServiceApi.stop(this)
        if (textureId != null) {
            previewEntries.remove(textureId)?.release()
        } else {
            previewEntries.values.forEach { it.release() }
            previewEntries.clear()
        }
        result.success(null)
    }

    private fun getCameraCapabilities(result: CameraOperationResult) {
        if (checkSelfPermission(Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
            result.error("permission_denied", "Camera permission is required to inspect device capabilities", null)
            return
        }
        try {
            val manager = getSystemService(CAMERA_SERVICE) as CameraManager
            val devices = manager.cameraIdList.map { id ->
                id to manager.getCameraCharacteristics(id)
            }
            if (devices.isEmpty()) {
                result.error("camera_unavailable", "No camera is available on this device", null)
                return
            }

            val primary = devices.firstOrNull {
                it.second.get(CameraCharacteristics.LENS_FACING) == CameraCharacteristics.LENS_FACING_BACK
            } ?: devices.first()
            val primaryCharacteristics = primary.second
            val orderedDevices = listOf(primary) + devices.filter { it.first != primary.first }
            val lensCapabilities = orderedDevices.map { (id, characteristics) ->
                val facing = when (characteristics.get(CameraCharacteristics.LENS_FACING)) {
                    CameraCharacteristics.LENS_FACING_BACK -> "back"
                    CameraCharacteristics.LENS_FACING_FRONT -> "front"
                    CameraCharacteristics.LENS_FACING_EXTERNAL -> "external"
                    else -> "external"
                }
                val zoom = if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.R) {
                    characteristics.get(CameraCharacteristics.CONTROL_ZOOM_RATIO_RANGE)
                        ?.let { it.lower.toDouble() to it.upper.toDouble() }
                } else {
                    null
                } ?: (1.0 to (characteristics.get(CameraCharacteristics.SCALER_AVAILABLE_MAX_DIGITAL_ZOOM)
                    ?.toDouble() ?: 1.0))
                mapOf(
                    "id" to "camera-$id",
                    "facing" to facing,
                    "sensor_orientation" to (characteristics.get(CameraCharacteristics.SENSOR_ORIENTATION) ?: 0),
                    "zoom" to listOf(zoom.first, zoom.second),
                )
            }
            val formatsByLens = orderedDevices.associate { (id, characteristics) ->
                "camera-$id" to formatCapabilities(characteristics)
            }

            val isoRange = primaryCharacteristics.get(CameraCharacteristics.SENSOR_INFO_SENSITIVITY_RANGE)
            val exposureRange = primaryCharacteristics.get(CameraCharacteristics.SENSOR_INFO_EXPOSURE_TIME_RANGE)
            val compensationRange = primaryCharacteristics.get(CameraCharacteristics.CONTROL_AE_COMPENSATION_RANGE)
            val compensationStep = primaryCharacteristics.get(CameraCharacteristics.CONTROL_AE_COMPENSATION_STEP)
            val step = compensationStep?.let { it.numerator.toDouble() / it.denominator.toDouble() }
                ?.takeIf { it.isFinite() && it > 0.0 } ?: 1.0
            val ev = if (compensationRange == null) {
                listOf(0.0, 0.0, step)
            } else {
                listOf(compensationRange.lower * step, compensationRange.upper * step, step)
            }

            val awbModes = primaryCharacteristics.get(CameraCharacteristics.CONTROL_AWB_AVAILABLE_MODES)
            val hasManualAwb = awbModes?.contains(CameraCharacteristics.CONTROL_AWB_MODE_OFF) == true
            // Camera2 exposes manual color-correction gains, not a Kelvin range.
            // Report the v1 nominal interval only when that mode is supported.
            val wbKelvin = if (hasManualAwb) listOf(2500.0, 10000.0) else listOf(5600.0, 5600.0)

            val fpsRanges = primaryCharacteristics
                .get(CameraCharacteristics.CONTROL_AE_AVAILABLE_TARGET_FPS_RANGES)
                .orEmpty()
            val formats = formatsByLens["camera-${primary.first}"].orEmpty()

            val level = when (primaryCharacteristics.get(CameraCharacteristics.INFO_SUPPORTED_HARDWARE_LEVEL)) {
                CameraCharacteristics.INFO_SUPPORTED_HARDWARE_LEVEL_LEGACY -> "LEGACY"
                CameraCharacteristics.INFO_SUPPORTED_HARDWARE_LEVEL_LIMITED -> "LIMITED"
                CameraCharacteristics.INFO_SUPPORTED_HARDWARE_LEVEL_FULL -> "FULL"
                CameraCharacteristics.INFO_SUPPORTED_HARDWARE_LEVEL_3 -> "LEVEL_3"
                CameraCharacteristics.INFO_SUPPORTED_HARDWARE_LEVEL_EXTERNAL -> "EXTERNAL"
                else -> "UNKNOWN"
            }

            result.success(
                mapOf(
                    "hardware_label" to "Camera2 $level",
                    "camera2_level" to level,
                    "primary_camera_id" to primary.first,
                    "active_preview_format" to CameraForegroundServiceApi.activePreviewFormat(),
                    "display_rotation_degrees" to (windowManager.defaultDisplay.rotation * 90),
                    "camera2_fps_ranges" to fpsRanges.map { listOf(it.lower, it.upper) },
                    "formats_by_lens" to formatsByLens,
                    "manual_awb_gains" to hasManualAwb,
                    "focus_distance_max" to (primaryCharacteristics.get(CameraCharacteristics.LENS_INFO_MINIMUM_FOCUS_DISTANCE)?.toDouble() ?: 1.0),
                    "ae_lock_available" to (primaryCharacteristics.get(CameraCharacteristics.CONTROL_AE_LOCK_AVAILABLE) == true),
                    "awb_lock_available" to (primaryCharacteristics.get(CameraCharacteristics.CONTROL_AWB_LOCK_AVAILABLE) == true),
                    "tap_to_focus_available" to (
                        (primaryCharacteristics.get(CameraCharacteristics.CONTROL_MAX_REGIONS_AF) ?: 0) > 0 &&
                            Camera2AutofocusPolicy.supportsSingleShot(primaryCharacteristics)
                        ),
                    "stabilization_available" to (
                        (primaryCharacteristics.get(CameraCharacteristics.CONTROL_AVAILABLE_VIDEO_STABILIZATION_MODES)
                            ?: intArrayOf())
                            .contains(android.hardware.camera2.CaptureRequest.CONTROL_VIDEO_STABILIZATION_MODE_ON)
                        ),
                    "capabilities" to mapOf(
                        "lenses" to lensCapabilities,
                        "iso" to listOf(isoRange?.lower?.toDouble() ?: 0.0, isoRange?.upper?.toDouble() ?: 0.0),
                        "shutter_us" to listOf(
                            exposureRange?.lower?.toDouble()?.div(1000.0) ?: 0.0,
                            exposureRange?.upper?.toDouble()?.div(1000.0) ?: 0.0,
                        ),
                        "ev" to ev,
                        "wb_kelvin" to wbKelvin,
                        "manual_focus" to ((primaryCharacteristics.get(CameraCharacteristics.LENS_INFO_MINIMUM_FOCUS_DISTANCE) ?: 0f) > 0f),
                        "formats" to formats,
                        "outputs" to mapOf("ndi" to CameraNdiManager.hasSdk, "ndi_hx" to false, "usb_video" to false),
                    ),
                ),
            )
        } catch (error: Exception) {
            val failure = CameraOperationFailureMapper.map(CameraPlatformOperation.READ_CAPABILITIES)
            android.util.Log.w("ZynkoCamera", failure.code, error)
            result.error(failure.code, failure.safeMessage, null)
        }
    }

    private fun nominalRates(ranges: Array<out Range<Int>>): List<Int> {
        return ranges
            .filter { it.lower == it.upper }
            .map { it.lower }
            .distinct()
            .sorted()
    }

    private fun formatCapabilities(characteristics: CameraCharacteristics): List<Map<String, Any>> {
        val fpsRanges = characteristics
            .get(CameraCharacteristics.CONTROL_AE_AVAILABLE_TARGET_FPS_RANGES)
            .orEmpty()
        return characteristics
            .get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
            ?.getOutputSizes(SurfaceTexture::class.java)
            .orEmpty()
            .map { size ->
                mapOf(
                    "w" to size.width,
                    "h" to size.height,
                    "fps" to nominalRates(fpsRanges),
                )
            }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != REQUEST_CAMERA_PERMISSIONS) return
        pendingPermissionResult?.success(permissionResults())
        pendingPermissionResult = null
    }

    private fun permissionResults(): Map<String, Boolean> = mapOf(
        "camera" to (checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED),
        "microphone" to (checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED),
        "notifications" to (
            android.os.Build.VERSION.SDK_INT < android.os.Build.VERSION_CODES.TIRAMISU ||
                checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
            ),
    )

    override fun onDestroy() {
        runCatching { audioManager.stop() }
            .onFailure { Log.w("zynko", "Microphone cleanup failed", it) }
        CameraForegroundServiceApi.stop(this)
        previewEntries.values.forEach { it.release() }
        previewEntries.clear()
        CameraForegroundServiceApi.eventApi = null
        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        super.onDestroy()
    }

    companion object {
        private const val REQUEST_CAMERA_PERMISSIONS = 4101
    }
}
