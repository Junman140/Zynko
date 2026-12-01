package dev.zynko.camera_app

/** Renderer operations used by the persisted LUT/monitor session. */
internal interface CameraGpuLookTarget {
    fun setLut(
        size: Int,
        rgba32f: ByteArray,
        minimum: List<Double>,
        maximum: List<Double>,
        enabled: Boolean,
        intensity: Double,
    )

    fun setLutEnabled(enabled: Boolean)
    fun setIntensity(value: Double)
    fun setFlatMonitor(enabled: Boolean)
}

/** Keeps desired look state, renderer state, and restart persistence in sync. */
internal class CameraGpuLookSession<TRenderer : CameraGpuLookTarget>(
    initialState: CameraGpuLookState,
    private val persist: (CameraGpuLookState) -> Unit,
) {
    var state: CameraGpuLookState = initialState
        private set

    fun applyTo(renderer: TRenderer) {
        renderer.setFlatMonitor(state.flatMonitorEnabled)
        state.lut?.let { lut -> renderer.apply(lut) }
    }

    fun installLut(lut: GpuLutState, renderer: TRenderer?) {
        val next = state.withLut(lut)
        renderer?.apply(lut)
        commit(next)
    }

    fun setLutEnabled(enabled: Boolean, renderer: TRenderer?) {
        val next = state.withLutEnabled(enabled)
        renderer?.setLutEnabled(enabled)
        commit(next)
    }

    fun setLutIntensity(intensity: Double, renderer: TRenderer?) {
        val next = state.withLutIntensity(intensity)
        renderer?.setIntensity(next.lut?.intensity ?: intensity)
        commit(next)
    }

    fun setFlatMonitor(enabled: Boolean, renderer: TRenderer?) {
        val next = state.withFlatMonitor(enabled)
        renderer?.setFlatMonitor(enabled)
        commit(next)
    }

    private fun commit(next: CameraGpuLookState) {
        state = next
        persist(next)
    }

    private fun CameraGpuLookTarget.apply(lut: GpuLutState) {
        setLut(
            lut.size,
            lut.rgba32f,
            lut.domainMin,
            lut.domainMax,
            lut.enabled,
            lut.intensity,
        )
    }
}
