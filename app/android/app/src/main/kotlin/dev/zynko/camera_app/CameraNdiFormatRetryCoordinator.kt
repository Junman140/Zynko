package dev.zynko.camera_app

import java.util.concurrent.atomic.AtomicBoolean

/** Advances through candidate camera formats until one succeeds or all fail. */
internal class CameraNdiFormatRetryCoordinator<T>(
    private val candidates: List<T>,
    private val attempt: (T, () -> Unit, (String) -> Unit) -> Unit,
    private val onSucceeded: (T) -> Unit,
    private val onExhausted: (String?) -> Unit,
) {
    private val started = AtomicBoolean(false)
    private val finished = AtomicBoolean(false)

    fun start() {
        if (started.compareAndSet(false, true)) {
            tryCandidate(index = 0, lastError = null)
        }
    }

    private fun tryCandidate(index: Int, lastError: String?) {
        if (finished.get()) return
        if (index >= candidates.size) {
            if (finished.compareAndSet(false, true)) onExhausted(lastError)
            return
        }
        val candidate = candidates[index]
        val settled = AtomicBoolean(false)
        attempt(
            candidate,
            {
                if (settled.compareAndSet(false, true) && finished.compareAndSet(false, true)) {
                    onSucceeded(candidate)
                }
            },
            { error ->
                if (settled.compareAndSet(false, true)) tryCandidate(index + 1, error)
            },
        )
    }
}
