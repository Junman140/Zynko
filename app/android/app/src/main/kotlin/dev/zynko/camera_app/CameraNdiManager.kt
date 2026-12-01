package dev.zynko.camera_app

import android.util.Log
import android.media.Image
import java.nio.ByteBuffer

object CameraNdiManager {
    private val sdkAvailable = try {
        System.loadLibrary("zynko_ndi")
        nativeAvailable()
    } catch (error: LinkageError) {
        Log.i("zynko", "NDI SDK unavailable: ${error::class.java.simpleName}")
        false
    }

    @Volatile
    private var senderHandle = 0L
    private var sourceName = "Android Camera"
    private var mode = "full"
    private var audioAttached = false
    private var clockOffsetMs = 0.0
    @Volatile
    private var videoFramesSent = 0L
    @Volatile
    private var lastVideoError: String? = null
    @Volatile
    private var lastVideoErrorCode: String? = null
    private var videoWidth = 0
    private var videoHeight = 0
    @Volatile
    private var maxVideoLongEdge = 1920

    val isRunning: Boolean
        get() = senderHandle != 0L

    val hasSdk: Boolean
        get() = sdkAvailable

    val videoMaxLongEdge: Int
        get() = maxVideoLongEdge

    @Synchronized
    fun start(name: String?, modeValue: String?): Map<String, Any> {
        sourceName = name?.trim()?.takeIf { it.isNotEmpty() } ?: sourceName
        mode = modeValue?.lowercase()?.takeIf { it == "full" || it == "hx" } ?: "full"
        if (mode == "hx") {
            val previousHandle = senderHandle
            senderHandle = 0L
            if (previousHandle != 0L) nativeDestroy(previousHandle)
            audioAttached = false
            videoFramesSent = 0L
            videoWidth = 0
            videoHeight = 0
            clearVideoError()
            return status()
        }
        if (!sdkAvailable) return status()

        if (senderHandle != 0L) nativeDestroy(senderHandle)
        senderHandle = nativeCreate(sourceName)
        Log.i("zynko", "NDI start mode=$mode running=${senderHandle != 0L}")
        if (senderHandle != 0L) nativeSetClockOffset(senderHandle, clockOffsetMs)
        audioAttached = false
        videoFramesSent = 0L
        videoWidth = 0
        videoHeight = 0
        clearVideoError()
        return status()
    }

    @Synchronized
    fun stop(): Map<String, Any> {
        val handle = senderHandle
        senderHandle = 0L
        if (handle != 0L) nativeDestroy(handle)
        audioAttached = false
        videoFramesSent = 0L
        videoWidth = 0
        videoHeight = 0
        clearVideoError()
        return status()
    }

    @Synchronized
    fun sendVideo(
        buffer: ByteBuffer,
        width: Int,
        height: Int,
        frameRate: Int,
        captureTimestampNs: Long
    ): Boolean {
        val handle = senderHandle
        val sent = handle != 0L && nativeSendVideo(handle, buffer, width, height, frameRate, 1, captureTimestampNs)
        if (sent) {
            videoFramesSent++
            videoWidth = width
            videoHeight = height
            clearVideoError()
        } else if (handle != 0L) {
            if (lastVideoErrorCode != "ndi_rgba_frame_rejected") {
                Log.w("zynko", "Native RGBA frame rejected: ${width}×${height}, fps=$frameRate")
            }
            lastVideoErrorCode = "ndi_rgba_frame_rejected"
            lastVideoError = "Network video could not send camera frames. Restart the preview."
        }
        return sent
    }

    @Synchronized
    fun sendYuvImage(
        image: Image,
        rotationDegrees: Int,
        frameRate: Int,
    ): Boolean {
        val maxLongEdge = maxVideoLongEdge
        val downsample = maxOf(
            1,
            (maxOf(image.width, image.height) + maxLongEdge - 1) / maxLongEdge,
        )
        val handle = senderHandle
        if (handle == 0L) return false
        val y = image.planes[0]
        val u = image.planes[1]
        val v = image.planes[2]
        if (!y.buffer.isDirect || !u.buffer.isDirect || !v.buffer.isDirect) {
            if (lastVideoErrorCode != "ndi_yuv_buffer_unavailable") {
                Log.w("zynko", "Camera YUV buffers are not direct")
            }
            lastVideoErrorCode = "ndi_yuv_buffer_unavailable"
            lastVideoError = "Camera video frames are unavailable. Restart the preview."
            return false
        }
        val sent = nativeSendYuv420(
            handle,
            y.buffer,
            u.buffer,
            v.buffer,
            image.width,
            image.height,
            y.buffer.position(),
            u.buffer.position(),
            v.buffer.position(),
            y.rowStride,
            y.pixelStride,
            u.rowStride,
            u.pixelStride,
            v.rowStride,
            v.pixelStride,
            rotationDegrees,
            downsample,
            frameRate,
            1,
            image.timestamp,
        )
        if (sent) {
            videoFramesSent++
            clearVideoError()
            val swapsAxes = rotationDegrees.mod(180) != 0
            videoWidth = (if (swapsAxes) image.height else image.width) / downsample
            videoHeight = (if (swapsAxes) image.width else image.height) / downsample
        } else {
            if (lastVideoErrorCode != "ndi_yuv_frame_rejected") {
                Log.w(
                    "zynko",
                    "Native YUV frame rejected: ${image.width}×${image.height}, " +
                        "rotation=$rotationDegrees, " +
                        "Y=${y.rowStride}/${y.pixelStride}/${y.buffer.capacity()}/${y.buffer.position()}, " +
                        "U=${u.rowStride}/${u.pixelStride}/${u.buffer.capacity()}/${u.buffer.position()}, " +
                        "V=${v.rowStride}/${v.pixelStride}/${v.buffer.capacity()}/${v.buffer.position()}",
                )
            }
            lastVideoErrorCode = "ndi_yuv_frame_rejected"
            lastVideoError = "Network video could not send camera frames. Restart the preview."
        }
        return sent
    }

    private fun clearVideoError() {
        lastVideoErrorCode = null
        lastVideoError = null
    }

    @Synchronized
    fun sendAudio(buffer: ByteBuffer, byteCount: Int, sampleRate: Int, captureTimestampNs: Long): Boolean {
        val handle = senderHandle
        if (handle == 0L || !nativeSendAudio(handle, buffer, byteCount, sampleRate, captureTimestampNs)) return false
        audioAttached = true
        return true
    }

    @Synchronized
    fun setMaxVideoLongEdge(value: Int): Boolean {
        if (value !in setOf(640, 1280, 1920)) return false
        maxVideoLongEdge = value
        return true
    }

    @Synchronized
    fun setVideoDimensions(width: Int, height: Int) {
        videoWidth = width.coerceAtLeast(0)
        videoHeight = height.coerceAtLeast(0)
    }

    @Synchronized
    fun setClockOffsetMs(offsetMs: Double): Boolean {
        if (!offsetMs.isFinite() || kotlin.math.abs(offsetMs) > MAX_CLOCK_OFFSET_MS) {
            return false
        }
        clockOffsetMs = offsetMs
        val handle = senderHandle
        return handle == 0L || !sdkAvailable || nativeSetClockOffset(handle, offsetMs)
    }

    @Synchronized
    fun status(): Map<String, Any> {
        val running = senderHandle != 0L
        val reason = when {
            mode == "hx" -> "NDI HX requires the Advanced SDK, which is not part of this build"
            !sdkAvailable -> "NDI SDK is not available in this build"
            sdkAvailable && !running -> "NDI sender is stopped or could not be initialized"
            else -> ""
        }
        return mapOf(
            "running" to running,
            "name" to sourceName,
            "mode" to mode,
            "has_sdk" to sdkAvailable,
            "supported" to (sdkAvailable && mode == "full"),
            "reason" to reason,
            "timestamps" to running,
            "audio_attached" to audioAttached,
            "video_frames_sent" to videoFramesSent,
            "video_error" to (lastVideoError ?: ""),
            "video_error_code" to (lastVideoErrorCode ?: ""),
            "video_width" to videoWidth,
            "video_height" to videoHeight,
            "video_max_long_edge" to maxVideoLongEdge,
        )
    }

    private external fun nativeAvailable(): Boolean
    private external fun nativeCreate(name: String): Long
    private external fun nativeSetClockOffset(handle: Long, offsetMs: Double): Boolean
    private external fun nativeSendVideo(
        handle: Long,
        buffer: ByteBuffer,
        width: Int,
        height: Int,
        frameRateN: Int,
        frameRateD: Int,
        captureTimestampNs: Long
    ): Boolean
    private external fun nativeSendYuv420(
        handle: Long,
        y: ByteBuffer,
        u: ByteBuffer,
        v: ByteBuffer,
        width: Int,
        height: Int,
        yOffset: Int,
        uOffset: Int,
        vOffset: Int,
        yRowStride: Int,
        yPixelStride: Int,
        uRowStride: Int,
        uPixelStride: Int,
        vRowStride: Int,
        vPixelStride: Int,
        rotation: Int,
        downsample: Int,
        frameRateN: Int,
        frameRateD: Int,
        captureTimestampNs: Long,
    ): Boolean
    private external fun nativeSendAudio(
        handle: Long,
        buffer: ByteBuffer,
        byteCount: Int,
        sampleRate: Int,
        captureTimestampNs: Long
    ): Boolean
    private external fun nativeDestroy(handle: Long)

    private const val MAX_CLOCK_OFFSET_MS = 86_400_000.0
}
