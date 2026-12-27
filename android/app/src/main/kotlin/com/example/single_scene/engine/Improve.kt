package com.example.single_scene.engine

import android.opengl.GLES30
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.abs
import kotlin.math.ceil

/**
 * Takes noise out of a video. Noise is new in every frame and the picture is not, so it averages
 * what stays the same, after moving it along with what moves. [strength] is 1 for the usual.
 */
class NoiseEraser(width: Int, height: Int, private val strength: Float) : Change {
    private val motion = SmoothMotion()
    private val before = Surface(width, height)
    private var history = Surface(width, height)
    private var next = Surface(width, height)
    private val result = Surface(width, height)
    private val sample = Surface(minOf(512, width), minOf(512, height))
    private val copy = Pass("$HEAD void main() { color = vec4(texture(uPicture, vTexture).rgb, 1.0); }")
    private val part = Pass(PART)
    private val average = Pass(AVERAGE)
    private val calm = Pass(CALM)
    private var levels: Levels? = null
    private var frames = 0

    /** What two frames differ by where nothing changed: in a pixel, and in the mean of 5 by 5. */
    private class Levels(val fine: Float, val coarse: Float)

    // So that the first picture has an average too.
    override val looksAhead = 8

    override fun ahead(picture: Surface, timeUs: Long) {
        change(picture, timeUs)
    }

    override fun change(picture: Surface, timeUs: Long, onPart: (Float) -> Unit): Surface {
        val pixel = floatArrayOf(1f / picture.codedWidth, 1f / picture.codedHeight)
        val moves = if (frames == 0) null else motion.moves(Plain(before), Plain(picture))
        // The light can change, and with it the noise.
        if (moves != null && frames % 10 == 1) {
            val now = levelsOf(picture, moves, pixel)
            levels = levels?.let { Levels((it.fine + now.fine) / 2, (it.coarse + now.coarse) / 2) } ?: now
        }
        val noise = floatArrayOf((levels?.fine ?: 0f) * strength + 0.001f, (levels?.coarse ?: 0f) * strength + 0.0005f)
        average.draw(
            next,
            mapOf("uPicture" to picture.textures[0], "uHistory" to history.textures[0], "uMoves" to (moves ?: before).textures[0]),
            mapOf("uNoise" to noise, "uPixel" to pixel, "uFirst" to floatArrayOf(if (moves == null) 1f else 0f)),
        )
        next = history.also { history = next }
        copy.draw(before, mapOf("uPicture" to picture.textures[0]))
        calm.draw(result, mapOf("uPicture" to history.textures[0]), mapOf("uNoise" to noise, "uPixel" to pixel))
        frames++
        return result
    }

    private fun levelsOf(picture: Surface, moves: Surface, pixel: FloatArray): Levels {
        part.draw(
            sample, mapOf("uPicture" to picture.textures[0], "uHistory" to before.textures[0], "uMoves" to moves.textures[0]),
            mapOf("uPixel" to pixel),
        )
        val w = sample.codedWidth
        val v = sample.floats()
        val fine = ArrayList<Float>()
        val coarse = ArrayList<Float>()
        for (y in 2 until sample.codedHeight - 2 step 3) for (x in 2 until w - 2 step 3) {
            val i = (y * w + x) * 4
            // Black and white have no room for noise.
            if (v[i + 1] < 0.03f || v[i + 1] > 0.97f) continue
            fine += abs(v[i])
            var sum = 0f
            for (a in -2..2) for (b in -2..2) sum += v[((y + a) * w + x + b) * 4]
            coarse += abs(sum) / 25
        }
        if (fine.size < 100) return Levels(0f, 0f)
        // Less than the middle, so that places that did change hardly count. For a normal
        // spread, 40% are closer than 0.524 times its width.
        fun level(offs: ArrayList<Float>) = offs.sorted()[offs.size * 2 / 5] / 0.524f
        return Levels(minOf(level(fine), MOST), minOf(level(coarse), MOST))
    }

    /** A surface read like a video frame. */
    private class Plain(surface: Surface) : Picture by surface {
        override val yuvToRgb = floatArrayOf(1f, 0f, 0f, 0f, 1f, 0f, 0f, 0f, 1f)
        override val storage = Storage.PACKED
    }

    override fun close() {
        motion.close()
        listOf(before, history, next, result, sample).forEach { it.close() }
        listOf(copy, part, average, calm).forEach { it.close() }
    }

    private companion object {
        /** More than this is no noise, but another picture. */
        const val MOST = 0.12f

        const val HEAD = """
precision highp float;
in vec2 vTexture;
out vec4 color;
uniform sampler2D uPicture;
uniform sampler2D uHistory;
uniform sampler2D uMoves;
uniform vec2 uNoise;
uniform float uFirst;
uniform vec2 uPixel;
const vec3 LUMA = vec3(0.2126, 0.7152, 0.0722);
// Where the same place was in the frame before.
vec2 origin(vec2 at) {
  vec2 move = texture(uMoves, at).xy;
  move = texture(uMoves, at - move * 0.5).xy;
  // A little of it is doubt, not movement.
  return at - move * smoothstep(0.1, 0.4, length(move / uPixel));
}
"""
        const val PART = """$HEAD
void main() {
  vec2 size = vec2(textureSize(uPicture, 0));
  vec2 at = (gl_FragCoord.xy + floor(size * 0.5) - floor(min(size, vec2(512.0)) * 0.5)) / size;
  float now = dot(texture(uPicture, at).rgb, LUMA);
  color = vec4(now - dot(texture(uHistory, origin(at)).rgb, LUMA), now, 0.0, 1.0);
}"""

        /** Alpha counts how many frames are in the average. */
        const val AVERAGE = """$HEAD
vec4 sharp(vec2 at) {
  vec2 size = vec2(textureSize(uHistory, 0));
  vec2 p = at * size - 0.5;
  vec2 f = fract(p);
  p = floor(p);
  vec2 a = f * (-0.5 + f * (1.0 - 0.5 * f));
  vec2 b = 1.0 + f * f * (-2.5 + 1.5 * f);
  vec2 c = f * (0.5 + f * (2.0 - 1.5 * f));
  vec2 d = f * f * (-0.5 + 0.5 * f);
  vec2 bc = b + c;
  vec2 m = (p + 0.5 + c / bc) / size;
  vec2 l = (p - 0.5) / size;
  vec2 h = (p + 2.5) / size;
  vec4 sum = texture(uHistory, m) * bc.x * bc.y
      + texture(uHistory, vec2(l.x, m.y)) * a.x * bc.y + texture(uHistory, vec2(h.x, m.y)) * d.x * bc.y
      + texture(uHistory, vec2(m.x, l.y)) * bc.x * a.y + texture(uHistory, vec2(m.x, h.y)) * bc.x * d.y;
  return sum / (bc.x * bc.y + (a.x + d.x) * bc.y + bc.x * (a.y + d.y));
}
void main() {
  vec3 now = texture(uPicture, vTexture).rgb;
  if (uFirst > 0.5) { color = vec4(now, 1.0); return; }
  vec2 from = origin(vTexture);
  if (any(lessThan(from, vec2(0.0))) || any(greaterThan(from, vec2(1.0)))) { color = vec4(now, 1.0); return; }
  float shift = 0.0;
  float off = 0.0;
  for (int x = -2; x <= 2; x++) {
    for (int y = -2; y <= 2; y++) {
      vec2 by = vec2(x, y) * uPixel;
      float d = dot(texture(uPicture, vTexture + by).rgb - texture(uHistory, from + by).rgb, LUMA);
      shift += d;
      off += abs(d);
    }
  }
  shift = abs(shift) / 25.0;
  off /= 25.0;
  float count = texture(uHistory, from).a;
  // Two single frames differ more than a frame and an average.
  float less = sqrt((1.0 + 1.0 / count) * 0.5);
  float same = (1.0 - smoothstep(1.8, 3.2, shift / (uNoise.y * less))) * (1.0 - smoothstep(1.4, 2.2, off / (uNoise.x * less)));
  float n = same * count;
  vec4 old = sharp(from);
  color = vec4(mix(now, old.rgb, n / (n + 1.0)), min(n + 1.0, 8.0));
}"""

        /** What is left: colour specks everywhere, and more where the average has few frames. */
        const val CALM = """$HEAD
void main() {
  vec4 own = texture(uPicture, vTexture);
  float light = dot(own.rgb, LUMA);
  float left = uNoise.x * 0.7 / sqrt(own.a);
  vec3 tint = vec3(0.0);
  float tints = 0.0;
  float lights = 0.0;
  float sum = 0.0;
  for (int x = -3; x <= 3; x++) {
    for (int y = -3; y <= 3; y++) {
      vec2 by = vec2(x, y);
      vec3 c = texture(uPicture, vTexture + by * uPixel).rgb;
      float l = dot(c, LUMA);
      float away = (l - light) / (left * 2.0 + 0.0005);
      float alike = exp(-0.5 * away * away);
      float w = alike * exp(-dot(by, by) / 9.0);
      tint += (c - l) * w;
      tints += w;
      w = alike * exp(-dot(by, by) / 2.5);
      lights += l * w;
      sum += w;
    }
  }
  float soft = clamp(1.0 - (own.a - 1.0) / 5.0, 0.15, 0.8);
  color = vec4(mix(light, lights / sum, soft) + tint / tints, 1.0);
}"""
    }
}

/**
 * Lets a model improve a picture in square parts. They overlap by [border] on each side, because
 * a model sees less at the edge of a part.
 */
class TiledModel(
    private val width: Int,
    private val height: Int,
    override val scale: Int,
    file: File,
    private val side: Int,
    private val border: Int,
    /** The model's own result is this much larger than its input. */
    private val grows: Int,
    /** Whether it wants all of one colour first. */
    private val planes: Boolean,
) : Change {
    private val model = GpuModel(file)
    private val asked = Surface(side, side)

    /** The three colours of an answer below each other, just as the model gives them. */
    private val made = IntArray(1).also {
        GLES30.glGenTextures(1, it, 0)
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, it[0])
        GLES30.glTexStorage2D(GLES30.GL_TEXTURE_2D, 1, GLES30.GL_R32F, side * grows, side * grows * 3)
        GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, GLES30.GL_TEXTURE_MIN_FILTER, GLES30.GL_NEAREST)
        GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, GLES30.GL_TEXTURE_MAG_FILTER, GLES30.GL_NEAREST)
    }
    private val numbers = ByteBuffer.allocateDirect(side * side * grows * grows * 12).order(ByteOrder.nativeOrder()).asFloatBuffer()
    private val result = Surface(width * scale, height * scale)
    private val cut = Pass(CUT)
    private val put = Pass(PUT)

    override fun change(picture: Surface, timeUs: Long, onPart: (Float) -> Unit): Surface {
        val parts = parts(width, height, side, border)
        for ((i, place) in parts.withIndex()) {
            onPart(i.toFloat() / parts.size)
            val (left, top) = place
            cut.draw(asked, mapOf("uImage" to picture.textures[0]), mapOf("uFrom" to floatArrayOf(left.toFloat(), top.toFloat())))
            val seen = asked.floats()
            val count = side * side
            val input = FloatArray(count * 3)
            for (i in 0 until count) for (c in 0..2) {
                input[if (planes) c * count + i else i * 3 + c] = seen[i * 4 + c].coerceIn(0f, 1f)
            }
            numbers.clear()
            numbers.put(model.run(input)).flip()
            GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, made[0])
            GLES30.glTexSubImage2D(
                GLES30.GL_TEXTURE_2D, 0, 0, 0, side * grows, side * grows * 3, GLES30.GL_RED, GLES30.GL_FLOAT, numbers,
            )
            // The next parts cover the border of this one, except at the edge of the picture.
            val x = if (left == 0) 0 else left + border
            val y = if (top == 0) 0 else top + border
            put.draw(
                result, mapOf("uImage" to made[0]),
                mapOf(
                    "uFrom" to floatArrayOf(left.toFloat() * scale, top.toFloat() * scale),
                    "uStep" to floatArrayOf((grows / scale).toFloat()),
                ),
                part = intArrayOf(x * scale, y * scale, (left + side - x) * scale, (top + side - y) * scale),
            )
        }
        return result
    }

    override fun close() {
        model.close()
        listOf(asked, result).forEach { it.close() }
        GLES30.glDeleteTextures(1, made, 0)
        cut.close()
        put.close()
    }

    companion object {
        /** Where parts start so that they cover everything. */
        fun parts(width: Int, height: Int, side: Int, border: Int): List<Pair<Int, Int>> {
            fun starts(size: Int): List<Int> {
                if (size <= side) return listOf(0)
                val count = ceil((size - side) / (side - 2.0 * border)).toInt() + 1
                return List(count) { ((size - side).toLong() * it / (count - 1)).toInt() }
            }
            return starts(height).flatMap { y -> starts(width).map { it to y } }
        }

        const val HEAD = """
precision highp float;
in vec2 vTexture;
out vec4 color;
uniform sampler2D uImage;
uniform vec2 uFrom;
uniform float uStep;
"""
        const val CUT = """$HEAD
void main() {
  // Smaller pictures go on with their edge.
  ivec2 at = min(ivec2(gl_FragCoord.xy + uFrom), textureSize(uImage, 0) - 1);
  color = vec4(texelFetch(uImage, at, 0).rgb, 1.0);
}"""
        const val PUT = """$HEAD
void main() {
  int n = int(uStep);
  ivec2 at = ivec2(gl_FragCoord.xy - uFrom) * n;
  int below = textureSize(uImage, 0).x;
  vec3 sum = vec3(0.0);
  for (int x = 0; x < n; x++) {
    for (int y = 0; y < n; y++) {
      for (int c = 0; c < 3; c++) sum[c] += texelFetch(uImage, at + ivec2(x, y + c * below), 0).r;
    }
  }
  color = vec4(clamp(sum / float(n * n), 0.0, 1.0), 1.0);
}"""

        fun denoiser(width: Int, height: Int, file: File) =
            TiledModel(width, height, 1, file, 256, 24, 1, planes = true)

        fun enlarger(width: Int, height: Int, scale: Int, file: File) =
            TiledModel(width, height, scale, file, 128, 8, 4, planes = false)
    }
}
