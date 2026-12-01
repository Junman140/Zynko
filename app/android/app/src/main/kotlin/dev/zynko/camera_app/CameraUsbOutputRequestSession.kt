package dev.zynko.camera_app

import java.util.concurrent.atomic.AtomicBoolean

/** Sequences USB output requests without owning Camera2 or display resources. */
internal class CameraUsbOutputRequestSession(
    initiallyRequested: Boolean,
    private val onRequestedChanged: (Boolean) -> Unit,
    private val syncPresentation: () -> Unit,
    private val dismissPresentation: () -> Unit,
    private val isCameraRunning: () -> Boolean,
    private val hasRenderer: () -> Boolean,
    private val attachRenderer: () -> Unit,
    private val configurePreview: (
        onReady: () -> Unit,
        onFailure: (Exception?, String?) -> Boolean,
    ) -> Unit,
    private val currentStatus: () -> Map<String, Any?>,
    private val postResult: (() -> Unit) -> Unit,
    private val reportFailure: (Boolean, CameraOperationResult, Exception?, String?) -> Unit,
    private val publishStatus: () -> Unit,
) {
    private val state = CameraUsbOutputRequestState(initiallyRequested)

    val requested get() = state.requested

    fun setRequested(enabled: Boolean, result: CameraOperationResult) {
        val request = synchronized(state) {
            state.begin(enabled).also { onRequestedChanged(enabled) }
        }
        fun postCompletion() {
            postResult {
                if (state.isCurrent(request)) {
                    result.success(currentStatus())
                } else {
                    result.error(
                        "output_superseded",
                        "A newer output request replaced this one.",
                        currentStatus(),
                    )
                }
            }
        }
        val finished = AtomicBoolean(false)
        fun rollback(error: Exception?, detail: String?): Boolean {
            val rolledBack = synchronized(state) {
                state.rollback(request).also { restored ->
                    if (restored) onRequestedChanged(requested)
                }
            }
            if (rolledBack) {
                if (requested) syncPresentation() else dismissPresentation()
                publishStatus()
                reportFailure(enabled, result, error, detail)
            } else {
                postCompletion()
            }
            return rolledBack
        }

        fun fail(error: Exception?, detail: String?): Boolean {
            if (!finished.compareAndSet(false, true)) return false
            return rollback(error, detail)
        }

        fun complete() {
            if (!finished.compareAndSet(false, true)) return
            if (!state.isCurrent(request)) {
                postCompletion()
                return
            }
            try {
                attachRenderer()
                postCompletion()
            } catch (error: Exception) {
                rollback(error, null)
            }
        }

        if (!enabled) {
            try {
                dismissPresentation()
                postCompletion()
            } catch (error: Exception) {
                fail(error, null)
            }
            return
        }
        try {
            syncPresentation()
        } catch (error: Exception) {
            fail(error, null)
            return
        }
        if (!isCameraRunning()) {
            postCompletion()
            return
        }

        if (hasRenderer()) {
            complete()
            return
        }
        try {
            configurePreview(::complete, ::fail)
        } catch (error: Exception) {
            fail(error, null)
        }
    }
}
