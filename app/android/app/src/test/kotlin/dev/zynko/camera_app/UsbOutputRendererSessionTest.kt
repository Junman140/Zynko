package dev.zynko.camera_app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class UsbOutputRendererSessionTest {
    @Test
    fun validSurfaceAttachesAndCanBeReattachedAfterRendererReplacement() {
        val attachments = mutableListOf<String>()
        val session = session(attach = { renderer, surface, width, height ->
            attachments += "$renderer:$surface:$width:$height"
        })

        session.onSurfaceChanged("display", 1920, 1080, renderer = "first")
        assertTrue(session.isAttached)
        session.attachTo("replacement")

        assertEquals(listOf("first:display:1920:1080", "replacement:display:1920:1080"), attachments)
        assertTrue(session.isAttached)
    }

    @Test
    fun replacingSurfaceDetachesPreviousAndAttachesNext() {
        val attachments = mutableListOf<String>()
        val detachments = mutableListOf<String>()
        val session = session(
            attach = { renderer, surface, _, _ -> attachments += "$renderer:$surface" },
            detach = { renderer, surface -> detachments += "$renderer:$surface" },
        )

        session.onSurfaceChanged("old", 1280, 720, renderer = "gpu")
        session.onSurfaceChanged("new", 1920, 1080, renderer = "gpu")

        assertEquals(listOf("gpu:old"), detachments)
        assertEquals(listOf("gpu:old", "gpu:new"), attachments)
        assertTrue(session.isAttached)
    }

    @Test
    fun invalidSurfaceClearsAttachmentAndDoesNotAttach() {
        val attachments = mutableListOf<String>()
        val session = session(
            isValid = { it != "invalid" },
            attach = { _, surface, _, _ -> attachments += surface },
        )

        session.onSurfaceChanged("invalid", 1920, 1080, renderer = "gpu")

        assertFalse(session.isAttached)
        assertTrue(attachments.isEmpty())
    }

    @Test
    fun attachFailurePublishesStatusAndSafeNotice() {
        val statuses = mutableListOf<Unit>()
        val failures = mutableListOf<String>()
        val session = session(
            attach = { _, _, _, _ -> throw IllegalStateException("driver detail") },
            onStatusChanged = { statuses += Unit },
            onFailure = failures::add,
        )

        session.onSurfaceChanged("display", 1920, 1080, renderer = "gpu")

        assertFalse(session.isAttached)
        assertEquals(1, statuses.size)
        assertEquals(
            listOf("USB-C video output could not start. Check the display connection and try again."),
            failures,
        )
    }

    private fun session(
        isValid: (String) -> Boolean = { true },
        attach: (String, String, Int, Int) -> Unit = { _, _, _, _ -> },
        detach: (String, String) -> Unit = { _, _ -> },
        onStatusChanged: () -> Unit = {},
        onFailure: (String) -> Unit = {},
    ) = UsbOutputRendererSession(
        isSurfaceValid = isValid,
        attach = attach,
        detach = detach,
        onStatusChanged = onStatusChanged,
        onFailure = onFailure,
        onDetachFailure = {},
        onAttachFailure = {},
    )
}
