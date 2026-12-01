package dev.zynko.camera_app

import android.graphics.Rect
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CaptureRequest
import android.hardware.camera2.CaptureResult
import android.hardware.camera2.TotalCaptureResult
import android.hardware.camera2.params.MeteringRectangle
import android.hardware.camera2.params.RggbChannelVector
import android.os.Build
import kotlin.math.ln
import kotlin.math.pow
import kotlin.math.roundToInt

internal data class Camera2ExposureTiming(
    val exposureTimeNs: Long,
    val frameDurationNs: Long,
)

/** Pure timing policy for applying a manual shutter within sensor and FPS limits. */
internal object Camera2ExposureTimingMapper {
    fun map(
        requestedMicroseconds: Double,
        exposureRangeLowerNs: Long,
        exposureRangeUpperNs: Long,
        maximumFrameDurationNs: Long,
        targetFps: Int?,
    ): Camera2ExposureTiming {
        val requestedNs = (requestedMicroseconds * 1000.0).toLong()
        val maximumExposureNs = minOf(exposureRangeUpperNs, maximumFrameDurationNs)
        val exposureTimeNs = requestedNs.coerceIn(
            exposureRangeLowerNs,
            maximumExposureNs,
        )
        val nominalFrameDurationNs = 1_000_000_000L / (targetFps ?: 30).coerceAtLeast(1)
        val frameDurationNs = maxOf(exposureTimeNs, nominalFrameDurationNs)
            .coerceAtMost(maximumFrameDurationNs)
        return Camera2ExposureTiming(exposureTimeNs, frameDurationNs)
    }
}

/** Maps normalized Zynko control values to Camera2 requests and applied state. */
internal class Camera2ControlMapper(
    private val activeFps: () -> Int?,
) {
    fun applyToRequest(
        characteristics: CameraCharacteristics,
        request: CaptureRequest.Builder,
        values: Map<String, Any?>,
        targetFps: Int? = activeFps(),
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
            val timing = Camera2ExposureTimingMapper.map(
                requestedMicroseconds = requestedUs,
                exposureRangeLowerNs = range.lower,
                exposureRangeUpperNs = range.upper,
                maximumFrameDurationNs = maxFrameDuration,
                targetFps = targetFps,
            )
            request.set(CaptureRequest.SENSOR_EXPOSURE_TIME, timing.exposureTimeNs)
            request.set(
                CaptureRequest.SENSOR_FRAME_DURATION,
                timing.frameDurationNs,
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
                request.set(CaptureRequest.CONTROL_AF_MODE, Camera2AutofocusPolicy.continuousMode(characteristics))
                request.set(CaptureRequest.CONTROL_AF_REGIONS, null)
                request.set(CaptureRequest.CONTROL_AE_REGIONS, null)
                request.set(CaptureRequest.STATISTICS_FACE_DETECT_MODE, CaptureRequest.STATISTICS_FACE_DETECT_MODE_OFF)
            }
            "locked" -> {
                if (!Camera2AutofocusPolicy.supportsSingleShot(characteristics)) {
                    throw UnsupportedOperationException("Focus lock is unavailable on this camera")
                }
                request.set(CaptureRequest.CONTROL_AF_MODE, CaptureRequest.CONTROL_AF_MODE_AUTO)
                request.set(CaptureRequest.CONTROL_AF_REGIONS, null)
                request.set(CaptureRequest.CONTROL_AE_REGIONS, null)
            }
            "manual" -> {
                val minimumFocus = characteristics.get(CameraCharacteristics.LENS_INFO_MINIMUM_FOCUS_DISTANCE)
                    ?: throw UnsupportedOperationException("Manual focus is unavailable")
                request.set(CaptureRequest.CONTROL_AF_MODE, CaptureRequest.CONTROL_AF_MODE_OFF)
                request.set(CaptureRequest.CONTROL_AF_REGIONS, null)
                request.set(CaptureRequest.CONTROL_AE_REGIONS, null)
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
            if (!Camera2AutofocusPolicy.supportsSingleShot(characteristics)) {
                throw UnsupportedOperationException("Tap-to-focus is unavailable on this camera")
            }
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

    fun readAppliedValues(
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
}
