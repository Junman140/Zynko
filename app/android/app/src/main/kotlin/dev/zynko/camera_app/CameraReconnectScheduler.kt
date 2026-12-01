package dev.zynko.camera_app

/** Owns the bounded exponential retry delay and pending retry callback for Camera2 recovery. */
internal class CameraReconnectScheduler(
    private val postDelayed: (Runnable, Long) -> Unit,
    private val removeCallbacks: (Runnable) -> Unit,
) {
    private var attempts = 0
    private var pendingRetry: Runnable? = null

    fun reset() {
        cancel()
        attempts = 0
    }

    fun cancel() {
        pendingRetry?.let(removeCallbacks)
        pendingRetry = null
    }

    fun schedule(retry: () -> Unit): Long {
        attempts++
        val delayMs = (250L shl (attempts - 1).coerceAtMost(4)).coerceAtMost(4000L)
        cancel()
        lateinit var callback: Runnable
        callback = Runnable {
            if (pendingRetry === callback) pendingRetry = null
            retry()
        }
        pendingRetry = callback
        postDelayed(callback, delayMs)
        return delayMs
    }
}
