package com.example.single_scene.engine

import android.opengl.GLES30
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.abs
import kotlin.math.ceil
import org.tensorflow.lite.Interpreter

/** Makes a small copy of a picture for a model, with every pixel the mean of what it stands for. */
class Shrinker(private val width: Int, private val height: Int) : AutoCloseable {
    val small = Surface(width, height)
    private val pass = Pass(SHRINK)

    /** Four values for each place, from the first row on. [turned] swaps across and down. */
    fun floats(picture: Surface, turned: Boolean = false): FloatArray {
        val (across, down) = if (turned) height to width else width to height
        fun samples(from: Int, to: Int) = ceil(from / 2f / to).coerceIn(1f, 12f)
        pass.draw(
            small, mapOf("uPicture" to picture.textures[0]),
            mapOf(
                "uCount" to floatArrayOf(samples(picture.codedWidth, across), samples(picture.codedHeight, down)),
                "uCell" to floatArrayOf(1f / across, 1f / down),
                "uTurned" to floatArrayOf(if (turned) 1f else 0f),
            ),
        )
        return small.floats()
    }

    override fun close() {
        small.close()
        pass.close()
    }

    private companion object {
        const val SHRINK = """
precision highp float;
in vec2 vTexture;
out vec4 color;
uniform sampler2D uPicture;
uniform vec2 uCount;
uniform vec2 uCell;
uniform float uTurned;
void main() {
  vec2 at = uTurned > 0.5 ? vTexture.yx : vTexture;
  vec3 sum = vec3(0.0);
  for (float x = 0.5; x < uCount.x; x += 1.0) {
    for (float y = 0.5; y < uCount.y; y += 1.0) {
      sum += texture(uPicture, at + (vec2(x, y) / uCount - 0.5) * uCell).rgb;
    }
  }
  color = vec4(sum / (uCount.x * uCount.y), 1.0);
}"""
    }
}

/**
 * A model answers a little differently for every frame, which would flicker. Where the picture
 * stays the same, most of the last answer is kept.
 */
internal class Steady(private val count: Int) {
    private var before: FloatArray? = null

    /** From 0 to 1 for each place of [seen], which has four values for each. */
    fun keep(seen: FloatArray): FloatArray {
        val old = before
        before = seen
        if (old == null) return FloatArray(count)
        return FloatArray(count) {
            val i = it * 4
            val change = (abs(seen[i] - old[i]) + abs(seen[i + 1] - old[i + 1]) + abs(seen[i + 2] - old[i + 2])) / 3
            0.88f * (1 - change / 0.08f).coerceIn(0f, 1f)
        }
    }
}

/** The mean of the square around each place, [reach] in every direction. */
internal fun meanAround(values: FloatArray, side: Int, reach: Int): FloatArray {
    var from = values
    // Along the rows, then along the columns.
    for (step in intArrayOf(1, side)) {
        val line = if (step == 1) side else 1
        val next = FloatArray(values.size)
        for (k in 0 until side) {
            var sum = 0f
            for (i in 0..minOf(reach, side - 1)) sum += from[k * line + i * step]
            for (i in 0 until side) {
                val first = maxOf(0, i - reach)
                val last = minOf(side - 1, i + reach)
                next[k * line + i * step] = sum / (last - first + 1)
                if (last + 1 < side) sum += from[k * line + (last + 1) * step]
                if (i - reach >= 0) sum -= from[k * line + (i - reach) * step]
            }
        }
        from = next
    }
    return from
}

/**
 * Makes dark pictures brighter with CPGA-Net. The model sees a small copy. What it does to the
 * light around each place is then done to the full picture, so no detail is lost.
 */
class Brightener(width: Int, height: Int, file: File, private val strength: Float) : Change {
    private val model = GpuModel(file)
    private val shrinker = Shrinker(SIDE, SIDE)
    private val steady = Steady(SIDE * SIDE)
    private val factors = Surface(SIDE, SIDE)
    private val plus = Surface(SIDE, SIDE)
    private val result = Surface(width, height)
    private val apply = Pass(APPLY)
    private var gains = FloatArray(SIDE * SIDE * 4)
    private var adds = FloatArray(SIDE * SIDE * 4)

    override fun change(picture: Surface, timeUs: Long, onPart: (Float) -> Unit): Surface {
        val seen = shrinker.floats(picture)
        val count = SIDE * SIDE
        val made = model.run(FloatArray(count * 3) { seen[it % count * 4 + it / count].coerceIn(0f, 1f) })
        val keep = steady.keep(seen)
        for (c in 0..2) {
            // The straight line that turns the light of a place into what the model made of it.
            val x = FloatArray(count) { seen[it * 4 + c].coerceIn(0f, 1f) }
            val y = FloatArray(count) { made[c * count + it] }
            fun mean(of: (Int) -> Float) = meanAround(FloatArray(count, of), SIDE, REACH)
            val mx = mean { x[it] }
            val my = mean { y[it] }
            val xx = mean { x[it] * x[it] }
            val xy = mean { x[it] * y[it] }
            val a = FloatArray(count) { (xy[it] - mx[it] * my[it]) / (maxOf(0f, xx[it] - mx[it] * mx[it]) + 1e-5f) }
            val b = mean { my[it] - a[it] * mx[it] }
            val smooth = meanAround(a, SIDE, REACH)
            for (i in 0 until count) {
                gains[i * 4 + c] = smooth[i] + (gains[i * 4 + c] - smooth[i]) * keep[i]
                adds[i * 4 + c] = b[i] + (adds[i * 4 + c] - b[i]) * keep[i]
            }
        }
        factors.put(gains)
        plus.put(adds)
        apply.draw(
            result, mapOf("uPicture" to picture.textures[0], "uTimes" to factors.textures[0], "uPlus" to plus.textures[0]),
            mapOf("uStrength" to floatArrayOf(strength)),
        )
        return result
    }

    override fun close() {
        model.close()
        shrinker.close()
        listOf(factors, plus, result).forEach { it.close() }
        apply.close()
    }

    private companion object {
        const val SIDE = 256
        const val REACH = 8
        const val APPLY = """
precision highp float;
in vec2 vTexture;
out vec4 color;
uniform sampler2D uPicture;
uniform sampler2D uTimes;
uniform sampler2D uPlus;
uniform float uStrength;
void main() {
  vec3 own = texture(uPicture, vTexture).rgb;
  vec3 lit = clamp(own * texture(uTimes, vTexture).rgb + texture(uPlus, vTexture).rgb, 0.0, 1.0);
  color = vec4(mix(own, lit, uStrength), 1.0);
}"""
    }
}

/**
 * Takes haze out of pictures with DehazeFormer. From a small copy, the model makes curves for
 * each place: what each of red, green and blue becomes, from each of the three. The full picture
 * goes through these curves.
 */
class HazeRemover(width: Int, height: Int, file: File, private val strength: Float) : Change {
    private val model = GpuModel(file)
    private val shrinker = Shrinker(SIDE, SIDE)
    private val steady = Steady(SIDE * SIDE)
    private val result = Surface(width, height)
    private val apply = Pass(APPLY)
    private var curves: FloatArray? = null

    /** A layer for each level of each of the three colours, with what it adds to all three. */
    private val layers = IntArray(1).also {
        GLES30.glGenTextures(1, it, 0)
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D_ARRAY, it[0])
        GLES30.glTexStorage3D(GLES30.GL_TEXTURE_2D_ARRAY, 1, GLES30.GL_RGBA16F, SIDE, SIDE, 3 * LEVELS)
        for ((name, value) in listOf(
            GLES30.GL_TEXTURE_MIN_FILTER to GLES30.GL_LINEAR, GLES30.GL_TEXTURE_MAG_FILTER to GLES30.GL_LINEAR,
            GLES30.GL_TEXTURE_WRAP_S to GLES30.GL_CLAMP_TO_EDGE, GLES30.GL_TEXTURE_WRAP_T to GLES30.GL_CLAMP_TO_EDGE,
        )) GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D_ARRAY, name, value)
    }
    private val layer = ByteBuffer.allocateDirect(SIDE * SIDE * 16).order(ByteOrder.nativeOrder()).asFloatBuffer()

    override fun change(picture: Surface, timeUs: Long, onPart: (Float) -> Unit): Surface {
        val seen = shrinker.floats(picture)
        val count = SIDE * SIDE
        val made = model.run(FloatArray(count * 3) { seen[it % count * 4 + it / count].coerceIn(0f, 1f) * 2 - 1 })
        val keep = steady.keep(seen)
        curves?.let { old ->
            for (k in 0 until 9 * LEVELS) for (i in 0 until count) {
                val at = k * count + i
                made[at] += (old[at] - made[at]) * keep[i]
            }
        }
        curves = made
        GLES30.glActiveTexture(GLES30.GL_TEXTURE0)
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D_ARRAY, layers[0])
        val values = FloatArray(count * 4)
        for (from in 0..2) for (level in 0 until LEVELS) {
            for (to in 0..2) {
                val start = ((to * 3 + from) * LEVELS + level) * count
                for (i in 0 until count) values[i * 4 + to] = made[start + i]
            }
            layer.clear()
            layer.put(values).flip()
            GLES30.glTexSubImage3D(
                GLES30.GL_TEXTURE_2D_ARRAY, 0, 0, 0, from * LEVELS + level, SIDE, SIDE, 1, GLES30.GL_RGBA, GLES30.GL_FLOAT, layer,
            )
        }
        Compositor.checkGl("curves")
        apply.draw(
            result, mapOf("uPicture" to picture.textures[0]), mapOf("uStrength" to floatArrayOf(strength)),
            layers = mapOf("uCurves" to layers[0]),
        )
        return result
    }

    override fun close() {
        model.close()
        shrinker.close()
        result.close()
        apply.close()
        GLES30.glDeleteTextures(1, layers, 0)
    }

    private companion object {
        const val SIDE = 256
        const val LEVELS = 8
        const val APPLY = """
precision highp float;
precision highp sampler2DArray;
in vec2 vTexture;
out vec4 color;
uniform sampler2D uPicture;
uniform sampler2DArray uCurves;
uniform float uStrength;
void main() {
  vec3 own = texture(uPicture, vTexture).rgb;
  vec3 level = clamp(own, 0.0, 1.0) * 7.0;
  // The first and last values belong to the edges of the picture.
  vec2 at = (vTexture * 255.0 + 0.5) / 256.0;
  vec3 sum = vec3(0.0);
  for (int i = 0; i < 3; i++) {
    float low = min(floor(level[i]), 6.0);
    float first = float(i * 8) + low;
    sum += mix(texture(uCurves, vec3(at, first)).rgb, texture(uCurves, vec3(at, first + 1.0)).rgb, level[i] - low);
  }
  color = vec4(mix(own, clamp(sum, -1.0, 1.0) * 0.5 + 0.5, uStrength), 1.0);
}"""
    }
}

/**
 * Makes pictures between those of a video with RIFE. The model sees small copies and tells where
 * everything comes from. The full pictures are then moved, so they stay as sharp as they are.
 * [times] is how many pictures there are afterwards for each one now.
 */
class InBetween(width: Int, height: Int, file: File, override val times: Int) : Change {
    // The chip cannot run all of its parts.
    private val model = Interpreter(file, Interpreter.Options().setNumThreads(4))
    private val small = List(2) { floats(3) }
    private val moment = ByteBuffer.allocateDirect(4).order(ByteOrder.nativeOrder())
    private val answer = floats(5)
    private val flow = FloatArray(ACROSS * DOWN * 5)
    private val turned = height > width
    private val shrinker = Shrinker(ACROSS, DOWN)
    private val before = Surface(width, height)
    private val moves = Surface(ACROSS, DOWN)
    private val shares = Surface(ACROSS, DOWN)
    private val result = Surface(width, height)
    private val copy = Pass(COPY)
    private val mix = Pass(MIX)
    private var seen: FloatArray? = null
    private var beforeUs = 0L

    override fun between(picture: Surface, timeUs: Long, use: (Surface, Long) -> Unit) {
        val now = shrinker.floats(picture, turned)
        val old = seen
        val gapUs = timeUs - beforeUs
        if (old != null && gapUs < 250_000) {
            var off = 0.0
            for (i in now.indices) if (i and 3 != 3) off += abs(now[i] - old[i])
            val isCut = off / (ACROSS * DOWN * 3) > CUT
            for (k in 1 until times) {
                val part = k.toFloat() / times
                val whenUs = beforeUs + gapUs * k / times
                if (isCut) use(if (part < 0.5f) before else picture, whenUs) else {
                    make(old, now, part, picture)
                    use(result, whenUs)
                }
            }
        }
        seen = now
        beforeUs = timeUs
        copy.draw(before, mapOf("uPicture" to picture.textures[0]))
    }

    private fun make(old: FloatArray, now: FloatArray, part: Float, picture: Surface) {
        val count = ACROSS * DOWN
        for ((buffer, of) in small.zip(listOf(old, now))) {
            buffer.rewind()
            buffer.asFloatBuffer().put(FloatArray(count * 3) { of[it % count * 4 + it / count].coerceIn(0f, 1f) })
        }
        moment.putFloat(0, part)
        moment.rewind()
        answer.rewind()
        model.runSignature(
            mapOf("frame0" to small[0], "frame1" to small[1], "timestep" to moment), mapOf("interpolated_frame" to answer), "main",
        )
        answer.rewind()
        answer.asFloatBuffer().get(flow)
        val from = FloatArray(count * 4)
        val share = FloatArray(count * 4)
        for (i in 0 until count) {
            for (c in 0..3) from[i * 4 + c] = flow[i * 5 + c] / if (c % 2 == 0) ACROSS else DOWN
            share[i * 4] = flow[i * 5 + 4]
        }
        moves.put(from)
        shares.put(share)
        mix.draw(
            result,
            mapOf(
                "uBefore" to before.textures[0], "uPicture" to picture.textures[0], "uMoves" to moves.textures[0],
                "uShares" to shares.textures[0],
            ),
            mapOf("uTurned" to floatArrayOf(if (turned) 1f else 0f)),
        )
    }

    private fun floats(channels: Int) = ByteBuffer.allocateDirect(ACROSS * DOWN * channels * 4).order(ByteOrder.nativeOrder())

    override fun change(picture: Surface, timeUs: Long, onPart: (Float) -> Unit) = picture

    override fun close() {
        model.close()
        shrinker.close()
        listOf(before, moves, shares, result).forEach { it.close() }
        copy.close()
        mix.close()
    }

    companion object {
        private const val ACROSS = 512
        private const val DOWN = 256

        /** Two pictures that differ by more than this are not of the same moment. */
        private const val CUT = 0.2

        /** How many pictures are needed for each one, for [wanted] in a second of a video that has [has]. */
        fun timesFor(has: Float, wanted: Float) = intArrayOf(1, 2, 4, 8).firstOrNull { has * it >= wanted * 0.95f } ?: 8

        private const val COPY = """
precision highp float;
in vec2 vTexture;
out vec4 color;
uniform sampler2D uPicture;
void main() { color = vec4(texture(uPicture, vTexture).rgb, 1.0); }"""

        private const val MIX = """
precision highp float;
in vec2 vTexture;
out vec4 color;
uniform sampler2D uBefore;
uniform sampler2D uPicture;
uniform sampler2D uMoves;
uniform sampler2D uShares;
uniform float uTurned;
void main() {
  bool turned = uTurned > 0.5;
  vec2 at = turned ? vTexture.yx : vTexture;
  vec4 from = texture(uMoves, at);
  if (turned) from = from.yxwz;
  vec3 a = texture(uBefore, vTexture + from.xy).rgb;
  vec3 b = texture(uPicture, vTexture + from.zw).rgb;
  color = vec4(mix(a, b, clamp(texture(uShares, at).r, 0.0, 1.0)), 1.0);
}"""
    }
}
