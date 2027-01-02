package app.singlescene.mobile.engine

import android.opengl.GLES30
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.ln
import kotlin.math.sin

/** What a transition does to one of its two clips at one moment. */
class Passing(
    val isNext: Boolean,
    val opacity: Double = 1.0,
    val blend: String? = null,
    /** Sideways and down, in frame widths and heights. */
    val shiftX: Float = 0f,
    val shiftY: Float = 0f,
    val cut: Cut? = null,
    /** How much of it is plain white, from 0 to 1. */
    val white: Float = 0f,
    val swing: Swing? = null,
    /** On top of the clip's own effects. */
    val effects: Map<String, Float> = emptyMap(),
)

/** The part of the frame where a clip is drawn: nothing at [part] 0, all of it at 1. */
data class Cut(val shape: String, val part: Float)

/** Where the whole frame of a clip goes. [turn] is clockwise, in degrees. */
data class Place(val x: Float = 0f, val y: Float = 0f, val size: Float = 1f, val turn: Float = 0f)

/** A movement so quick that it blurs. Outside of the frame, its mirror image goes on if [mirrored]. */
data class Swing(val from: Place, val to: Place, val mirrored: Boolean)

object Transitions {
    /** What is drawn at [t], from 0 to 1, from the bottom to the top. See TransitionKind in animation.dart. */
    fun at(kind: String, t: Double, isLowest: Boolean): List<Passing> {
        val part = t.toFloat()
        val rest = 1 - part
        val eased = part * part * (3 - 2 * part)
        fun mix(t: Double, effects: Map<String, Float> = emptyMap()) = if (isLowest) {
            // Nothing is below the lowest track, so an exact mix is possible.
            listOf(Passing(false, 1 - t, effects = effects), Passing(true, t, "add", effects = effects))
        } else {
            listOf(Passing(false, effects = effects), Passing(true, t, effects = effects))
        }
        fun push(x: Float, y: Float) = listOf(
            Passing(false, shiftX = -x * part, shiftY = -y * part),
            Passing(true, shiftX = x * rest, shiftY = y * rest),
        )
        fun cut(part: Float) = listOf(Passing(false), Passing(true, cut = Cut(kind, part)))
        // Only one of them is seen, and the strongest change hides the moment when they swap.
        fun swap(white: Float = 0f, effects: Map<String, Float> = emptyMap()) =
            listOf(Passing(t >= 0.5, white = white, effects = effects))
        fun swing(place: (Float) -> Place): List<Passing> {
            val isNext = t >= 0.5
            fun at(t: Double) = smooth(t.coerceIn(0.0, 1.0)).let { place(if (isNext) it - 1 else it) }
            return listOf(Passing(isNext, swing = Swing(at(t - SHUTTER), at(t + SHUTTER), isLowest)))
        }
        val peak = sin(PI * t).toFloat()
        return when (kind) {
            "dissolve" -> mix(t)
            "black" -> listOf(Passing(t >= 0.5, abs(1 - 2 * t)))
            "white" -> swap(white = 1 - abs(1 - 2 * part))
            "flash" -> swap(white = if (t < 0.5) ((part - 0.35f) / 0.15f).coerceAtLeast(0f) else 4 * rest * rest)
            "blur" -> mix(smooth(((t - 0.25) * 2).coerceIn(0.0, 1.0)).toDouble(), mapOf("fxBlur" to peak))
            "ripple" -> mix(eased.toDouble(), mapOf("fxWave" to 4 * peak))
            "pixels" -> swap(effects = mapOf("fxPixels" to peak))
            "glitch" -> swap(effects = mapOf("fxGlitch" to peak, "fxSplit" to 1.5f * peak))
            "slide" -> push(1f, 0f)
            "slideRight" -> push(-1f, 0f)
            "slideUp" -> push(0f, 1f)
            "slideDown" -> push(0f, -1f)
            "cover" -> listOf(Passing(false), Passing(true, shiftX = rest * rest))
            "wipe", "wipeRight", "wipeUp", "wipeDown" -> cut(part)
            "diagonal", "doors", "circle", "clock", "blinds" -> cut(eased)
            "whip" -> swing { Place(x = -2 * it) }
            "whipUp" -> swing { Place(y = -2 * it) }
            "zoomIn" -> swing { Place(size = exp(it * ZOOM)) }
            "zoomOut" -> swing { Place(size = exp(-it * ZOOM)) }
            "spin" -> swing { Place(turn = 180 * it) }
            else -> error("Unknown transition $kind")
        }
    }

    /** What is drawn of a clip that appears from nothing, or leaves, while [t] of it is there, from 0 to 1. */
    fun edge(kind: String, t: Double, isIntro: Boolean): Passing {
        val part = t.toFloat()
        val rest = 1 - part
        // It slows down where it arrives, and gets faster when it leaves.
        val far = rest * rest
        val eased = part * part * (3 - 2 * part)
        fun push(x: Float, y: Float) =
            (if (isIntro) far else -far).let { Passing(isIntro, shiftX = x * it, shiftY = y * it) }
        fun cut(part: Float) = Passing(isIntro, cut = Cut(if (isIntro) kind else OPPOSITE[kind] ?: kind, part))
        fun swing(place: (Float) -> Place): Passing {
            fun at(t: Double) = (1 - t.coerceIn(0.0, 1.0)).toFloat().let { 0.5f * it * it * it }
                .let { place(if (isIntro) -it else it) }
            return Passing(isIntro, minOf(1.0, 3 * t), swing = Swing(at(t - SHUTTER), at(t + SHUTTER), false))
        }
        return when (kind) {
            "dissolve", "black" -> Passing(isIntro, t)
            "white" -> Passing(isIntro, white = rest)
            "flash" -> Passing(isIntro, white = far)
            "blur" -> Passing(isIntro, eased.toDouble(), effects = mapOf("fxBlur" to rest))
            "ripple" -> Passing(isIntro, eased.toDouble(), effects = mapOf("fxWave" to 4 * rest))
            "pixels" -> Passing(isIntro, minOf(1.0, 3 * t), effects = mapOf("fxPixels" to rest))
            "glitch" -> Passing(isIntro, minOf(1.0, 4 * t), effects = mapOf("fxGlitch" to rest, "fxSplit" to 1.5f * rest))
            "slide", "cover" -> push(1f, 0f)
            "slideRight" -> push(-1f, 0f)
            "slideUp" -> push(0f, 1f)
            "slideDown" -> push(0f, -1f)
            "wipe", "wipeRight", "wipeUp", "wipeDown" -> cut(part)
            "diagonal", "doors", "circle", "clock", "blinds" -> cut(eased)
            "whip" -> swing { Place(x = -2 * it) }
            "whipUp" -> swing { Place(y = -2 * it) }
            "zoomIn" -> swing { Place(size = exp(it * ZOOM)) }
            "zoomOut" -> swing { Place(size = exp(-it * ZOOM)) }
            "spin" -> swing { Place(turn = 180 * it) }
            else -> error("Unknown transition $kind")
        }
    }

    /** What is left while another clip would be wiped in. */
    private val OPPOSITE =
        mapOf("wipe" to "wipeRight", "wipeRight" to "wipe", "wipeUp" to "wipeDown", "wipeDown" to "wipeUp")

    /** Starts and ends slowly, and is quick in the middle. */
    private fun smooth(t: Double): Float =
        (if (t < 0.5) 4 * t * t * t else 1 - 4 * (1 - t) * (1 - t) * (1 - t)).toFloat()

    /** How long a frame sees the movement, to each side, as a part of the transition. */
    private const val SHUTTER = 0.06
    private val ZOOM = ln(6.25f)
}

/** Moves a picture of the whole frame, blurred along its way. */
class SwingPass(private val width: Int, private val height: Int, private val quad: Int) : AutoCloseable {
    private val result = Surface(width, height)
    private val program = Compositor.program(Compositor.OUTPUT_VERTEX, SHADER)

    fun run(picture: Surface, swing: Swing): Surface {
        GLES30.glDisable(GLES30.GL_BLEND)
        GLES30.glUseProgram(program)
        fun at(name: String) = GLES30.glGetUniformLocation(program, name)
        GLES30.glActiveTexture(GLES30.GL_TEXTURE0)
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, picture.textures[0])
        GLES30.glUniform1i(at("uImage"), 0)
        GLES30.glUniform1f(at("uAspect"), width.toFloat() / height)
        GLES30.glUniform1i(at("uMirrored"), if (swing.mirrored) 1 else 0)
        for ((name, place) in listOf("uFrom" to swing.from, "uTo" to swing.to)) {
            GLES30.glUniform4f(at(name), place.x, place.y, ln(place.size), Math.toRadians(place.turn.toDouble()).toFloat())
        }
        result.bind()
        GLES30.glBindVertexArray(quad)
        GLES30.glDrawArrays(GLES30.GL_TRIANGLE_STRIP, 0, 4)
        Compositor.checkGl("swing")
        return result
    }

    override fun close() {
        result.close()
        GLES30.glDeleteProgram(program)
    }

    private companion object {
        const val SHADER = """#version 300 es
precision highp float;
uniform sampler2D uImage;
uniform float uAspect;
uniform bool uMirrored;
uniform vec4 uFrom;
uniform vec4 uTo;
in vec2 vTexture;
out vec4 color;
void main() {
  const int count = 24;
  // Another start for each pixel hides that there are only a few steps.
  float n = fract(52.9829189 * fract(dot(gl_FragCoord.xy, vec2(0.06711056, 0.00583715))));
  vec4 sum = vec4(0.0);
  for (int i = 0; i < count; i++) {
    vec4 place = mix(uFrom, uTo, (float(i) + n) / float(count));
    // Images start at the bottom, places at the top.
    vec2 p = (vTexture - 0.5 - vec2(place.x, -place.y)) * vec2(uAspect, 1.0) * exp(-place.z);
    float c = cos(place.w);
    float s = sin(place.w);
    p = vec2(p.x * c - p.y * s, p.x * s + p.y * c) / vec2(uAspect, 1.0) + 0.5;
    if (uMirrored) {
      sum += textureLod(uImage, 1.0 - abs(mod(p, 2.0) - 1.0), 0.0);
    } else if (all(greaterThanEqual(p, vec2(0.0))) && all(lessThanEqual(p, vec2(1.0)))) {
      sum += textureLod(uImage, p, 0.0);
    }
  }
  color = sum / float(count);
}"""
    }
}
