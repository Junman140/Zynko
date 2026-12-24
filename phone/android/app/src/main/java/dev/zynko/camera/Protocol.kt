package dev.zynko.camera

import org.json.JSONObject
import java.security.MessageDigest

/** The hub link's messages: one JSON object per line (see zynko-link). */
object Protocol {
    const val VERSION = 1

    /** The code both screens show while pairing. Same as the hub's. */
    fun pairingCode(hubFingerprint: String, nonce: String): String {
        val d = MessageDigest.getInstance("SHA-256")
            .digest("zynko-pair:${hubFingerprint.lowercase()}:$nonce".toByteArray())
        val n = ((d[0].toLong() and 0xff) shl 24) or ((d[1].toLong() and 0xff) shl 16) or
            ((d[2].toLong() and 0xff) shl 8) or (d[3].toLong() and 0xff)
        return "%06d".format(n % 1_000_000)
    }

    fun sha256Hex(bytes: ByteArray): String =
        MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }

    fun hello(deviceId: String, name: String, model: String, token: String?, nonce: String) =
        JSONObject().apply {
            put("t", "hello")
            put("version", VERSION)
            put("device_id", deviceId)
            put("name", name)
            put("model", model)
            put("token", token ?: JSONObject.NULL)
            put("nonce", nonce)
        }

    fun talk(on: Boolean) = JSONObject().put("t", "talk").put("on", on)

    /** Talkback voice: 16 kHz mono 16-bit, 20 ms frames, like the hub. */
    const val VOICE_RATE = 16_000
    const val VOICE_FRAME = 320

    fun encodeVoice(samples: ShortArray, count: Int = samples.size): String {
        val b = ByteArray(count * 2)
        for (i in 0 until count) {
            val v = samples[i].toInt()
            b[2 * i] = (v and 0xff).toByte()
            b[2 * i + 1] = ((v shr 8) and 0xff).toByte()
        }
        return java.util.Base64.getEncoder().encodeToString(b)
    }

    fun decodeVoice(pcm: String): ShortArray? {
        val b = try { java.util.Base64.getDecoder().decode(pcm) } catch (_: IllegalArgumentException) { return null }
        if (b.size % 2 != 0 || b.size > VOICE_FRAME * 20) return null
        return ShortArray(b.size / 2) { i -> ((b[2 * i].toInt() and 0xff) or (b[2 * i + 1].toInt() shl 8)).toShort() }
    }

    fun voice(seq: Long, samples: ShortArray, count: Int = samples.size) =
        JSONObject().put("t", "voice").put("seq", seq).put("pcm", encodeVoice(samples, count))
    fun ping(n: Long) = JSONObject().put("t", "ping").put("n", n)
    fun pong(n: Long) = JSONObject().put("t", "pong").put("n", n)

    fun status(s: PhoneStatus) = JSONObject().apply {
        put("t", "status")
        put("battery_percent", s.batteryPercent ?: JSONObject.NULL)
        put("charging", s.charging ?: JSONObject.NULL)
        put("temperature_c", s.temperatureC?.toDouble() ?: JSONObject.NULL)
        put("zoom_min", s.zoomMin.toDouble())
        put("zoom_max", s.zoomMax.toDouble())
        put("zoom", s.zoom.toDouble())
        put("streaming", s.streaming)
        put("width", s.width)
        put("height", s.height)
        put("fps", s.fps)
        put("upside_down", s.upsideDown)
        put("mirrored", s.mirrored)
    }
}

data class PhoneStatus(
    val batteryPercent: Int? = null,
    val charging: Boolean? = null,
    val temperatureC: Float? = null,
    val zoomMin: Float = 1f,
    val zoomMax: Float = 1f,
    val zoom: Float = 1f,
    val streaming: Boolean = false,
    val width: Int = 0,
    val height: Int = 0,
    val fps: Int = 0,
    /** Held the other way round from how the stream started: the hub turns it. */
    val upsideDown: Boolean = false,
    /** The operator's "Mirror picture" switch: the hub flips to match. */
    val mirrored: Boolean = false,
)

data class StreamSettings(
    val width: Int,
    val height: Int,
    val fps: Int,
    val bitrateKbps: Int,
    val codec: String,
    val keyFrameS: Int,
) {
    companion object {
        fun from(j: JSONObject) = StreamSettings(
            width = j.optInt("width", 1920),
            height = j.optInt("height", 1080),
            fps = j.optInt("fps", 30),
            bitrateKbps = j.optInt("bitrate_kbps", 12_000),
            codec = j.optString("codec", "h264"),
            keyFrameS = j.optInt("key_frame_s", 1),
        )
    }
}

/** What the hub tells the phone. */
sealed class HubMsg {
    data class Pairing(val code: String) : HubMsg()
    data class Welcome(
        val token: String?,
        val camera: Int,
        val hubName: String,
        val srtPort: Int,
        val srtPassphrase: String,
        val stream: StreamSettings,
        /** Every address of the hub, to send over a cable when there is one. */
        val addresses: List<String> = emptyList(),
    ) : HubMsg()
    data class Rejected(val reason: String) : HubMsg()
    data class Tally(val live: Boolean, val next: Boolean) : HubMsg()
    data class Zoom(val ratio: Float) : HubMsg()
    data class Mirror(val on: Boolean) : HubMsg()
    data class Talk(val on: Boolean) : HubMsg()
    class Voice(val seq: Long, val samples: ShortArray) : HubMsg()
    data object KeyFrame : HubMsg()
    /** The hub wants the picture at another size, rate or bitrate. */
    data class Stream(val stream: StreamSettings) : HubMsg()
    data class Ping(val n: Long) : HubMsg()
    data class Pong(val n: Long) : HubMsg()

    companion object {
        fun parse(line: String): HubMsg? {
            val j = JSONObject(line)
            return when (j.optString("t")) {
                "pairing" -> Pairing(j.getString("code"))
                "welcome" -> Welcome(
                    token = if (j.isNull("token")) null else j.getString("token"),
                    camera = j.getInt("camera"),
                    hubName = j.optString("hub_name", "Zynko Hub"),
                    srtPort = j.getInt("srt_port"),
                    srtPassphrase = j.getString("srt_passphrase"),
                    stream = StreamSettings.from(j.getJSONObject("stream")),
                    addresses = j.optJSONArray("addresses")?.let { a -> List(a.length()) { a.getString(it) } }.orEmpty(),
                )
                "rejected" -> Rejected(j.optString("reason"))
                "tally" -> Tally(j.getBoolean("live"), j.getBoolean("next"))
                "zoom" -> Zoom(j.getDouble("ratio").toFloat())
                "mirror" -> Mirror(j.getBoolean("on"))
                "talk" -> Talk(j.getBoolean("on"))
                "voice" -> Protocol.decodeVoice(j.getString("pcm"))?.let { Voice(j.optLong("seq"), it) }
                "key_frame" -> KeyFrame
                "stream" -> Stream(StreamSettings.from(j.getJSONObject("stream")))
                "ping" -> Ping(j.getLong("n"))
                "pong" -> Pong(j.getLong("n"))
                else -> null
            }
        }
    }
}
