package dev.zynko.camera_app

/** Selects a requested camera, otherwise prefers a rear-facing camera and then the first device. */
internal object Camera2CameraSelectionPolicy {
    fun select(
        cameraIds: List<String>,
        requestedCameraId: String?,
        isBackFacing: (String) -> Boolean,
    ): String? = requestedCameraId?.takeIf(cameraIds::contains)
        ?: cameraIds.firstOrNull(isBackFacing)
        ?: cameraIds.firstOrNull()
}
