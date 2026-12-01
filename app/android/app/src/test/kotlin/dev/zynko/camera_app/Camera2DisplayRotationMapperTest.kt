package dev.zynko.camera_app

import org.junit.Assert.assertEquals
import org.junit.Test

class Camera2DisplayRotationMapperTest {
    @Test
    fun frontCameraAddsDisplayRotationToSensorOrientation() {
        assertEquals(
            0,
            Camera2DisplayRotationMapper.map(
                sensorOrientationDegrees = 270,
                displayRotationDegrees = 90,
                frontFacing = true,
            ),
        )
    }

    @Test
    fun rearCameraSubtractsDisplayRotationFromSensorOrientation() {
        assertEquals(
            180,
            Camera2DisplayRotationMapper.map(
                sensorOrientationDegrees = 270,
                displayRotationDegrees = 90,
                frontFacing = false,
            ),
        )
    }

    @Test
    fun rotationInputsAreNormalizedToTheFullCircle() {
        assertEquals(
            180,
            Camera2DisplayRotationMapper.map(
                sensorOrientationDegrees = -90,
                displayRotationDegrees = 450,
                frontFacing = false,
            ),
        )
    }
}
