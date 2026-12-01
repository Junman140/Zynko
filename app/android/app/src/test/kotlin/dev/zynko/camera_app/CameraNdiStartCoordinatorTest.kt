package dev.zynko.camera_app

import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class CameraNdiStartCoordinatorTest {
    @Test
    fun `stops native sender when camera output setup fails`() = runBlocking {
        val failure = IllegalStateException("camera setup failed")
        var stopCalls = 0
        val coordinator = CameraNdiStartCoordinator(
            startSender = { _, _ -> mapOf("running" to true) },
            configureVideo = { throw failure },
            stopSender = { stopCalls++ },
            readStatus = { mapOf("running" to false) },
        )

        val caught = runCatching { coordinator.start("camera", "full") }.exceptionOrNull()

        assertSame(failure, caught)
        assertEquals(1, stopCalls)
    }

    @Test
    fun `preserves start failure when native sender rollback also fails`() = runBlocking {
        val failure = IllegalStateException("camera setup failed")
        val rollbackFailure = IllegalArgumentException("sender cleanup failed")
        val coordinator = CameraNdiStartCoordinator(
            startSender = { _, _ -> mapOf("running" to true) },
            configureVideo = { throw failure },
            stopSender = { throw rollbackFailure },
            readStatus = { error("status should not be read after failure") },
        )

        val caught = runCatching { coordinator.start("camera", "full") }.exceptionOrNull()

        assertSame(failure, caught)
        assertTrue(caught?.suppressed?.contains(rollbackFailure) == true)
    }

    @Test
    fun `does not configure video when native sender did not start`() = runBlocking {
        var configureCalls = 0
        val coordinator = CameraNdiStartCoordinator(
            startSender = { _, _ -> mapOf("running" to false) },
            configureVideo = { configureCalls++ },
            stopSender = { error("sender should not be stopped") },
            readStatus = { mapOf("running" to false, "available" to false) },
        )

        val result = coordinator.start("camera", "full")

        assertEquals(mapOf("running" to false, "available" to false), result)
        assertEquals(0, configureCalls)
    }
}
