package com.example.single_scene.engine

import android.opengl.GLES30

/** Blurs what is not in focus, like a camera with a large lens. */
class Lens(private val width: Int, private val height: Int, private val quad: Int) : AutoCloseable {
    /** How near everything in the layer is. Draw it here before [run]. */
    val near = Surface(width, height)
    private val result = Surface(width, height)

    // The blur is wide, so it needs few pixels: no more than REACH across from the middle.
    private val shrink = maxOf(1f, WIDEST * height / REACH)
    private val small = Array(2) { Surface(maxOf(1, (width / shrink).toInt()), maxOf(1, (height / shrink).toInt())) }
    private val prepare = Compositor.program(Compositor.OUTPUT_VERTEX, HEADER + PREPARE)
    private val gather = Compositor.program(Compositor.OUTPUT_VERTEX, HEADER + GATHER)
    private val mix = Compositor.program(Compositor.OUTPUT_VERTEX, HEADER + MIX)

    fun run(layer: Surface, focus: Focus): Surface {
        GLES30.glDisable(GLES30.GL_BLEND)
        pass(prepare, focus, small[0], "uImage" to layer, "uNear" to near)
        pass(gather, focus, small[1], "uImage" to small[0])
        pass(mix, focus, result, "uImage" to layer, "uNear" to near, "uBlurred" to small[1])
        return result
    }

    private fun pass(program: Int, focus: Focus, target: Surface, vararg pictures: Pair<String, Surface>) {
        GLES30.glUseProgram(program)
        fun at(name: String) = GLES30.glGetUniformLocation(program, name)
        for ((unit, picture) in pictures.withIndex()) {
            GLES30.glActiveTexture(GLES30.GL_TEXTURE0 + unit)
            GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, picture.second.textures[0])
            GLES30.glUniform1i(at(picture.first), unit)
        }
        GLES30.glUniform1f(at("uAt"), focus.at)
        // In pixels of the small picture.
        GLES30.glUniform1f(at("uWidest"), WIDEST * height / shrink * focus.blur)
        GLES30.glUniform2f(at("uPixel"), 1f / small[0].codedWidth, 1f / small[0].codedHeight)
        target.bind()
        GLES30.glBindVertexArray(quad)
        GLES30.glDrawArrays(GLES30.GL_TRIANGLE_STRIP, 0, 4)
        Compositor.checkGl("lens")
    }

    override fun close() {
        listOf(near, result, *small).forEach { it.close() }
        for (program in intArrayOf(prepare, gather, mix)) GLES30.glDeleteProgram(program)
    }

    private companion object {
        /** The largest blur, from its middle to its edge, as a part of the frame's height. */
        const val WIDEST = 0.035f
        const val REACH = 12f

        const val HEADER = """#version 300 es
precision highp float;
uniform sampler2D uImage;
uniform sampler2D uNear;
uniform float uAt;
uniform float uWidest;
uniform vec2 uPixel;
in vec2 vTexture;
out vec4 color;
// How far a point spreads, from 0 to 1. A little depth stays sharp around the focus.
float spreadOf(float near) { return smoothstep(0.05, 0.6, abs(near - uAt)); }
"""

        /** The small picture. Alpha is the spread, negative for what is nearer than the focus. */
        const val PREPARE = """
void main() {
  vec3 sum = vec3(0.0);
  float near = 0.0;
  for (int x = 0; x < 3; x++) {
    for (int y = 0; y < 3; y++) {
      vec2 at = vTexture + (vec2(x, y) - 1.0) / 3.0 * uPixel;
      vec3 c = max(texture(uImage, at).rgb, 0.0);
      sum += c * c;
      near += texture(uNear, at).r;
    }
  }
  near /= 9.0;
  float spread = spreadOf(near) * uWidest;
  color = vec4(sum / 9.0, near > uAt ? -spread : spread);
}"""

        /** Every place gets the light of those around it that spread as far as here. */
        const val GATHER = """
void main() {
  vec4 middle = texture(uImage, vTexture);
  float own = abs(middle.a);
  vec3 sum = middle.rgb;
  float total = 1.0;
  float angle = 0.0;
  // A spiral, so that the points are equally far from each other.
  for (float r = 0.6; r < uWidest; r += 0.6 / r) {
    angle += 2.39996323;
    vec4 c = texture(uImage, vTexture + vec2(cos(angle), sin(angle)) * r * uPixel);
    float spread = abs(c.a);
    // What is behind does not shine over something sharper in front of it.
    if (c.a > middle.a) spread = min(spread, own * 2.0);
    float w = smoothstep(r - 0.5, r + 0.5, spread);
    sum += mix(sum / total, c.rgb, w);
    total += 1.0;
  }
  color = vec4(sum / total, 1.0);
}"""

        const val MIX = """
uniform sampler2D uBlurred;
void main() {
  vec4 sharp = texture(uImage, vTexture);
  float spread = spreadOf(texture(uNear, vTexture).r) * uWidest;
  vec3 soft = sqrt(max(texture(uBlurred, vTexture).rgb, 0.0));
  color = vec4(mix(sharp.rgb, soft * sharp.a, smoothstep(0.15, 1.0, spread)), sharp.a);
}"""
    }
}
