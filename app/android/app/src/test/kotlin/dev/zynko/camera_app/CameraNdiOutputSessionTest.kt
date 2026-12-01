package dev.zynko.camera_app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class CameraNdiOutputSessionTest {
    @Test
    fun `start without a running camera returns a safe error`() {
        val result = RecordingCameraOperationResult()
        val session = createSession()

        session.start(result)

        assertEquals("camera_not_running", result.errorCode)
        assertEquals("Start camera preview before starting NDI video", result.errorMessage)
        assertNull(result.successValue)
    }

    @Test
    fun `stop without an active frame reader is an idempotent success`() {
        val result = RecordingCameraOperationResult()
        val session = createSession()

        session.stop(result)

        assertNull(result.errorCode)
        assertNull(result.errorMessage)
        assertNull(result.successValue)
        assertEquals(1, result.successCalls)
    }

    @Test
    fun `ready GPU preview uses its existing frame source`() {
        val configuration = emptyConfiguration().copy(
            gpuFrameSourceActive = true,
            previewReady = true,
        )

        assertEquals(CameraNdiFrameSource.GPU, configuration.ndiFrameSource())
    }

    @Test
    fun `GPU preview opening does not fall back to an extra YUV surface`() {
        val configuration = emptyConfiguration().copy(gpuFrameSourceActive = true)

        assertEquals(CameraNdiFrameSource.GPU_PREVIEW_NOT_READY, configuration.ndiFrameSource())
    }

    @Test
    fun `direct preview retains YUV reader path`() {
        val configuration = emptyConfiguration().copy(previewReady = true)

        assertEquals(CameraNdiFrameSource.YUV_READER, configuration.ndiFrameSource())
    }

    private fun createSession() = CameraNdiOutputSession(
        frameReader = CameraNdiFrameReader(),
        currentConfiguration = ::emptyConfiguration,
        pausePreview = { error("preview should not be touched") },
        configurePreview = { _, _, _ -> error("preview should not be configured") },
        sendFrame = { error("frame reader should not be started") },
        postResult = { it() },
        reportFailure = { _, _, _, _ -> error("unexpected failure") },
    )

    private fun emptyConfiguration() = CameraNdiPreviewConfiguration(null, null, null, null, null, 0, null)

    private class RecordingCameraOperationResult : CameraOperationResult {
        var successValue: Any? = null
        var successCalls = 0
        var errorCode: String? = null
        var errorMessage: String? = null

        override fun success(result: Any?) {
            successCalls++
            successValue = result
        }

        override fun error(code: String, message: String?, details: Any?) {
            errorCode = code
            errorMessage = message
        }

        override fun notImplemented() = Unit
    }
}
