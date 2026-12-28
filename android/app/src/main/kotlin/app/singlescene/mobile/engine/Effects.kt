package app.singlescene.mobile.engine

import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.floor
import kotlin.math.sin

/** Effects at one moment. Amounts are 0 to 1; see ClipProp in animation.dart. */
class Effects private constructor(private val amounts: Map<String, Float>, private val timeUs: Long, private val sinceStartUs: Long) {
    operator fun get(name: String) = amounts[name] ?: 0f

    val seconds get() = timeUs / 1e6f

    /** Whether the picture itself changes, not only its place. */
    val changesPicture get() = amounts.keys.any { it != "fxShake" && it != "fxPulse" }

    /** Moves a picture the way a camera would, around the middle of the frame. */
    fun move(look: LayerLook, frameAspect: Float): LayerLook {
        val shake = this["fxShake"]
        val pulse = this["fxPulse"]
        if (shake == 0f && pulse == 0f) return look
        val t = timeUs / 1e6
        // Falls back quickly after each beat, like a drum.
        val beat = exp(-(sinceStartUs.mod(BEAT_US)) / 1e6 * 7).toFloat()
        // Large enough that shaking never shows the edge of a full picture.
        val size = 1 + 0.07f * shake + 0.12f * pulse * beat
        val dx = 0.018f * shake * smooth(t * 5, 1) / maxOf(1f, frameAspect)
        val dy = 0.018f * shake * smooth(t * 5, 2)
        val turn = 0.7f * shake * smooth(t * 4, 3)
        val angle = Math.toRadians(turn.toDouble())
        val x = (look.left + look.width / 2 - 0.5f) * size * frameAspect
        val y = (look.top + look.height / 2 - 0.5f) * size
        val width = look.width * size
        val height = look.height * size
        val across = (x * cos(angle) - y * sin(angle)).toFloat() / frameAspect
        val down = (x * sin(angle) + y * cos(angle)).toFloat()
        return look.copy(
            left = 0.5f + across + dx - width / 2,
            top = 0.5f + down + dy - height / 2,
            width = width,
            height = height,
            rotation = look.rotation + turn,
        )
    }

    companion object {
        private const val BEAT_US = 500_000L

        /** [more] comes on top, for as long as something is changing. */
        fun of(
            clip: SceneClip, sourceUs: Long, timeUs: Long, effects: Map<String, Animated> = clip.effects,
            more: Map<String, Float> = emptyMap(),
        ): Effects? {
            val own = effects.mapValues { it.value.at(sourceUs).toFloat() }
            val now = (own + more.mapValues { (name, amount) -> maxOf(amount, own[name] ?: 0f) }).filterValues { it > 0 }
            // The timeline's time, so a split or another speed does not make them jump.
            return if (now.isEmpty()) null else Effects(now, timeUs, maxOf(0, timeUs - clip.startUs))
        }

        /** Smoothly changing noise from -1 to 1, the same for the same [t]. */
        private fun smooth(t: Double, seed: Int): Float {
            val i = floor(t)
            val f = t - i
            fun at(n: Double): Double = java.util.Random(n.toLong() * 7919 + seed).let {
                it.nextInt()
                it.nextDouble() * 2 - 1
            }
            return (at(i) + (at(i + 1) - at(i)) * f * f * (3 - 2 * f)).toFloat()
        }
    }
}
