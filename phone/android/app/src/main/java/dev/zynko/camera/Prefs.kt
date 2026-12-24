package dev.zynko.camera

import android.content.Context
import android.os.Build
import java.util.UUID

/** What the phone remembers: its id and name, and the hub it paired with. */
class Prefs(context: Context) {
    private val p = context.getSharedPreferences("zynko", Context.MODE_PRIVATE)

    val deviceId: String
        get() = p.getString("device_id", null) ?: UUID.randomUUID().toString().also {
            p.edit().putString("device_id", it).apply()
        }

    var cameraName: String
        get() = p.getString("camera_name", null) ?: Build.MODEL
        set(v) = p.edit().putString("camera_name", v).apply()

    /** The paired hub: its certificate fingerprint and our token. */
    var hubFingerprint: String?
        get() = p.getString("hub_fingerprint", null)
        set(v) = p.edit().putString("hub_fingerprint", v).apply()

    var hubToken: String?
        get() = p.getString("hub_token", null)
        set(v) = p.edit().putString("hub_token", v).apply()

    var hubName: String?
        get() = p.getString("hub_name", null)
        set(v) = p.edit().putString("hub_name", v).apply()

    /** Last address that worked, and one the operator typed. */
    var lastHost: String?
        get() = p.getString("last_host", null)
        set(v) = p.edit().putString("last_host", v).apply()

    var lastPort: Int
        get() = p.getInt("last_port", 9700)
        set(v) = p.edit().putInt("last_port", v).apply()

    /**
     * "Mirror picture" for each camera: the selfie camera starts mirrored,
     * as people expect when they face it; back cameras start true. The
     * phone's preview, the hub and Program all follow it.
     */
    var mirrorFront: Boolean
        get() = p.getBoolean("mirror_front", true)
        set(v) = p.edit().putBoolean("mirror_front", v).apply()

    var mirrorBack: Boolean
        get() = p.getBoolean("mirror_back", false)
        set(v) = p.edit().putBoolean("mirror_back", v).apply()

    /** The first-launch screen has been shown. */
    var welcomed: Boolean
        get() = p.getBoolean("welcomed", false)
        set(v) = p.edit().putBoolean("welcomed", v).apply()

    fun forgetHub() {
        p.edit().remove("hub_fingerprint").remove("hub_token").remove("hub_name").apply()
    }
}
