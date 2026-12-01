package dev.zynko.camera_app

import android.app.Presentation
import android.content.Context
import android.graphics.Color
import android.graphics.PixelFormat
import android.os.Bundle
import android.view.Surface
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.ViewGroup

/** Full-screen external-display target for the camera's clean program output. */
internal class UsbCleanOutputPresentation(
    context: Context,
    display: android.view.Display,
    private val onSurfaceChanged: (Surface?, Int, Int) -> Unit,
) : Presentation(context, display), SurfaceHolder.Callback {
    private lateinit var outputView: SurfaceView

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window?.setFlags(
            android.view.WindowManager.LayoutParams.FLAG_FULLSCREEN,
            android.view.WindowManager.LayoutParams.FLAG_FULLSCREEN,
        )
        window?.setBackgroundDrawableResource(android.R.color.black)
        outputView = SurfaceView(context).apply {
            setBackgroundColor(Color.BLACK)
            holder.setFormat(PixelFormat.OPAQUE)
            holder.addCallback(this@UsbCleanOutputPresentation)
        }
        setContentView(
            outputView,
            ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            ),
        )
    }

    override fun onStart() {
        super.onStart()
        window?.decorView?.apply {
            systemUiVisibility = (
                android.view.View.SYSTEM_UI_FLAG_FULLSCREEN or
                    android.view.View.SYSTEM_UI_FLAG_HIDE_NAVIGATION or
                    android.view.View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY or
                    android.view.View.SYSTEM_UI_FLAG_LAYOUT_STABLE or
                    android.view.View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION or
                    android.view.View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN
            )
            setBackgroundColor(Color.BLACK)
        }
    }

    override fun surfaceCreated(holder: SurfaceHolder) = publishSurface(holder)

    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) =
        publishSurface(holder)

    override fun surfaceDestroyed(holder: SurfaceHolder) {
        onSurfaceChanged(null, 0, 0)
    }

    private fun publishSurface(holder: SurfaceHolder) {
        val frame = holder.surfaceFrame
        onSurfaceChanged(holder.surface, frame.width(), frame.height())
    }
}
