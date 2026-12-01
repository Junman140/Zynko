package dev.zynko.camera_app

/** Maps the camera sensor and display orientations to the preview output rotation. */
internal object Camera2DisplayRotationMapper {
    fun map(
        sensorOrientationDegrees: Int,
        displayRotationDegrees: Int,
        frontFacing: Boolean,
    ): Int {
        val sensor = Math.floorMod(sensorOrientationDegrees, FULL_ROTATION)
        val display = Math.floorMod(displayRotationDegrees, FULL_ROTATION)
        val output = if (frontFacing) sensor + display else sensor - display
        return Math.floorMod(output, FULL_ROTATION)
    }

    private const val FULL_ROTATION = 360
}
