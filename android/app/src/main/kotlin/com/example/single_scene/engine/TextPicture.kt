package com.example.single_scene.engine

import android.content.res.AssetManager
import android.graphics.BlurMaskFilter
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Typeface
import android.graphics.fonts.Font
import android.graphics.fonts.FontFamily
import android.icu.text.BreakIterator
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import java.io.File
import java.util.concurrent.ConcurrentHashMap

/** Words and their style. See TextContent in text.dart. */
data class TextStyle(
    val text: String,
    val family: String = "sans-serif",
    /** A font file, used instead of [family]. */
    val fontPath: String? = null,
    /** Whether that file has letters of every weight. */
    val fontWeighted: Boolean = false,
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
    /** How long appearing and leaving take. */
    val motionUs: Long = 400_000,
    /** The colour of the word that is being said. */
    val highlight: String? = null,
    /** When each word is said, on the clip's footage clock. */
    val wordStartsUs: List<Long> = emptyList(),
) {
    companion object {
        fun from(map: Map<*, *>?): TextStyle? = map?.let {
            TextStyle(
                text = it["text"] as String,
                family = it["family"] as String,
                fontPath = it["fontPath"] as String?,
                fontWeighted = it["fontWeighted"] as Boolean? ?: false,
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
                motionUs = (((it["motionLength"] as Number?)?.toDouble() ?: 0.4) * 1_000_000).toLong(),
                highlight = it["highlight"] as String?,
                wordStartsUs = (it["wordStartsUs"] as List<*>?)?.map { v -> (v as Number).toLong() } ?: emptyList(),
            )
        }
    }
}

/** What a text shows at one moment. Equal ones look the same. */
data class TextLook(
    /** Only this many characters are there, as while typing. */
    val count: Int,
    /** How words or letters come one by one, or null if they are all there. */
    val pieces: String? = null,
    /** How far that is, from 0 to [STEPS]. */
    val step: Int = STEPS,
    /** The word in the colour of [TextStyle.highlight], or -1. */
    val word: Int = -1,
    /** How far out of focus it is, from 0 to [STEPS]. */
    val blur: Int = 0,
) {
    companion object {
        const val STEPS = 240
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

    /** Words and letters, each from its first character to the one after its last. */
    val words = wordsOf(style.text)
    private val letters by lazy { lettersOf(style.text) }

    init {
        val face = (if (style.bold) Typeface.BOLD else 0) or (if (style.italic) Typeface.ITALIC else 0)
        paint.typeface = style.fontPath?.let { fontOf(it, if (!style.fontWeighted) 0 else if (style.bold) 700 else 400) }
            ?: Typeface.create(style.family, face)
        if (style.fontPath != null) {
            // Most files have one weight, so the rest is made from it.
            paint.isFakeBoldText = style.bold && !style.fontWeighted
            paint.textSkewX = if (style.italic) -0.25f else 0f
        }
        paint.textSize = style.size * UNITS
        val room = (0.9f * frameAspect * UNITS).toInt().coerceAtLeast(1)
        fun lay(alignment: Layout.Alignment) =
            StaticLayout.Builder.obtain(style.text, 0, style.text.length, paint, room)
                .setAlignment(alignment)
                .setIncludePad(false)
                .build()
        val first = lay(if (style.align == "center") Layout.Alignment.ALIGN_CENTER else Layout.Alignment.ALIGN_NORMAL)
        // "Normal" is the right side for scripts that are written from there.
        val normal = if (first.getParagraphDirection(0) == Layout.DIR_RIGHT_TO_LEFT) "right" else "left"
        layout = if (style.align == "center" || style.align == normal) first else lay(Layout.Alignment.ALIGN_OPPOSITE)
        val lines = 0 until layout.lineCount
        padding = paint.textSize * 0.35f
        left = lines.minOf { layout.getLineLeft(it) }
        width = lines.maxOf { layout.getLineRight(it) } - left + 2 * padding
        height = layout.height + 2 * padding
    }

    /** The background is always whole. */
    fun draw(canvas: Canvas, look: TextLook) {
        style.background?.let {
            paint.color = Color.parseColor(it)
            val radius = padding * 0.6f
            canvas.drawRoundRect(0f, 0f, width, height, radius, radius, paint)
        }
        if (look.count <= 0) return
        canvas.save()
        canvas.translate(padding - left, padding)
        if (look.count < style.text.length) canvas.clipPath(upTo(look.count))
        if (look.blur > 0) {
            // More would not fit beside the words.
            val radius = padding * 0.8f * look.blur / TextLook.STEPS
            paint.maskFilter = BlurMaskFilter(maxOf(radius, 0.1f), BlurMaskFilter.Blur.NORMAL)
        }
        if (look.pieces == null || look.step >= TextLook.STEPS) drawAll(canvas, look.word)
        else drawPieces(canvas, look)
        paint.maskFilter = null
        canvas.restore()
    }

    private fun drawPieces(canvas: Canvas, look: TextLook) {
        val pieces = if (look.pieces == "letters") letters else words
        // Each takes as long as four of the steps between them, so they overlap.
        val length = pieces.size - 1 + OVERLAP
        val now = look.step.toFloat() / TextLook.STEPS * length
        for ((i, piece) in pieces.withIndex()) {
            val t = ((now - i) / OVERLAP).coerceIn(0f, 1f)
            if (t <= 0) break
            val box = boxOf(piece)
            canvas.save()
            if (t < 1) {
                val rest = (1 - t) * (1 - t)
                when (look.pieces) {
                    "letters" -> canvas.translate(0f, paint.textSize * 0.3f * rest)
                    "wordsPop" -> popped(t).let { canvas.scale(it, it, box.centerX(), box.centerY()) }
                }
                canvas.saveLayerAlpha(box, (255 * minOf(1f, t * if (look.pieces == "wordsPop") 2f else 1f)).toInt())
            }
            canvas.clipRect(box)
            drawAll(canvas, look.word)
            if (t < 1) canvas.restore()
            canvas.restore()
        }
    }

    private fun drawAll(canvas: Canvas, word: Int) {
        if (style.outline > 0) {
            paint.style = Paint.Style.STROKE
            paint.strokeJoin = Paint.Join.ROUND
            paint.strokeWidth = paint.textSize * 0.25f * style.outline
            paint.color = Color.parseColor(style.outlineColor)
            layout.draw(canvas)
            paint.style = Paint.Style.FILL
        }
        val lit = words.getOrNull(word)?.takeIf { style.highlight != null }?.let(::boxOf)
        canvas.save()
        lit?.let(canvas::clipOutRect)
        drawFilled(canvas, style.color)
        canvas.restore()
        if (lit != null) {
            canvas.save()
            canvas.clipRect(lit)
            drawFilled(canvas, style.highlight!!)
            canvas.restore()
        }
    }

    private fun drawFilled(canvas: Canvas, color: String) {
        if (style.shadow) {
            paint.setShadowLayer(paint.textSize * 0.12f, 0f, paint.textSize * 0.04f, 0xB0000000.toInt())
        }
        paint.color = Color.parseColor(color)
        layout.draw(canvas)
        paint.clearShadowLayer()
    }

    /** Around some characters of one line. Text can run in both directions within it. */
    private fun boxOf(piece: IntRange): RectF {
        val line = layout.getLineForOffset(piece.first)
        val path = Path()
        layout.getSelectionPath(piece.first, minOf(piece.last + 1, layout.getLineEnd(line)), path)
        val box = RectF()
        path.computeBounds(box, true)
        // Up to half of the space beside a word, and a line's edges as far as they go.
        val space = paint.measureText(" ") / 2
        val far = padding * 2
        fun open(offset: Int) = offset < 0 || offset >= style.text.length || style.text[offset].isWhitespace()
        val before = open(piece.first - 1)
        val after = open(piece.last + 1)
        val leftOpen = if (layout.isRtlCharAt(piece.first)) after else before
        val rightOpen = if (layout.isRtlCharAt(piece.first)) before else after
        if (leftOpen) box.left -= if (box.left <= layout.getLineLeft(line) + 1) far else space
        if (rightOpen) box.right += if (box.right >= layout.getLineRight(line) - 1) far else space
        if (line == 0) box.top -= far
        if (line == layout.lineCount - 1) box.bottom += far
        return box
    }

    private fun upTo(count: Int) = Path().apply {
        val line = layout.getLineForOffset(count)
        val far = 10_000f
        val top = if (line > 0) layout.getLineTop(line).toFloat() else -far
        val bottom = layout.getLineBottom(line).toFloat()
        if (line > 0) addRect(-far, -far, far, top, Path.Direction.CW)
        val until = layout.getPrimaryHorizontal(count)
        if (layout.getParagraphDirection(line) == Layout.DIR_RIGHT_TO_LEFT) {
            addRect(until, top, far, bottom, Path.Direction.CW)
        } else {
            addRect(-far, top, until, bottom, Path.Direction.CW)
        }
    }

    companion object {
        const val UNITS = CanvasPicture.UNITS
        private const val OVERLAP = 4f
        private const val ASSET = "asset:"

        /** The app's own files. Set before a font of the app is used. */
        lateinit var assets: AssetManager
        private val appFonts = ConcurrentHashMap<String, Typeface>()

        /** [weight] is for files with letters of every weight. Throws if the file is not a font. Missing letters come from the phone. */
        fun fontOf(path: String, weight: Int = 0): Typeface {
            if (!path.startsWith(ASSET)) return withFallback(Font.Builder(File(path)))
            return appFonts.getOrPut("$weight $path") {
                val file = Font.Builder(assets, path.removePrefix(ASSET))
                withFallback(if (weight > 0) file.setFontVariationSettings("'wght' $weight").setWeight(weight) else file)
            }
        }

        private fun withFallback(font: Font.Builder): Typeface =
            Typeface.CustomFallbackBuilder(FontFamily.Builder(font.build()).build())
                .setSystemFallback("sans-serif")
                .build()

        /** Grows a little too far, then settles. */
        fun popped(t: Float): Float {
            val u = t - 1
            return 1 + 2.7f * u * u * u + 1.7f * u * u
        }

        /** What is between spaces, as in text.dart. Scripts without spaces are split by a dictionary. */
        fun wordsOf(text: String): List<IntRange> = Regex("\\S+").findAll(text).flatMap { match ->
            if (match.value.none { needsDictionary(it) }) return@flatMap listOf(match.range)
            val found = ArrayList<IntRange>()
            val breaks = BreakIterator.getWordInstance()
            breaks.setText(match.value)
            var from = breaks.first()
            while (true) {
                val to = breaks.next()
                if (to == BreakIterator.DONE) break
                val piece = match.range.first + from until match.range.first + to
                // A full stop stays with the word before it.
                if (found.isNotEmpty() && breaks.ruleStatus == BreakIterator.WORD_NONE) {
                    found[found.lastIndex] = found.last().first..piece.last
                } else {
                    found += piece
                }
                from = to
            }
            found
        }.toList()

        private fun needsDictionary(c: Char) = when (Character.UnicodeScript.of(c.code)) {
            Character.UnicodeScript.HAN, Character.UnicodeScript.HIRAGANA, Character.UnicodeScript.KATAKANA,
            Character.UnicodeScript.THAI, Character.UnicodeScript.LAO, Character.UnicodeScript.KHMER,
            Character.UnicodeScript.MYANMAR,
            -> true
            else -> false
        }

        /** What people see as one letter, which can be several characters. */
        fun lettersOf(text: String): List<IntRange> {
            val breaks = BreakIterator.getCharacterInstance()
            breaks.setText(text)
            return buildList {
                var from = breaks.first()
                while (true) {
                    val to = breaks.next()
                    if (to == BreakIterator.DONE) break
                    if (!text.substring(from, to).isBlank()) add(from until to)
                    from = to
                }
            }
        }
    }
}

/** Text in a texture, sharp for a frame of the given size. */
class TextPicture(private val style: TextStyle, private val layout: TextLayout, frameWidth: Int, frameHeight: Int) :
    CanvasPicture(layout.width, layout.height, frameWidth, frameHeight) {
    constructor(style: TextStyle, frameWidth: Int, frameHeight: Int) :
        this(style, TextLayout(style, frameWidth.toFloat() / frameHeight), frameWidth, frameHeight)

    /** Shows it as it is at one moment. */
    fun show(look: TextLook) = redraw(look) { layout.draw(it, look) }

    /** The whole text at [clip]'s moment [timeUs], and where its motion takes it. */
    fun move(clip: SceneClip, timeUs: Long, look: LayerLook): LayerLook {
        val length = minOf(style.motionUs, clip.durationUs / 2).toDouble()
        var next = look
        var shown = TextLook(style.text.length, word = said(clip, timeUs))
        for ((motion, time, sign) in listOf(
            Triple(style.motionIn, timeUs - clip.startUs, -1),
            Triple(style.motionOut, clip.startUs + clip.durationUs - timeUs, 1),
        )) {
            // Typing takes as long as the words need, within half of the clip.
            val full = if (motion == "type") {
                minOf(style.text.length * TYPE_US, clip.durationUs / 2).toDouble()
            } else length
            val t = (time / full).coerceIn(0.0, 1.0)
            if (motion == "none" || t >= 1) continue
            val part = t.toFloat()
            val eased = 1 - (1 - part) * (1 - part)
            when (motion) {
                "type" -> shown = shown.copy(
                    count = minOf(shown.count, Math.round(style.text.length * t).toInt().coerceIn(0, style.text.length)),
                )
                "fade" -> next = next.copy(opacity = next.opacity * part)
                "rise" -> next = next.copy(
                    opacity = next.opacity * eased, top = next.top + 0.04f * (1 - eased),
                )
                "pop" -> next = resized(next, TextLayout.popped(part)).copy(opacity = next.opacity * minOf(1f, eased * 2))
                "zoom" -> next = resized(next, 1 + 1.5f * (1 - eased)).copy(opacity = next.opacity * eased)
                "slide" -> next = next.copy(
                    opacity = next.opacity * minOf(1f, part * 3),
                    // From outside the frame, slowing down.
                    left = next.left + sign * (if (sign < 0) next.left + next.width else 1 - next.left) *
                        (1 - part) * (1 - part) * (1 - part),
                )
                "bounce" -> next = next.copy(
                    opacity = next.opacity * minOf(1f, part * 4), top = next.top - 0.25f * (1 - bounced(part)),
                )
                "blur" -> {
                    next = next.copy(opacity = next.opacity * eased)
                    shown = shown.copy(blur = Math.round((1 - eased) * TextLook.STEPS))
                }
                "words", "wordsPop", "letters" ->
                    shown = shown.copy(pieces = motion, step = Math.round(part * TextLook.STEPS))
                else -> error("Unknown motion $motion")
            }
        }
        show(shown)
        return next
    }

    /** The number of the word that is being said, or -1. */
    private fun said(clip: SceneClip, timeUs: Long): Int {
        if (style.highlight == null) return -1
        val words = layout.words
        val now = clip.sourceTimeUs(timeUs)
        if (style.wordStartsUs.size == words.size) return style.wordStartsUs.indexOfLast { it <= now }
        // Longer words take longer.
        val total = words.sumOf { it.count() }
        val end = clip.sourceTimeUs(clip.startUs + clip.durationUs)
        val part = (now - clip.sourceInUs).toDouble() / maxOf(1, end - clip.sourceInUs) * total
        var before = 0
        for ((i, word) in words.withIndex()) {
            before += word.count()
            if (part < before) return i
        }
        return words.lastIndex
    }

    private fun resized(look: LayerLook, size: Float) = look.copy(
        left = look.left + look.width * (1 - size) / 2,
        top = look.top + look.height * (1 - size) / 2,
        width = look.width * size,
        height = look.height * size,
    )

    private companion object {
        const val TYPE_US = 50_000L

        /** Where a falling ball is: 0 at the top, 1 on the ground. */
        fun bounced(t: Float): Float {
            val n = 7.5625f
            val d = 2.75f
            return when {
                t < 1 / d -> n * t * t
                t < 2 / d -> n * (t - 1.5f / d).let { it * it } + 0.75f
                t < 2.5f / d -> n * (t - 2.25f / d).let { it * it } + 0.9375f
                else -> n * (t - 2.625f / d).let { it * it } + 0.984375f
            }
        }
    }
}
