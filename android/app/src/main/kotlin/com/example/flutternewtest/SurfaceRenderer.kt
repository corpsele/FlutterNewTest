package com.example.flutternewtest

import android.graphics.SurfaceTexture
import android.opengl.EGL14
import android.opengl.EGLConfig
import android.opengl.EGLContext
import android.opengl.EGLDisplay
import android.opengl.EGLSurface
import android.opengl.GLES11Ext
import android.opengl.GLES20
import android.opengl.Matrix
import android.util.Log
import android.view.Surface
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer
import android.os.Handler
import android.os.HandlerThread

private const val TAG = "SurfaceRenderer"

class SurfaceRenderer(
    private val outputSurface: Surface,
    private val srcW: Int,
    private val srcH: Int,
    private val rotation: Int,
    private val outW: Int,
    private val outH: Int
) {

    private val lock = Any()

    private var eglDisplay: EGLDisplay = EGL14.EGL_NO_DISPLAY
    private var eglContext: EGLContext = EGL14.EGL_NO_CONTEXT
    private var eglSurface: EGLSurface = EGL14.EGL_NO_SURFACE
    private var eglConfig: EGLConfig? = null

    private var program = 0
    private var texId = 0
    private var aPos = 0
    private var aTexCoord = 0
    private var uMvp = 0
    private var uTex = 0

    private val mvp = FloatArray(16)
    private var quadBuf: FloatBuffer? = null
    private var texBuf: FloatBuffer? = null

    private var surfaceTexture: SurfaceTexture? = null
    private var inputSurface: Surface? = null
    private var frameAvailable = false
    private var released = false
    private var started = false

    private val stLock = Object()

    private var okCount = 0
    private var failCount = 0

    /** 供解码器配置使用的输入 Surface */
    fun getInputSurface(): Surface? = inputSurface

    fun start() {
        synchronized(lock) {
            if (started || released) return
            setupEgl()
            setupGl()
            buildMvp()
            // 初始化完成后把 context 让出去，交给调用线程（解码线程）持有
//            EGL14.eglMakeCurrent(
//                eglDisplay, EGL14.EGL_NO_SURFACE,
//                EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT
//            )
            started = true
            Log.d(TAG, "start done, released current=$released")
        }
    }

    private fun setupEgl() {
        eglDisplay = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
        if (eglDisplay == EGL14.EGL_NO_DISPLAY) {
            throw RuntimeException("eglGetDisplay failed")
        }
        val ver = IntArray(2)
        if (!EGL14.eglInitialize(eglDisplay, ver, 0, ver, 1)) {
            throw RuntimeException("eglInitialize failed err=${EGL14.eglGetError()}")
        }
        val attrs = intArrayOf(
            EGL14.EGL_RED_SIZE, 8,
            EGL14.EGL_GREEN_SIZE, 8,
            EGL14.EGL_BLUE_SIZE, 8,
            EGL14.EGL_ALPHA_SIZE, 8,
            EGL14.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT,
            EGL14.EGL_SURFACE_TYPE, EGL14.EGL_WINDOW_BIT,
            EGL14.EGL_NONE
        )
        val configs = arrayOfNulls<EGLConfig>(1)
        val num = IntArray(1)
        if (!EGL14.eglChooseConfig(eglDisplay, attrs, 0, configs, 0, 1, num, 0) || num[0] == 0) {
            throw RuntimeException("eglChooseConfig failed")
        }
        eglConfig = configs[0]

        val ctxAttrs = intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 2, EGL14.EGL_NONE)
        eglContext = EGL14.eglCreateContext(
            eglDisplay, eglConfig, EGL14.EGL_NO_CONTEXT, ctxAttrs, 0
        )
        if (eglContext == EGL14.EGL_NO_CONTEXT) {
            throw RuntimeException("eglCreateContext failed err=${EGL14.eglGetError()}")
        }

        val surfAttrs = intArrayOf(EGL14.EGL_NONE)
        eglSurface = EGL14.eglCreateWindowSurface(
            eglDisplay, eglConfig, outputSurface, surfAttrs, 0
        )
        if (eglSurface == EGL14.EGL_NO_SURFACE) {
            throw RuntimeException("eglCreateWindowSurface failed err=${EGL14.eglGetError()}")
        }
        if (!EGL14.eglMakeCurrent(eglDisplay, eglSurface, eglSurface, eglContext)) {
            throw RuntimeException("eglMakeCurrent failed err=${EGL14.eglGetError()}")
        }
    }

    private fun setupGl() {
        program = buildProgram(VERTEX_SHADER, FRAGMENT_SHADER)
        aPos = GLES20.glGetAttribLocation(program, "aPosition")
        aTexCoord = GLES20.glGetAttribLocation(program, "aTexCoord")
        uMvp = GLES20.glGetUniformLocation(program, "uMvp")
        uTex = GLES20.glGetUniformLocation(program, "uTexture")

        val tex = IntArray(1)
        GLES20.glGenTextures(1, tex, 0)
        texId = tex[0]
        GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, texId)
        GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES,
            GLES20.GL_TEXTURE_MIN_FILTER, GLES20.GL_LINEAR)
        GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES,
            GLES20.GL_TEXTURE_MAG_FILTER, GLES20.GL_LINEAR)
        GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES,
            GLES20.GL_TEXTURE_WRAP_S, GLES20.GL_CLAMP_TO_EDGE)
        GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES,
            GLES20.GL_TEXTURE_WRAP_T, GLES20.GL_CLAMP_TO_EDGE)

        val st = SurfaceTexture(texId)
        st.setOnFrameAvailableListener {
            synchronized(stLock) {
                frameAvailable = true
                stLock.notifyAll()
            }
        }
        surfaceTexture = st
        inputSurface = Surface(st)
    }

    private fun buildMvp() {
        // 顶点：全屏四边形（NDC）
        val quad = floatArrayOf(
            -1f, -1f,
            1f, -1f,
            -1f,  1f,
            1f,  1f
        )
        quadBuf = ByteBuffer.allocateDirect(quad.size * 4)
            .order(ByteOrder.nativeOrder()).asFloatBuffer().apply {
                put(quad); position(0)
            }

        // 纹理坐标：按旋转 + 宽高比做 letterbox
        val dispW = if (rotation == 90 || rotation == 270) srcH else srcW
        val dispH = if (rotation == 90 || rotation == 270) srcW else srcH

        val fit = minOf(outW.toFloat() / dispW, outH.toFloat() / dispH)
        val w = dispW * fit
        val h = dispH * fit
        val sx = w / outW
        val sy = h / outH

        // 纹理坐标原始范围
        var l = (1f - sx) / 2f
        var r = 1f - l
        var t = (1f - sy) / 2f
        var b = 1f - t

        // 旋转：调整纹理坐标对应关系
        val coords = when (rotation) {
            90 -> floatArrayOf(r, b, r, t, l, b, l, t)
            180 -> floatArrayOf(r, t, l, t, r, b, l, b)
            270 -> floatArrayOf(l, t, l, b, r, t, r, b)
            else -> floatArrayOf(l, b, r, b, l, t, r, t)
        }
        texBuf = ByteBuffer.allocateDirect(coords.size * 4)
            .order(ByteOrder.nativeOrder()).asFloatBuffer().apply {
                put(coords); position(0)
            }

        Matrix.setIdentityM(mvp, 0)
    }

    fun renderFrame(ptsUs: Long) {
        if (released || !started) return
        val st = surfaceTexture ?: return

        if (!EGL14.eglMakeCurrent(eglDisplay, eglSurface, eglSurface, eglContext)) {
            Log.w(TAG, "eglMakeCurrent failed err=${EGL14.eglGetError()}")
            return
        }

        synchronized(lock) {
            synchronized(stLock) {
                if (!frameAvailable) {
                    try {
                        stLock.wait(50)
                    } catch (_: InterruptedException) {}
                }
                if (!frameAvailable) {
                    Log.w(TAG, "frame timeout, skip")
                    return
                }
                frameAvailable = false
            }

            try {
                st.updateTexImage()
            } catch (e: Throwable) {
                Log.w(TAG, "updateTexImage failed", e)
                return
            }

            GLES20.glViewport(0, 0, outW, outH)
            GLES20.glClearColor(0f, 0f, 0f, 1f)
            GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT)

            GLES20.glUseProgram(program)
            GLES20.glActiveTexture(GLES20.GL_TEXTURE0)
            GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, texId)
            GLES20.glUniform1i(uTex, 0)
            GLES20.glUniformMatrix4fv(uMvp, 1, false, mvp, 0)

            GLES20.glEnableVertexAttribArray(aPos)
            GLES20.glVertexAttribPointer(aPos, 2, GLES20.GL_FLOAT, false, 0, quadBuf)
            GLES20.glEnableVertexAttribArray(aTexCoord)
            GLES20.glVertexAttribPointer(aTexCoord, 2, GLES20.GL_FLOAT, false, 0, texBuf)
            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
            GLES20.glDisableVertexAttribArray(aPos)
            GLES20.glDisableVertexAttribArray(aTexCoord)

//            EGL14.eglSwapBuffers(eglDisplay, eglSurface)
            val swapped = EGL14.eglSwapBuffers(eglDisplay, eglSurface)
            okCount++
            if (okCount % 30 == 1) {
                Log.d(TAG, "swap ok=$okCount fail=$failCount err=${EGL14.eglGetError()}")
            }
        }
    }

    fun detachGl() {
        try {
//            EGL14.eglMakeCurrent(
//                eglDisplay, EGL14.EGL_NO_SURFACE,
//                EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT
//            )
            if (!EGL14.eglMakeCurrent(
                    eglDisplay, EGL14.EGL_NO_SURFACE,
                    EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT
                )) {
                failCount++
                Log.w(TAG, "makeCurrent fail #$failCount err=${EGL14.eglGetError()}")
                return
            }

        } catch (_: Throwable) {}
    }

    fun release() {
        synchronized(lock) {
            if (released) return
            released = true
            try { inputSurface?.release() } catch (_: Throwable) {}
            inputSurface = null
            try { surfaceTexture?.release() } catch (_: Throwable) {}
            surfaceTexture = null

            if (eglDisplay != EGL14.EGL_NO_DISPLAY) {
                try {
                    EGL14.eglMakeCurrent(
                        eglDisplay, EGL14.EGL_NO_SURFACE,
                        EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT
                    )
                    if (eglSurface != EGL14.EGL_NO_SURFACE) {
                        EGL14.eglDestroySurface(eglDisplay, eglSurface)
                    }
                    if (eglContext != EGL14.EGL_NO_CONTEXT) {
                        EGL14.eglDestroyContext(eglDisplay, eglContext)
                    }
                    EGL14.eglReleaseThread()
                    EGL14.eglTerminate(eglDisplay)
                } catch (_: Throwable) {}
            }
            eglSurface = EGL14.EGL_NO_SURFACE
            eglContext = EGL14.EGL_NO_CONTEXT
            eglDisplay = EGL14.EGL_NO_DISPLAY

            if (program != 0) {
                try { GLES20.glDeleteProgram(program) } catch (_: Throwable) {}
                program = 0
            }
            if (texId != 0) {
                try { GLES20.glDeleteTextures(1, intArrayOf(texId), 0) } catch (_: Throwable) {}
                texId = 0
            }
        }
    }

    private fun buildProgram(vs: String, fs: String): Int {
        val v = compileShader(GLES20.GL_VERTEX_SHADER, vs)
        val f = compileShader(GLES20.GL_FRAGMENT_SHADER, fs)
        val p = GLES20.glCreateProgram()
        GLES20.glAttachShader(p, v)
        GLES20.glAttachShader(p, f)
        GLES20.glLinkProgram(p)
        val ok = IntArray(1)
        GLES20.glGetProgramiv(p, GLES20.GL_LINK_STATUS, ok, 0)
        if (ok[0] != GLES20.GL_TRUE) {
            val log = GLES20.glGetProgramInfoLog(p)
            GLES20.glDeleteProgram(p)
            throw RuntimeException("link failed: $log")
        }
        GLES20.glDeleteShader(v)
        GLES20.glDeleteShader(f)
        return p
    }

    private fun compileShader(type: Int, src: String): Int {
        val s = GLES20.glCreateShader(type)
        GLES20.glShaderSource(s, src)
        GLES20.glCompileShader(s)
        val ok = IntArray(1)
        GLES20.glGetShaderiv(s, GLES20.GL_COMPILE_STATUS, ok, 0)
        if (ok[0] != GLES20.GL_TRUE) {
            val log = GLES20.glGetShaderInfoLog(s)
            GLES20.glDeleteShader(s)
            throw RuntimeException("compile failed: $log")
        }
        return s
    }

    companion object {
        private const val VERTEX_SHADER = """
            attribute vec4 aPosition;
            attribute vec2 aTexCoord;
            uniform mat4 uMvp;
            varying vec2 vTexCoord;
            void main() {
                gl_Position = uMvp * aPosition;
                vTexCoord = aTexCoord;
            }
        """

        private const val FRAGMENT_SHADER = """
            #extension GL_OES_EGL_image_external : require
            precision mediump float;
            varying vec2 vTexCoord;
            uniform samplerExternalOES uTexture;
            void main() {
                gl_FragColor = texture2D(uTexture, vTexCoord);
            }
        """
    }
}