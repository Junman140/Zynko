package dev.zynko.camera_app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class Camera2CameraSelectionPolicyTest {
    @Test
    fun `selects requested camera when available`() {
        val selected = Camera2CameraSelectionPolicy.select(
            cameraIds = listOf("front", "rear"),
            requestedCameraId = "front",
            isBackFacing = { it == "rear" },
        )

        assertEquals("front", selected)
    }

    @Test
    fun `prefers rear camera when request is missing or stale`() {
        val selected = Camera2CameraSelectionPolicy.select(
            cameraIds = listOf("front", "rear"),
            requestedCameraId = "removed",
            isBackFacing = { it == "rear" },
        )

        assertEquals("rear", selected)
    }

    @Test
    fun `falls back to first camera when no rear camera exists`() {
        val selected = Camera2CameraSelectionPolicy.select(
            cameraIds = listOf("front-a", "front-b"),
            requestedCameraId = null,
            isBackFacing = { false },
        )

        assertEquals("front-a", selected)
    }

    @Test
    fun `returns null when camera inventory is empty`() {
        assertNull(
            Camera2CameraSelectionPolicy.select(
                cameraIds = emptyList(),
                requestedCameraId = null,
                isBackFacing = { false },
            ),
        )
    }
}
