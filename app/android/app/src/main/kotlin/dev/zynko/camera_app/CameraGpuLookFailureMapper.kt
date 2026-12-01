package dev.zynko.camera_app

internal enum class CameraGpuLookOperation {
    INSTALL_LUT,
    UPDATE_LUT,
    UPDATE_PREVIEW,
}

internal data class CameraGpuLookFailure(
    val code: String,
    val safeMessage: String,
)

/** Converts renderer exceptions into stable platform errors without exposing driver details. */
internal object CameraGpuLookFailureMapper {
    fun map(operation: CameraGpuLookOperation, error: Exception): CameraGpuLookFailure {
        if (
            operation == CameraGpuLookOperation.UPDATE_LUT &&
            error is IllegalStateException &&
            error.message == "Load a .cube LUT first"
        ) {
            return CameraGpuLookFailure(
                code = "lut_not_loaded",
                safeMessage = "Load a LUT before changing its settings.",
            )
        }

        return when (operation) {
            CameraGpuLookOperation.INSTALL_LUT -> CameraGpuLookFailure(
                code = "lut_upload_failed",
                safeMessage = "Unable to apply the LUT. Try loading it again.",
            )
            CameraGpuLookOperation.UPDATE_LUT -> CameraGpuLookFailure(
                code = "lut_update_failed",
                safeMessage = "Unable to update LUT settings. Try again.",
            )
            CameraGpuLookOperation.UPDATE_PREVIEW -> CameraGpuLookFailure(
                code = "preview_update_failed",
                safeMessage = "Unable to update preview settings. Try again.",
            )
        }
    }
}
