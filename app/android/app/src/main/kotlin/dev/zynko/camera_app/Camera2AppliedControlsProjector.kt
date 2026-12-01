package dev.zynko.camera_app

/** Adds the active preview configuration to values read from a capture result. */
internal object Camera2AppliedControlsProjector {
    fun project(
        applied: Map<String, Any>,
        requested: Map<String, Any?>,
        previewWidth: Int?,
        previewHeight: Int?,
        fps: Int?,
        cameraId: String?,
    ): Map<String, Any> {
        val projected = applied.toMutableMap()
        if (previewWidth != null && previewHeight != null) {
            projected["format_w"] = previewWidth
            projected["format_h"] = previewHeight
        }
        fps?.let { projected["fps"] = it }
        cameraId?.let { projected["lens_id"] = "camera-$it" }
        (requested["wb_kelvin"] as? Number)?.let {
            projected["wb_kelvin"] = it.toDouble()
        }
        return projected
    }
}
