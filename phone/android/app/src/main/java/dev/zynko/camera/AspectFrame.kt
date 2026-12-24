package dev.zynko.camera

import android.content.Context
import android.view.View
import android.widget.FrameLayout

/** A frame that keeps one shape (width / height), as large as fits, centred. */
class AspectFrame(context: Context, private val ratio: Float) : FrameLayout(context) {
    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val w = View.MeasureSpec.getSize(widthMeasureSpec)
        val h = View.MeasureSpec.getSize(heightMeasureSpec)
        var fw = w
        var fh = (w / ratio).toInt()
        if (fh > h) {
            fh = h
            fw = (h * ratio).toInt()
        }
        super.onMeasure(
            View.MeasureSpec.makeMeasureSpec(fw, View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(fh, View.MeasureSpec.EXACTLY),
        )
    }
}
