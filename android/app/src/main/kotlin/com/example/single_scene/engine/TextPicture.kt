package com.example.single_scene.engine

import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Typeface
import android.graphics.fonts.Font
import android.graphics.fonts.FontFamily
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import java.io.File

/** Words and their style. See TextContent in text.dart. */
data class TextStyle(
    val text: String,
    val family: String = "sans-serif",
    /** A font file, used instead of [family]. */
    val fontPath: String? = null,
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
                fontPath = it["fontPath"] as String?,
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
        paint.typeface = style.fontPath?.let(::fontOf) ?: Typeface.create(style.family, face)
        if (style.fontPath != null) {
            // One file has one weight, so the rest is made from it.
            paint.isFakeBoldText = style.bold
            paint.textSkewX = if (style.italic) -0.25f else 0f
        }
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
        const val UNITS = CanvasPicture.UNITS

        /** Throws if the file is not a font. Missing letters come from the phone. */
        fun fontOf(path: String): Typeface =
            Typeface.CustomFallbackBuilder(FontFamily.Builder(Font.Builder(File(path)).build()).build())
                .setSystemFallback("sans-serif")
                .build()
    }
}

/** Text in a texture, sharp for a frame of the given size. */
class TextPicture(private val style: TextStyle, private val layout: TextLayout, frameWidth: Int, frameHeight: Int) :
    CanvasPicture(layout.width, layout.height, frameWidth, frameHeight) {
    constructor(style: TextStyle, frameWidth: Int, frameHeight: Int) :
        this(style, TextLayout(style, frameWidth.toFloat() / frameHeight), frameWidth, frameHeight)

    override fun steps(part: Double) =
        Math.round(style.text.length * part).toInt().coerceIn(0, style.text.length)

    override fun draw(canvas: Canvas, steps: Int) = layout.draw(canvas, steps)
}
