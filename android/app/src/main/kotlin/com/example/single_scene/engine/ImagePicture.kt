package com.example.single_scene.engine

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.opengl.GLES30
import android.opengl.GLUtils

/** A still image in a texture. */
class ImagePicture(path: String) : Picture, AutoCloseable {
    override val textures = IntArray(1)
    override val yuvToRgb = FloatArray(9)
    override val yuvOffset = FloatArray(3)
    override val crop = floatArrayOf(0f, 0f, 1f, 1f)
    override val codedWidth: Int
    override val codedHeight: Int
    override val rotation = imageRotation(path)
    override val storage = Storage.RGB

    init {
        val limit = IntArray(1)
        GLES30.glGetIntegerv(GLES30.GL_MAX_TEXTURE_SIZE, limit, 0)
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(path, options)
        options.inJustDecodeBounds = false
        options.inPreferredConfig = Bitmap.Config.ARGB_8888
        options.inSampleSize = 1
        while (maxOf(options.outWidth, options.outHeight) / options.inSampleSize > limit[0]) {
            options.inSampleSize *= 2
        }
        val bitmap = requireNotNull(BitmapFactory.decodeFile(path, options)) { "Cannot read $path" }
        codedWidth = bitmap.width
        codedHeight = bitmap.height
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
        GLUtils.texImage2D(GLES30.GL_TEXTURE_2D, 0, bitmap, 0)
        GLES30.glGenerateMipmap(GLES30.GL_TEXTURE_2D)
        bitmap.recycle()
    }

    override fun close() = GLES30.glDeleteTextures(1, textures, 0)
}
