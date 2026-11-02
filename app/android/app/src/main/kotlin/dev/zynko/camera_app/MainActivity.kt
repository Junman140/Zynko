package dev.zynko.camera_app

import android.Manifest
import android.content.IntentFilter
import android.content.Intent
import android.content.pm.PackageManager
import android.hardware.display.DisplayManager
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
import android.util.Size
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry

class MainActivity : FlutterActivity() {
    private lateinit var channel: MethodChannel
    private var pendingPermissionResult: MethodChannel.Result? = null
    private val previewEntries = mutableMapOf<Long, TextureRegistry.SurfaceTextureEntry>()
    private val audioManager = CameraAudioManager(this)
    private val ndiManager = CameraNdiManager

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        CameraForegroundService.methodChannel = channel
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "requestPermissions" -> requestCameraPermissions(result)
                "startPreview" -> startPreview(result)
                "getCapabilities" -> getCameraCapabilities(result)
                "applyControls" -> {
                    val arguments = call.arguments as? Map<*, *>
                    if (arguments == null) {
                        result.error("invalid_controls", "Control payload must be a map", null)
                    } else {
                        val values = arguments.entries.associate { it.key.toString() to it.value }
                        CameraForegroundService.applyControls(values, result)
                    }
                }
                "setCubeLut" -> {
                    val values = call.arguments as? Map<*, *>
                    if (values == null) {
                        result.error("invalid_lut", "LUT payload must be a map", null)
                    } else {
                        CameraForegroundService.setCubeLut(values, result)
                    }
                }
                "setLutEnabled" -> {
                    val enabled = call.argument<Boolean>("enabled")
                    if (enabled == null) result.error("invalid_lut", "LUT enabled flag is required", null)
                    else CameraForegroundService.setLutEnabled(enabled, result)
                }
                "setLutIntensity" -> {
                    val intensity = call.argument<Number>("intensity")?.toDouble()
                    if (intensity == null) result.error("invalid_lut", "LUT intensity is required", null)
                    else CameraForegroundService.setLutIntensity(intensity, result)
                }
                "setFlatMonitor" -> {
                    val enabled = call.argument<Boolean>("enabled")
                    if (enabled == null) result.error("invalid_preview", "Flat-monitor flag is required", null)
                    else CameraForegroundService.setFlatMonitor(enabled, result)
                }
                "stopPreview" -> {
                    CameraForegroundService.stop(this)
                    val textureId = call.argument<Number>("textureId")?.toLong()
                    if (textureId != null) {
                        previewEntries.remove(textureId)?.release()
                    } else {
                        previewEntries.values.forEach { it.release() }
                        previewEntries.clear()
                    }
                    result.success(null)
                }
                "setKeepScreenOn" -> {
                    val enabled = call.argument<Boolean>("enabled") == true
                    if (enabled) {
                        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    } else {
                        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    }
                    result.success(null)
                }
                "getAudioDevices" -> {
                    try {
                        result.success(audioManager.listDevices().map { mapOf("id" to it.id, "name" to it.name, "type" to it.type) })
                    } catch (error: Exception) {
                        result.error("audio_error", error.message, null)
                    }
                }
                "startAudio" -> {
                    try {
                        val deviceId = call.argument<Int>("deviceId")
                        if (deviceId != null) audioManager.setDevice(deviceId)
                        val gain = call.argument<Double>("gain")
                        if (gain != null) audioManager.setGain(gain)
                        result.success(audioManager.start())
                    } catch (error: Exception) {
                        result.error("audio_error", error.message, null)
                    }
                }
                "stopAudio" -> {
                    try {
                        result.success(audioManager.stop())
                    } catch (error: Exception) {
                        result.error("audio_error", error.message, null)
                    }
                }
                "setAudioDevice" -> {
                    val deviceId = call.argument<Int>("deviceId")
                    audioManager.setDevice(deviceId)
                    result.success(null)
                }
                "setAudioGain" -> {
                    val gain = call.argument<Double>("gain")
                    if (gain != null) audioManager.setGain(gain)
                    result.success(null)
                }
                "getAudioStatus" -> {
                    result.success(audioManager.status())
                }
                "startNdi" -> {
                    val name = call.argument<String>("name")
                    val mode = call.argument<String>("mode")
                    result.success(ndiManager.start(name, mode))
                }
                "stopNdi" -> {
                    result.success(ndiManager.stop())
                }
                "setNdiClockOffset" -> {
                    val offsetMs = call.argument<Number>("offset_ms")?.toDouble()
                    if (offsetMs == null || !ndiManager.setClockOffsetMs(offsetMs)) {
                        result.error("invalid_clock_offset", "A finite NDI clock offset is required", null)
                    } else {
                        result.success(null)
                    }
                }
                "getNdiStatus" -> {
                    result.success(ndiManager.status())
                }
                "getUsbDisplay" -> {
                    result.success(usbDisplayStatus())
                }
                "startUsbCleanOutput" -> {
                    result.success(usbDisplayStatus())
                }
                "stopUsbCleanOutput" -> {
                    result.success(usbDisplayStatus())
                }
                "getHealth" -> {
                    result.success(healthStatus())
                }
                "setIdentify" -> {
                    val enabled = call.argument<Boolean>("enabled") == true
                    CameraForegroundService.applyControls(mapOf("identify" to enabled), result)
                }
                "openAppSettings" -> {
                    startActivity(
                        Intent(
                            Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                            Uri.fromParts("package", packageName, null),
                        ),
                    )
                    result.success(null)
                }
                "openNdiWebsite" -> {
                    try {
                        startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://ndi.video/")))
                        result.success(null)
                    } catch (error: Exception) {
                        result.error("url_unavailable", error.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun requestCameraPermissions(result: MethodChannel.Result) {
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

    private fun usbDisplayStatus(): Map<String, Any> {
        val connected = (getSystemService(DISPLAY_SERVICE) as DisplayManager)
            .displays
            .any { it.displayId != android.view.Display.DEFAULT_DISPLAY }
        return mapOf(
            "available" to false,
            "supported" to false,
            "connected" to connected,
            "running" to false,
            "mode" to "1080p",
            "reason" to if (connected) {
                "External display detected, but the clean-output renderer is not integrated"
            } else {
                "No external display connected"
            }
        )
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
            "warnings" to warnings,
        )
    }

    private fun startPreview(result: MethodChannel.Result) {
        val cameraGranted = checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED
        val microphoneGranted = checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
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
        CameraForegroundService.start(this, entry.surfaceTexture())
        result.success(entry.id())
    }

    private fun getCameraCapabilities(result: MethodChannel.Result) {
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
                    "camera2_fps_ranges" to fpsRanges.map { listOf(it.lower, it.upper) },
                    "formats_by_lens" to formatsByLens,
                    "formats_by_lens" to formatsByLens,
                    "manual_awb_gains" to hasManualAwb,
                    "focus_distance_max" to (primaryCharacteristics.get(CameraCharacteristics.LENS_INFO_MINIMUM_FOCUS_DISTANCE)?.toDouble() ?: 1.0),
                    "ae_lock_available" to (primaryCharacteristics.get(CameraCharacteristics.CONTROL_AE_LOCK_AVAILABLE) == true),
                    "awb_lock_available" to (primaryCharacteristics.get(CameraCharacteristics.CONTROL_AWB_LOCK_AVAILABLE) == true),
                    "tap_to_focus_available" to ((primaryCharacteristics.get(CameraCharacteristics.CONTROL_MAX_REGIONS_AF) ?: 0) > 0),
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
            result.error("capability_read_failed", error.message ?: "Unable to read camera capabilities", null)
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
        CameraForegroundService.stop(this)
        previewEntries.values.forEach { it.release() }
        previewEntries.clear()
        if (::channel.isInitialized) {
            channel.setMethodCallHandler(null)
            CameraForegroundService.methodChannel = null
        }
        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        super.onDestroy()
    }

    companion object {
        private const val CHANNEL = "dev.zynko/camera_shell"
        private const val REQUEST_CAMERA_PERMISSIONS = 4101
    }
}
