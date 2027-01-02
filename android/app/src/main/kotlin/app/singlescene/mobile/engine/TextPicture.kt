package app.singlescene.mobile.engine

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
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin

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
    val shadowColor: String = "#B0000000",
    /** These are parts of the height of a line. */
    val shadowDistance: Float = 0.04f,
    val shadowBlur: Float = 0.12f,
    val shadowSpread: Float = 0f,
    /** In degrees: 0 is right, 90 is down. */
    val shadowAngle: Float = 90f,
    val shadowSize: Float = 1f,
    val background: String? = null,
    val boxRoom: Float = 0.35f,
    val boxRound: Float = 0.21f,
    val letterSpacing: Float = 0f,
    val lineSpacing: Float = 1f,
    val motionIn: String = "none",
    val motionOut: String = "none",
    /** How long appearing and leaving take. */
    val motionUs: Long = 400_000,
    val motionOutUs: Long = motionUs,
    /** The colour of the word that is being said. */
    val highlight: String? = null,
    /** When each word is said, on the clip's footage clock. */
    val wordStartsUs: List<Long> = emptyList(),
) {
    companion object {
        fun from(map: Map<*, *>?): TextStyle? = map?.let {
            /** What is as usual is not sent. */
            fun number(key: String, usual: Float) = (it[key] as Number?)?.toFloat() ?: usual
            fun micros(key: String) = (it[key] as Number?)?.let { s -> (s.toDouble() * 1_000_000).toLong() }
            val motionUs = micros("motionLength") ?: 400_000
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
                shadowColor = it["shadowColor"] as String? ?: "#B0000000",
                shadowDistance = number("shadowDistance", 0.04f),
                shadowBlur = number("shadowBlur", 0.12f),
                shadowSpread = number("shadowSpread", 0f),
                shadowAngle = number("shadowAngle", 90f),
                shadowSize = number("shadowSize", 1f),
                background = it["background"] as String?,
                boxRoom = number("boxRoom", 0.35f),
                boxRound = number("boxRound", 0.21f),
                letterSpacing = number("letterSpacing", 0f),
                lineSpacing = number("lineSpacing", 1f),
                motionIn = it["motionIn"] as String,
                motionOut = it["motionOut"] as String,
                motionUs = motionUs,
                motionOutUs = micros("motionOutLength") ?: motionUs,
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

    /** Around the words, for what is drawn beside them. */
    private val beside: Float
    private val above: Float
    private val left: Float

    /** What can be seen of a text that is being typed, or null for all. */
    private var typed: Path? = null

    /** How much the words are out of focus. */
    private var blurred = 0f

    /** Including room for the outline, shadow and background. */
    val width: Float
    val height: Float

    /** Words and letters, each from its first character to the one after its last. */
    val words = wordsOf(style.text)
    private val letters by lazy { lettersOf(style.text) }

    /** When each letter has its turn, in an order that looks like chance but is always the same. */
    private val mixed by lazy { letters.indices.shuffled(kotlin.random.Random(letters.size)) }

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
        paint.letterSpacing = style.letterSpacing
        val room = (0.9f * frameAspect * UNITS).toInt().coerceAtLeast(1)
        fun lay(alignment: Layout.Alignment) =
            StaticLayout.Builder.obtain(style.text, 0, style.text.length, paint, room)
                .setAlignment(alignment)
                .setIncludePad(false)
                .setLineSpacing(0f, style.lineSpacing)
                .build()
        val first = lay(if (style.align == "center") Layout.Alignment.ALIGN_CENTER else Layout.Alignment.ALIGN_NORMAL)
        // "Normal" is the right side for scripts that are written from there.
        val normal = if (first.getParagraphDirection(0) == Layout.DIR_RIGHT_TO_LEFT) "right" else "left"
        layout = if (style.align == "center" || style.align == normal) first else lay(Layout.Alignment.ALIGN_OPPOSITE)
        val lines = 0 until layout.lineCount
        left = lines.minOf { layout.getLineLeft(it) }
        val across = lines.maxOf { layout.getLineRight(it) } - left
        // A blur of some radius is hardly seen beyond one and a half of it.
        val shadow = if (!style.shadow) 0f
        else style.shadowDistance + style.shadowBlur * 1.5f + style.shadowSpread / 4 + style.outline / 8
        val around = paint.textSize * maxOf(0.35f, if (style.background != null) style.boxRoom else 0f, shadow)
        val larger = if (style.shadow) maxOf(0f, style.shadowSize - 1) / 2 else 0f
        beside = around + across * larger
        above = around + layout.height * larger
        width = across + 2 * beside
        height = layout.height + 2 * above
    }

    /** The background is always whole. */
    fun draw(canvas: Canvas, look: TextLook) {
        style.background?.let {
            paint.color = Color.parseColor(it)
            val room = paint.textSize * style.boxRoom
            val box = RectF(beside - room, above - room, width - beside + room, height - above + room)
            val radius = minOf(paint.textSize * style.boxRound, box.height() / 2, box.width() / 2)
            canvas.drawRoundRect(box, radius, radius, paint)
        }
        if (look.count <= 0) return
        canvas.save()
        canvas.translate(beside - left, above)
        typed = if (look.count < style.text.length) upTo(look.count) else null
        // More would not fit beside the words.
        blurred = paint.textSize * 0.28f * look.blur / TextLook.STEPS
        if (look.pieces == null || look.step >= TextLook.STEPS) drawAll(canvas, look.word)
        else drawPieces(canvas, look)
        canvas.restore()
    }

    private fun drawPieces(canvas: Canvas, look: TextLook) {
        val now = look.step.toFloat() / TextLook.STEPS
        if (look.pieces == "wipe") {
            val rightToLeft = layout.getParagraphDirection(0) == Layout.DIR_RIGHT_TO_LEFT
            val from = left - beside
            val until = if (rightToLeft) from + width * (1 - now) else from + width * now
            if (rightToLeft) canvas.clipRect(until, -above, from + width, height)
            else canvas.clipRect(from, -above, until, height)
            return drawAll(canvas, look.word)
        }
        if (look.pieces == "lines") return drawLines(canvas, look.word, now)
        val pieces = if (look.pieces!!.startsWith("words")) words else letters
        val together = look.pieces == "spread"
        // Each takes as long as four of the steps between them, so they overlap.
        val length = pieces.size - 1 + OVERLAP
        // All shadows first, or they would fall on the letters before.
        for (shadow in if (style.shadow) listOf(true, false) else listOf(false)) for ((i, piece) in pieces.withIndex()) {
            val turn = if (look.pieces == "lettersMixed") mixed[i] else i
            val t = if (together) now else ((now * length - turn) / OVERLAP).coerceIn(0f, 1f)
            if (t <= 0) continue
            val box = boxOf(piece)
            canvas.save()
            var alpha = 1f
            if (t < 1) {
                val rest = (1 - t) * (1 - t)
                when (look.pieces) {
                    "letters" -> canvas.translate(0f, paint.textSize * 0.3f * rest)
                    "lettersFall" -> canvas.translate(0f, -paint.textSize * 0.35f * (1 - bounced(t)))
                    "spread" -> canvas.translate((left + width / 2 - beside - box.centerX()) * rest, 0f)
                    "wordsPop", "lettersPop" -> popped(t).let { canvas.scale(it, it, box.centerX(), box.centerY()) }
                }
                alpha = minOf(1f, t * if (look.pieces.endsWith("Pop") || look.pieces == "lettersFall") 2f else 1f)
            }
            if (shadow) {
                drawShadow(canvas, box, alpha)
            } else {
                if (alpha < 1) canvas.saveLayerAlpha(box, (255 * alpha).toInt())
                drawLetters(canvas, look.word, box)
                if (alpha < 1) canvas.restore()
            }
            canvas.restore()
        }
    }

    /** One line after another comes up from behind its own lower edge. */
    private fun drawLines(canvas: Canvas, word: Int, now: Float) {
        val count = layout.lineCount
        val length = 1 + (count - 1) * 0.5f
        for (line in 0 until count) {
            val t = (now * length - line * 0.5f).coerceIn(0f, 1f)
            if (t <= 0) break
            val top = layout.getLineTop(line) - if (line == 0) above else 0f
            val bottom = layout.getLineBottom(line) + if (line == count - 1) above else 0f
            canvas.save()
            canvas.clipRect(left - beside, top, left - beside + width, bottom)
            canvas.translate(0f, (bottom - top) * (1 - t) * (1 - t) * (1 - t))
            // Without its neighbours.
            canvas.clipRect(left - beside, top, left - beside + width, bottom)
            drawAll(canvas, word)
            canvas.restore()
        }
    }

    private fun drawAll(canvas: Canvas, word: Int) {
        if (style.shadow) drawShadow(canvas, null)
        drawLetters(canvas, word, null)
    }

    /** The shadow of the letters in [box], or of all. */
    private fun drawShadow(canvas: Canvas, box: RectF?, alpha: Float = 1f) {
        val angle = style.shadowAngle * PI.toFloat() / 180
        val color = Color.parseColor(style.shadowColor)
        canvas.save()
        canvas.translate(
            paint.textSize * style.shadowDistance * cos(angle), paint.textSize * style.shadowDistance * sin(angle),
        )
        canvas.scale(style.shadowSize, style.shadowSize, left + width / 2 - beside, layout.height / 2f)
        // Letters that touch would make it darker there, so it only gets its transparency as a whole.
        cut(canvas, box)
        canvas.saveLayerAlpha(null, (Color.alpha(color) * alpha).toInt())
        paint.color = color or 0xFF000000.toInt()
        val thicker = paint.textSize * (style.outline / 4 + style.shadowSpread / 2)
        if (thicker > 0) {
            paint.style = Paint.Style.FILL_AND_STROKE
            paint.strokeJoin = Paint.Join.ROUND
            paint.strokeWidth = thicker
        }
        soften(paint.textSize * style.shadowBlur + blurred)
        layout.draw(canvas)
        paint.maskFilter = null
        paint.style = Paint.Style.FILL
        canvas.restore()
        canvas.restore()
    }

    private fun cut(canvas: Canvas, box: RectF?) {
        typed?.let(canvas::clipPath)
        box?.let(canvas::clipRect)
    }

    private fun soften(radius: Float) {
        paint.maskFilter = if (radius > 0) BlurMaskFilter(maxOf(radius, 0.1f), BlurMaskFilter.Blur.NORMAL) else null
    }

    private fun drawLetters(canvas: Canvas, word: Int, box: RectF?) {
        canvas.save()
        cut(canvas, box)
        soften(blurred)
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
        paint.maskFilter = null
        canvas.restore()
    }

    private fun drawFilled(canvas: Canvas, color: String) {
        paint.color = Color.parseColor(color)
        layout.draw(canvas)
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
        val far = maxOf(beside, above) * 2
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

    /** What its motion adds to the clip's effects, since [move]. */
    var effects = emptyMap<String, Float>()
        private set

    /** Shows it as it is at one moment. */
    fun show(look: TextLook) = redraw(look) { layout.draw(it, look) }

    /** The whole text at [clip]'s moment [timeUs], and where its motion takes it. */
    fun move(clip: SceneClip, timeUs: Long, look: LayerLook): LayerLook {
        var next = look
        effects = emptyMap()
        var shown = TextLook(style.text.length, word = said(clip, timeUs))
        for ((motion, time, sign) in listOf(
            Triple(style.motionIn, timeUs - clip.startUs, -1),
            Triple(style.motionOut, clip.startUs + clip.durationUs - timeUs, 1),
        )) {
            // Typing takes as long as the words need, within half of the clip.
            val full = if (motion == "type") {
                minOf(style.text.length * TYPE_US, clip.durationUs / 2).toDouble()
            } else minOf(if (sign < 0) style.motionUs else style.motionOutUs, clip.durationUs / 2).toDouble()
            val t = (time / full).coerceIn(0.0, 1.0)
            if (motion == "none" || t >= 1) continue
            val part = t.toFloat()
            val eased = 1 - (1 - part) * (1 - part)
            // How far it still has to go if it slows down.
            val late = (1 - part) * (1 - part) * (1 - part)
            when (motion) {
                "type" -> shown = shown.copy(
                    count = minOf(shown.count, Math.round(style.text.length * t).toInt().coerceIn(0, style.text.length)),
                )
                "fade" -> next = next.copy(opacity = next.opacity * part)
                "rise" -> next = next.copy(
                    opacity = next.opacity * eased, top = next.top + 0.04f * (1 - eased),
                )
                "fall" -> next = next.copy(
                    opacity = next.opacity * eased, top = next.top - 0.04f * (1 - eased),
                )
                "pop" -> next = resized(next, TextLayout.popped(part)).copy(opacity = next.opacity * minOf(1f, eased * 2))
                "zoom" -> next = resized(next, 1 + 1.5f * (1 - eased)).copy(opacity = next.opacity * eased)
                "slide" -> next = next.copy(
                    opacity = next.opacity * minOf(1f, part * 3),
                    // From outside the frame, slowing down.
                    left = next.left + sign * (if (sign < 0) next.left + next.width else 1 - next.left) * late,
                )
                "slideLeft" -> next = next.copy(
                    opacity = next.opacity * minOf(1f, part * 3),
                    left = next.left - sign * (if (sign < 0) 1 - next.left else next.left + next.width) * late,
                )
                "slideUp" -> next = next.copy(
                    opacity = next.opacity * minOf(1f, part * 3),
                    top = next.top - sign * (if (sign < 0) 1 - next.top else next.top + next.height) * late,
                )
                "spin" -> next = resized(next, eased).copy(
                    opacity = next.opacity * eased, rotation = next.rotation + sign * 180 * (1 - eased),
                )
                "swing" -> next = next.copy(
                    opacity = next.opacity * minOf(1f, part * 4),
                    rotation = next.rotation + sign * 25 * cos(part * 3 * PI.toFloat()) * (1 - part) * (1 - part),
                )
                "flip" -> next = resized(next, 1f, sin(part * PI.toFloat() / 2)).copy(
                    opacity = next.opacity * minOf(1f, part * 4),
                )
                "stretch" -> next = resized(next, 1 + 2 * late, TextLayout.popped(part)).copy(
                    opacity = next.opacity * minOf(1f, part * 3),
                )
                "flicker" -> next = next.copy(opacity = next.opacity * FLICKER[(part * FLICKER.size).toInt()])
                "glitch" -> {
                    next = next.copy(opacity = next.opacity * minOf(1f, part * 3))
                    effects = mapOf("fxGlitch" to 1 - part, "fxSplit" to 1 - part)
                }
                "bounce" -> next = next.copy(
                    opacity = next.opacity * minOf(1f, part * 4), top = next.top - 0.25f * (1 - TextLayout.bounced(part)),
                )
                "blur" -> {
                    next = next.copy(opacity = next.opacity * eased)
                    shown = shown.copy(blur = Math.round((1 - eased) * TextLook.STEPS))
                }
                "words", "wordsPop", "letters", "lettersPop", "lettersFall", "lettersMixed", "spread", "lines", "wipe" ->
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

    private fun resized(look: LayerLook, across: Float, down: Float = across) = look.copy(
        left = look.left + look.width * (1 - across) / 2,
        top = look.top + look.height * (1 - down) / 2,
        width = look.width * across,
        height = look.height * down,
    )

    private companion object {
        const val TYPE_US = 50_000L

        /** Like a neon light that is switched on. */
        val FLICKER = floatArrayOf(0f, 0.8f, 0.1f, 0.1f, 0.9f, 0.2f, 0.5f, 1f, 0.1f, 1f, 0.6f, 1f)
    }
}
