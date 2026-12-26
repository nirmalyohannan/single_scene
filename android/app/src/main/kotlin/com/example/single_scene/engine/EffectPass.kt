package com.example.single_scene.engine

import android.opengl.GLES30

/** An image that can be drawn on and then used as a picture. Its first row is the lowest. */
class Surface(override val codedWidth: Int, override val codedHeight: Int) : Picture, AutoCloseable {
    override val textures = IntArray(1)
    override val yuvToRgb = FloatArray(9)
    override val yuvOffset = FloatArray(3)
    override val crop = floatArrayOf(0f, 0f, 1f, 1f)
    override val rotation = 0
    override val storage = Storage.RGB
    private val target = IntArray(1)

    init {
        GLES30.glGenTextures(1, textures, 0)
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, textures[0])
        GLES30.glTexStorage2D(GLES30.GL_TEXTURE_2D, 1, GLES30.GL_RGBA16F, codedWidth, codedHeight)
        for ((name, value) in listOf(
            GLES30.GL_TEXTURE_MIN_FILTER to GLES30.GL_LINEAR,
            GLES30.GL_TEXTURE_MAG_FILTER to GLES30.GL_LINEAR,
            GLES30.GL_TEXTURE_WRAP_S to GLES30.GL_CLAMP_TO_EDGE,
            GLES30.GL_TEXTURE_WRAP_T to GLES30.GL_CLAMP_TO_EDGE,
        )) {
            GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, name, value)
        }
        GLES30.glGenFramebuffers(1, target, 0)
        GLES30.glBindFramebuffer(GLES30.GL_FRAMEBUFFER, target[0])
        GLES30.glFramebufferTexture2D(
            GLES30.GL_FRAMEBUFFER, GLES30.GL_COLOR_ATTACHMENT0, GLES30.GL_TEXTURE_2D, textures[0], 0,
        )
    }

    fun bind() {
        GLES30.glBindFramebuffer(GLES30.GL_FRAMEBUFFER, target[0])
        GLES30.glViewport(0, 0, codedWidth, codedHeight)
    }

    /** Makes it see-through and ready to draw on. */
    fun clear() {
        bind()
        GLES30.glClearColor(0f, 0f, 0f, 0f)
        GLES30.glClear(GLES30.GL_COLOR_BUFFER_BIT)
    }

    override fun close() {
        GLES30.glDeleteFramebuffers(1, target, 0)
        GLES30.glDeleteTextures(1, textures, 0)
    }
}

/**
 * Applies effects to a picture of the whole frame. All sizes are parts of the
 * frame's height, so every resolution looks the same.
 */
class EffectPass(private val width: Int, private val height: Int, private val quad: Int) : AutoCloseable {
    /** Where the compositor draws the picture to change. */
    val source = Surface(width, height)
    private val result = Surface(width, height)
    private val main = Compositor.program(Compositor.OUTPUT_VERTEX, MAIN)
    private val shrink = Compositor.program(Compositor.OUTPUT_VERTEX, SHRINK)
    private val spread = Compositor.program(Compositor.OUTPUT_VERTEX, SPREAD)
    private val blur = Blur()
    private val glow = Blur()

    fun run(picture: Surface, effects: Effects): Surface {
        GLES30.glDisable(GLES30.GL_BLEND)
        val soft = effects["fxBlur"]
        val base = if (soft > 0) blur.run(picture, 0.04f * soft * height, onlyLight = false) else picture
        val shine = effects["fxGlow"]
        val light = if (shine > 0) glow.run(base, 0.025f * height, onlyLight = true) else base
        GLES30.glUseProgram(main)
        fun set(name: String, value: Float) = GLES30.glUniform1f(GLES30.glGetUniformLocation(main, name), value)
        use(main, "uImage", 0, base)
        use(main, "uLight", 1, light)
        set("uAspect", width.toFloat() / height)
        set("uTime", effects.seconds)
        set("uGlow", shine)
        set("uPixels", effects["fxPixels"])
        set("uWave", effects["fxWave"])
        set("uGlitch", effects["fxGlitch"])
        set("uSplit", effects["fxSplit"])
        set("uLines", effects["fxLines"])
        set("uGrain", effects["fxGrain"])
        set("uFlicker", effects["fxFlicker"])
        fill(result)
        return result
    }

    private fun use(program: Int, name: String, unit: Int, picture: Surface) {
        GLES30.glActiveTexture(GLES30.GL_TEXTURE0 + unit)
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, picture.textures[0])
        GLES30.glUniform1i(GLES30.glGetUniformLocation(program, name), unit)
    }

    private fun fill(surface: Surface) {
        surface.bind()
        GLES30.glBindVertexArray(quad)
        GLES30.glDrawArrays(GLES30.GL_TRIANGLE_STRIP, 0, 4)
        Compositor.checkGl("effect")
    }

    /** Halves the picture until a small blur there is as wide as the wanted one. */
    private inner class Blur : AutoCloseable {
        private val levels = HashMap<Int, Pair<Surface, Surface>>()

        private fun level(i: Int) = levels.getOrPut(i) {
            fun make() = Surface(maxOf(1, (width - 1 shr i) + 1), maxOf(1, (height - 1 shr i) + 1))
            make() to make()
        }

        fun run(picture: Surface, radius: Float, onlyLight: Boolean): Surface {
            var small = radius
            var last = 0
            var from = picture
            while (small > 4 || onlyLight && last == 0) {
                last++
                small /= 2
                // Made before choosing textures, because making one changes the choice.
                val next = level(last).first
                GLES30.glUseProgram(shrink)
                use(shrink, "uImage", 0, from)
                GLES30.glUniform1i(
                    GLES30.glGetUniformLocation(shrink, "uOnlyLight"), if (onlyLight && last == 1) 1 else 0,
                )
                fill(next)
                from = next
            }
            val (first, second) = level(last)
            GLES30.glUseProgram(spread)
            GLES30.glUniform1f(GLES30.glGetUniformLocation(spread, "uRadius"), maxOf(small, 0.01f))
            val step = GLES30.glGetUniformLocation(spread, "uStep")
            use(spread, "uImage", 0, from)
            GLES30.glUniform2f(step, 1f / first.codedWidth, 0f)
            fill(second)
            use(spread, "uImage", 0, second)
            GLES30.glUniform2f(step, 0f, 1f / first.codedHeight)
            fill(first)
            return first
        }

        override fun close() = levels.values.forEach { (a, b) ->
            a.close()
            b.close()
        }
    }

    override fun close() {
        listOf(source, result, blur, glow).forEach { it.close() }
        for (program in intArrayOf(main, shrink, spread)) GLES30.glDeleteProgram(program)
    }

    private companion object {
        const val SHRINK = """#version 300 es
precision highp float;
uniform sampler2D uImage;
uniform bool uOnlyLight;
in vec2 vTexture;
out vec4 color;
void main() {
  color = texture(uImage, vTexture);
  if (uOnlyLight) {
    color.rgb *= smoothstep(0.45, 0.95, dot(color.rgb, vec3(0.2126, 0.7152, 0.0722)));
    color.a = 0.0;
  }
}"""
        const val SPREAD = """#version 300 es
precision highp float;
uniform sampler2D uImage;
uniform vec2 uStep;
uniform float uRadius;
in vec2 vTexture;
out vec4 color;
void main() {
  vec4 sum = vec4(0.0);
  float total = 0.0;
  for (int i = -12; i <= 12; i++) {
    float x = float(i) / uRadius;
    float w = exp(-0.5 * x * x);
    sum += texture(uImage, vTexture + uStep * float(i)) * w;
    total += w;
  }
  color = sum / total;
}"""
        const val MAIN = """#version 300 es
precision highp float;
uniform sampler2D uImage;
uniform sampler2D uLight;
uniform float uAspect;
uniform float uTime;
uniform float uGlow;
uniform float uPixels;
uniform float uWave;
uniform float uGlitch;
uniform float uSplit;
uniform float uLines;
uniform float uGrain;
uniform float uFlicker;
in vec2 vTexture;
out vec4 color;

float random(vec2 p) {
  vec3 q = fract(vec3(p.xyx) * 0.1031);
  q += dot(q, q.yzx + 33.33);
  return fract((q.x + q.y) * q.z);
}

// Smoothly changing, from 0 to 1.
float noise(vec2 p) {
  vec2 i = floor(p);
  vec2 f = p - i;
  f = f * f * (3.0 - 2.0 * f);
  return mix(
      mix(random(i), random(i + vec2(1.0, 0.0)), f.x),
      mix(random(i + vec2(0.0, 1.0)), random(i + 1.0), f.x), f.y);
}

vec4 read(vec2 at) {
  if (uPixels == 0.0) return texture(uImage, at);
  // The average of a square, measured from the middle of the frame.
  vec2 size = vec2(1.0 / uAspect, 1.0) * mix(0.004, 0.08, uPixels);
  vec2 corner = floor((at - 0.5) / size) * size + 0.5;
  vec4 sum = vec4(0.0);
  for (int x = 0; x < 4; x++) {
    for (int y = 0; y < 4; y++) {
      sum += texture(uImage, corner + (vec2(x, y) + 0.5) * 0.25 * size);
    }
  }
  return sum / 16.0;
}

void main() {
  vec2 at = vTexture;
  float down = 1.0 - at.y;
  // Long videos would otherwise run out of digits.
  float time = mod(uTime, 1000.0);
  at.x += uWave * 0.02 * sin(6.2832 * (down * 3.0 + time * 0.8)) / uAspect;
  at.y += uWave * 0.01 * sin(6.2832 * (vTexture.x * 2.0 + time * 0.6));
  float apart = uSplit * 0.02 / uAspect;
  if (uGlitch > 0.0) {
    // A new pattern 12 times a second, with quiet moments in between.
    float now = floor(time * 12.0);
    if (random(vec2(now, 7.0)) < 0.35 + 0.6 * uGlitch) {
      float strip = floor(down * mix(8.0, 30.0, random(vec2(now, 3.0))));
      if (random(vec2(strip, now)) < 0.15 + 0.35 * uGlitch) {
        at.x += (random(vec2(strip + 50.0, now)) - 0.5) * 0.3 * uGlitch;
      }
      apart += (random(vec2(now, 11.0)) - 0.5) * 0.03 * uGlitch / uAspect;
    }
  }
  vec4 c = read(at);
  if (apart != 0.0) {
    vec4 r = read(at - vec2(apart, 0.0));
    vec4 b = read(at + vec2(apart, 0.0));
    c = vec4(r.r, c.g, b.b, max(c.a, max(r.a, b.a)));
  }
  if (uGlow > 0.0) {
    vec3 light = clamp(texture(uLight, at).rgb * 1.5 * uGlow, 0.0, 1.0);
    // Adds light without making white parts flat. It also shines past the edge.
    c.rgb = c.rgb + light * (1.0 - clamp(c.rgb, 0.0, 1.0));
  }
  float change = 1.0;
  change *= 1.0 - uLines * 0.5 * (0.5 - 0.5 * cos(6.2832 * down * 180.0));
  change *= 1.0 - uFlicker * 0.45 * noise(vec2(time * 11.0, 0.5));
  c.rgb *= change;
  if (uGrain > 0.0) {
    float now = floor(time * 24.0);
    vec2 cell = vec2(vTexture.x * uAspect, down) * 600.0 + vec2(random(vec2(now, 1.0)), random(vec2(now, 2.0))) * 500.0;
    float light = c.a > 0.0 ? dot(c.rgb, vec3(0.2126, 0.7152, 0.0722)) / c.a : 0.0;
    // Film shows the most grain in the middle tones.
    float strength = 0.35 + 2.6 * light * (1.0 - min(light, 1.0));
    c.rgb = max(c.rgb + (noise(cell) - 0.5) * 0.3 * uGrain * strength * c.a, 0.0);
  }
  color = c;
}"""
    }
}
