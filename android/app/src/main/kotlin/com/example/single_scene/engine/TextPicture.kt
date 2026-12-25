package com.example.single_scene.engine

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Typeface
import android.opengl.GLES30
import android.opengl.GLUtils
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import kotlin.math.ceil

/** Words and their style. See TextContent in text.dart. */
data class TextStyle(
    val text: String,
    val family: String = "sans-serif",
    /** Height of a line, as a part of the frame's height. */
    val size: Float = 0.06f,
    val color: String = "#FFFFFF",
    val bold: Boolean = true,
    val italic: Boolean = false,
    val align: String = "center",
    val outline: Float = 0f,
    val outlineColor: String = "#000000",
    val shadow: Boolean = true,
    val background: String? = null,
    val motionIn: String = "none",
    val motionOut: String = "none",
) {
    companion object {
        fun from(map: Map<*, *>?): TextStyle? = map?.let {
            TextStyle(
                text = it["text"] as String,
                family = it["family"] as String,
                size = (it["size"] as Number).toFloat(),
                color = it["color"] as String,
                bold = it["bold"] as Boolean,
                italic = it["italic"] as Boolean,
                align = it["align"] as String,
                outline = (it["outline"] as Number).toFloat(),
                outlineColor = it["outlineColor"] as String,
                shadow = it["shadow"] as Boolean,
                background = it["background"] as String?,
                motionIn = it["motionIn"] as String,
                motionOut = it["motionOut"] as String,
            )
        }
    }
}

/**
 * Measures and draws text in units of a thousandth of the frame's height. The
 * units are the same at every output size, so lines always break alike.
 */
class TextLayout(private val style: TextStyle, frameAspect: Float) {
    private val paint = TextPaint(Paint.ANTI_ALIAS_FLAG or Paint.SUBPIXEL_TEXT_FLAG or Paint.LINEAR_TEXT_FLAG)
    private val layout: StaticLayout
    private val padding: Float
    private val left: Float

    /** Including room for the outline, shadow and background. */
    val width: Float
    val height: Float

    init {
        val face = (if (style.bold) Typeface.BOLD else 0) or (if (style.italic) Typeface.ITALIC else 0)
        paint.typeface = Typeface.create(style.family, face)
        paint.textSize = style.size * UNITS
        val room = (0.9f * frameAspect * UNITS).toInt().coerceAtLeast(1)
        layout = StaticLayout.Builder.obtain(style.text, 0, style.text.length, paint, room)
            .setAlignment(
                when (style.align) {
                    "left" -> Layout.Alignment.ALIGN_NORMAL
                    "right" -> Layout.Alignment.ALIGN_OPPOSITE
                    else -> Layout.Alignment.ALIGN_CENTER
                },
            )
            .setIncludePad(false)
            .build()
        val lines = 0 until layout.lineCount
        padding = paint.textSize * 0.35f
        left = lines.minOf { layout.getLineLeft(it) }
        width = lines.maxOf { layout.getLineRight(it) } - left + 2 * padding
        height = layout.height + 2 * padding
    }

    /** Draws the first [count] characters. The background is always whole. */
    fun draw(canvas: Canvas, count: Int) {
        style.background?.let {
            paint.color = Color.parseColor(it)
            val radius = padding * 0.6f
            canvas.drawRoundRect(0f, 0f, width, height, radius, radius, paint)
        }
        if (count <= 0) return
        canvas.save()
        canvas.translate(padding - left, padding)
        if (count < style.text.length) canvas.clipPath(upTo(count))
        if (style.outline > 0) {
            paint.style = Paint.Style.STROKE
            paint.strokeJoin = Paint.Join.ROUND
            paint.strokeWidth = paint.textSize * 0.25f * style.outline
            paint.color = Color.parseColor(style.outlineColor)
            layout.draw(canvas)
            paint.style = Paint.Style.FILL
        }
        if (style.shadow) {
            paint.setShadowLayer(paint.textSize * 0.12f, 0f, paint.textSize * 0.04f, 0xB0000000.toInt())
        }
        paint.color = Color.parseColor(style.color)
        layout.draw(canvas)
        paint.clearShadowLayer()
        canvas.restore()
    }

    private fun upTo(count: Int) = Path().apply {
        val line = layout.getLineForOffset(count)
        val far = 10_000f
        if (line > 0) addRect(-far, -far, far, layout.getLineTop(line).toFloat(), Path.Direction.CW)
        addRect(
            -far, if (line > 0) layout.getLineTop(line).toFloat() else -far,
            layout.getPrimaryHorizontal(count), layout.getLineBottom(line).toFloat(), Path.Direction.CW,
        )
    }

    companion object {
        const val UNITS = 1000f
    }
}

/** Text in a texture, sharp for a frame of the given size. */
class TextPicture(
    private val style: TextStyle,
    private val frameWidth: Int,
    private val frameHeight: Int,
) : Picture, AutoCloseable {
    private val layout = TextLayout(style, frameWidth.toFloat() / frameHeight)
    private val bitmap: Bitmap
    private val factor: Float
    private var shown = -1

    override val textures = IntArray(1)
    override val yuvToRgb = FloatArray(9)
    override val yuvOffset = FloatArray(3)
    override val crop = floatArrayOf(0f, 0f, 1f, 1f)
    override val codedWidth: Int
    override val codedHeight: Int
    override val rotation = 0
    override val isRgb = true

    /** Size as a part of the frame. */
    val across get() = layout.width / TextLayout.UNITS * frameHeight / frameWidth
    val down get() = layout.height / TextLayout.UNITS

    init {
        // Twice the needed pixels, so it stays sharp when enlarged.
        val limit = 4096f
        factor = minOf(
            2 * frameHeight / TextLayout.UNITS, limit / layout.width, limit / layout.height,
        )
        codedWidth = ceil(layout.width * factor).toInt().coerceAtLeast(1)
        codedHeight = ceil(layout.height * factor).toInt().coerceAtLeast(1)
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

    /** Shows this part of the characters, from 0 to 1. */
    fun reveal(part: Double) {
        val count = Math.round(style.text.length * part).toInt().coerceIn(0, style.text.length)
        if (count == shown) return
        bitmap.eraseColor(Color.TRANSPARENT)
        val canvas = Canvas(bitmap)
        canvas.scale(factor, factor)
        layout.draw(canvas, count)
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, textures[0])
        GLUtils.texImage2D(GLES30.GL_TEXTURE_2D, 0, bitmap, 0)
        GLES30.glGenerateMipmap(GLES30.GL_TEXTURE_2D)
        shown = count
    }

    override fun close() {
        GLES30.glDeleteTextures(1, textures, 0)
        bitmap.recycle()
    }
}
