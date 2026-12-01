package dev.zynko.camera_app

import android.content.Context
import android.hardware.display.DisplayManager
import android.os.Handler
import android.os.Looper
import android.view.Display
import android.view.Surface

/** Owns display discovery and the lifetime of the clean-output presentation. */
internal class UsbPresentationSession(
    private val context: Context,
    private val mainHandler: Handler,
    private val isOutputRequested: () -> Boolean,
    private val onOutputStatusChanged: () -> Unit,
    private val onDefaultDisplayChanged: () -> Unit,
    private val onSurfaceChanged: (Surface?, Int, Int) -> Unit,
    private val onFailure: (String) -> Unit,
) : DisplayManager.DisplayListener {
    private val displayManager =
        context.getSystemService(Context.DISPLAY_SERVICE) as DisplayManager
    private var presentation: UsbCleanOutputPresentation? = null
    private var presentationDisplayId: Int? = null
    private var observing = false
    @Volatile
    var failureReason: String? = null
        private set

    fun startObserving() {
        if (observing) return
        displayManager.registerDisplayListener(this, mainHandler)
        observing = true
    }

    fun stopObserving() {
        if (!observing) return
        displayManager.unregisterDisplayListener(this)
        observing = false
    }

    override fun onDisplayAdded(displayId: Int) {
        if (!isOutputRequested()) return
        sync(requested = true)
        onOutputStatusChanged()
    }

    override fun onDisplayRemoved(displayId: Int) {
        if (!isShowing(displayId) && !isOutputRequested()) return
        sync(requested = isOutputRequested())
        onOutputStatusChanged()
    }

    override fun onDisplayChanged(displayId: Int) {
        if (displayId == Display.DEFAULT_DISPLAY) onDefaultDisplayChanged()
    }

    fun isShowing(displayId: Int): Boolean = presentationDisplayId == displayId

    fun hasExternalDisplay(): Boolean = displayManager
        .getDisplays(DisplayManager.DISPLAY_CATEGORY_PRESENTATION)
        .any { it.displayId != Display.DEFAULT_DISPLAY }

    fun sync(requested: Boolean) {
        if (Looper.myLooper() != Looper.getMainLooper()) {
            // A newer output command may arrive before this runs on the UI thread.
            mainHandler.post { sync(isOutputRequested()) }
            return
        }
        val externalDisplay = if (requested) {
            displayManager.getDisplays(DisplayManager.DISPLAY_CATEGORY_PRESENTATION)
                .firstOrNull { it.displayId != Display.DEFAULT_DISPLAY }
        } else {
            null
        }
        if (externalDisplay?.displayId == presentationDisplayId && presentation != null) {
            return
        }

        dismiss()
        if (externalDisplay == null) return
        presentationDisplayId = externalDisplay.displayId
        val nextPresentation = UsbCleanOutputPresentation(
            context = context,
            display = externalDisplay,
            onSurfaceChanged = onSurfaceChanged,
        )
        presentation = nextPresentation
        try {
            nextPresentation.show()
        } catch (error: Exception) {
            presentation = null
            presentationDisplayId = null
            android.util.Log.w("ZynkoCamera", "usb_presentation_open_failed", error)
            val message = "USB-C display presentation is unavailable. Check the display connection."
            failureReason = message
            onFailure(message)
            onOutputStatusChanged()
        }
    }

    fun dismiss() {
        if (Looper.myLooper() != Looper.getMainLooper()) {
            // Do not dismiss a presentation reopened by a newer request.
            mainHandler.post { if (!isOutputRequested()) dismiss() }
            return
        }
        presentation?.dismiss()
        presentation = null
        presentationDisplayId = null
        failureReason = null
        onSurfaceChanged(null, 0, 0)
    }
}
