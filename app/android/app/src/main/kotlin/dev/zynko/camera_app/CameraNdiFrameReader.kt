package dev.zynko.camera_app

import android.graphics.ImageFormat
import android.media.Image
import android.media.ImageReader
import android.os.Handler
import android.os.HandlerThread
import android.util.Size
import android.view.Surface

/** Owns the ImageReader and worker thread used to hand Camera2 frames to NDI. */
internal class CameraNdiFrameReader {
    private val imageLock = Any()
    private var imageReader: ImageReader? = null
    private var frameThread: HandlerThread? = null

    val surface: Surface?
        get() = imageReader?.surface

    val isRunning: Boolean
        get() = imageReader != null

    fun start(
        size: Size,
        onFrame: (Image) -> Unit,
        onFrameFailure: (Exception) -> Unit,
    ): Surface {
        close()
        val thread = HandlerThread("ZynkoNdiFrameThread").also { it.start() }
        try {
            val reader = ImageReader.newInstance(
                size.width,
                size.height,
                ImageFormat.YUV_420_888,
                2,
            )
            imageReader = reader
            frameThread = thread
            reader.setOnImageAvailableListener({ source ->
                synchronized(imageLock) {
                    val image = try {
                        source.acquireLatestImage()
                    } catch (error: Exception) {
                        onFrameFailure(error)
                        return@synchronized
                    } ?: return@synchronized
                    try {
                        onFrame(image)
                    } catch (error: Exception) {
                        onFrameFailure(error)
                    } finally {
                        image.close()
                    }
                }
            }, Handler(thread.looper))
            return reader.surface
        } catch (error: Exception) {
            val ownsThread = frameThread === thread
            close()
            if (!ownsThread) thread.quitSafely()
            throw error
        }
    }

    fun close() {
        synchronized(imageLock) {
            imageReader?.setOnImageAvailableListener(null, null)
            imageReader?.close()
            imageReader = null
        }
        frameThread?.quitSafely()
        frameThread = null
    }
}
