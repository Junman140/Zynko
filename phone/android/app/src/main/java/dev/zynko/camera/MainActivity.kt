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
import android.widget.Button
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

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        prefs = Prefs(this)
        link = HubLink(prefs, this)
        finder = HubFinder(this) { name, host, port -> onHubFound(name, host, port) }
        buildUi()
        hideSystemBars()
        askPermissions()
    }

    // ---------- Layout ----------

    @SuppressLint("ClickableViewAccessibility")
    private fun buildUi() {
        val root = FrameLayout(this).apply { setBackgroundColor(Palette.INK) }
        preview = PreviewView(this).apply { enableZoomOnPinch = true }
        root.addView(preview, FrameLayout.LayoutParams(MATCH_PARENT, MATCH_PARENT))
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
                if (tray.isOpen()) {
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
        overlayTitle = TextView(this).apply {
            setTextColor(Palette.PAPER); textSize = 22f; gravity = Gravity.CENTER
            setTypeface(typeface, android.graphics.Typeface.BOLD)
        }
        overlayBody = TextView(this).apply {
            setTextColor(Palette.PAPER); textSize = 16f; gravity = Gravity.CENTER
            setPadding(0, dp(8f), 0, dp(14f))
        }
        overlayButtons = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        overlay.addView(overlayTitle)
        overlay.addView(overlayBody)
        overlay.addView(overlayButtons)
        root.addView(overlay, FrameLayout.LayoutParams(dp(440f), WRAP_CONTENT, Gravity.CENTER))
        setContentView(root)
        applyTally()
    }

    private fun hideSystemBars() {
        window.insetsController?.let {
            it.hide(WindowInsets.Type.systemBars())
            it.systemBarsBehavior = WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        }
    }

    private fun showCard(title: String, body: String, vararg buttons: Pair<String, () -> Unit>) {
        overlayTitle.text = title
        overlayBody.text = body
        overlayButtons.removeAllViews()
        for ((label, action) in buttons) {
            overlayButtons.addView(Button(this).apply {
                text = label
                isAllCaps = false
                textSize = 16f
                setOnClickListener { action() }
            }, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT).apply { topMargin = dp(6f) })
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
            onPermissions()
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
                streamer = createStreamer()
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
            is HubLink.State.Pairing -> showCard(
                state.code.chunked(3).joinToString(" "),
                "Check that Zynko Hub shows the same code, then accept this phone there.",
                "Cancel" to { link.stop(); pairingHost = null; connectToHub() },
            )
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
            is HubMsg.Zoom -> lifecycleScope.launch {
                try { cameraSource()?.settings?.zoom?.setZoomRatio(msg.ratio) } catch (_: Exception) {}
            }
            is HubMsg.Talk -> hubTalking.visibility = if (msg.on && !muted) View.VISIBLE else View.GONE
            is HubMsg.Voice -> talkback.play(msg.samples)
            is HubMsg.KeyFrame -> {} // The encoder sends one every second anyway.
            is HubMsg.Stream -> welcome?.let {
                // The hub found a size this phone keeps up with: restart
                // the picture with it.
                welcome = it.copy(stream = msg.stream)
                startStreaming()
            }
            else -> {}
        }
    }

    private fun cameraSource(): ICameraSource? = streamer?.videoInput?.sourceFlow?.value as? ICameraSource

    // ---------- Streaming ----------

    /** Stream changes run one at a time, so a reconnect can't race a stop. */
    private val streamLock = Mutex()
    private var watchJob: Job? = null

    private fun startStreaming() {
        val w = welcome ?: return
        val host = hubHost ?: return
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
                    if (streamedOnce) {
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
                        streamer = s
                    }
                    val st = w.stream
                    val mime = if (st.codec == "hevc") MediaFormat.MIMETYPE_VIDEO_HEVC else MediaFormat.MIMETYPE_VIDEO_AVC
                    s.setConfig(
                        AudioConfig(startBitrate = 128_000, sampleRate = 48_000),
                        VideoConfig(
                            mimeType = mime,
                            startBitrate = st.bitrateKbps * 1000,
                            resolution = Size(st.width, st.height),
                            fps = st.fps,
                            gopDurationInS = st.keyFrameS.toFloat(),
                        ),
                    )
                    s.open(SrtMediaDescriptor(host = host, port = w.srtPort, passPhrase = w.srtPassphrase, latency = 120))
                    s.startStream()
                    streamedOnce = true
                }
                setDot(Palette.NEXT)
                val st = w.stream
                status.text = "${w.hubName} · ${st.height}p${st.fps}"
                sendStatusSoon()
                watchStream()
            } catch (e: kotlinx.coroutines.CancellationException) {
                throw e
            } catch (e: Exception) {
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
            val zoomNow = try { zoom?.getZoomRatio() } catch (_: Exception) { null }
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

    private fun showSettings() {
        val name = EditText(this).apply { setText(prefs.cameraName); hint = "Camera name, e.g. Pulpit" }
        val box = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(20f), dp(8f), dp(20f), 0)
            addView(TextView(this@MainActivity).apply { text = "Camera name" })
            addView(name)
        }
        AlertDialog.Builder(this)
            .setTitle("Camera settings")
            .setView(box)
            .setPositiveButton("Save") { _, _ ->
                prefs.cameraName = name.text.toString().trim().ifEmpty { prefs.cameraName }
                nameChip.text = prefs.cameraName
            }
            .setNeutralButton(if (useFront) "Use back camera" else "Use front camera") { _, _ -> flipCamera() }
            .setNegativeButton("Forget this hub") { _, _ ->
                link.stop()
                stopStreaming()
                welcome = null
                prefs.forgetHub()
                foundHubs.clear()
                connectToHub()
            }
            .show()
    }

    @SuppressLint("MissingPermission")
    private fun flipCamera() {
        useFront = !useFront
        lifecycleScope.launch { streamer?.setCameraId(cameraId()) }
    }

    override fun onDestroy() {
        main.removeCallbacks(statusTick)
        finder.stop()
        link.stop()
        talkback.release()
        lifecycleScope.launch { streamer?.release() }
        super.onDestroy()
    }
}
