package dev.zynko.camera_app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class CameraNdiFormatRetryCoordinatorTest {
    @Test
    fun `tries candidates in order until the attempt stops failing`() {
        val attempted = mutableListOf<Int>()
        val failures = mutableListOf<(String) -> Unit>()
        val successes = mutableListOf<() -> Unit>()
        var succeeded: Int? = null
        var exhausted: String? = "not called"
        val coordinator = CameraNdiFormatRetryCoordinator(
            candidates = listOf(1, 2, 3),
            attempt = { candidate, onSuccess, onFailure ->
                attempted += candidate
                successes += onSuccess
                failures += onFailure
            },
            onSucceeded = { succeeded = it },
            onExhausted = { exhausted = it },
        )

        coordinator.start()
        failures.single()("first failed")
        successes.last().invoke()
        failures.last()("late duplicate failure")

        assertEquals(listOf(1, 2), attempted)
        assertEquals(2, succeeded)
        assertEquals("not called", exhausted)
    }

    @Test
    fun `duplicate and stale callbacks cannot start or finish another candidate`() {
        val attempted = mutableListOf<Int>()
        val failures = mutableListOf<(String) -> Unit>()
        val successes = mutableListOf<() -> Unit>()
        var succeeded: Int? = null
        var exhausted = false
        val coordinator = CameraNdiFormatRetryCoordinator(
            candidates = listOf(1, 2, 3),
            attempt = { candidate, onSuccess, onFailure ->
                attempted += candidate
                successes += onSuccess
                failures += onFailure
            },
            onSucceeded = { succeeded = it },
            onExhausted = { exhausted = true },
        )

        coordinator.start()
        coordinator.start()
        failures[0]("first format failed")
        failures[0]("duplicate failure")
        successes[0]()

        assertEquals(listOf(1, 2), attempted)
        assertNull(succeeded)

        successes[1]()
        failures[1]("late failure")

        assertEquals(listOf(1, 2), attempted)
        assertEquals(2, succeeded)
        assertEquals(false, exhausted)
    }

    @Test
    fun `reports the last failure when candidates are exhausted`() {
        val attempted = mutableListOf<Int>()
        var exhausted: String? = null
        val coordinator = CameraNdiFormatRetryCoordinator(
            candidates = listOf(1, 2),
            attempt = { candidate, _, onFailure ->
                attempted += candidate
                onFailure("format $candidate failed")
            },
            onSucceeded = { error("candidate should not succeed") },
            onExhausted = { exhausted = it },
        )

        coordinator.start()

        assertEquals(listOf(1, 2), attempted)
        assertEquals("format 2 failed", exhausted)
    }

    @Test
    fun `empty candidate list exhausts with no failure context`() {
        var exhausted: String? = "not called"
        CameraNdiFormatRetryCoordinator<Int>(
            candidates = emptyList(),
            attempt = { _, _, _ -> error("no candidate should be attempted") },
            onSucceeded = { error("candidate should not succeed") },
            onExhausted = { exhausted = it },
        ).start()

        assertNull(exhausted)
    }
}
