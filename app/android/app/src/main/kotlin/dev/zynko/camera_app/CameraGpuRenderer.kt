package dev.zynko.camera_app

import android.graphics.SurfaceTexture
import android.opengl.EGL14
import android.opengl.EGLConfig
import android.opengl.EGLContext
import android.opengl.EGLDisplay
import android.opengl.EGLSurface
import android.opengl.EGLExt
import android.opengl.GLES11Ext
import android.opengl.GLES30
import android.os.Handler
import android.os.HandlerThread
import android.view.Surface
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference
import kotlin.math.min

private data class SecondaryEglOutput(
    val surface: Surface,
    val width: Int,
    val height: Int,
    val eglSurface: EGLSurface,
)

/** Keeps camera frames native/GPU-resident and applies an optional 3D LUT. */
class CameraGpuRenderer(
    private val outputTexture: SurfaceTexture,
    private val width: Int,
    private val height: Int,
    private val frameRate: Int = 30,
    private val onFailure: ((String) -> Unit)? = null,
) : SurfaceTexture.OnFrameAvailableListener, CameraGpuLookTarget {
    private val thread = HandlerThread("ZynkoGpuPreview").also { it.start() }
    private val handler = Handler(thread.looper)
    private lateinit var outputSurface: Surface
    private lateinit var inputTexture: SurfaceTexture
    private lateinit var cameraInputSurface: Surface
    private lateinit var display: EGLDisplay
    private lateinit var context: EGLContext
    private lateinit var eglSurface: EGLSurface
    private lateinit var eglConfig: EGLConfig
    private var oesTextureId = 0
    private var lutTextureId = 0
    private var lutSize = 0
    private var lutEnabled = false
    private var flatMonitor = false
    private var intensity = 1f
    private var domainMin = floatArrayOf(0f, 0f, 0f)
    private var domainMax = floatArrayOf(1f, 1f, 1f)
    private var program = 0
    private var closed = false
    private val transform = FloatArray(16)
    private var consecutiveFailures = 0
    private var ndiReadback: ByteBuffer? = null
    private val secondaryOutputs = mutableListOf<SecondaryEglOutput>()

    val inputSurface: Surface
        get() = cameraInputSurface

    init {
        outputTexture.setDefaultBufferSize(width, height)
        val latch = CountDownLatch(1)
        val failure = AtomicReference<Throwable?>()
        handler.post {
            try {
                initializeGl()
            } catch (error: Throwable) {
                failure.set(error)
            } finally {
                latch.countDown()
            }
        }
        check(latch.await(5, TimeUnit.SECONDS)) { "Timed out initializing the GPU preview" }
        failure.get()?.let { throw IllegalStateException("Unable to initialize the GPU preview", it) }
    }

    override fun setLut(
        size: Int,
        rgba32f: ByteArray,
        minimum: List<Double>,
        maximum: List<Double>,
        enabled: Boolean,
        intensity: Double,
    ) {
        onGlThread {
            require(size in setOf(17, 33, 65)) { "Only 17, 33, and 65 point LUTs are supported" }
            require(rgba32f.size == size * size * size * 4 * Float.SIZE_BYTES) {
                "3D LUT payload length does not match its cube size"
            }
            require(minimum.size == 3 && maximum.size == 3) { "LUT domains must be RGB triples" }
            if (lutTextureId != 0) GLES30.glDeleteTextures(1, intArrayOf(lutTextureId), 0)
            val ids = IntArray(1)
            GLES30.glGenTextures(1, ids, 0)
            lutTextureId = ids[0]
            GLES30.glBindTexture(GLES30.GL_TEXTURE_3D, lutTextureId)
            GLES30.glTexParameteri(GLES30.GL_TEXTURE_3D, GLES30.GL_TEXTURE_MIN_FILTER, GLES30.GL_NEAREST)
            GLES30.glTexParameteri(GLES30.GL_TEXTURE_3D, GLES30.GL_TEXTURE_MAG_FILTER, GLES30.GL_NEAREST)
            GLES30.glTexParameteri(GLES30.GL_TEXTURE_3D, GLES30.GL_TEXTURE_WRAP_S, GLES30.GL_CLAMP_TO_EDGE)
            GLES30.glTexParameteri(GLES30.GL_TEXTURE_3D, GLES30.GL_TEXTURE_WRAP_T, GLES30.GL_CLAMP_TO_EDGE)
            GLES30.glTexParameteri(GLES30.GL_TEXTURE_3D, GLES30.GL_TEXTURE_WRAP_R, GLES30.GL_CLAMP_TO_EDGE)
            val data = ByteBuffer.allocateDirect(rgba32f.size)
                .order(ByteOrder.LITTLE_ENDIAN)
                .put(rgba32f)
                .apply { position(0) }
                .asFloatBuffer()
            GLES30.glTexImage3D(
                GLES30.GL_TEXTURE_3D,
                0,
                GLES30.GL_RGBA32F,
                size,
                size,
                size,
                0,
                GLES30.GL_RGBA,
                GLES30.GL_FLOAT,
                data,
            )
            checkGl("upload LUT")
            lutSize = size
            domainMin = minimum.map(Double::toFloat).toFloatArray()
            domainMax = maximum.map(Double::toFloat).toFloatArray()
            lutEnabled = enabled
            this.intensity = intensity.toFloat().coerceIn(0f, 1f)
        }
    }

    override fun setLutEnabled(enabled: Boolean) = onGlThread { lutEnabled = enabled }

    override fun setFlatMonitor(enabled: Boolean) = onGlThread { flatMonitor = enabled }

    override fun setIntensity(value: Double) = onGlThread { intensity = value.toFloat().coerceIn(0f, 1f) }

    fun attachOutput(surface: Surface, outputWidth: Int, outputHeight: Int) {
        require(surface.isValid) { "External display surface is no longer valid" }
        require(outputWidth > 0 && outputHeight > 0) { "External display size is invalid" }
        onGlThread {
            secondaryOutputs.removeAll { output ->
                if (output.surface === surface) {
                    EGL14.eglDestroySurface(display, output.eglSurface)
                    true
                } else {
                    false
                }
            }
            val output = EGL14.eglCreateWindowSurface(
                display,
                eglConfig,
                surface,
                intArrayOf(EGL14.EGL_NONE),
                0,
            )
            check(output != EGL14.EGL_NO_SURFACE) { "Unable to create external display EGL surface" }
            secondaryOutputs.add(SecondaryEglOutput(surface, outputWidth, outputHeight, output))
        }
    }

    fun detachOutput(surface: Surface) {
        onGlThread {
            secondaryOutputs.removeAll { output ->
                if (output.surface === surface) {
                    EGL14.eglDestroySurface(display, output.eglSurface)
                    true
                } else {
                    false
                }
            }
        }
    }

    override fun onFrameAvailable(surfaceTexture: SurfaceTexture) {
        if (!closed) drawFrame()
    }

    fun close() {
        if (closed) return
        onGlThread {
            closed = true
            inputTexture.setOnFrameAvailableListener(null)
            cameraInputSurface.release()
            inputTexture.release()
            outputSurface.release()
            secondaryOutputs.forEach { EGL14.eglDestroySurface(display, it.eglSurface) }
            secondaryOutputs.clear()
            if (lutTextureId != 0) GLES30.glDeleteTextures(1, intArrayOf(lutTextureId), 0)
            if (oesTextureId != 0) GLES30.glDeleteTextures(1, intArrayOf(oesTextureId), 0)
            if (program != 0) GLES30.glDeleteProgram(program)
            EGL14.eglMakeCurrent(display, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT)
            EGL14.eglDestroySurface(display, eglSurface)
            EGL14.eglDestroyContext(display, context)
            EGL14.eglTerminate(display)
        }
        thread.quitSafely()
    }

    private fun initializeGl() {
        display = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
        check(display != EGL14.EGL_NO_DISPLAY) { "No EGL display" }
        val versions = IntArray(2)
        check(EGL14.eglInitialize(display, versions, 0, versions, 1)) { "Unable to initialize EGL" }
        val configAttributes = intArrayOf(
            EGL14.EGL_RED_SIZE, 8,
            EGL14.EGL_GREEN_SIZE, 8,
            EGL14.EGL_BLUE_SIZE, 8,
            EGL14.EGL_ALPHA_SIZE, 8,
            EGL14.EGL_RENDERABLE_TYPE, EGL_OPENGL_ES3_BIT_KHR,
            EGL14.EGL_SURFACE_TYPE, EGL14.EGL_WINDOW_BIT,
            EGL14.EGL_NONE,
        )
        val configs = arrayOfNulls<EGLConfig>(1)
        val count = IntArray(1)
        check(EGL14.eglChooseConfig(display, configAttributes, 0, configs, 0, 1, count, 0) && count[0] > 0) {
            "No GLES 3 EGL configuration"
        }
        eglConfig = configs[0] ?: throw IllegalStateException("No GLES 3 EGL configuration")
        val contextAttributes = intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 3, EGL14.EGL_NONE)
        context = EGL14.eglCreateContext(display, eglConfig, EGL14.EGL_NO_CONTEXT, contextAttributes, 0)
        check(context != EGL14.EGL_NO_CONTEXT) { "Unable to create GLES context" }
        outputSurface = Surface(outputTexture)
        eglSurface = EGL14.eglCreateWindowSurface(display, eglConfig, outputSurface, intArrayOf(EGL14.EGL_NONE), 0)
        check(eglSurface != EGL14.EGL_NO_SURFACE) { "Unable to create preview EGL surface" }
        check(EGL14.eglMakeCurrent(display, eglSurface, eglSurface, context)) { "Unable to activate GLES context" }

        val ids = IntArray(1)
        GLES30.glGenTextures(1, ids, 0)
        oesTextureId = ids[0]
        GLES30.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, oesTextureId)
        GLES30.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES30.GL_TEXTURE_MIN_FILTER, GLES30.GL_LINEAR)
        GLES30.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES30.GL_TEXTURE_MAG_FILTER, GLES30.GL_LINEAR)
        GLES30.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES30.GL_TEXTURE_WRAP_S, GLES30.GL_CLAMP_TO_EDGE)
        GLES30.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES30.GL_TEXTURE_WRAP_T, GLES30.GL_CLAMP_TO_EDGE)
        inputTexture = SurfaceTexture(oesTextureId)
        inputTexture.setDefaultBufferSize(width, height)
        inputTexture.setOnFrameAvailableListener(this, handler)
        cameraInputSurface = Surface(inputTexture)
        program = createProgram(VERTEX_SHADER, FRAGMENT_SHADER)
        GLES30.glViewport(0, 0, width, height)
    }

    private fun drawFrame() {
        if (closed) return
        try {
            EGL14.eglMakeCurrent(display, eglSurface, eglSurface, context)
            inputTexture.updateTexImage()
            val captureTimestampNs = inputTexture.timestamp.takeIf { it > 0L } ?: System.nanoTime()
            inputTexture.getTransformMatrix(transform)
            GLES30.glViewport(0, 0, width, height)
            val sendNdi = CameraNdiManager.isRunning
            if (sendNdi) {
                // Read the clean program frame before drawing the monitor-only flat preview.
                val limit = CameraNdiManager.videoMaxLongEdge
                val longEdge = maxOf(width, height)
                val ndiWidth = if (limit >= longEdge) width else
                    ((width.toLong() * limit / longEdge).toInt().coerceAtLeast(2) and -2)
                val ndiHeight = if (limit >= longEdge) height else
                    (height.toLong() * limit / longEdge).toInt().coerceAtLeast(1)
                val frameBytes = ndiWidth * ndiHeight * 4
                GLES30.glViewport(0, 0, ndiWidth, ndiHeight)
                drawCameraFrame(flatMonitorEnabled = false)
                val frame = ndiReadback?.takeIf { it.capacity() == frameBytes }
                    ?: ByteBuffer.allocateDirect(frameBytes).also { ndiReadback = it }
                frame.clear()
                GLES30.glReadPixels(0, 0, ndiWidth, ndiHeight, GLES30.GL_RGBA, GLES30.GL_UNSIGNED_BYTE, frame)
                if (GLES30.glGetError() == GLES30.GL_NO_ERROR) {
                    CameraNdiManager.sendVideo(frame, ndiWidth, ndiHeight, frameRate, captureTimestampNs)
                }
                GLES30.glViewport(0, 0, width, height)
                drawCameraFrame(flatMonitorEnabled = flatMonitor)
            } else {
                drawCameraFrame(flatMonitorEnabled = flatMonitor)
            }
            EGLExt.eglPresentationTimeANDROID(display, eglSurface, captureTimestampNs)
            EGL14.eglSwapBuffers(display, eglSurface)
            secondaryOutputs.toList().forEach { output ->
                try {
                    check(EGL14.eglMakeCurrent(display, output.eglSurface, output.eglSurface, context)) {
                        "Unable to activate external display EGL surface"
                    }
                    GLES30.glViewport(0, 0, output.width, output.height)
                    GLES30.glClearColor(0f, 0f, 0f, 1f)
                    GLES30.glClear(GLES30.GL_COLOR_BUFFER_BIT)
                    val scale = min(output.width.toFloat() / width, output.height.toFloat() / height)
                    val viewportWidth = (width * scale).toInt()
                    val viewportHeight = (height * scale).toInt()
                    GLES30.glViewport(
                        (output.width - viewportWidth) / 2,
                        (output.height - viewportHeight) / 2,
                        viewportWidth,
                        viewportHeight,
                    )
                    drawCameraFrame(flatMonitorEnabled = false)
                    EGLExt.eglPresentationTimeANDROID(display, output.eglSurface, captureTimestampNs)
                    check(EGL14.eglSwapBuffers(display, output.eglSurface)) {
                        "Unable to present camera frame on external display"
                    }
                } catch (outputError: Exception) {
                    secondaryOutputs.remove(output)
                    EGL14.eglDestroySurface(display, output.eglSurface)
                    onFailure?.invoke(
                        "USB-C output stopped: ${outputError.message ?: outputError::class.java.simpleName}",
                    )
                }
            }
            EGL14.eglMakeCurrent(display, eglSurface, eglSurface, context)
            consecutiveFailures = 0
        } catch (frameError: Exception) {
            consecutiveFailures++
            if (consecutiveFailures >= 60 && consecutiveFailures % 60 == 0) {
                onFailure?.invoke(
                    "GPU preview keeps failing (${consecutiveFailures} frames): " +
                        (frameError.message ?: frameError::class.java.simpleName),
                )
            }
        }
    }

    private fun drawCameraFrame(flatMonitorEnabled: Boolean) {
        GLES30.glUseProgram(program)
        drawUniforms(flatMonitorEnabled)
        val vertices = vertexBuffer()
        val position = GLES30.glGetAttribLocation(program, "aPosition")
        val texture = GLES30.glGetAttribLocation(program, "aTexCoord")
        vertices.position(0)
        GLES30.glEnableVertexAttribArray(position)
        GLES30.glVertexAttribPointer(position, 2, GLES30.GL_FLOAT, false, 16, vertices)
        vertices.position(2)
        GLES30.glEnableVertexAttribArray(texture)
        GLES30.glVertexAttribPointer(texture, 2, GLES30.GL_FLOAT, false, 16, vertices)
        GLES30.glDrawArrays(GLES30.GL_TRIANGLE_STRIP, 0, 4)
        GLES30.glDisableVertexAttribArray(position)
        GLES30.glDisableVertexAttribArray(texture)
    }

    private fun drawUniforms(flatMonitorEnabled: Boolean) {
        val matrix = GLES30.glGetUniformLocation(program, "uTexMatrix")
        GLES30.glUniformMatrix4fv(matrix, 1, false, transform, 0)
        GLES30.glActiveTexture(GLES30.GL_TEXTURE0)
        GLES30.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, oesTextureId)
        GLES30.glUniform1i(GLES30.glGetUniformLocation(program, "uCamera"), 0)
        GLES30.glUniform1i(GLES30.glGetUniformLocation(program, "uUseLut"), if (lutEnabled && lutTextureId != 0) 1 else 0)
        GLES30.glUniform1i(GLES30.glGetUniformLocation(program, "uFlatMonitor"), if (flatMonitorEnabled) 1 else 0)
        GLES30.glUniform1f(GLES30.glGetUniformLocation(program, "uIntensity"), intensity)
        GLES30.glUniform1f(GLES30.glGetUniformLocation(program, "uLutSize"), lutSize.toFloat())
        GLES30.glUniform3fv(GLES30.glGetUniformLocation(program, "uDomainMin"), 1, domainMin, 0)
        GLES30.glUniform3fv(GLES30.glGetUniformLocation(program, "uDomainMax"), 1, domainMax, 0)
        GLES30.glActiveTexture(GLES30.GL_TEXTURE1)
        GLES30.glBindTexture(GLES30.GL_TEXTURE_3D, lutTextureId)
        GLES30.glUniform1i(GLES30.glGetUniformLocation(program, "uLut"), 1)
    }

    private fun vertexBuffer(): FloatBuffer = ByteBuffer.allocateDirect(VERTICES.size * 4)
        .order(ByteOrder.nativeOrder())
        .asFloatBuffer()
        .put(VERTICES)
        .apply { position(0) }

    private fun createProgram(vertexSource: String, fragmentSource: String): Int {
        val vertex = compileShader(GLES30.GL_VERTEX_SHADER, vertexSource)
        val fragment = compileShader(GLES30.GL_FRAGMENT_SHADER, fragmentSource)
        val result = GLES30.glCreateProgram()
        GLES30.glAttachShader(result, vertex)
        GLES30.glAttachShader(result, fragment)
        GLES30.glLinkProgram(result)
        val status = IntArray(1)
        GLES30.glGetProgramiv(result, GLES30.GL_LINK_STATUS, status, 0)
        check(status[0] == GLES30.GL_TRUE) { GLES30.glGetProgramInfoLog(result) }
        GLES30.glDeleteShader(vertex)
        GLES30.glDeleteShader(fragment)
        return result
    }

    private fun compileShader(type: Int, source: String): Int {
        val shader = GLES30.glCreateShader(type)
        GLES30.glShaderSource(shader, source)
        GLES30.glCompileShader(shader)
        val status = IntArray(1)
        GLES30.glGetShaderiv(shader, GLES30.GL_COMPILE_STATUS, status, 0)
        check(status[0] == GLES30.GL_TRUE) { GLES30.glGetShaderInfoLog(shader) }
        return shader
    }

    private fun checkGl(operation: String) {
        val error = GLES30.glGetError()
        check(error == GLES30.GL_NO_ERROR) { "GL error 0x${error.toString(16)} during $operation" }
    }

    private fun onGlThread(action: () -> Unit) {
        check(!closed) { "GPU renderer is closed" }
        if (android.os.Looper.myLooper() == handler.looper) {
            action()
            return
        }
        val latch = CountDownLatch(1)
        val failure = AtomicReference<Throwable?>()
        handler.post {
            try {
                action()
            } catch (error: Throwable) {
                failure.set(error)
            } finally {
                latch.countDown()
            }
        }
        check(latch.await(5, TimeUnit.SECONDS)) { "Timed out updating the GPU LUT" }
        failure.get()?.let { throw IllegalStateException("GPU LUT update failed", it) }
    }

    companion object {
        private const val EGL_OPENGL_ES3_BIT_KHR = 0x40
        private val VERTICES = floatArrayOf(
            -1f, -1f, 0f, 0f,
            1f, -1f, 1f, 0f,
            -1f, 1f, 0f, 1f,
            1f, 1f, 1f, 1f,
        )
        private const val VERTEX_SHADER = """
            #version 300 es
            in vec2 aPosition;
            in vec2 aTexCoord;
            uniform mat4 uTexMatrix;
            out vec2 vTexCoord;
            void main() {
              gl_Position = vec4(aPosition, 0.0, 1.0);
              vTexCoord = (uTexMatrix * vec4(aTexCoord, 0.0, 1.0)).xy;
            }
        """
        private const val FRAGMENT_SHADER = """
            #version 300 es
            #extension GL_OES_EGL_image_external_essl3 : require
            precision highp float;
            precision highp sampler3D;
            uniform samplerExternalOES uCamera;
            uniform sampler3D uLut;
            uniform bool uUseLut;
            uniform bool uFlatMonitor;
            uniform float uIntensity;
            uniform float uLutSize;
            uniform vec3 uDomainMin;
            uniform vec3 uDomainMax;
            in vec2 vTexCoord;
            out vec4 fragColor;
            vec3 lookup(vec3 value) {
              vec3 position = clamp((value - uDomainMin) / (uDomainMax - uDomainMin), 0.0, 1.0) * (uLutSize - 1.0);
              ivec3 lower = ivec3(floor(position));
              ivec3 upper = min(lower + ivec3(1), ivec3(int(uLutSize) - 1));
              vec3 amount = fract(position);
              vec3 c00 = mix(texelFetch(uLut, ivec3(lower.x, lower.y, lower.z), 0).rgb, texelFetch(uLut, ivec3(upper.x, lower.y, lower.z), 0).rgb, amount.x);
              vec3 c10 = mix(texelFetch(uLut, ivec3(lower.x, upper.y, lower.z), 0).rgb, texelFetch(uLut, ivec3(upper.x, upper.y, lower.z), 0).rgb, amount.x);
              vec3 c01 = mix(texelFetch(uLut, ivec3(lower.x, lower.y, upper.z), 0).rgb, texelFetch(uLut, ivec3(upper.x, lower.y, upper.z), 0).rgb, amount.x);
              vec3 c11 = mix(texelFetch(uLut, ivec3(lower.x, upper.y, upper.z), 0).rgb, texelFetch(uLut, ivec3(upper.x, upper.y, upper.z), 0).rgb, amount.x);
              return mix(mix(c00, c10, amount.y), mix(c01, c11, amount.y), amount.z);
            }
            void main() {
              vec4 source = texture(uCamera, vTexCoord);
              if (uUseLut && !uFlatMonitor) source.rgb = mix(source.rgb, lookup(source.rgb), uIntensity);
              fragColor = source;
            }
        """
    }
}
