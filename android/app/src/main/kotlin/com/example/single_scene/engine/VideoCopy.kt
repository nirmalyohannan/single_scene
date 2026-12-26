package com.example.single_scene.engine

import android.graphics.SurfaceTexture
import android.opengl.GLES11Ext
import android.opengl.GLES30
import android.os.Handler
import android.os.HandlerThread
import android.view.Surface
import java.util.concurrent.Semaphore
import java.util.concurrent.TimeUnit

/**
 * Receives frames from a decoder and copies their Y, U and V, exactly as they
 * are in the file, into ordinary textures. Everything stays on the graphics chip.
 */
class VideoCopy : AutoCloseable {
    private val source = IntArray(1)
    private val target = IntArray(1)
    private var program = 0
    private val arrived = Semaphore(0)

    // Not tied to a drawing thread yet, so another one can start the decoder.
    private val texture = SurfaceTexture(false)

    /** Where the decoder puts its frames. */
    val surface = Surface(texture)

    init {
        texture.setOnFrameAvailableListener({ arrived.release() }, listener)
    }

    private fun attach() {
        program = Compositor.program(VERTEX, FRAGMENT)
        GLES30.glGenTextures(1, source, 0)
        texture.attachToGLContext(source[0])
        GLES30.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, source[0])
        for ((name, value) in listOf(
            GLES30.GL_TEXTURE_WRAP_S to GLES30.GL_CLAMP_TO_EDGE,
            GLES30.GL_TEXTURE_WRAP_T to GLES30.GL_CLAMP_TO_EDGE,
            GLES30.GL_TEXTURE_MIN_FILTER to GLES30.GL_LINEAR,
            GLES30.GL_TEXTURE_MAG_FILTER to GLES30.GL_LINEAR,
        )) {
            GLES30.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, name, value)
        }
        GLES30.glGenFramebuffers(1, target, 0)
    }

    /** Copies the frame that the decoder has just released to [surface]. */
    fun into(image: Int, left: Int, top: Int, width: Int, height: Int) {
        check(arrived.tryAcquire(5, TimeUnit.SECONDS)) { "The decoder gave no picture" }
        if (program == 0) attach()
        texture.updateTexImage()
        GLES30.glBindFramebuffer(GLES30.GL_FRAMEBUFFER, target[0])
        GLES30.glFramebufferTexture2D(
            GLES30.GL_FRAMEBUFFER, GLES30.GL_COLOR_ATTACHMENT0, GLES30.GL_TEXTURE_2D, image, 0,
        )
        GLES30.glViewport(0, 0, width, height)
        GLES30.glDisable(GLES30.GL_BLEND)
        GLES30.glUseProgram(program)
        GLES30.glActiveTexture(GLES30.GL_TEXTURE0)
        GLES30.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, source[0])
        GLES30.glUniform1i(GLES30.glGetUniformLocation(program, "uVideo"), 0)
        GLES30.glUniform4f(
            GLES30.glGetUniformLocation(program, "uPart"),
            left.toFloat(), top.toFloat(), (left + width).toFloat(), (top + height).toFloat(),
        )
        GLES30.glDrawArrays(GLES30.GL_TRIANGLES, 0, 3)
        Compositor.checkGl("copy of the video")
    }

    /** On the drawing thread. The rest can be closed anywhere. */
    fun detach() {
        if (program == 0) return
        texture.detachFromGLContext()
        GLES30.glDeleteTextures(1, source, 0)
        GLES30.glDeleteFramebuffers(1, target, 0)
        GLES30.glDeleteProgram(program)
    }

    override fun close() {
        surface.release()
        texture.release()
    }

    companion object {
        private val listener by lazy { Handler(HandlerThread("Frames").apply { start() }.looper) }

        /** Set by the first call on a drawing thread. */
        val isSupported by lazy { GLES30.glGetString(GLES30.GL_EXTENSIONS).contains("GL_EXT_YUV_target") }

        /** One triangle that covers everything. */
        private const val VERTEX = """#version 300 es
void main() {
  gl_Position = vec4(gl_VertexID == 1 ? 3.0 : -1.0, gl_VertexID == 2 ? 3.0 : -1.0, 0.0, 1.0);
}"""
        private const val FRAGMENT = """#version 300 es
#extension GL_EXT_YUV_target : require
precision highp float;
uniform __samplerExternal2DY2YEXT uVideo;
uniform vec4 uPart;
out vec4 color;
void main() {
  vec2 size = vec2(textureSize(uVideo, 0));
  vec2 p = gl_FragCoord.xy + uPart.xy;
  // The chip knows where chroma sits. Only the padding outside must stay out.
  vec2 q = vec2(clamp(p.x, uPart.x + 1.0, uPart.z - 1.0), clamp(p.y, uPart.y + 1.0, uPart.w - 1.0));
  color = vec4(texture(uVideo, p / size).r, texture(uVideo, q / size).gb, 1.0);
}"""
    }
}
