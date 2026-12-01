package dev.zynko.camera_app

/** A validated Camera2 configuration selected before a preview session is rebuilt. */
internal data class Camera2PreviewConfiguration(
    val cameraId: String,
    val size: CameraPreviewSize,
    val fps: Int?,
    val changesCamera: Boolean,
)

/** Resolves and validates camera, format, and FPS changes without owning Camera2 resources. */
internal object Camera2PreviewReconfigurationPolicy {
    fun resolve(
        values: Map<String, Any?>,
        activeCameraId: String?,
        activeSize: CameraPreviewSize?,
        activeFps: Int?,
        supportedSizes: Iterable<CameraPreviewSize>,
        supportedFpsRanges: Iterable<CameraPreviewFpsRange>,
    ): Camera2PreviewConfiguration {
        val cameraId = (values["lens_id"] as? String)?.removePrefix("camera-")
            ?: activeCameraId
            ?: throw IllegalStateException("Active camera identity is unavailable")
        val size = requestedSize(values) ?: activeSize
            ?: throw IllegalStateException("Active preview format is unavailable")
        val fps = (values["fps"] as? Number)?.toInt() ?: activeFps
        if (supportedSizes.none { it.width == size.width && it.height == size.height }) {
            throw IllegalArgumentException("Requested preview format is not supported by the selected lens")
        }
        if (fps != null && !Camera2PreviewFormatPolicy.supportsExactFps(supportedFpsRanges, fps)) {
            throw IllegalArgumentException("Requested ${fps}fps is unavailable for the selected camera")
        }
        return Camera2PreviewConfiguration(
            cameraId = cameraId,
            size = size,
            fps = fps,
            changesCamera = cameraId != activeCameraId,
        )
    }

    fun requestedSize(values: Map<String, Any?>): CameraPreviewSize? {
        val width = (values["format_w"] as? Number)?.toInt()
        val height = (values["format_h"] as? Number)?.toInt()
        if (width == null && height == null) return null
        if (width == null || height == null) {
            throw IllegalArgumentException("Both format width and height are required")
        }
        return CameraPreviewSize(width, height)
    }
}
