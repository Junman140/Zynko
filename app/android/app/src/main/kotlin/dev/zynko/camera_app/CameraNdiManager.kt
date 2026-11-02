package dev.zynko.camera_app

import java.nio.ByteBuffer

object CameraNdiManager {
    private val sdkAvailable = try {
        System.loadLibrary("zynko_ndi")
        nativeAvailable()
    } catch (_: LinkageError) {
        false
    }

    @Volatile
    private var senderHandle = 0L
    private var sourceName = "Zynko-Camera"
    private var mode = "full"
    private var audioAttached = false
    private var clockOffsetMs = 0.0

    val isRunning: Boolean
        get() = senderHandle != 0L

    val hasSdk: Boolean
        get() = sdkAvailable

    @Synchronized
    fun start(name: String?, modeValue: String?): Map<String, Any> {
        sourceName = name?.trim()?.takeIf { it.isNotEmpty() } ?: sourceName
        mode = modeValue?.lowercase()?.takeIf { it == "full" || it == "hx" } ?: "full"
        if (mode == "hx") {
            val previousHandle = senderHandle
            senderHandle = 0L
            if (previousHandle != 0L) nativeDestroy(previousHandle)
            audioAttached = false
            return status()
        }
        if (!sdkAvailable) return status()

        if (senderHandle != 0L) nativeDestroy(senderHandle)
        senderHandle = nativeCreate(sourceName)
        if (senderHandle != 0L) nativeSetClockOffset(senderHandle, clockOffsetMs)
        audioAttached = false
        return status()
    }

    @Synchronized
    fun stop(): Map<String, Any> {
        val handle = senderHandle
        senderHandle = 0L
        if (handle != 0L) nativeDestroy(handle)
        audioAttached = false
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
        return handle != 0L && nativeSendVideo(handle, buffer, width, height, frameRate, 1, captureTimestampNs)
    }

    @Synchronized
    fun sendAudio(buffer: ByteBuffer, byteCount: Int, sampleRate: Int, captureTimestampNs: Long): Boolean {
        val handle = senderHandle
        if (handle == 0L || !nativeSendAudio(handle, buffer, byteCount, sampleRate, captureTimestampNs)) return false
        audioAttached = true
        return true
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
            "audio_attached" to audioAttached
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
