package dev.zynko.camera_app

import android.annotation.SuppressLint
import android.content.Context
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.AudioTimestamp
import android.media.MediaRecorder
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import java.nio.ByteBuffer
import java.util.concurrent.atomic.AtomicBoolean

class CameraAudioManager(private val context: Context) {
    private val audioManager = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val running = AtomicBoolean(false)
    private var audioRecord: AudioRecord? = null
    private var thread: HandlerThread? = null
    private var handler: Handler? = null
    private var sampleRate = 48000
    private var selectedDeviceId: Int? = null
    @Volatile private var gain = 1.0f
    @Volatile private var peak = 0.0

    data class AudioDevice(val id: Int, val name: String, val type: String)

    fun listDevices(): List<AudioDevice> {
        val devices = mutableListOf<AudioDevice>()
        devices.add(AudioDevice(-1, "Default", "default"))
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            val inputs = audioManager.getDevices(AudioManager.GET_DEVICES_INPUTS)
            for (device in inputs) {
                val typeName = when (device.type) {
                    AudioDeviceInfo.TYPE_BUILTIN_MIC -> "builtin"
                    AudioDeviceInfo.TYPE_WIRED_HEADSET -> "wired"
                    AudioDeviceInfo.TYPE_USB_DEVICE,
                    AudioDeviceInfo.TYPE_USB_HEADSET -> "usb"
                    else -> "other"
                }
                devices.add(AudioDevice(device.id, device.productName?.toString() ?: typeName, typeName))
            }
        }
        return devices
    }

    fun setDevice(deviceId: Int?) {
        selectedDeviceId = if (deviceId == -1) null else deviceId
    }

    fun setGain(value: Double) {
        if (value.isFinite()) gain = value.toFloat().coerceIn(0f, 2f)
    }

    @SuppressLint("MissingPermission")
    fun start(): Map<String, Any> {
        if (running.get()) return status()
        val channelConfig = AudioFormat.CHANNEL_IN_MONO
        val audioFormat = AudioFormat.ENCODING_PCM_16BIT
        val minBuffer = AudioRecord.getMinBufferSize(sampleRate, channelConfig, audioFormat)
        val bufferSize = if (minBuffer < 0) 4096 * 2 else minBuffer * 2
        val recorder = AudioRecord(
            MediaRecorder.AudioSource.VOICE_RECOGNITION,
            sampleRate,
            channelConfig,
            audioFormat,
            bufferSize
        )
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M && selectedDeviceId != null) {
                val inputs = audioManager.getDevices(AudioManager.GET_DEVICES_INPUTS)
                val device = inputs.firstOrNull { it.id == selectedDeviceId }
                if (device != null) recorder.setPreferredDevice(device)
            }
            if (recorder.state != AudioRecord.STATE_INITIALIZED) {
                throw IllegalStateException("AudioRecord not initialized")
            }
            recorder.startRecording()
            if (recorder.recordingState != AudioRecord.RECORDSTATE_RECORDING) {
                throw IllegalStateException("AudioRecord did not start recording")
            }
            audioRecord = recorder
            thread = HandlerThread("ZynkoAudio").also { it.start() }
            handler = Handler(thread!!.looper)
            running.set(true)
            handler?.post(audioLoop(bufferSize))
            return status()
        } catch (error: Exception) {
            running.set(false)
            thread?.quitSafely()
            thread = null
            handler = null
            audioRecord = null
            recorder.release()
            throw error
        }
    }

    fun stop(): Map<String, Any> {
        if (!running.getAndSet(false)) return status()
        val recorder = audioRecord
        try {
            if (recorder?.recordingState == AudioRecord.RECORDSTATE_RECORDING) {
                recorder.stop()
            }
        } finally {
            recorder?.release()
            audioRecord = null
            thread?.quitSafely()
            thread = null
            handler = null
            peak = 0.0
        }
        return status()
    }

    fun status(): Map<String, Any> = mapOf(
        "running" to running.get(),
        "sample_rate" to sampleRate,
        "gain" to gain.toDouble(),
        "peak" to peak,
    )

    private fun audioLoop(bufferSize: Int): Runnable = Runnable {
        val record = audioRecord ?: return@Runnable
        val buffer = ByteBuffer.allocateDirect(bufferSize)
        val timestamp = AudioTimestamp()
        var framesRead = 0L
        while (running.get()) {
            val read = record.read(buffer, bufferSize)
            if (read > 0) {
                val frameCount = read / 2
                val firstFramePosition = framesRead
                framesRead += frameCount
                val captureTimestampNs = if (
                    Build.VERSION.SDK_INT >= Build.VERSION_CODES.N &&
                    record.getTimestamp(timestamp, AudioTimestamp.TIMEBASE_MONOTONIC) == AudioRecord.SUCCESS
                ) {
                    timestamp.nanoTime +
                        (firstFramePosition - timestamp.framePosition) * 1_000_000_000L / sampleRate
                } else {
                    System.nanoTime() - frameCount * 1_000_000_000L / sampleRate
                }
                buffer.rewind()
                applyGainAndMeasure(buffer, read)
                CameraNdiManager.sendAudio(buffer, read, sampleRate, captureTimestampNs)
            }
            buffer.clear()
        }
    }

    private fun applyGainAndMeasure(buffer: ByteBuffer, byteCount: Int) {
        val currentGain = gain
        var highest = 0
        for (index in 0 until byteCount - 1 step 2) {
            val low = buffer.get(index).toInt() and 0xff
            val high = buffer.get(index + 1).toInt() and 0xff
            val sample = ((high shl 8) or low).toShort().toInt()
            val scaled = (sample * currentGain).toInt().coerceIn(-32768, 32767)
            if (currentGain != 1.0f) {
                buffer.put(index, scaled.toByte())
                buffer.put(index + 1, (scaled shr 8).toByte())
            }
            highest = maxOf(highest, kotlin.math.abs(scaled))
        }
        peak = highest / 32768.0
    }
}
