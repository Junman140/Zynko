package dev.zynko.camera_app

/** Builds the operator-facing status for Android's secondary-display camera output. */
internal object CameraUsbOutputStatusProjector {
    fun project(
        displayConnected: Boolean,
        requested: Boolean,
        cameraRunning: Boolean,
        outputAttached: Boolean,
        previewWidth: Int?,
        previewHeight: Int?,
        failureReason: String? = null,
    ): Map<String, Any?> {
        val running = requested && displayConnected && cameraRunning && outputAttached
        val reason = when {
            !displayConnected -> "No compatible external display connected"
            !requested -> "External display detected; clean output is off"
            !cameraRunning -> "Start camera preview to enable clean output"
            !outputAttached && failureReason != null -> failureReason
            !outputAttached -> "Preparing clean output on the external display"
            else -> ""
        }
        val mode = if (previewWidth != null && previewWidth > 0 &&
            previewHeight != null && previewHeight > 0
        ) "${previewWidth}x${previewHeight}" else null
        return mapOf(
            "available" to true,
            "supported" to true,
            "connected" to displayConnected,
            "running" to running,
            "mode" to mode,
            "reason" to reason,
        )
    }
}
