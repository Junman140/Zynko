package dev.zynko.camera

import android.content.Context
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CaptureRequest
import android.view.Gravity
import android.view.View
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.widget.HorizontalScrollView
import android.widget.LinearLayout
import android.widget.SeekBar
import android.widget.TextView
import io.github.thibaultbee.streampack.core.elements.sources.video.camera.ICameraSource

/**
 * The camera controls, kept off the main screen: one button opens this
 * tray with lens, focus, exposure and white balance. Everything starts on
 * Auto, so an operator who never opens it gets a good picture.
 */
class CameraTray(
    private val ctx: Context,
    private val source: () -> ICameraSource?,
    private val run: (suspend () -> Unit) -> Unit,
    private val switchCamera: (String) -> Unit,
) {
    /** What the tray shows; it scrolls when the screen is short. */
    private val content: LinearLayout = LinearLayout(ctx).apply {
        orientation = LinearLayout.VERTICAL
    }

    /** Fills the screen behind the tray: a tap outside it closes the tray. */
    val scrim: View = View(ctx).apply {
        visibility = View.GONE
        setOnClickListener { close() }
    }

    val view: LinearLayout = LinearLayout(ctx).apply {
        orientation = LinearLayout.VERTICAL
        background = pill(ctx, Palette.INK, 18f)
        setPadding(ctx.dp(18f), ctx.dp(10f), ctx.dp(18f), ctx.dp(14f))
        visibility = View.GONE
        isClickable = true
        val header = LinearLayout(ctx).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            addView(TextView(ctx).apply {
                text = "Camera"
                setTextColor(Palette.PAPER)
                textSize = 17f
                setTypeface(typeface, android.graphics.Typeface.BOLD)
            }, LinearLayout.LayoutParams(0, WRAP_CONTENT, 1f))
            addView(TextView(ctx).apply {
                text = "Done"
                setTextColor(Palette.INK)
                textSize = 15f
                setTypeface(typeface, android.graphics.Typeface.BOLD)
                gravity = Gravity.CENTER
                minHeight = ctx.dp(40f)
                setPadding(ctx.dp(18f), ctx.dp(8f), ctx.dp(18f), ctx.dp(8f))
                background = pill(ctx, Palette.PAPER, 20f)
                setOnClickListener { close() }
                contentDescription = "Close camera controls"
            })
        }
        addView(header)
        addView(android.widget.ScrollView(ctx).apply {
            isVerticalScrollBarEnabled = false
            addView(content)
        }, LinearLayout.LayoutParams(MATCH_PARENT, 0, 1f))
    }

    /** A wider back camera, if the phone lets apps use one. */
    private var wideCameraId: String? = null
    private var mainCameraId: String? = null
    private var onWide = false

    fun isOpen() = view.visibility == View.VISIBLE

    fun toggle() {
        if (isOpen()) close() else open()
    }

    fun close() {
        view.visibility = View.GONE
        scrim.visibility = View.GONE
    }

    fun open() {
        build()
        scrim.visibility = View.VISIBLE
        view.visibility = View.VISIBLE
    }

    /** Finds lenses once the camera is running. */
    fun findLenses(currentId: String) {
        val m = ctx.getSystemService(CameraManager::class.java)
        if (mainCameraId == null) mainCameraId = currentId
        val main = mainCameraId ?: return
        fun focal(id: String) = m.getCameraCharacteristics(id)
            .get(CameraCharacteristics.LENS_INFO_AVAILABLE_FOCAL_LENGTHS)?.minOrNull()
        val mainFocal = focal(main) ?: return
        wideCameraId = m.cameraIdList.filter { id ->
            id != main &&
                m.getCameraCharacteristics(id).get(CameraCharacteristics.LENS_FACING) ==
                CameraCharacteristics.LENS_FACING_BACK
        }.mapNotNull { id -> focal(id)?.let { id to it } }
            .filter { it.second < mainFocal * 0.8f }
            .minByOrNull { it.second }?.first
    }

    private fun title(text: String) = TextView(ctx).apply {
        this.text = text
        setTextColor(Palette.IDLE)
        textSize = 13f
        letterSpacing = 0.06f
        setPadding(0, ctx.dp(10f), 0, ctx.dp(6f))
    }

    private fun choice(label: String, selected: Boolean, onTap: () -> Unit) = TextView(ctx).apply {
        text = label
        textSize = 15f
        setTypeface(typeface, android.graphics.Typeface.BOLD)
        gravity = Gravity.CENTER
        minWidth = ctx.dp(56f)
        minHeight = ctx.dp(40f)
        setPadding(ctx.dp(14f), ctx.dp(8f), ctx.dp(14f), ctx.dp(8f))
        setTextColor(if (selected) Palette.INK else Palette.PAPER)
        background = pill(ctx, if (selected) Palette.PAPER else Palette.SCRIM, 20f)
        setOnClickListener { onTap() }
    }

    private fun row(vararg views: View): View {
        val r = LinearLayout(ctx).apply { orientation = LinearLayout.HORIZONTAL }
        for (v in views) {
            r.addView(v, LinearLayout.LayoutParams(WRAP_CONTENT, WRAP_CONTENT).apply { rightMargin = ctx.dp(8f) })
        }
        return HorizontalScrollView(ctx).apply {
            isHorizontalScrollBarEnabled = false
            addView(r)
        }
    }

    private fun slider(max: Int, value: Int, onChange: (Int) -> Unit) = SeekBar(ctx).apply {
        this.max = max
        progress = value
        setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
            override fun onProgressChanged(s: SeekBar, p: Int, fromUser: Boolean) {
                if (fromUser) onChange(p)
            }
            override fun onStartTrackingTouch(s: SeekBar) {}
            override fun onStopTrackingTouch(s: SeekBar) {}
        })
    }

    private fun build() {
        try {
            buildControls()
        } catch (_: Exception) {
            // The camera is between sessions (for example a size change).
            content.removeAllViews()
            content.addView(title("The camera is starting…"))
        }
    }

    private fun buildControls() {
        content.removeAllViews()
        val src = source()
        val settings = src?.settings
        if (settings == null) {
            content.addView(title("The camera is starting…"))
            return
        }

        // Lens: a wider lens only shows when the phone offers one to apps.
        content.addView(title("LENS"))
        val zoom = settings.zoom
        val range = zoom.availableRatioRange
        val lenses = mutableListOf<View>()
        if (range.lower < 0.95f) {
            lenses += choice("%.1f×".format(range.lower), false) { run { zoom.setZoomRatio(range.lower) } }
        } else if (wideCameraId != null) {
            lenses += choice("0.5×", onWide) {
                onWide = true
                switchCamera(wideCameraId!!)
                close()
            }
        }
        lenses += choice("1×", !onWide) {
            if (onWide) {
                onWide = false
                mainCameraId?.let(switchCamera)
                close()
            } else {
                run { zoom.setZoomRatio(1f) }
            }
        }
        if (range.upper >= 2f) lenses += choice("2×", false) { run { zoom.setZoomRatio(2f) } }
        if (range.upper >= 4f) lenses += choice("4×", false) { run { zoom.setZoomRatio(4f) } }
        content.addView(row(*lenses.toTypedArray()))

        // Focus: Auto keeps refocusing as people move; Manual holds a distance.
        val focus = settings.focus
        val autoFocus = CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_VIDEO
        val canManual = CaptureRequest.CONTROL_AF_MODE_OFF in focus.availableAutoModes &&
            focus.availableLensDistanceRange.upper > 0f
        val focusIsAuto = focus.autoMode != CaptureRequest.CONTROL_AF_MODE_OFF
        content.addView(title("FOCUS"))
        val focusChoices = mutableListOf(
            choice("Auto", focusIsAuto) {
                run { focus.setAutoMode(if (autoFocus in focus.availableAutoModes) autoFocus else focus.availableAutoModes.first()) }
                build()
            },
        )
        if (canManual) {
            focusChoices += choice("Manual", !focusIsAuto) {
                run { focus.setAutoMode(CaptureRequest.CONTROL_AF_MODE_OFF) }
                build()
            }
        }
        content.addView(row(*focusChoices.toTypedArray()))
        if (canManual && !focusIsAuto) {
            val d = focus.availableLensDistanceRange
            content.addView(TextView(ctx).apply {
                text = "Far  ←→  Near"
                setTextColor(Palette.IDLE)
                textSize = 12f
            })
            content.addView(
                slider(100, ((focus.lensDistance - d.lower) / (d.upper - d.lower) * 100).toInt()) { p ->
                    run { focus.setLensDistance(d.lower + (d.upper - d.lower) * p / 100f) }
                },
                LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT),
            )
        }

        // Exposure: brighter or darker than the camera's own choice.
        val exposure = settings.exposure
        val ev = exposure.availableCompensationRange
        if (ev.upper > ev.lower) {
            val step = exposure.availableCompensationStep.toFloat()
            val label = TextView(ctx)
            fun showEv(c: Int) {
                label.text = "EXPOSURE  %+.1f".format(c * step)
            }
            label.setTextColor(Palette.IDLE)
            label.textSize = 13f
            label.setPadding(0, ctx.dp(10f), 0, ctx.dp(2f))
            showEv(exposure.compensation)
            content.addView(label)
            content.addView(
                slider(ev.upper - ev.lower, exposure.compensation - ev.lower) { p ->
                    val c = ev.lower + p
                    showEv(c)
                    run { exposure.setCompensation(c) }
                },
                LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT),
            )
            if (exposure.isLockAvailable) {
                content.addView(row(
                    choice("Reset", false) { run { exposure.setCompensation(0) }; build() },
                    choice(if (exposure.isLocked) "Locked" else "Lock", exposure.isLocked) {
                        run { exposure.setIsLocked(!exposure.isLocked) }
                        view.postDelayed({ build() }, 150)
                    },
                ))
            }
        }

        // White balance.
        val wb = settings.whiteBalance
        val modes = listOf(
            "Auto" to CaptureRequest.CONTROL_AWB_MODE_AUTO,
            "Daylight" to CaptureRequest.CONTROL_AWB_MODE_DAYLIGHT,
            "Cloudy" to CaptureRequest.CONTROL_AWB_MODE_CLOUDY_DAYLIGHT,
            "Indoor" to CaptureRequest.CONTROL_AWB_MODE_INCANDESCENT,
            "Fluorescent" to CaptureRequest.CONTROL_AWB_MODE_FLUORESCENT,
        ).filter { it.second in wb.availableAutoModes }
        if (modes.size > 1) {
            content.addView(title("WHITE BALANCE"))
            val current = wb.autoMode
            content.addView(row(*modes.map { (name, mode) ->
                choice(name, current == mode) {
                    run { wb.setAutoMode(mode) }
                    view.postDelayed({ build() }, 150)
                }
            }.toTypedArray()))
        }
    }
}
