package dev.zynko.camera

import android.Manifest
import android.annotation.SuppressLint
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.media.MediaFormat
import android.os.BatteryManager
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import android.text.InputType
import android.util.Size
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.graphics.Color
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import androidx.appcompat.app.AlertDialog
import androidx.appcompat.app.AppCompatActivity
import androidx.lifecycle.lifecycleScope
import android.media.MediaRecorder
import io.github.thibaultbee.streampack.core.elements.sources.audio.audiorecord.MicrophoneSourceFactory
import io.github.thibaultbee.streampack.core.elements.sources.video.camera.ICameraSource
import io.github.thibaultbee.streampack.core.elements.sources.video.camera.extensions.backCameras
import io.github.thibaultbee.streampack.core.elements.sources.video.camera.extensions.cameraManager
import io.github.thibaultbee.streampack.core.elements.sources.video.camera.extensions.frontCameras
import io.github.thibaultbee.streampack.core.interfaces.setCameraId
import io.github.thibaultbee.streampack.core.streamers.single.AudioConfig
import io.github.thibaultbee.streampack.core.streamers.single.SingleStreamer
import io.github.thibaultbee.streampack.core.streamers.single.VideoConfig
import io.github.thibaultbee.streampack.core.streamers.single.cameraSingleStreamer
import io.github.thibaultbee.streampack.core.streamers.single.setConfig
import io.github.thibaultbee.streampack.ext.srt.configuration.mediadescriptor.SrtMediaDescriptor
import io.github.thibaultbee.streampack.ui.views.PreviewView
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/**
 * The one camera screen: full-screen picture, tally border, camera
 * number, one status line, pinch to zoom, Hold to talk and Mute. Pairing
 * and settings appear over it only when needed.
 */
class MainActivity : AppCompatActivity(), HubLink.Listener {

    private lateinit var prefs: Prefs
    private lateinit var link: HubLink
    private lateinit var finder: HubFinder
    private val main = Handler(Looper.getMainLooper())

    // Views
    private lateinit var preview: PreviewView
    private lateinit var border: TallyBorder
    private lateinit var mark: RingMark
    private lateinit var camLabel: TextView
    private lateinit var nameChip: TextView
    private lateinit var tallyWord: TextView
    private lateinit var hubTalking: TextView
    private lateinit var status: TextView
    private lateinit var earpiece: TextView
    private lateinit var zoomChip: TextView
    private lateinit var talkButton: TextView
    private lateinit var muteButton: TextView
    private lateinit var overlay: LinearLayout
    private lateinit var tray: CameraTray
    private lateinit var overlayTitle: TextView
    private lateinit var overlayMark: RingMark
    private lateinit var overlayCode: TextView
    private lateinit var overlayBody: TextView
    private lateinit var overlayButtons: LinearLayout

    // State
    private var streamer: SingleStreamer? = null
    private var welcome: HubMsg.Welcome? = null
    private var hubHost: String? = null
    private var live = false
    private var next = false
    private var muted = false
    private var streamJob: Job? = null
    private var useFront = false
    /** The hub this phone is pairing with; it stays on that hub until paired or cancelled. */
    private var pairingHost: String? = null
    /** Set once the remembered address stops answering; only then follow the hub elsewhere. */
    private var lastHostFailed = false
    private val talkback = Talkback { seq, samples, count -> link.send(Protocol.voice(seq, samples, count)) }

    private var flashRoot: FrameLayout? = null

    /**
     * For measuring delay in test builds only: `adb shell am start -n
     * dev.zynko.camera/.MainActivity --activity-single-top --ez zynko_flash true`
     * lights the screen white for half a second, which shows up as a jump in
     * brightness in a front camera's picture on the hub.
     */
    override fun onNewIntent(intent: android.content.Intent) {
        super.onNewIntent(intent)
        if (!BuildConfig.DEBUG) return
        // Test builds only: send over Wi-Fi (or back over the cable), to
        // compare the two.
        if (intent.hasExtra("zynko_wifi")) {
            wiredFailed = intent.getBooleanExtra("zynko_wifi", false)
            startStreaming()
            return
        }
        // Test builds only: the "Mirror picture" switch, for picture checks.
        if (intent.hasExtra("zynko_front")) {
            if (intent.getBooleanExtra("zynko_front", false) != useFront) flipCamera()
            return
        }
        if (intent.hasExtra("zynko_mirror")) {
            setMirrored(intent.getBooleanExtra("zynko_mirror", false))
            return
        }
        // Test builds only: jump the zoom, to time the delay to the hub by the
        // sudden change in the picture, whatever the room's light.
        if (intent.hasExtra("zynko_zoom")) {
            val r = intent.getFloatExtra("zynko_zoom", 1f)
            lifecycleScope.launch {
                val t0 = System.currentTimeMillis()
                try {
                    cameraSource()?.settings?.zoom?.setZoomRatio(r)
                    android.util.Log.i("ZynkoFlash", "zoom $r $t0 ${System.currentTimeMillis()}")
                } catch (e: Exception) {
                    android.util.Log.w("ZynkoFlash", "zoom failed: $e")
                }
            }
            return
        }
        // Test builds only: the back camera's light, on or off, to light the
        // room for picture checks and to time the delay with the back camera.
        if (intent.hasExtra("zynko_torch")) {
            val on = intent.getBooleanExtra("zynko_torch", false)
            lifecycleScope.launch {
                try {
                    cameraSource()?.settings?.flash?.setIsEnable(on)
                    android.util.Log.i("ZynkoFlash", "torch $on ${System.currentTimeMillis()}")
                } catch (e: Exception) {
                    android.util.Log.w("ZynkoFlash", "torch failed: $e")
                }
            }
            return
        }
        if (!intent.getBooleanExtra("zynko_flash", false)) return
        val root = flashRoot ?: return
        val white = android.view.View(this).apply { setBackgroundColor(android.graphics.Color.WHITE) }
        root.addView(white, FrameLayout.LayoutParams(MATCH_PARENT, MATCH_PARENT))
        // The frame after the white one is drawn: when the screen is lit.
        android.view.Choreographer.getInstance().postFrameCallback {
            android.view.Choreographer.getInstance().postFrameCallback {
                android.util.Log.i("ZynkoFlash", "lit ${System.currentTimeMillis()}")
            }
        }
        main.postDelayed({ root.removeView(white) }, 500)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        prefs = Prefs(this)
        link = HubLink(prefs, this)
        finder = HubFinder(this) { name, host, port -> onHubFound(name, host, port) }
        buildUi()
        hideSystemBars()
        askPermissions()
        (getSystemService(DISPLAY_SERVICE) as android.hardware.display.DisplayManager)
            .registerDisplayListener(displayListener, main)
        if (tilt.canDetectOrientation()) tilt.enable()
    }

    // ---------- Layout ----------

    @SuppressLint("ClickableViewAccessibility")
    private fun buildUi() {
        val root = FrameLayout(this).apply { setBackgroundColor(Palette.INK) }
        preview = PreviewView(this).apply { enableZoomOnPinch = true }
        // The picture is 16:9 on the hub, so show exactly that here: a wider
        // phone screen gets dark bars at the sides instead of a cropped view.
        val frame = AspectFrame(this, 16f / 9f).apply {
            addView(preview, FrameLayout.LayoutParams(MATCH_PARENT, MATCH_PARENT))
        }
        root.addView(frame, FrameLayout.LayoutParams(MATCH_PARENT, MATCH_PARENT, Gravity.CENTER))
        border = TallyBorder(this)
        root.addView(border, FrameLayout.LayoutParams(MATCH_PARENT, MATCH_PARENT))

        val pad = dp(24f)
        // Top left: the mark and CAM n, then the camera's name.
        val badge = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            background = pill(this@MainActivity, Palette.SCRIM, 10f)
            setPadding(dp(8f), dp(4f), dp(14f), dp(4f))
        }
        mark = RingMark(this)
        badge.addView(mark, LinearLayout.LayoutParams(dp(32f), dp(32f)).apply { rightMargin = dp(8f) })
        camLabel = TextView(this).apply {
            text = "CAM"
            setTextColor(Palette.PAPER)
            textSize = 26f
            setTypeface(typeface, android.graphics.Typeface.BOLD)
        }
        badge.addView(camLabel)
        nameChip = chip(this, prefs.cameraName, 16f)
        val top = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            addView(badge)
            addView(nameChip, LinearLayout.LayoutParams(WRAP_CONTENT, WRAP_CONTENT).apply { leftMargin = dp(10f) })
        }
        root.addView(top, FrameLayout.LayoutParams(WRAP_CONTENT, WRAP_CONTENT, Gravity.TOP or Gravity.START).apply {
            leftMargin = pad; topMargin = pad
        })
        hubTalking = TextView(this).apply {
            text = "Hub is talking"
            setTextColor(Palette.INK)
            textSize = 15f
            setTypeface(typeface, android.graphics.Typeface.BOLD)
            setPadding(dp(12f), dp(7f), dp(12f), dp(7f))
            background = pill(this@MainActivity, Palette.PAPER)
            visibility = View.GONE
        }
        root.addView(hubTalking, FrameLayout.LayoutParams(WRAP_CONTENT, WRAP_CONTENT, Gravity.TOP or Gravity.START).apply {
            leftMargin = pad; topMargin = pad + dp(58f)
        })
        // Top right: LIVE or NEXT.
        tallyWord = TextView(this).apply {
            setTextColor(Palette.INK)
            textSize = 26f
            letterSpacing = 0.08f
            setTypeface(typeface, android.graphics.Typeface.BOLD)
            setPadding(dp(16f), dp(4f), dp(16f), dp(4f))
            visibility = View.GONE
        }
        root.addView(tallyWord, FrameLayout.LayoutParams(WRAP_CONTENT, WRAP_CONTENT, Gravity.TOP or Gravity.END).apply {
            rightMargin = pad; topMargin = pad
        })

        // Bottom bar.
        status = chip(this, "Looking for the hub…", 15f)
        earpiece = chip(this, "Earpiece", 15f).apply { visibility = View.GONE }
        // The zoom chip doubles as the one button that opens the camera
        // controls, so the screen stays clean.
        zoomChip = chip(this, "1.0×  ▾", 15f).apply {
            background = pill(this@MainActivity, Palette.SCRIM, 24f)
            minHeight = dp(48f)
            setOnClickListener { tray.toggle() }
            contentDescription = "Lens and camera controls"
        }
        talkButton = chip(this, "Hold to talk", 15f).apply {
            background = pill(this@MainActivity, Palette.SCRIM, 24f)
            minHeight = dp(48f)
            setOnTouchListener { v, e ->
                when (e.actionMasked) {
                    MotionEvent.ACTION_DOWN -> { setTalking(true); true }
                    MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> { setTalking(false); v.performClick(); true }
                    else -> true
                }
            }
            contentDescription = "Hold to talk to the hub"
        }
        muteButton = chip(this, "Mute", 15f).apply {
            background = pill(this@MainActivity, Palette.SCRIM, 24f)
            minHeight = dp(48f)
            setOnClickListener { setMuted(!muted) }
            contentDescription = "Mute comms"
        }
        val settings = chip(this, "⚙", 18f).apply {
            background = pill(this@MainActivity, Palette.SCRIM, 24f)
            minHeight = dp(48f)
            minWidth = dp(48f)
            setOnClickListener { showSettings() }
            contentDescription = "Camera settings"
        }
        val bottom = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            val gap = dp(10f)
            fun add(v: View, weight: Float = 0f) = addView(v, LinearLayout.LayoutParams(if (weight > 0) 0 else WRAP_CONTENT, WRAP_CONTENT, weight).apply { rightMargin = gap })
            add(status)
            add(earpiece)
            add(zoomChip)
            add(View(this@MainActivity), 1f)
            add(talkButton)
            add(muteButton)
            addView(settings)
        }
        root.addView(bottom, FrameLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT, Gravity.BOTTOM).apply {
            leftMargin = pad; rightMargin = pad; bottomMargin = pad
        })

        tray = CameraTray(
            this,
            source = { cameraSource() },
            run = { block -> lifecycleScope.launch { try { block() } catch (_: Exception) {} } },
            switchCamera = { id -> lifecycleScope.launch { try { streamer?.setCameraId(id) } catch (_: Exception) {} } },
        )
        root.addView(tray.scrim, FrameLayout.LayoutParams(MATCH_PARENT, MATCH_PARENT))
        // The tray takes the left side, top to bottom, and scrolls inside.
        root.addView(tray.view, FrameLayout.LayoutParams(dp(400f), MATCH_PARENT, Gravity.START).apply {
            leftMargin = pad; topMargin = dp(12f); bottomMargin = dp(12f)
        })
        // Android back closes the tray first.
        onBackPressedDispatcher.addCallback(this, object : androidx.activity.OnBackPressedCallback(true) {
            override fun handleOnBackPressed() {
                if (sheet != null) {
                    closeSettings()
                } else if (tray.isOpen()) {
                    tray.close()
                } else {
                    isEnabled = false
                    onBackPressedDispatcher.onBackPressed()
                    isEnabled = true
                }
            }
        })

        // Centre card: finding the hub, pairing, problems.
        overlay = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            background = pill(this@MainActivity, Palette.INK, 22f)
            setPadding(dp(28f), dp(22f), dp(28f), dp(22f))
        }
        overlayMark = RingMark(this).apply { visibility = View.GONE }
        overlayTitle = TextView(this).apply {
            setTextColor(Palette.PAPER); textSize = 22f; gravity = Gravity.CENTER
            setTypeface(typeface, android.graphics.Typeface.BOLD)
        }
        overlayCode = TextView(this).apply {
            setTextColor(Palette.PAPER); textSize = 54f; gravity = Gravity.CENTER
            letterSpacing = 0.12f
            setTypeface(typeface, android.graphics.Typeface.BOLD)
            setPadding(0, dp(10f), 0, 0)
            visibility = View.GONE
        }
        overlayBody = TextView(this).apply {
            setTextColor(Palette.PAPER); textSize = 16f; gravity = Gravity.CENTER
            setPadding(0, dp(8f), 0, dp(14f))
        }
        overlayButtons = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        overlay.addView(overlayMark, LinearLayout.LayoutParams(dp(72f), dp(72f)).apply { bottomMargin = dp(12f) })
        overlay.addView(overlayTitle)
        overlay.addView(overlayCode)
        overlay.addView(overlayBody)
        overlay.addView(overlayButtons)
        root.addView(overlay, FrameLayout.LayoutParams(dp(440f), WRAP_CONTENT, Gravity.CENTER))
        setContentView(root)
        flashRoot = root
        root.addView(uprightHint, FrameLayout.LayoutParams(WRAP_CONTENT, WRAP_CONTENT, Gravity.CENTER))
        applyTally()
    }

    private fun hideSystemBars() {
        window.insetsController?.let {
            it.hide(WindowInsets.Type.systemBars())
            it.systemBarsBehavior = WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        }
    }

    /**
     * The centre card. The first button is the main one (white); the rest
     * are quiet. [code] shows a pairing code large under the title.
     */
    private fun showCard(
        title: String,
        body: String,
        vararg buttons: Pair<String, () -> Unit>,
        code: String? = null,
        showMark: Boolean = false,
    ) {
        overlayMark.visibility = if (showMark) View.VISIBLE else View.GONE
        overlayTitle.text = title
        overlayCode.visibility = if (code == null) View.GONE else View.VISIBLE
        overlayCode.text = code ?: ""
        overlayBody.text = body
        overlayButtons.removeAllViews()
        buttons.forEachIndexed { i, (label, action) ->
            val main = i == 0
            overlayButtons.addView(TextView(this).apply {
                text = label
                textSize = 17f
                gravity = Gravity.CENTER
                setTypeface(typeface, android.graphics.Typeface.BOLD)
                setTextColor(if (main) Palette.INK else Palette.PAPER)
                background = if (main) {
                    pill(this@MainActivity, Palette.PAPER, 26f)
                } else {
                    android.graphics.drawable.GradientDrawable().apply {
                        setColor(Color.TRANSPARENT)
                        cornerRadius = dp(26f).toFloat()
                        setStroke(dp(1.5f), Palette.IDLE)
                    }
                }
                minHeight = dp(52f)
                setOnClickListener { action() }
            }, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT).apply { topMargin = dp(8f) })
        }
        overlay.visibility = View.VISIBLE
    }

    private fun hideCard() {
        overlay.visibility = View.GONE
    }

    // ---------- Permissions and camera ----------

    private val needed = arrayOf(Manifest.permission.CAMERA, Manifest.permission.RECORD_AUDIO)

    private fun askPermissions() {
        if (needed.all { checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED }) {
            prefs.welcomed = true
            onPermissions()
        } else if (!prefs.welcomed) {
            // First launch: one screen, then it is a camera.
            showCard(
                "Zynko turns this phone into a camera",
                "It needs the camera and microphone. Picture and sound go only to the Zynko Hub on this Wi-Fi.",
                "Allow camera and microphone" to {
                    prefs.welcomed = true
                    hideCard()
                    requestPermissions(needed, 1)
                },
                showMark = true,
            )
        } else {
            requestPermissions(needed, 1)
        }
    }

    override fun onRequestPermissionsResult(code: Int, perms: Array<out String>, results: IntArray) {
        super.onRequestPermissionsResult(code, perms, results)
        if (needed.all { checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED }) {
            onPermissions()
        } else {
            showCard(
                "Zynko needs the camera and microphone",
                "Allow both to send your picture and sound to the hub.",
                "Allow" to { askPermissions() },
            )
        }
    }

    @SuppressLint("MissingPermission")
    private fun onPermissions() {
        lifecycleScope.launch {
            try {
                streamer = createStreamer().also { fixStreamRotation(it) }
                sendStatusSoon()
            } catch (e: Exception) {
                showCard("The camera didn't start", e.message ?: "Close other camera apps and try again.", "Try again" to { onPermissions() })
                return@launch
            }
            connectToHub()
        }
    }

    /** A streamer whose picture is not yet sent anywhere: camera, mic and preview. */
    @SuppressLint("MissingPermission")
    private suspend fun createStreamer(): SingleStreamer {
        val cam = cameraId()
        // Raw microphone: no noise suppression or echo cancelling, which
        // spoil music and cost the phone time.
        val s = cameraSingleStreamer(
            this@MainActivity,
            cam,
            audioSourceFactory = MicrophoneSourceFactory(MediaRecorder.AudioSource.MIC, emptySet()),
        )
        tray.findLenses(cam)
        preview.setVideoSourceProvider(s)
        preview.setZoomListener(object : io.github.thibaultbee.streampack.core.elements.sources.video.camera.CameraSettings.Zoom.OnZoomChangedListener {
            override fun onZoomChanged(zoomRatio: Float) {
                main.post { zoomChip.text = "%.1f×  ▾".format(zoomRatio) }
            }
        })
        streamedOnce = false
        return s
    }

    /** This streamer has sent a picture before; restarting it in place stalls on some phones. */
    private var streamedOnce = false

    /**
     * The 16:9 size to encode at for a picture of [height] lines: one the
     * camera itself outputs, so its picture is never squeezed. A camera
     * that has no such size (many have no 640x360) gives a size it does
     * have, scaled down by the encoder's bitrate instead.
     */
    private fun cameraSize(width: Int, height: Int): Size {
        val sizes = try {
            cameraManager.getCameraCharacteristics(cameraId())
                .get(android.hardware.camera2.CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
                ?.getOutputSizes(android.graphics.SurfaceTexture::class.java)
                ?.toList()
                .orEmpty()
        } catch (_: Exception) {
            emptyList()
        }
        val wide = sizes.filter { kotlin.math.abs(it.width * 9 - it.height * 16) <= it.height / 50 }
        if (wide.isEmpty()) return Size(width, height)
        if (wide.any { it.width == width && it.height == height }) return Size(width, height)
        return wide.filter { it.height >= height }.minByOrNull { it.height }
            ?: wide.maxBy { it.height }
    }

    private fun cameraId(): String {
        val m = cameraManager
        val list = if (useFront) m.frontCameras else m.backCameras
        return list.firstOrNull() ?: m.cameraIdList.first()
    }

    // ---------- Finding and pairing ----------

    private fun connectToHub() {
        val host = prefs.lastHost
        if (prefs.hubToken != null && host != null) {
            // Paired before: go straight back.
            link.start(host, prefs.lastPort)
        } else {
            showCard(
                "Looking for the hub",
                "Open Zynko Hub on the PC, on the same Wi-Fi as this phone.",
                "Type the hub address" to { askAddress() },
            )
        }
        finder.start()
    }

    private val foundHubs = linkedMapOf<String, Pair<String, Int>>()

    private fun onHubFound(name: String, host: String, port: Int) {
        if (welcome != null) return
        foundHubs[name] = host to port
        if (pairingHost != null) return
        // A paired hub that moved to a new address: follow it, but only
        // when the remembered address stopped answering. The remembered
        // one may be the USB cable, which beats Wi-Fi.
        if (prefs.hubToken != null && prefs.hubName == name) {
            if (lastHostFailed || prefs.lastHost == null) {
                lastHostFailed = false
                link.start(host, port)
            }
            return
        }
        if (prefs.hubToken == null) {
            val buttons = foundHubs.map { (n, hp) -> "Connect to $n" to { pair(hp.first, hp.second) } } +
                ("Type the hub address" to { askAddress() })
            showCard("Choose your hub", "Found on this Wi-Fi.", *buttons.toTypedArray())
        }
    }

    private fun pair(host: String, port: Int) {
        pairingHost = host
        showCard("Connecting…", host)
        link.start(host, port)
    }

    private fun askAddress() {
        val input = EditText(this).apply {
            hint = "192.168.1.20"
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_URI
            setText(prefs.lastHost ?: "")
        }
        AlertDialog.Builder(this)
            .setTitle("Hub address")
            .setMessage("Zynko Hub shows its address on the Add a camera screen.")
            .setView(input)
            .setPositiveButton("Connect") { _, _ ->
                val text = input.text.toString().trim()
                val host = text.substringBefore(':')
                val port = text.substringAfter(':', "").toIntOrNull() ?: 9700
                if (host.isNotEmpty()) pair(host, port)
            }
            .setNegativeButton("Cancel", null)
            .show()
    }

    // ---------- Link callbacks ----------

    override fun onState(state: HubLink.State) {
        when (state) {
            is HubLink.State.Connecting -> {
                status.text = "Connecting to ${prefs.hubName ?: state.host}…"
                setDot(Palette.WARN)
            }
            is HubLink.State.Pairing -> {
                val hub = foundHubs.entries.firstOrNull { it.value.first == pairingHost }?.key ?: "Zynko Hub"
                showCard(
                    "$hub wants this camera",
                    "Check the hub shows the same code, then accept it there.",
                    "Cancel" to { link.stop(); pairingHost = null; connectToHub() },
                    code = state.code.chunked(3).joinToString(" "),
                )
            }
            is HubLink.State.Connected -> {
                lastHostFailed = false
                hideCard()
                pairingHost = null
                finder.stop()
                welcome = state.welcome
                hubHost = state.host
                camLabel.text = "CAM ${state.welcome.camera}"
                val st = state.welcome.stream
                status.text = "${state.welcome.hubName} · ${st.height}p${st.fps}"
                startStreaming()
            }
            is HubLink.State.Rejected -> showCard(
                "The hub didn't accept this phone",
                state.reason,
                "Try again" to { pairingHost = null; prefs.forgetHub(); connectToHub() },
            )
            is HubLink.State.Lost -> {
                lastHostFailed = true
                welcome = null
                stopStreaming()
                status.text = "Lost the hub, trying again…"
                setDot(Palette.WARN)
                live = false; next = false; applyTally()
                // While pairing, the link keeps retrying the same hub, so
                // the code on screen stays put instead of going back to
                // the hub list.
                if (prefs.hubToken == null && pairingHost == null) connectToHub()
                // Paired: keep trying the remembered address, and look for
                // the hub on other networks in case it moved.
                if (prefs.hubToken != null) finder.start()
            }
        }
    }

    override fun onMessage(msg: HubMsg) {
        when (msg) {
            is HubMsg.Tally -> {
                val wasLive = live
                live = msg.live
                next = msg.next && !msg.live
                applyTally()
                if (live && !wasLive) buzz()
            }
            is HubMsg.Mirror -> setMirrored(msg.on)
            is HubMsg.Zoom -> lifecycleScope.launch {
                try { cameraSource()?.settings?.zoom?.setZoomRatio(msg.ratio) } catch (_: Exception) {}
            }
            is HubMsg.Talk -> hubTalking.visibility = if (msg.on && !muted) View.VISIBLE else View.GONE
            is HubMsg.Voice -> talkback.play(msg.samples)
            is HubMsg.KeyFrame -> {} // The encoder sends one every second anyway.
            is HubMsg.Stream -> welcome?.let {
                val old = it.stream
                welcome = it.copy(stream = msg.stream)
                val n = msg.stream
                val sameShape = old.width == n.width && old.height == n.height &&
                    old.fps == n.fps && old.codec == n.codec
                val enc = streamer?.videoEncoder
                if (sameShape && enc != null) {
                    // Only the bitrate changed: the encoder takes it live,
                    // with no restart and no gap in the picture.
                    try { enc.bitrate = n.bitrateKbps * 1000 } catch (_: Exception) {}
                } else {
                    // A new size or frame rate needs a fresh stream; the hub
                    // keeps showing the last picture until the new one comes.
                    startStreaming()
                }
            }
            else -> {}
        }
    }

    private fun cameraSource(): ICameraSource? = streamer?.videoInput?.sourceFlow?.value as? ICameraSource

    // ---------- Streaming ----------

    /** Set when sending over the cable failed, so the next try uses Wi-Fi. */
    private var wiredFailed = false

    /**
     * When the phone is also on a USB cable to the hub (USB tethering), the
     * hub's address on that cable: the picture goes over the cable, which is
     * steadier and quicker than Wi-Fi. Control stays where it connected.
     */
    private fun wiredHost(w: HubMsg.Welcome): String? {
        if (wiredFailed) return null
        val cable = try {
            java.net.NetworkInterface.getNetworkInterfaces().toList()
                .filter { it.isUp && (it.name.startsWith("usb") || it.name.startsWith("rndis") || it.name.startsWith("ncm")) }
                .flatMap { i -> i.interfaceAddresses.filter { it.address is java.net.Inet4Address } }
        } catch (_: Exception) {
            emptyList()
        }
        for (a in cable) {
            val mine = a.address.address
            val bits = a.networkPrefixLength.toInt().coerceIn(8, 30)
            for (h in w.addresses) {
                val theirs = try { java.net.InetAddress.getByName(h).address } catch (_: Exception) { continue }
                if (theirs.size != 4) continue
                val mask = -1 shl (32 - bits)
                val m = mine.fold(0) { acc, b -> (acc shl 8) or (b.toInt() and 0xff) }
                val t = theirs.fold(0) { acc, b -> (acc shl 8) or (b.toInt() and 0xff) }
                if ((m and mask) == (t and mask) && m != t) return h
            }
        }
        return null
    }

    /** Stream changes run one at a time, so a reconnect can't race a stop. */
    private val streamLock = Mutex()
    private var watchJob: Job? = null
    /** True while opening the link and starting the stream. */
    private var opening = false

    private fun startStreaming() {
        val w = welcome ?: return
        val host = wiredHost(w) ?: hubHost ?: return
        if (streamer == null) return
        streamJob?.cancel()
        // The old streamer stops on purpose here; don't treat that as a drop.
        watchJob?.cancel()
        streamJob = lifecycleScope.launch {
            try {
                streamLock.withLock {
                    // Start clean. A streamer that has already sent a
                    // picture is replaced with a new one, because stopping
                    // and starting it again stalls the encoder on some
                    // phones (seen on a vivo).
                    var s = streamer ?: return@withLock
                    // Also replace it when it is still sending: a start that
                    // was cut short by a new one (the hub changing the size
                    // as the phone joins) can leave it streaming, and a
                    // streaming streamer refuses a new setup.
                    if (streamedOnce || s.isStreamingFlow.value) {
                        // Let the encoder drain between each step: releasing
                        // it with frames still in flight aborts the media
                        // service on some phones (seen on a vivo).
                        try { if (s.isStreamingFlow.value) s.stopStream() } catch (_: Exception) {}
                        delay(500)
                        try { s.close() } catch (_: Exception) {}
                        delay(200)
                        try { s.release() } catch (_: Exception) {}
                        delay(300)
                        s = createStreamer()
                        fixStreamRotation(s)
                        streamer = s
                        sendStatusSoon()
                    }
                    val st = w.stream
                    val mime = if (st.codec == "hevc") MediaFormat.MIMETYPE_VIDEO_HEVC else MediaFormat.MIMETYPE_VIDEO_AVC
                    s.setConfig(
                        AudioConfig(startBitrate = 128_000, sampleRate = 48_000),
                        VideoConfig(
                            mimeType = mime,
                            startBitrate = st.bitrateKbps * 1000,
                            resolution = cameraSize(st.width, st.height),
                            fps = st.fps,
                            gopDurationInS = st.keyFrameS.toFloat(),
                            // Live, not recording: no B-frames (they make the
                            // hub wait to reorder) and output each frame as
                            // soon as it's encoded. Left out if the encoder
                            // refuses them on the second try.
                            customize = { fallback ->
                                if (!fallback) {
                                    if (android.os.Build.VERSION.SDK_INT >= 29) setInteger(MediaFormat.KEY_MAX_B_FRAMES, 0)
                                    if (android.os.Build.VERSION.SDK_INT >= 26) setInteger(MediaFormat.KEY_LATENCY, 1)
                                }
                            },
                        ),
                    )
                    // A cable needs little time to resend lost packets; Wi-Fi more.
                    val latency = if (host != hubHost) 40 else 120
                    // Marked before opening, so a start that is cancelled
                    // halfway still gets a fresh streamer next time.
                    streamedOnce = true
                    opening = true
                    s.open(SrtMediaDescriptor(host = host, port = w.srtPort, passPhrase = w.srtPassphrase, latency = latency))
                    s.startStream()
                    opening = false
                }
                setDot(Palette.NEXT)
                val st = w.stream
                status.text = "${w.hubName} · ${st.height}p${st.fps}" + if (host != hubHost) " · cable" else ""
                sendStatusSoon()
                watchStream()
            } catch (e: kotlinx.coroutines.CancellationException) {
                throw e
            } catch (e: Exception) {
                // Only a failure to reach the hub over the cable moves the
                // picture to Wi-Fi; a setup error would fail there too.
                if (host != hubHost && opening) wiredFailed = true
                opening = false
                status.text = "Couldn't send to the hub: ${e.message ?: "unknown error"}"
                setDot(Palette.WARN)
                main.postDelayed({ if (welcome != null) startStreaming() }, 2000)
            }
        }
    }

    /** If the picture stops while the hub is still there, send it again. */
    private fun watchStream() {
        val s = streamer ?: return
        watchJob?.cancel()
        watchJob = lifecycleScope.launch {
            s.isStreamingFlow.first { !it }
            if (welcome != null) {
                status.text = "Picture stopped, sending again…"
                setDot(Palette.WARN)
                main.postDelayed({ if (welcome != null) startStreaming() }, 1000)
            }
        }
    }

    private fun stopStreaming() {
        streamJob?.cancel()
        watchJob?.cancel()
        lifecycleScope.launch {
            streamLock.withLock {
                try {
                    streamer?.stopStream()
                    streamer?.close()
                } catch (_: Exception) {}
            }
        }
    }

    // ---------- Tally, talk, status ----------

    private fun applyTally() {
        val c = when {
            live -> Palette.LIVE
            next -> Palette.NEXT
            else -> null
        }
        border.color = c
        mark.dotColor = c ?: Palette.IDLE
        if (c == null) {
            tallyWord.visibility = View.GONE
        } else {
            tallyWord.text = if (live) "LIVE" else "NEXT"
            tallyWord.background = pill(this, c, 10f)
            tallyWord.visibility = View.VISIBLE
        }
    }

    private fun setDot(color: Int) {
        val d = pill(this, color, 4f)
        d.setSize(dp(8f), dp(8f))
        status.setCompoundDrawablesRelativeWithIntrinsicBounds(d, null, null, null)
        status.compoundDrawablePadding = dp(8f)
    }

    private fun buzz() {
        getSystemService(Vibrator::class.java)?.vibrate(VibrationEffect.createOneShot(120, VibrationEffect.DEFAULT_AMPLITUDE))
    }

    private fun setTalking(on: Boolean) {
        if (muted && on) return
        link.send(Protocol.talk(on))
        talkback.setTalking(on)
        // Keep the operator's voice out of the program sound while talking.
        streamer?.audioInput?.isMuted = on
        talkButton.text = if (on) "Talking" else "Hold to talk"
        talkButton.setTextColor(if (on) Palette.INK else Palette.PAPER)
        talkButton.background = pill(this, if (on) Palette.PAPER else Palette.SCRIM, 24f)
    }

    private fun setMuted(on: Boolean) {
        muted = on
        talkback.setMuted(on)
        if (on) {
            setTalking(false)
            hubTalking.visibility = View.GONE
        }
        muteButton.text = if (on) "Muted" else "Mute"
        muteButton.setTextColor(if (on) Palette.INK else Palette.PAPER)
        muteButton.background = pill(this, if (on) Palette.PAPER else Palette.SCRIM, 24f)
    }

    private val statusTick = object : Runnable {
        override fun run() {
            sendStatus()
            main.postDelayed(this, 2000)
        }
    }

    private fun sendStatusSoon() {
        main.removeCallbacks(statusTick)
        main.post(statusTick)
    }

    private fun sendStatus() {
        updateEarpiece()
        val battery = registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        val level = battery?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
        val scale = battery?.getIntExtra(BatteryManager.EXTRA_SCALE, 100) ?: 100
        val plugged = (battery?.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) ?: 0) != 0
        val tempTenths = battery?.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, Int.MIN_VALUE) ?: Int.MIN_VALUE
        // While a new streamer is starting, its camera has no capture
        // session yet and reading zoom throws, so read it carefully.
        val zoom = try { cameraSource()?.settings?.zoom } catch (_: Exception) { null }
        val range = try { zoom?.availableRatioRange } catch (_: Exception) { null }
        lifecycleScope.launch {
            // Never let a slow camera hold back the status (it carries
            // which way up the phone is).
            val zoomNow = try {
                kotlinx.coroutines.withTimeoutOrNull(300) { zoom?.getZoomRatio() }
            } catch (_: Exception) { null }
            val st = welcome?.stream
            link.send(
                Protocol.status(
                    PhoneStatus(
                        batteryPercent = if (level >= 0) level * 100 / scale else null,
                        charging = plugged,
                        temperatureC = if (tempTenths != Int.MIN_VALUE) tempTenths / 10f else null,
                        zoomMin = range?.lower ?: 1f,
                        zoomMax = range?.upper ?: 1f,
                        zoom = zoomNow ?: 1f,
                        streaming = streamer?.isStreamingFlow?.value == true,
                        width = st?.width ?: 0,
                        height = st?.height ?: 0,
                        fps = st?.fps ?: 0,
                        upsideDown = upsideDown,
                        mirrored = mirrored(),
                    ),
                ),
            )
        }
    }

    private fun updateEarpiece() {
        val am = getSystemService(AudioManager::class.java)
        val kinds = setOf(
            AudioDeviceInfo.TYPE_WIRED_HEADSET, AudioDeviceInfo.TYPE_WIRED_HEADPHONES,
            AudioDeviceInfo.TYPE_BLUETOOTH_SCO, AudioDeviceInfo.TYPE_BLUETOOTH_A2DP,
            AudioDeviceInfo.TYPE_USB_HEADSET, AudioDeviceInfo.TYPE_BLE_HEADSET,
        )
        val has = am.getDevices(AudioManager.GET_DEVICES_OUTPUTS).any { it.type in kinds }
        earpiece.visibility = if (has) View.VISIBLE else View.GONE
    }

    // ---------- Settings ----------

    private var sheet: View? = null

    /** Settings: a sheet from the bottom; the picture keeps running. */
    private fun showSettings() {
        if (sheet != null) return closeSettings()
        val root = window.decorView.findViewById<FrameLayout>(android.R.id.content).getChildAt(0) as FrameLayout
        val panel = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            background = pill(this@MainActivity, Palette.INK, 22f)
            setPadding(dp(22f), dp(12f), dp(22f), dp(18f))
            isClickable = true
        }
        // A grab handle, as on the mock-up.
        panel.addView(View(this).apply { background = pill(this@MainActivity, Palette.IDLE, 3f) },
            LinearLayout.LayoutParams(dp(44f), dp(5f)).apply { gravity = Gravity.CENTER_HORIZONTAL; bottomMargin = dp(12f) })
        val head = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
        head.addView(TextView(this).apply {
            text = "${camLabel.text} · ${prefs.cameraName}"
            setTextColor(Palette.PAPER); textSize = 20f
            setTypeface(typeface, android.graphics.Typeface.BOLD)
        }, LinearLayout.LayoutParams(0, WRAP_CONTENT, 1f))
        head.addView(sheetButton("Rename") { renameCamera() })
        panel.addView(head)

        val st = welcome?.stream
        fun row(name: String, value: String, action: (() -> Unit)? = null) {
            val r = LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                minimumHeight = dp(50f)
                if (action != null) setOnClickListener { action() }
            }
            r.addView(TextView(this).apply { text = name; setTextColor(Palette.PAPER); textSize = 16f },
                LinearLayout.LayoutParams(0, WRAP_CONTENT, 1f))
            r.addView(TextView(this).apply {
                text = value; textSize = 15f
                setTextColor(if (action != null) Palette.PAPER else Palette.IDLE)
                if (action != null) setTypeface(typeface, android.graphics.Typeface.BOLD)
            })
            panel.addView(View(this).apply { setBackgroundColor(Color.argb(40, 255, 255, 255)) },
                LinearLayout.LayoutParams(MATCH_PARENT, 1))
            panel.addView(r)
        }
        row("Lens, focus, exposure, white balance", "Open  ›") { closeSettings(); tray.toggle() }
        row("Picture", if (st != null) "${st.height}p · ${st.fps} fps · set by the hub" else "Set by the hub")
        row("Camera", if (useFront) "Front  ·  switch" else "Back  ·  switch") { closeSettings(); flipCamera() }
        row("Mirror picture", if (mirrored()) "On  ·  writing reads backwards" else "Off") {
            setMirrored(!mirrored())
            closeSettings()
        }
        row("Hub", prefs.hubName?.let { "$it  ·  forget" } ?: "Not paired") {
            closeSettings()
            link.stop()
            stopStreaming()
            welcome = null
            prefs.forgetHub()
            foundHubs.clear()
            connectToHub()
        }
        row("Wired to the hub (USB-C)", "Turn on USB tethering in Android settings")

        val battery = registerReceiver(null, android.content.IntentFilter(android.content.Intent.ACTION_BATTERY_CHANGED))
        val level = battery?.let { it.getIntExtra(android.os.BatteryManager.EXTRA_LEVEL, -1) * 100 / it.getIntExtra(android.os.BatteryManager.EXTRA_SCALE, 100) }
        val temp = battery?.getIntExtra(android.os.BatteryManager.EXTRA_TEMPERATURE, 0)?.div(10)
        panel.addView(TextView(this).apply {
            text = buildString {
                if (level != null && level >= 0) append("Battery $level%")
                if (temp != null && temp > 0) append(if (temp >= 42) " · running hot" else " · temperature normal")
            }
            setTextColor(Palette.IDLE); textSize = 14f
            setPadding(0, dp(12f), 0, 0)
        })

        val scrim = FrameLayout(this).apply {
            setBackgroundColor(Color.argb(90, 0, 0, 0))
            setOnClickListener { closeSettings() }
            addView(panel, FrameLayout.LayoutParams(dp(520f), WRAP_CONTENT, Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL).apply {
                bottomMargin = dp(12f)
            })
        }
        root.addView(scrim, FrameLayout.LayoutParams(MATCH_PARENT, MATCH_PARENT))
        panel.translationY = dp(400f).toFloat()
        panel.animate().translationY(0f).setDuration(180).start()
        sheet = scrim
    }

    private fun closeSettings() {
        val s = sheet ?: return
        sheet = null
        (s.parent as? FrameLayout)?.removeView(s)
    }

    private fun sheetButton(label: String, action: () -> Unit) = TextView(this).apply {
        text = label
        setTextColor(Palette.PAPER); textSize = 15f
        setTypeface(typeface, android.graphics.Typeface.BOLD)
        setPadding(dp(14f), dp(8f), dp(14f), dp(8f))
        background = android.graphics.drawable.GradientDrawable().apply {
            cornerRadius = dp(18f).toFloat(); setStroke(dp(1.5f), Palette.IDLE)
        }
        setOnClickListener { action() }
    }

    private fun renameCamera() {
        val name = EditText(this).apply { setText(prefs.cameraName); hint = "For example Pulpit" }
        AlertDialog.Builder(this)
            .setTitle("Camera name")
            .setMessage("The hub shows this name on the camera's tile.")
            .setView(name)
            .setPositiveButton("Save") { _, _ ->
                prefs.cameraName = name.text.toString().trim().ifEmpty { prefs.cameraName }
                nameChip.text = prefs.cameraName
                closeSettings()
                showSettings()
            }
            .setNegativeButton("Cancel", null)
            .show()
    }

    @SuppressLint("MissingPermission")
    private fun flipCamera() {
        useFront = !useFront
        lifecycleScope.launch { streamer?.setCameraId(cameraId()) }
        applyMirror()
        sendStatusSoon()
    }

    /** The current camera's "Mirror picture" switch. */
    private fun mirrored(): Boolean = if (useFront) prefs.mirrorFront else prefs.mirrorBack

    private fun setMirrored(on: Boolean) {
        if (useFront) prefs.mirrorFront = on else prefs.mirrorBack = on
        applyMirror()
        sendStatusSoon()
    }

    /**
     * The stream always carries the true view, so writing reads correctly
     * unless the operator turns on "Mirror picture", which the hub then
     * applies to its picture and Program. The phone's own screen shows the
     * same as the hub: Android already shows a selfie camera mirrored, so
     * the preview is flipped back only where that differs from the switch.
     */
    private fun applyMirror() {
        preview.scaleX = if (useFront != mirrored()) -1f else 1f
    }

    // ---------- Which way up ----------

    /**
     * The app turns between the two landscape ways round as the phone turns,
     * but a phone can't change its stream's rotation while it's sending. So
     * the stream is always made for one landscape side (ROTATION_90), and
     * when the phone is turned to the other side it tells the hub, which
     * turns the picture with no restart. A half turn sends no configuration
     * change, so this listens to the display itself.
     */
    private val displayListener = object : android.hardware.display.DisplayManager.DisplayListener {
        override fun onDisplayAdded(displayId: Int) {}
        override fun onDisplayRemoved(displayId: Int) {}
        override fun onDisplayChanged(displayId: Int) = followRotation()
    }
    private var upsideDown = false

    @Suppress("DEPRECATION")
    private fun displayRotation(): Int =
        if (android.os.Build.VERSION.SDK_INT >= 30) display?.rotation ?: 0
        else windowManager.defaultDisplay.rotation

    private fun followRotation() {
        val now = displayRotation() == android.view.Surface.ROTATION_270
        if (now == upsideDown) return
        upsideDown = now
        sendStatusSoon()
    }

    /** The stream's own rotation: one landscape side, set before it sends. */
    private suspend fun fixStreamRotation(s: SingleStreamer) {
        try { s.setTargetRotation(android.view.Surface.ROTATION_90) } catch (_: Exception) {}
        upsideDown = displayRotation() == android.view.Surface.ROTATION_270
    }

    /**
     * Held upright, the phone's picture would reach the hub on its side, so
     * the screen asks for the phone to be turned sideways. The hub's picture
     * is always 16:9 landscape.
     */
    private val uprightHint by lazy {
        TextView(this).apply {
            text = "Turn the phone sideways. The hub's picture is landscape."
            setTextColor(Palette.INK); textSize = 15f
            setTypeface(typeface, android.graphics.Typeface.BOLD)
            setPadding(dp(16f), dp(10f), dp(16f), dp(10f))
            background = android.graphics.drawable.GradientDrawable().apply {
                setColor(Palette.PAPER); cornerRadius = dp(10f).toFloat()
            }
            visibility = View.GONE
        }
    }
    private val tilt by lazy {
        object : android.view.OrientationEventListener(this) {
            override fun onOrientationChanged(deg: Int) {
                if (deg == ORIENTATION_UNKNOWN) return
                // Within 30° of upright or upside-down portrait.
                val upright = deg < 30 || deg > 330 || deg in 150..210
                val want = if (upright) View.VISIBLE else View.GONE
                if (uprightHint.visibility != want) uprightHint.visibility = want
            }
        }
    }

    override fun onDestroy() {
        tilt.disable()
        (getSystemService(DISPLAY_SERVICE) as android.hardware.display.DisplayManager)
            .unregisterDisplayListener(displayListener)
        main.removeCallbacks(statusTick)
        finder.stop()
        link.stop()
        talkback.release()
        lifecycleScope.launch { streamer?.release() }
        super.onDestroy()
    }
}
