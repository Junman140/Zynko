package dev.zynko.camera_app

/** Desired LUT and monitor-aid configuration shared across preview restarts. */
internal data class CameraGpuLookState(
    val lut: GpuLutState? = null,
    val flatMonitorEnabled: Boolean = false,
) {
    val requiresGpu: Boolean get() = lut != null || flatMonitorEnabled

    fun withLut(state: GpuLutState): CameraGpuLookState = copy(lut = state)

    fun withLutEnabled(enabled: Boolean): CameraGpuLookState {
        val current = lut ?: throw IllegalStateException("Load a .cube LUT first")
        return copy(lut = current.copy(enabled = enabled))
    }

    fun withLutIntensity(intensity: Double): CameraGpuLookState {
        require(intensity.isFinite()) { "LUT intensity must be finite" }
        val current = lut ?: throw IllegalStateException("Load a .cube LUT first")
        return copy(lut = current.copy(intensity = intensity.coerceIn(0.0, 1.0)))
    }

    fun withFlatMonitor(enabled: Boolean): CameraGpuLookState =
        copy(flatMonitorEnabled = enabled)
}
