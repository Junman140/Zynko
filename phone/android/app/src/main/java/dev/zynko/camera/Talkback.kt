package dev.zynko.camera

import android.annotation.SuppressLint
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.AudioTrack
import android.media.MediaRecorder
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

/**
 * Comms between the camera operator and the hub, kept apart from the
 * program sound: the hub's voice plays in the earpiece (or headset), and
 * while Hold to talk is pressed the operator's voice goes to the hub.
 */
class Talkback(private val send: (seq: Long, samples: ShortArray, count: Int) -> Unit) {
    @Volatile private var talking = false
    @Volatile private var muted = false
    private var recordThread: Thread? = null
    private val incoming = LinkedBlockingQueue<ShortArray>(50)
    private var playThread: Thread? = null
    @Volatile private var playing = true

    init {
        playThread = Thread({ playLoop() }, "zynko-talkback-play").also { it.start() }
    }

    /** Plays the hub's voice unless comms are muted. */
    fun play(samples: ShortArray) {
        if (muted) return
        // Keep the delay short: if we fall behind, drop the oldest frame.
        if (!incoming.offer(samples)) {
            incoming.poll()
            incoming.offer(samples)
        }
    }

    fun setMuted(on: Boolean) {
        muted = on
        if (on) {
            incoming.clear()
            setTalking(false)
        }
    }

    @SuppressLint("MissingPermission")
    fun setTalking(on: Boolean) {
        if (on == talking || (on && muted)) return
        talking = on
        if (on) {
            recordThread = Thread({ recordLoop() }, "zynko-talkback-mic").also { it.start() }
        } else {
            recordThread?.join(300)
            recordThread = null
        }
    }

    @SuppressLint("MissingPermission")
    private fun recordLoop() {
        val min = AudioRecord.getMinBufferSize(
            Protocol.VOICE_RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT,
        )
        val rec = try {
            AudioRecord(
                MediaRecorder.AudioSource.VOICE_COMMUNICATION,
                Protocol.VOICE_RATE,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
                maxOf(min, Protocol.VOICE_FRAME * 2 * 4),
            )
        } catch (_: Exception) {
            return
        }
        if (rec.state != AudioRecord.STATE_INITIALIZED) {
            rec.release()
            return
        }
        val buf = ShortArray(Protocol.VOICE_FRAME)
        var seq = 0L
        try {
            rec.startRecording()
            while (talking) {
                var got = 0
                while (got < buf.size && talking) {
                    val n = rec.read(buf, got, buf.size - got)
                    if (n <= 0) break
                    got += n
                }
                if (got > 0) send(seq++, buf, got)
            }
        } finally {
            try { rec.stop() } catch (_: Exception) {}
            rec.release()
        }
    }

    private fun playLoop() {
        val min = AudioTrack.getMinBufferSize(
            Protocol.VOICE_RATE, AudioFormat.CHANNEL_OUT_MONO, AudioFormat.ENCODING_PCM_16BIT,
        )
        val track = AudioTrack.Builder()
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build(),
            )
            .setAudioFormat(
                AudioFormat.Builder()
                    .setSampleRate(Protocol.VOICE_RATE)
                    .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .build(),
            )
            .setBufferSizeInBytes(maxOf(min, Protocol.VOICE_FRAME * 2 * 4))
            .setTransferMode(AudioTrack.MODE_STREAM)
            .build()
        track.play()
        try {
            while (playing) {
                val frame = incoming.poll(200, TimeUnit.MILLISECONDS) ?: continue
                track.write(frame, 0, frame.size)
            }
        } finally {
            track.stop()
            track.release()
        }
    }

    fun release() {
        talking = false
        playing = false
        recordThread?.join(300)
        playThread?.join(500)
    }
}
