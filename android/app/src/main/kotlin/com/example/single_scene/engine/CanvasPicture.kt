package com.example.single_scene.engine

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.opengl.GLES30
import android.opengl.GLUtils
import kotlin.math.ceil

/**
 * Something drawn by Android into a texture. Its size is given in [UNITS] of
 * the frame's height, so it looks alike at every output size.
 */
abstract class CanvasPicture(
    private val width: Float,
    private val height: Float,
    private val frameWidth: Int,
    private val frameHeight: Int,
) : Picture, AutoCloseable {
    private val bitmap: Bitmap
    private val factor: Float
    private var shown = -1

    override val textures = IntArray(1)
    override val yuvToRgb = FloatArray(9)
    override val yuvOffset = FloatArray(3)
    override val crop = floatArrayOf(0f, 0f, 1f, 1f)
    final override val codedWidth: Int
    final override val codedHeight: Int
    override val rotation = 0
    override val storage = Storage.RGB

    /** Size as a part of the frame. */
    val across get() = width / UNITS * frameHeight / frameWidth
    val down get() = height / UNITS

    init {
        // Twice the needed pixels, so it stays sharp when enlarged.
        val limit = 4096f
        factor = minOf(2 * frameHeight / UNITS, limit / width, limit / height)
        codedWidth = ceil(width * factor).toInt().coerceAtLeast(1)
        codedHeight = ceil(height * factor).toInt().coerceAtLeast(1)
        bitmap = Bitmap.createBitmap(codedWidth, codedHeight, Bitmap.Config.ARGB_8888)
        GLES30.glGenTextures(1, textures, 0)
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, textures[0])
        for ((name, value) in listOf(
            GLES30.GL_TEXTURE_WRAP_S to GLES30.GL_CLAMP_TO_EDGE,
            GLES30.GL_TEXTURE_WRAP_T to GLES30.GL_CLAMP_TO_EDGE,
            GLES30.GL_TEXTURE_MIN_FILTER to GLES30.GL_LINEAR_MIPMAP_LINEAR,
            GLES30.GL_TEXTURE_MAG_FILTER to GLES30.GL_LINEAR,
        )) {
            GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, name, value)
        }
    }

    /** What to draw when this [part] is visible, so it is drawn again only if that changes. */
    protected abstract fun steps(part: Double): Int

    protected abstract fun draw(canvas: Canvas, steps: Int)

    /** Shows this part of it, from 0 to 1. */
    fun reveal(part: Double) {
        val steps = steps(part)
        if (steps == shown) return
        bitmap.eraseColor(Color.TRANSPARENT)
        val canvas = Canvas(bitmap)
        canvas.scale(factor, factor)
        draw(canvas, steps)
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, textures[0])
        GLUtils.texImage2D(GLES30.GL_TEXTURE_2D, 0, bitmap, 0)
        GLES30.glGenerateMipmap(GLES30.GL_TEXTURE_2D)
        shown = steps
    }

    override fun close() {
        GLES30.glDeleteTextures(1, textures, 0)
        bitmap.recycle()
    }

    companion object {
        const val UNITS = 1000f
    }
}
