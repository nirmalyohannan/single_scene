package com.example.single_scene.engine

import android.opengl.EGL14
import android.opengl.EGLConfig
import android.opengl.EGLContext
import android.opengl.EGLDisplay
import android.opengl.EGLExt
import android.opengl.EGLSurface
import android.view.Surface

/**
 * An OpenGL ES 3 context. Use it from one thread only. With [hdr], its windows
 * take 10 bits. They do not say which colours those are: the encoder is told, and
 * a window that says HLG makes it use levels that few players expect.
 */
class GlContext(private val hdr: Boolean = false) : AutoCloseable {
    private val display: EGLDisplay = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
    private val config: EGLConfig
    private val context: EGLContext
    private val idle: EGLSurface

    init {
        val version = IntArray(2)
        check(EGL14.eglInitialize(display, version, 0, version, 1)) { eglError("initialize") }
        val bits = if (hdr) 10 else 8
        val attributes = intArrayOf(
            EGL14.EGL_RED_SIZE, bits, EGL14.EGL_GREEN_SIZE, bits, EGL14.EGL_BLUE_SIZE, bits,
            EGL14.EGL_ALPHA_SIZE, if (hdr) 2 else 8,
            EGL14.EGL_RENDERABLE_TYPE, EGLExt.EGL_OPENGL_ES3_BIT_KHR,
            EGL14.EGL_SURFACE_TYPE, EGL14.EGL_WINDOW_BIT or EGL14.EGL_PBUFFER_BIT,
            // Phones offer 10 bits without this, and encoders still take them.
            EGL_RECORDABLE_ANDROID, if (hdr) EGL_DONT_CARE else 1,
            EGL14.EGL_NONE,
        )
        val configs = arrayOfNulls<EGLConfig>(1)
        val count = IntArray(1)
        check(
            EGL14.eglChooseConfig(display, attributes, 0, configs, 0, 1, count, 0) && count[0] > 0,
        ) { eglError("choose config") }
        config = configs[0]!!
        context = EGL14.eglCreateContext(
            display, config, EGL14.EGL_NO_CONTEXT,
            intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 3, EGL14.EGL_NONE), 0,
        )
        check(context != EGL14.EGL_NO_CONTEXT) { eglError("create context") }
        idle = EGL14.eglCreatePbufferSurface(
            display, config,
            intArrayOf(EGL14.EGL_WIDTH, 1, EGL14.EGL_HEIGHT, 1, EGL14.EGL_NONE), 0,
        )
        makeCurrent(idle)
    }

    fun createWindow(surface: Surface): EGLSurface {
        val window = EGL14.eglCreateWindowSurface(display, config, surface, intArrayOf(EGL14.EGL_NONE), 0)
        check(window != EGL14.EGL_NO_SURFACE) { eglError("create window") }
        return window
    }

    fun makeCurrent(surface: EGLSurface) =
        check(EGL14.eglMakeCurrent(display, surface, surface, context)) { eglError("make current") }

    /** Shows the frame. An encoder uses [timeNs] as the frame's timestamp. */
    fun present(surface: EGLSurface, timeNs: Long) {
        EGLExt.eglPresentationTimeANDROID(display, surface, timeNs)
        check(EGL14.eglSwapBuffers(display, surface)) { eglError("present") }
    }

    fun destroyWindow(surface: EGLSurface) {
        makeCurrent(idle)
        EGL14.eglDestroySurface(display, surface)
    }

    override fun close() {
        EGL14.eglMakeCurrent(
            display, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT,
        )
        EGL14.eglDestroySurface(display, idle)
        EGL14.eglDestroyContext(display, context)
        EGL14.eglReleaseThread()
    }

    private fun eglError(step: String) =
        "EGL $step failed: 0x${Integer.toHexString(EGL14.eglGetError())}"

    private companion object {
        const val EGL_RECORDABLE_ANDROID = 0x3142
        const val EGL_DONT_CARE = -1
    }
}
