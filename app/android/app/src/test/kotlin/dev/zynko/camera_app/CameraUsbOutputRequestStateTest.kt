package dev.zynko.camera_app

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class CameraUsbOutputRequestStateTest {
    @Test
    fun `failed start restores previous request`() {
        val state = CameraUsbOutputRequestState(false)
        val start = state.begin(true)

        assertTrue(state.requested)
        assertTrue(state.isCurrent(start))
        assertTrue(state.rollback(start))
        assertFalse(state.requested)
        assertFalse(state.isCurrent(start))
    }

    @Test
    fun `late failure cannot undo a newer stop`() {
        val state = CameraUsbOutputRequestState(false)
        val start = state.begin(true)
        state.begin(false)

        assertFalse(state.isCurrent(start))
        assertFalse(state.rollback(start))
        assertFalse(state.requested)
    }

    @Test
    fun `failed repeated request restores active output`() {
        val state = CameraUsbOutputRequestState(true)
        val start = state.begin(true)

        assertTrue(state.rollback(start))
        assertTrue(state.requested)
    }
}
