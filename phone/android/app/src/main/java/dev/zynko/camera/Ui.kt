package dev.zynko.camera

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.drawable.GradientDrawable
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.widget.TextView

/** The Live Dot palette. */
object Palette {
    val INK = Color.parseColor("#0E0E10")
    val PAPER = Color.parseColor("#FAFAF7")
    val LIVE = Color.parseColor("#FF3B4A")
    val NEXT = Color.parseColor("#2BD576")
    val IDLE = Color.parseColor("#6E6E78")
    val WARN = Color.parseColor("#F5A524")
    val SCRIM = Color.argb(178, 8, 10, 14)
}

fun Context.dp(v: Float): Int =
    TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v, resources.displayMetrics).toInt()

fun pill(ctx: Context, fill: Int, radiusDp: Float = 9f) = GradientDrawable().apply {
    setColor(fill)
    cornerRadius = ctx.dp(radiusDp).toFloat()
}

/** A rounded label on a dark scrim, as in the mock-ups. */
fun chip(ctx: Context, text: String = "", sizeSp: Float = 15f, bold: Boolean = true) =
    TextView(ctx).apply {
        this.text = text
        setTextColor(Palette.PAPER)
        setTextSize(TypedValue.COMPLEX_UNIT_SP, sizeSp)
        if (bold) setTypeface(typeface, android.graphics.Typeface.BOLD)
        val h = ctx.dp(12f)
        val v = ctx.dp(8f)
        setPadding(h, v, h, v)
        gravity = Gravity.CENTER
        background = pill(ctx, Palette.SCRIM)
    }

/** The full-screen tally border: red on Program, green on Preview. */
class TallyBorder(ctx: Context) : View(ctx) {
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
    var color: Int? = null
        set(v) { field = v; invalidate() }

    override fun onDraw(canvas: Canvas) {
        val c = color ?: return
        val w = context.dp(14f).toFloat()
        paint.color = c
        paint.strokeWidth = w
        canvas.drawRect(RectF(w / 2, w / 2, width - w / 2, height - w / 2), paint)
    }
}

/** The Live Dot mark: a ring with a dot that takes the tally colour. */
class RingMark(ctx: Context) : View(ctx) {
    private val ring = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        color = Palette.PAPER
    }
    private val dot = Paint(Paint.ANTI_ALIAS_FLAG)
    var dotColor: Int = Palette.IDLE
        set(v) { field = v; invalidate() }

    override fun onDraw(canvas: Canvas) {
        val s = minOf(width, height) / 100f
        ring.strokeWidth = 13f * s
        canvas.drawCircle(50f * s, 50f * s, 31.5f * s, ring)
        dot.color = dotColor
        canvas.drawCircle(59.5f * s, 40.5f * s, 8.5f * s, dot)
    }
}
