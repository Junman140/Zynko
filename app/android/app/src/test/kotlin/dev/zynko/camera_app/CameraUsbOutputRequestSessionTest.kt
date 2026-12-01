package dev.zynko.camera_app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class CameraUsbOutputRequestSessionTest {
    @Test
    fun `camera reconfiguration failure rolls back the USB request`() {
        val harness = Harness()
        val result = RecordingResult()

        harness.session.setRequested(true, result)
        assertTrue(harness.session.requested)
        assertTrue(harness.pending)
        assertEquals(1, harness.syncs)

        assertTrue(harness.failPreview(null, "Camera2 rejected the output combination"))
        assertFalse(harness.session.requested)
        assertFalse(harness.pending)
        assertEquals(1, harness.dismissals)
        assertEquals(1, harness.publications)
        assertEquals("usb_output_start_failed", result.errorCode)
        assertEquals(1, result.errorCalls)
    }

    @Test
    fun `late preview success cannot reattach after a newer stop`() {
        val harness = Harness()
        val start = RecordingResult()
        val stop = RecordingResult()

        harness.session.setRequested(true, start)
        harness.session.setRequested(false, stop)
        harness.readyPreview()

        assertFalse(harness.session.requested)
        assertFalse(harness.pending)
        assertEquals(0, harness.attachments)
        assertEquals("output_superseded", start.errorCode)
        assertEquals(1, stop.successCalls)
    }

    @Test
    fun `late preview failure reports superseded after a newer stop`() {
        val harness = Harness()
        val start = RecordingResult()
        val stop = RecordingResult()

        harness.session.setRequested(true, start)
        harness.session.setRequested(false, stop)
        assertFalse(harness.failPreview(null, "stale Camera2 failure"))

        assertFalse(harness.session.requested)
        assertFalse(harness.pending)
        assertEquals("output_superseded", start.errorCode)
        assertEquals(1, start.errorCalls)
        assertEquals(1, stop.successCalls)
        assertEquals(0, harness.publications)
    }

    @Test
    fun `duplicate native completion is ignored`() {
        val harness = Harness()
        val result = RecordingResult()

        harness.session.setRequested(true, result)
        assertTrue(harness.failPreview(null, "first failure"))
        assertFalse(harness.failPreview(null, "late failure"))
        harness.readyPreview()

        assertEquals(1, result.errorCalls)
        assertEquals(0, result.successCalls)
        assertEquals(1, harness.publications)
    }

    @Test
    fun `renderer attach failure rolls back instead of reporting success`() {
        val harness = Harness(rendererPresent = true, failAttach = true)
        val result = RecordingResult()

        harness.session.setRequested(true, result)

        assertFalse(harness.session.requested)
        assertFalse(harness.pending)
        assertEquals("usb_output_start_failed", result.errorCode)
        assertEquals(0, result.successCalls)
    }

    @Test
    fun `queued start result is superseded when stop arrives before main-thread delivery`() {
        val harness = Harness(deferResults = true)
        val start = RecordingResult()
        val stop = RecordingResult()

        harness.session.setRequested(true, start)
        harness.readyPreview()
        harness.session.setRequested(false, stop)
        harness.deliverResults()

        assertEquals(1, harness.attachments)
        assertEquals("output_superseded", start.errorCode)
        assertEquals(0, start.successCalls)
        assertEquals(1, stop.successCalls)
    }

    @Test
    fun `presentation start failure rolls back and completes with safe error`() {
        val harness = Harness()
        harness.failSync = true
        val result = RecordingResult()

        harness.session.setRequested(true, result)

        assertFalse(harness.session.requested)
        assertFalse(harness.pending)
        assertEquals("usb_output_start_failed", result.errorCode)
        assertEquals(1, result.errorCalls)
        assertEquals(1, harness.dismissals)
    }

    @Test
    fun `presentation stop failure restores the prior request and completes`() {
        val harness = Harness(rendererPresent = true)
        harness.session.setRequested(true, RecordingResult())
        harness.failDismiss = true
        val result = RecordingResult()

        harness.session.setRequested(false, result)

        assertTrue(harness.session.requested)
        assertTrue(harness.pending)
        assertEquals("usb_output_stop_failed", result.errorCode)
        assertEquals(1, result.errorCalls)
        assertEquals(1, harness.publications)
    }

    private class Harness(
        private val rendererPresent: Boolean = false,
        private val failAttach: Boolean = false,
        private val deferResults: Boolean = false,
    ) {
        var pending = false
        var syncs = 0
        var dismissals = 0
        var publications = 0
        var attachments = 0
        var failSync = false
        var failDismiss = false
        private var onReady: (() -> Unit)? = null
        private var onFailure: ((Exception?, String?) -> Boolean)? = null
        private val results = mutableListOf<() -> Unit>()

        val session = CameraUsbOutputRequestSession(
            initiallyRequested = false,
            onRequestedChanged = { pending = it },
            syncPresentation = {
                syncs++
                if (failSync) throw IllegalStateException("private presentation detail")
            },
            dismissPresentation = {
                dismissals++
                if (failDismiss) throw IllegalStateException("private dismissal detail")
            },
            isCameraRunning = { true },
            hasRenderer = { rendererPresent },
            attachRenderer = {
                if (failAttach) throw IllegalStateException("private renderer detail")
                attachments++
            },
            configurePreview = { ready, failure ->
                onReady = ready
                onFailure = failure
            },
            currentStatus = { mapOf("requested" to pending) },
            postResult = { action -> if (deferResults) results.add(action) else action() },
            reportFailure = { enabled, result, _, _ ->
                result.error(
                    if (enabled) "usb_output_start_failed" else "usb_output_stop_failed",
                    "USB output could not change.",
                    null,
                )
            },
            publishStatus = { publications++ },
        )

        fun readyPreview() = requireNotNull(onReady).invoke()

        fun failPreview(error: Exception?, detail: String?): Boolean =
            requireNotNull(onFailure).invoke(error, detail)

        fun deliverResults() {
            results.toList().forEach { it() }
            results.clear()
        }
    }

    private class RecordingResult : CameraOperationResult {
        var successCalls = 0
        var errorCalls = 0
        var errorCode: String? = null

        override fun success(result: Any?) { successCalls++ }

        override fun error(code: String, message: String?, details: Any?) {
            errorCalls++
            errorCode = code
        }

        override fun notImplemented() = Unit
    }
}
