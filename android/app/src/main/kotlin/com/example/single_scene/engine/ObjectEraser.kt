package com.example.single_scene.engine

import android.opengl.GLES30
import java.io.File
import java.nio.ByteBuffer
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Takes an object out of a video. What is behind it comes from other moments, in which it was
 * seen: a memory of the background is kept, and moved as the camera moves. Only what is never
 * seen is invented, by a model, and then remembered too, so that it stays the same.
 */
class ObjectEraser(
    private val width: Int,
    private val height: Int,
    model: File,
    finding: String,
    private val offsetUs: Long,
) : Change {
    override val looksAhead = Int.MAX_VALUE
    private val painter = GpuModel(model)
    private val reader = FindingReader(finding)
    private val across = Math.round(width * ROOM)
    private val down = Math.round(height * ROOM)

    /** The background as the picture of one moment saw it, the anchor, with some room around. */
    private var memory = Surface(across, down).also { it.clear() }
    private var spare: Surface? = null
    private val result = Surface(width, height)
    private val hole = Surface(reader.size, reader.size)
    private val smallSize = Grey.sizeFor(width, height)
    private val small = Surface(smallSize.first, smallSize.second)
    private val unknown = Surface(256, 256)
    private val asked = Surface(SIDE, SIDE)
    private val invented = Surface(SIDE, SIDE)

    private val shrink = Pass(SHRINK)
    private val learn = Pass(LEARN)
    private val move = Pass(MOVE)
    private val look = Pass(LOOK)
    private val ask = Pass(ASK)
    private val keep = Pass(KEEP)
    private val finish = Pass(FINISH)

    private var anchor: Grey? = null
    private var anchorColours = FloatArray(0)
    private var anchorCounts = BooleanArray(0)

    /** From places in the picture to the same ones in the anchor. */
    private var toAnchor = plane()

    /** How much brighter the picture is than the anchor. */
    private var gain = floatArrayOf(1f, 1f, 1f)

    override fun ahead(picture: Surface, timeUs: Long) {
        showHole(timeUs)
        follow(picture)
        remember(picture)
    }

    override fun change(picture: Surface, timeUs: Long, onPart: (Float) -> Unit): Surface {
        showHole(timeUs)
        follow(picture)
        remember(picture)
        invent(picture)
        finish.draw(
            result,
            mapOf("uPicture" to picture.id, "uHole" to hole.id, "uMemory" to memory.id),
            mapOf("uPlane" to texturePlane(toAnchor), "uGain" to gain),
        )
        return result
    }

    private val Surface.id get() = textures[0]

    /** Red is what has to go, and green a little more, which may still show some of it. */
    private fun showHole(timeUs: Long) {
        val n = reader.size
        val map = reader.at(timeUs + offsetUs, holds = reader.times.size == 1)
        val likely = FloatArray(n * n) { i -> map?.let { FoundMaps.likely(it[i]) } ?: 0f }
        // Rows and columns are not equally wide in the picture.
        val wide = max(1, (REACH * n * min(width, height) / width).roundToInt())
        val high = max(1, (REACH * n * min(width, height) / height).roundToInt())
        val near = grown(likely, n, wide, high)
        val far = grown(near, n, max(1, wide / 2), max(1, high / 2))
        val data = ByteBuffer.allocateDirect(n * n * 4)
        for (i in 0 until n * n) {
            data.put((near[i] * 255).toInt().toByte()).put((far[i] * 255).toInt().toByte()).put(0).put(-1)
        }
        data.rewind()
        val texture = IntArray(1)
        GLES30.glGenTextures(1, texture, 0)
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, texture[0])
        GLES30.glTexImage2D(GLES30.GL_TEXTURE_2D, 0, GLES30.GL_RGBA8, n, n, 0, GLES30.GL_RGBA, GLES30.GL_UNSIGNED_BYTE, data)
        GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, GLES30.GL_TEXTURE_MIN_FILTER, GLES30.GL_LINEAR)
        copy.value.draw(hole, mapOf("uImage" to texture[0]))
        GLES30.glDeleteTextures(1, texture, 0)
        counts = far
    }

    private val copy = lazy { Pass(COPY) }
    private var counts = FloatArray(0)

    private fun grown(map: FloatArray, n: Int, wide: Int, high: Int): FloatArray {
        val rows = FloatArray(n * n) { i ->
            val x = i % n
            var most = 0f
            for (k in max(0, x - wide)..min(n - 1, x + wide)) most = max(most, map[i - x + k])
            most
        }
        return FloatArray(n * n) { i ->
            val y = i / n
            var most = 0f
            for (k in max(0, y - high)..min(n - 1, y + high)) most = max(most, rows[k * n + i % n])
            most
        }
    }

    /** Finds how the camera moved since the anchor, and takes a new one before the room runs out. */
    private fun follow(picture: Surface) {
        val (w, h) = smallSize
        shrink.draw(small, mapOf("uImage" to picture.id))
        val colours = small.floats()
        val open = BooleanArray(w * h) { i ->
            val n = reader.size
            counts[(i / w * n + n / 2) / h * n + (i % w * n + n / 2) / w] < 0.05f
        }
        val now = Grey(
            w, h, FloatArray(w * h) { colours[it * 4] * 0.2126f + colours[it * 4 + 1] * 0.7152f + colours[it * 4 + 2] * 0.0722f }, open,
        )
        val old = anchor
        if (old != null) {
            var fit = old.findIn(now, inverse(toAnchor))
            // A sudden movement can lead astray, so look again from nowhere.
            if (fit.same < SURE) old.findIn(now, plane()).let { if (it.same > fit.same) fit = it }
            if (fit.same < SURE) {
                // Another scene: nothing of before helps.
                memory.clear()
                toAnchor = plane()
                setAnchor(now, colours, open)
                return
            }
            toAnchor = inverse(fit.plane)
            compare(colours, open)
            if (!isFar()) return
            val to = spare ?: Surface(across, down)
            move.draw(
                to, mapOf("uMemory" to memory.id),
                mapOf("uPlane" to texturePlane(toAnchor), "uGain" to gain, "uRoom" to floatArrayOf(ROOM)),
            )
            spare = memory
            memory = to
        }
        toAnchor = plane()
        setAnchor(now, colours, open)
    }

    private fun setAnchor(now: Grey, colours: FloatArray, open: BooleanArray) {
        anchor = now
        anchorColours = colours
        anchorCounts = open
        gain = floatArrayOf(1f, 1f, 1f)
    }

    /** The camera can change its exposure and colours on the way. */
    private fun compare(colours: FloatArray, open: BooleanArray) {
        val (w, h) = smallSize
        val here = DoubleArray(3)
        val there = DoubleArray(3)
        val m = toAnchor
        for (y in 2 until h - 2 step 3) for (x in 2 until w - 2 step 3) {
            val i = y * w + x
            if (!open[i]) continue
            val u = (x + 0.5 - w / 2.0) / h
            val v = (y + 0.5) / h - 0.5
            val q = m[6] * u + m[7] * v + m[8]
            val ax = ((m[0] * u + m[1] * v + m[2]) / q * h + w / 2.0).toInt()
            val ay = (((m[3] * u + m[4] * v + m[5]) / q + 0.5) * h).toInt()
            if (ax !in 0 until w || ay !in 0 until h) continue
            val k = ay * w + ax
            if (!anchorCounts[k]) continue
            // Something else moved here, or the light is off the scale.
            if ((0..2).any { abs(colours[i * 4 + it] - anchorColours[k * 4 + it]) > 0.15f || colours[i * 4 + it] > 0.97f }) continue
            for (c in 0..2) {
                here[c] += colours[i * 4 + c].toDouble()
                there[c] += anchorColours[k * 4 + c].toDouble()
            }
        }
        gain = FloatArray(3) { c -> if (there[c] < 1) 1f else (here[c] / there[c]).toFloat().coerceIn(0.7f, 1.4f) }
    }

    /** Whether the edge of the picture comes near the end of the memory. */
    private fun isFar(): Boolean {
        val shape = smallSize.first.toDouble() / smallSize.second
        for (x in doubleArrayOf(-0.5, 0.5)) for (y in doubleArrayOf(-0.5, 0.5)) {
            val u = x * shape
            val q = toAnchor[6] * u + toAnchor[7] * y + toAnchor[8]
            val a = (toAnchor[0] * u + toAnchor[1] * y + toAnchor[2]) / q / shape
            val b = (toAnchor[3] * u + toAnchor[4] * y + toAnchor[5]) / q
            if (abs(a) > ROOM / 2 - 0.02 || abs(b) > ROOM / 2 - 0.02) return true
            // Closer or further away, the memory would be too coarse or too fine.
            if (abs(a - x) + abs(b - y) > 0.3) return true
        }
        return false
    }

    /** A plane for shaders, which count from 0 to 1 in both directions. */
    private fun texturePlane(plane: Plane): FloatArray {
        val shape = smallSize.first.toDouble() / smallSize.second
        val before = doubleArrayOf(shape, 0.0, -shape / 2, 0.0, 1.0, -0.5, 0.0, 0.0, 1.0)
        val after = doubleArrayOf(1 / shape, 0.0, 0.5, 0.0, 1.0, 0.5, 0.0, 0.0, 1.0)
        return times(after, times(plane, before)).let { m -> FloatArray(9) { m[it].toFloat() } }
    }

    /** Puts everything into the memory that is background now. */
    private fun remember(picture: Surface) = learn.draw(
        memory,
        mapOf("uPicture" to picture.id, "uHole" to hole.id),
        mapOf(
            "uPlane" to texturePlane(inverse(toAnchor)), "uGain" to gain, "uRoom" to floatArrayOf(ROOM),
            "uPixel" to floatArrayOf(1f / width, 1f / height),
        ),
    )

    /** Fills what no moment shows. */
    private fun invent(picture: Surface) {
        // A second time only when the first part was too large to see the rest.
        for (round in 0 until 2) {
            look.draw(
                unknown, mapOf("uHole" to hole.id, "uMemory" to memory.id), mapOf("uPlane" to texturePlane(toAnchor)),
            )
            val found = unknown.floats()
            var left = 256
            var top = 256
            var right = -1
            var bottom = -1
            for (i in 0 until 256 * 256) if (found[i * 4] > 0.5f) {
                left = min(left, i % 256)
                right = max(right, i % 256)
                top = min(top, i / 256)
                bottom = max(bottom, i / 256)
            }
            if (right < 0) return
            // Enough around it to see what belongs there.
            fun span(from: Int, to: Int, size: Int): Pair<Float, Float> {
                val wanted = max((to + 1 - from) / 256f * 2f + 0.04f, min(1f, SIDE.toFloat() / size)).coerceAtMost(1f)
                val start = ((from + to + 1) / 512f - wanted / 2).coerceIn(0f, 1 - wanted)
                return start to wanted
            }
            val (x, w) = span(left, right, width)
            val (y, h) = span(top, bottom, height)
            val part = floatArrayOf(x, y, w, h)
            ask.draw(
                asked,
                mapOf("uPicture" to picture.id, "uHole" to hole.id, "uMemory" to memory.id),
                mapOf("uPlane" to texturePlane(toAnchor), "uGain" to gain, "uPart" to part),
            )
            val seen = asked.floats()
            val count = SIDE * SIDE
            val input = FloatArray(4 * count)
            for (i in 0 until count) {
                val known = if (seen[i * 4 + 3] > 0.5f) 1f else 0f
                input[i] = known - 0.5f
                for (c in 0..2) input[(c + 1) * count + i] = (seen[i * 4 + c].coerceIn(0f, 1f) * 2 - 1) * known
            }
            val made = painter.run(input)
            invented.put(
                FloatArray(count * 4) { i ->
                    if (i % 4 == 3) 1f else ((made[i % 4 * count + i / 4] + 1) / 2).coerceIn(0f, 1f)
                },
            )
            // Only where nothing is known yet: what is there covers it.
            GLES30.glBlendFunc(GLES30.GL_ONE_MINUS_DST_ALPHA, GLES30.GL_ONE)
            keep.draw(
                memory, mapOf("uInvented" to invented.id, "uHole" to hole.id),
                mapOf(
                    "uPlane" to texturePlane(inverse(toAnchor)), "uGain" to gain, "uPart" to part,
                    "uRoom" to floatArrayOf(ROOM),
                ),
                blend = true,
            )
            GLES30.glBlendFunc(GLES30.GL_ONE, GLES30.GL_ONE_MINUS_SRC_ALPHA)
        }
    }

    override fun close() {
        painter.close()
        reader.close()
        listOfNotNull(memory, spare, result, hole, small, unknown, asked, invented).forEach { it.close() }
        listOf(shrink, learn, move, look, ask, keep, finish).forEach { it.close() }
        if (copy.isInitialized()) copy.value.close()
    }

    internal companion object {
        const val SIDE = 512

        /** The memory is this much wider and higher than the picture. */
        const val ROOM = 1.25f

        /** How far around the object the picture is replaced too, in parts of its shorter side. */
        const val REACH = 0.016f

        /** Below this, two moments do not show the same place. */
        const val SURE = 0.55

        const val HEAD = """
precision highp float;
in vec2 vTexture;
out vec4 color;
uniform sampler2D uImage;
uniform sampler2D uPicture;
uniform sampler2D uHole;
uniform sampler2D uMemory;
uniform mat3 uPlane;
uniform vec3 uGain;
uniform float uRoom;
uniform vec4 uPart;
vec2 seen(vec2 at) { vec3 p = uPlane * vec3(at, 1.0); return p.xy / p.z; }
vec2 inMemory(vec2 at) { return (at - 0.5) / $ROOM + 0.5; }
float gone(vec2 at) { return smoothstep(0.25, 0.6, texture(uHole, at).r); }

// Sharper than the chip's own way between pixels, which would blur what is moved.
vec4 sharp(sampler2D image, vec2 at) {
  vec2 size = vec2(textureSize(image, 0));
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
  vec4 sum = texture(image, m) * bc.x * bc.y
      + texture(image, vec2(l.x, m.y)) * a.x * bc.y + texture(image, vec2(h.x, m.y)) * d.x * bc.y
      + texture(image, vec2(m.x, l.y)) * bc.x * a.y + texture(image, vec2(m.x, h.y)) * bc.x * d.y;
  return sum / (bc.x * bc.y + (a.x + d.x) * bc.y + bc.x * (a.y + d.y));
}
"""

        const val COPY = "$HEAD void main() { color = texture(uImage, vTexture); }"

        const val SHRINK = """$HEAD
void main() {
  vec2 cell = vec2(dFdx(vTexture.x), dFdy(vTexture.y));
  vec4 sum = vec4(0.0);
  for (int x = 0; x < 8; x++) for (int y = 0; y < 8; y++) sum += texture(uImage, vTexture + (vec2(x, y) - 3.5) / 8.0 * cell);
  color = sum / 64.0;
}"""

        const val LEARN = """$HEAD
uniform vec2 uPixel;
void main() {
  vec2 at = seen((vTexture - 0.5) * uRoom + 0.5);
  vec2 edge = uPixel * 2.0;
  if (any(lessThan(at, edge)) || any(greaterThan(at, 1.0 - edge)) || texture(uHole, at).g > 0.04) discard;
  color = vec4(sharp(uPicture, at).rgb / uGain, 1.0);
}"""

        const val MOVE = """$HEAD
void main() {
  vec2 at = inMemory(seen((vTexture - 0.5) * uRoom + 0.5));
  if (any(lessThan(at, vec2(0.0))) || any(greaterThan(at, vec2(1.0)))) { color = vec4(0.0); return; }
  vec4 near = texture(uMemory, at);
  // Beside unknown places, only the nearest pixel is right.
  vec4 c = near.a > 0.999 ? sharp(uMemory, at) : texelFetch(uMemory, ivec2(at * vec2(textureSize(uMemory, 0))), 0);
  color = c.a > 0.5 ? vec4(c.rgb / c.a * uGain, 1.0) : vec4(0.0);
}"""

        const val LOOK = """$HEAD
void main() {
  vec2 cell = vec2(dFdx(vTexture.x), dFdy(vTexture.y));
  float open = 0.0;
  for (int x = 0; x < 4; x++) {
    for (int y = 0; y < 4; y++) {
      vec2 at = vTexture + (vec2(x, y) - 1.5) / 4.0 * cell;
      if (gone(at) > 0.0 && texture(uMemory, inMemory(seen(at))).a < 0.99) open = 1.0;
    }
  }
  color = vec4(open);
}"""

        const val ASK = """$HEAD
void main() {
  vec2 at = uPart.xy + vTexture * uPart.zw;
  float hole = texture(uHole, at).g;
  if (hole <= 0.04) { color = vec4(texture(uPicture, at).rgb, 1.0); return; }
  vec4 old = texture(uMemory, inMemory(seen(at)));
  color = old.a > 0.99 ? vec4(old.rgb * uGain, 1.0) : vec4(0.0);
}"""

        const val KEEP = """$HEAD
uniform sampler2D uInvented;
void main() {
  vec2 at = seen((vTexture - 0.5) * uRoom + 0.5);
  vec2 in_ = (at - uPart.xy) / uPart.zw;
  // A little more, for the pixels between which the edge of the picture lies.
  if (any(lessThan(in_, vec2(-0.01))) || any(greaterThan(in_, vec2(1.01))) || texture(uHole, at).g <= 0.0) discard;
  color = vec4(texture(uInvented, in_).rgb / uGain, 1.0);
}"""

        const val FINISH = """$HEAD
void main() {
  vec3 own = texture(uPicture, vTexture).rgb;
  float part = gone(vTexture);
  if (part > 0.0) {
    vec2 at = inMemory(seen(vTexture));
    vec4 old = texture(uMemory, at);
    if (old.a > 0.999) old = sharp(uMemory, at);
    if (old.a > 0.5) own = mix(own, old.rgb / old.a * uGain, part);
  }
  color = vec4(own, 1.0);
}"""
    }
}
