package com.example.single_scene.engine

import android.opengl.GLES30
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.max

/**
 * Makes pictures between two frames of a video, for slow motion. It looks for where each part of
 * the picture moves to, then moves it only a part of the way from both sides. Where nothing
 * fits, such as behind something that moved away, the nearer frame is used.
 */
class SmoothMotion : AutoCloseable {
    private val light = Compositor.program(Compositor.OUTPUT_VERTEX, READ + LIGHT)
    private val shrink = Compositor.program(Compositor.OUTPUT_VERTEX, HEADER + SHRINK)
    private val search = Compositor.program(Compositor.OUTPUT_VERTEX, HEADER + SEARCH)
    private val calm = Compositor.program(Compositor.OUTPUT_VERTEX, HEADER + CALM)
    private val mix = Compositor.program(Compositor.OUTPUT_VERTEX, READ + MIX)
    private val quad = IntArray(1)
    private val vertices = IntArray(1)

    /** From detailed to coarse: brightness of both frames, and two images for the movement. */
    private var levels = emptyList<Level>()
    private var result: Surface? = null

    /** The frames that [levels] are about. */
    private var known: Pair<Long, Long>? = null

    private class Level(width: Int, height: Int) : AutoCloseable {
        val light = Surface(width, height)
        val moves = Array(2) { Surface(width, height) }
        override fun close() {
            light.close()
            moves.forEach { it.close() }
        }
    }

    init {
        GLES30.glGenVertexArrays(1, vertices, 0)
        GLES30.glBindVertexArray(vertices[0])
        GLES30.glGenBuffers(1, quad, 0)
        GLES30.glBindBuffer(GLES30.GL_ARRAY_BUFFER, quad[0])
        val data = ByteBuffer.allocateDirect(32).order(ByteOrder.nativeOrder()).asFloatBuffer()
        data.put(floatArrayOf(0f, 0f, 1f, 0f, 0f, 1f, 1f, 1f)).flip()
        GLES30.glBufferData(GLES30.GL_ARRAY_BUFFER, 32, data, GLES30.GL_STATIC_DRAW)
        GLES30.glEnableVertexAttribArray(0)
        GLES30.glVertexAttribPointer(0, 2, GLES30.GL_FLOAT, false, 0, 0)
    }

    /**
     * The picture at [part] of the way from [first] to [second], from 0 to 1. [span] tells which
     * frames they are. It is not larger than needed for [longest] pixels.
     */
    fun between(first: Picture, second: Picture, span: Pair<Long, Long>, part: Float, longest: Int): Picture {
        val width = Math.round(first.codedWidth * first.crop[2])
        val height = Math.round(first.codedHeight * first.crop[3])
        // Sampling a little smaller only costs sharpness.
        val fit = (longest.toFloat() / max(width, height)).let { if (it > 0.7f) 1f else it }
        GLES30.glDisable(GLES30.GL_BLEND)
        if (span != known || levels.isEmpty()) {
            measure(first, second, width, height)
            known = span
        }
        val across = Math.round(width * fit).coerceAtLeast(1)
        val down = Math.round(height * fit).coerceAtLeast(1)
        val target = result?.takeIf { it.codedWidth == across && it.codedHeight == down }
            ?: Surface(across, down).also {
                result?.close()
                result = it
            }
        GLES30.glUseProgram(mix)
        useVideo(mix, first, second)
        use(mix, "uMoves", 6, levels[0].moves[0])
        GLES30.glUniform1f(at(mix, "uPart"), part)
        fill(target)
        return object : Picture by target {
            override val rotation = first.rotation
            override val footage = first.footage
        }
    }

    /**
     * Where everything moves between two frames, at the middle of the way, in parts of the
     * picture. It stays until the next call.
     */
    fun moves(first: Picture, second: Picture): Surface {
        GLES30.glDisable(GLES30.GL_BLEND)
        measure(first, second, first.codedWidth, first.codedHeight)
        known = null
        return levels[0].moves[0]
    }

    private fun measure(first: Picture, second: Picture, width: Int, height: Int) {
        val shrunk = minOf(1f, DETAIL.toFloat() / max(width, height))
        val across = Math.round(width * shrunk).coerceAtLeast(16)
        val down = Math.round(height * shrunk).coerceAtLeast(16)
        if (levels.firstOrNull()?.light?.let { it.codedWidth == across && it.codedHeight == down } != true) {
            levels.forEach { it.close() }
            levels = buildList {
                var (w, h) = across to down
                while (true) {
                    add(Level(w, h))
                    if (max(w, h) <= COARSEST || minOf(w, h) < 16) break
                    w = (w + 1) / 2
                    h = (h + 1) / 2
                }
            }
        }
        GLES30.glUseProgram(light)
        useVideo(light, first, second)
        GLES30.glUniform2f(at(light, "uCell"), 1f / across, 1f / down)
        fill(levels[0].light)
        GLES30.glUseProgram(shrink)
        for (i in 1 until levels.size) {
            use(shrink, "uLight", 0, levels[i - 1].light)
            fill(levels[i].light)
        }
        for (i in levels.indices.reversed()) {
            val level = levels[i]
            val coarser = levels.getOrNull(i + 1)
            GLES30.glUseProgram(search)
            use(search, "uLight", 0, level.light)
            use(search, "uMoves", 1, (coarser ?: level).moves[if (coarser == null) 1 else 0])
            GLES30.glUniform1i(at(search, "uFirst"), if (coarser == null) 1 else 0)
            fill(level.moves[1])
            GLES30.glUseProgram(calm)
            use(calm, "uLight", 0, level.light)
            use(calm, "uMoves", 1, level.moves[1])
            fill(level.moves[0])
        }
    }

    private fun at(program: Int, name: String) = GLES30.glGetUniformLocation(program, name)

    private fun use(program: Int, name: String, unit: Int, picture: Surface) {
        GLES30.glActiveTexture(GLES30.GL_TEXTURE0 + unit)
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, picture.textures[0])
        GLES30.glUniform1i(at(program, name), unit)
    }

    private fun useVideo(program: Int, first: Picture, second: Picture) {
        for ((k, picture) in listOf(first, second).withIndex()) {
            for (i in 0 until 3) {
                GLES30.glActiveTexture(GLES30.GL_TEXTURE0 + k * 3 + i)
                GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, picture.textures.getOrElse(i) { picture.textures[0] })
                GLES30.glUniform1i(at(program, (if (k == 0) "uA" else "uB") + "yuv"[i]), k * 3 + i)
            }
        }
        GLES30.glUniformMatrix3fv(at(program, "uYuvToRgb"), 1, false, first.yuvToRgb, 0)
        GLES30.glUniform3fv(at(program, "uYuvOffset"), 1, first.yuvOffset, 0)
        GLES30.glUniform4fv(at(program, "uCrop"), 1, first.crop, 0)
        GLES30.glUniform2f(at(program, "uPixel"), 1f / first.codedWidth, 1f / first.codedHeight)
        GLES30.glUniform1i(at(program, "uPlanes"), if (first.storage == Storage.PLANES) 1 else 0)
        GLES30.glUniform2fv(at(program, "uPlane"), 1, first.plane, 0)
    }

    private fun fill(surface: Surface) {
        surface.bind()
        GLES30.glBindVertexArray(vertices[0])
        GLES30.glDrawArrays(GLES30.GL_TRIANGLE_STRIP, 0, 4)
        Compositor.checkGl("smooth motion")
    }

    override fun close() {
        levels.forEach { it.close() }
        result?.close()
        GLES30.glDeleteBuffers(1, quad, 0)
        GLES30.glDeleteVertexArrays(1, vertices, 0)
        for (program in intArrayOf(light, shrink, search, calm, mix)) GLES30.glDeleteProgram(program)
    }

    private companion object {
        /** Pixels of the longer side in which movement is looked for. */
        const val DETAIL = 480
        const val COARSEST = 32

        const val HEADER = """#version 300 es
precision highp float;
in vec2 vTexture;
out vec4 color;
"""

        /** Reads both videos. Places are parts of the visible picture. */
        const val READ = HEADER + """
uniform sampler2D uAy;
uniform sampler2D uAu;
uniform sampler2D uAv;
uniform sampler2D uBy;
uniform sampler2D uBu;
uniform sampler2D uBv;
uniform bool uPlanes;
uniform vec2 uPlane;
uniform mat3 uYuvToRgb;
uniform vec3 uYuvOffset;
uniform vec4 uCrop;
uniform vec2 uPixel;
vec2 place(vec2 at) {
  return clamp(uCrop.xy + at * uCrop.zw, uCrop.xy + uPixel * 0.5, uCrop.xy + uCrop.zw - uPixel * 0.5);
}
vec2 chroma(vec2 p) { return min(p + vec2(uPixel.x * 0.5, 0.0), uCrop.xy + uCrop.zw - uPixel); }
vec3 readA(vec2 at) {
  vec2 p = place(at);
  vec4 y = texture(uAy, p);
  vec3 yuv = uPlanes
      ? vec3(dot(y.rg, uPlane), dot(texture(uAu, chroma(p)).rg, uPlane), dot(texture(uAv, chroma(p)).rg, uPlane))
      : y.rgb;
  return uYuvToRgb * (yuv - uYuvOffset);
}
vec3 readB(vec2 at) {
  vec2 p = place(at);
  vec4 y = texture(uBy, p);
  vec3 yuv = uPlanes
      ? vec3(dot(y.rg, uPlane), dot(texture(uBu, chroma(p)).rg, uPlane), dot(texture(uBv, chroma(p)).rg, uPlane))
      : y.rgb;
  return uYuvToRgb * (yuv - uYuvOffset);
}
"""

        /** Brightness of the first frame in red, of the second in green. */
        const val LIGHT = """
uniform vec2 uCell;
void main() {
  vec3 a = vec3(0.0);
  vec3 b = vec3(0.0);
  for (int x = 0; x < 4; x++) {
    for (int y = 0; y < 4; y++) {
      vec2 at = vTexture + (vec2(x, y) - 1.5) * 0.25 * uCell;
      a += readA(at);
      b += readB(at);
    }
  }
  const vec3 luma = vec3(0.2126, 0.7152, 0.0722) / 16.0;
  color = vec4(dot(a, luma), dot(b, luma), 0.0, 1.0);
}"""

        const val SHRINK = """
uniform sampler2D uLight;
void main() {
  vec2 cell = 1.0 / vec2(textureSize(uLight, 0));
  vec4 sum = vec4(0.0);
  for (int x = 0; x < 2; x++) for (int y = 0; y < 2; y++) sum += texture(uLight, vTexture + (vec2(x, y) - 0.5) * cell);
  color = sum * 0.25;
}"""

        /**
         * The movement at the middle of the way, in parts of the picture, that makes both frames most
         * alike around a place. Starts from what a coarser look found nearby.
         */
        const val SEARCH = """
uniform sampler2D uLight;
uniform sampler2D uMoves;
uniform bool uFirst;
vec2 cell;
vec2 near;
float cost(vec2 move) {
  float sum = 0.0;
  for (int x = -2; x <= 2; x++) {
    for (int y = -2; y <= 2; y++) {
      vec2 at = vTexture + vec2(x, y) * cell * 1.25;
      sum += abs(texture(uLight, at - move * 0.5).r - texture(uLight, at + move * 0.5).g);
    }
  }
  // Without a reason to differ, neighbours move together.
  vec2 away = (move - near) / cell;
  return sum / 25.0 + 0.0008 * min(length(away), 8.0);
}
void main() {
  cell = 1.0 / vec2(textureSize(uLight, 0));
  near = vec2(0.0);
  vec2 best = vec2(0.0);
  float least = 1e9;
  if (uFirst) {
    for (int x = -5; x <= 5; x++) {
      for (int y = -5; y <= 5; y++) {
        vec2 move = vec2(x, y) * cell;
        float c = cost(move);
        if (c < least) { least = c; best = move; }
      }
    }
  } else {
    vec2 coarse = 1.0 / vec2(textureSize(uMoves, 0));
    near = texture(uMoves, vTexture).xy;
    best = near;
    least = cost(near);
    for (int i = 0; i < 9; i++) {
      vec2 move = i == 4 ? vec2(0.0) : texture(uMoves, vTexture + vec2(i % 3 - 1, i / 3 - 1) * coarse).xy;
      float c = cost(move);
      if (c < least) { least = c; best = move; }
    }
    vec2 middle = best;
    for (int x = -1; x <= 1; x++) {
      for (int y = -1; y <= 1; y++) {
        if (x == 0 && y == 0) continue;
        vec2 move = middle + vec2(x, y) * cell;
        float c = cost(move);
        if (c < least) { least = c; best = move; }
      }
    }
  }
  // Between whole steps: where a curve through three costs is lowest.
  vec2 h = cell * 0.5;
  float l = cost(best - vec2(h.x, 0.0));
  float r = cost(best + vec2(h.x, 0.0));
  float u = cost(best - vec2(0.0, h.y));
  float d = cost(best + vec2(0.0, h.y));
  vec2 bend = vec2(l + r, u + d) - 2.0 * least;
  vec2 slope = vec2(l - r, u - d);
  if (bend.x > 1e-5) best.x += h.x * clamp(0.5 * slope.x / bend.x, -1.0, 1.0);
  if (bend.y > 1e-5) best.y += h.y * clamp(0.5 * slope.y / bend.y, -1.0, 1.0);
  color = vec4(best, least, 1.0);
}"""

        /** Takes the movement that agrees most with the neighbours, so single mistakes go. */
        const val CALM = """
uniform sampler2D uLight;
uniform sampler2D uMoves;
void main() {
  ivec2 size = textureSize(uMoves, 0);
  ivec2 here = ivec2(gl_FragCoord.xy);
  vec3 all[9];
  float alike[9];
  float own = dot(texelFetch(uLight, here, 0).rg, vec2(0.5));
  for (int i = 0; i < 9; i++) {
    ivec2 at = clamp(here + ivec2(i % 3 - 1, i / 3 - 1), ivec2(0), size - 1);
    all[i] = texelFetch(uMoves, at, 0).xyz;
    // Places of another brightness may belong to something else that moves.
    alike[i] = exp(-8.0 * abs(dot(texelFetch(uLight, at, 0).rg, vec2(0.5)) - own));
  }
  float least = 1e9;
  vec3 best = all[4];
  for (int i = 0; i < 9; i++) {
    float sum = 0.0;
    for (int j = 0; j < 9; j++) sum += alike[j] * distance(all[i].xy, all[j].xy);
    if (sum < least) { least = sum; best = all[i]; }
  }
  // How well it fits stays that of this place.
  color = vec4(best.xy, all[4].z, 1.0);
}"""

        const val MIX = """
uniform sampler2D uMoves;
uniform float uPart;
void main() {
  // Another scene has nothing to do with this one. A few places tell.
  float unlike = 0.0;
  for (int x = 0; x < 6; x++) for (int y = 0; y < 6; y++) unlike += texture(uMoves, (vec2(x, y) + 0.5) / 6.0).z;
  if (unlike / 36.0 > 0.09) {
    color = vec4(uPart < 0.5 ? readA(vTexture) : readB(vTexture), 1.0);
    return;
  }
  vec2 cell = 1.0 / vec2(textureSize(uMoves, 0));
  vec2 best = texture(uMoves, vTexture).xy;
  vec3 a = readA(vTexture - uPart * best);
  vec3 b = readB(vTexture + (1.0 - uPart) * best);
  float off = dot(abs(a - b), vec3(1.0));
  if (off > 0.06) {
    // At the edge of something that moves, one of the sides fits better.
    for (int i = 0; i < 4; i++) {
      vec2 way = vec2(i % 2 * 2 - 1, i / 2 * 2 - 1) * cell * 1.5;
      vec2 move = texture(uMoves, vTexture + way).xy;
      vec3 c = readA(vTexture - uPart * move);
      vec3 d = readB(vTexture + (1.0 - uPart) * move);
      float e = dot(abs(c - d), vec3(1.0));
      if (e < off * 0.7) { off = e; a = c; b = d; }
    }
  }
  float sharp = smoothstep(0.25, 0.7, off);
  color = vec4(mix(a, b, mix(uPart, step(0.5, uPart), sharp)), 1.0);
}"""
    }
}
