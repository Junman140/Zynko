package dev.zynko.camera_app

/** Owns the external display surface across preview renderer recreation. */
internal class UsbOutputRendererSession<TSurface, TRenderer>(
    private val isSurfaceValid: (TSurface) -> Boolean,
    private val attach: (TRenderer, TSurface, Int, Int) -> Unit,
    private val detach: (TRenderer, TSurface) -> Unit,
    private val onStatusChanged: () -> Unit,
    private val onFailure: (String) -> Unit,
    private val onDetachFailure: (Exception) -> Unit,
    private val onAttachFailure: (Exception) -> Unit,
) {
    private var surface: TSurface? = null
    private var width = 0
    private var height = 0
    @Volatile
    var failureReason: String? = null
        private set
    @Volatile
    var isAttached: Boolean = false
        private set

    fun onSurfaceChanged(nextSurface: TSurface?, nextWidth: Int, nextHeight: Int, renderer: TRenderer?) {
        val previous = surface
        if (previous != null && previous !== nextSurface) {
            renderer?.let { current ->
                try {
                    detach(current, previous)
                } catch (error: Exception) {
                    onDetachFailure(error)
                }
            }
            isAttached = false
            onStatusChanged()
        }
        surface = nextSurface
        width = nextWidth
        height = nextHeight
        failureReason = null
        if (nextSurface == null || !isSurfaceValid(nextSurface)) {
            isAttached = false
            onStatusChanged()
            return
        }
        if (renderer == null) {
            isAttached = false
            onStatusChanged()
        } else {
            attachTo(renderer)
        }
    }

    fun attachTo(renderer: TRenderer) {
        val current = surface ?: return
        if (!isSurfaceValid(current)) return
        try {
            attach(renderer, current, width, height)
            isAttached = true
            failureReason = null
            onStatusChanged()
        } catch (error: Exception) {
            isAttached = false
            val message = "USB-C video output could not start. Check the display connection and try again."
            failureReason = message
            onStatusChanged()
            onAttachFailure(error)
            onFailure(message)
        }
    }

    /** Keep the display surface for a future preview renderer, but clear its old attachment state. */
    fun onRendererClosed() {
        isAttached = false
        failureReason = null
        onStatusChanged()
    }
}
