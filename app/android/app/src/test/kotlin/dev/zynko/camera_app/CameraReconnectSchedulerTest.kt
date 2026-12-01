package dev.zynko.camera_app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class CameraReconnectSchedulerTest {
    @Test
    fun `retry delay backs off and caps at four seconds`() {
        val scheduled = mutableListOf<Pair<Runnable, Long>>()
        val scheduler = CameraReconnectScheduler(
            postDelayed = { callback, delay -> scheduled += callback to delay },
            removeCallbacks = {},
        )

        repeat(7) { scheduler.schedule {} }

        assertEquals(listOf(250L, 500L, 1000L, 2000L, 4000L, 4000L, 4000L), scheduled.map { it.second })
    }

    @Test
    fun `new retry replaces pending retry and reset restarts the backoff`() {
        val scheduled = mutableListOf<Pair<Runnable, Long>>()
        val removed = mutableListOf<Runnable>()
        val scheduler = CameraReconnectScheduler(
            postDelayed = { callback, delay -> scheduled += callback to delay },
            removeCallbacks = removed::add,
        )

        scheduler.schedule {}
        scheduler.schedule {}
        assertEquals(1, removed.size)
        assertTrue(removed.single() === scheduled.first().first)

        scheduler.reset()
        assertEquals(2, removed.size)
        assertEquals(250L, scheduler.schedule {})
    }

    @Test
    fun `running retry clears pending callback`() {
        val scheduled = mutableListOf<Runnable>()
        val removed = mutableListOf<Runnable>()
        var runs = 0
        val scheduler = CameraReconnectScheduler(
            postDelayed = { callback, _ -> scheduled += callback },
            removeCallbacks = removed::add,
        )

        scheduler.schedule { runs++ }
        scheduled.single().run()
        scheduler.cancel()

        assertEquals(1, runs)
        assertFalse(removed.contains(scheduled.single()))
    }
}
