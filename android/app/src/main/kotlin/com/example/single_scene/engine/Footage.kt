package com.example.single_scene.engine

import android.opengl.GLES30
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.exp
import kotlin.math.ln
import kotlin.math.pow

/**
 * What the numbers in a picture mean: how much light each level stands for,
 * and which colours its red, green and blue are.
 */
class Footage private constructor(
    /** As in the Footage enum in grade.dart, or one of the standards below. */
    val name: String,
    private val primaries: Primaries,
    /** Light in front of the camera, instead of light from the screen. */
    val isScene: Boolean,
    /** Cameras that count levels from 0 to 1023, whatever the file says. */
    private val countsAll: Boolean = false,
    /** The light of a level from 0 to 1. White paper is 1. */
    private val lightOf: (Double) -> Double,
) {
    /** The light of [LEVELS] levels from 0 to 1. */
    val light: FloatArray by lazy {
        FloatArray(LEVELS) {
            val level = it / (LEVELS - 1.0)
            // Video has been stretched so that levels 64 to 940 are 0 to 1.
            lightOf(if (countsAll) (level * 876 + 64) / 1023 else level).toFloat()
        }
    }

    /** From this footage's colours to the frame's, column by column. */
    fun toFrame(hdr: Boolean): FloatArray =
        if (hdr) primaries.to(Primaries.BT2020) else primaries.to(Primaries.BT709)

    /** Corners of the colours that can be mixed. White is always D65. */
    private class Primaries(vararg val xy: Double) {
        private val toXyz: DoubleArray by lazy {
            // Columns of the three colours, each as strong as needed to give white.
            val m = DoubleArray(9)
            for (i in 0 until 3) {
                val (x, y) = xy[i * 2] to xy[i * 2 + 1]
                m[i * 3] = x / y
                m[i * 3 + 1] = 1.0
                m[i * 3 + 2] = (1 - x - y) / y
            }
            val white = doubleArrayOf(0.3127 / 0.3290, 1.0, (1 - 0.3127 - 0.3290) / 0.3290)
            val inverse = inverse(m)
            for (i in 0 until 3) {
                val strength = (0 until 3).sumOf { inverse[it * 3 + i] * white[it] }
                for (j in 0 until 3) m[i * 3 + j] *= strength
            }
            m
        }

        fun to(other: Primaries): FloatArray {
            val a = inverse(other.toXyz)
            val b = toXyz
            return FloatArray(9) { at ->
                (0 until 3).sumOf { a[it * 3 + at % 3] * b[at / 3 * 3 + it] }.toFloat()
            }
        }

        private fun inverse(m: DoubleArray): DoubleArray {
            fun minor(a: Int, b: Int, c: Int, d: Int) = m[a] * m[d] - m[b] * m[c]
            val first = minor(4, 5, 7, 8)
            val second = minor(5, 3, 8, 6)
            val third = minor(3, 4, 6, 7)
            val whole = m[0] * first + m[1] * second + m[2] * third
            return doubleArrayOf(
                first, minor(2, 1, 8, 7), minor(1, 2, 4, 5),
                second, minor(0, 2, 6, 8), minor(2, 0, 5, 3),
                third, minor(1, 0, 7, 6), minor(0, 1, 3, 4),
            ).also { for (i in it.indices) it[i] /= whole }
        }

        companion object {
            val BT709 = Primaries(0.64, 0.33, 0.30, 0.60, 0.15, 0.06)
            val BT2020 = Primaries(0.708, 0.292, 0.170, 0.797, 0.131, 0.046)
            val S_GAMUT3_CINE = Primaries(0.766, 0.275, 0.225, 0.800, 0.089, -0.087)
            val V_GAMUT = Primaries(0.730, 0.280, 0.165, 0.840, 0.100, -0.030)
            val ARRI_3 = Primaries(0.6840, 0.3130, 0.2210, 0.8480, 0.0861, -0.1020)
            val ARRI_4 = Primaries(0.7347, 0.2653, 0.1424, 0.8576, 0.0991, -0.0308)
            val CINEMA_GAMUT = Primaries(0.740, 0.270, 0.170, 1.140, 0.080, -0.100)
        }
    }

    companion object {
        const val LEVELS = 1024

        /** Brightness of white paper on an HDR screen, of 1000 (ITU-R BT.2408). */
        const val PAPER = 203.0 / 1000

        val SDR = Footage("sdr", Primaries.BT709, isScene = false) { it.pow(2.4) }

        /** Light as sent, before the brightness of the screen changes it. */
        val HLG = Footage("hlg", Primaries.BT2020, isScene = false) {
            if (it <= 0.5) it * it / 3 else (exp((it - 0.55991073) / 0.17883277) + 0.28466892) / 12
        }
        val PQ = Footage("pq", Primaries.BT2020, isScene = false) {
            val p = it.pow(1 / 78.84375)
            10 * (maxOf(p - 0.8359375, 0.0) / (18.8515625 - 18.6875 * p)).pow(1 / 0.1593017578125) / PAPER
        }

        private val cameras = listOf(
            // OPPO O-Log white paper v1. Its own conversion scales 18% grey like this.
            Footage("oLog", Primaries.BT2020, true) {
                (exp((it - 0.614) / 0.139) - 0.019) / 16 * 7.37235
            },
            Footage("oLog2", Primaries.BT2020, true) { appleLike(it, 0.006) },
            Footage("appleLog", Primaries.BT2020, true) { appleLike(it, 0.01) },
            Footage("sLog3", Primaries.S_GAMUT3_CINE, true, countsAll = true) {
                if (it >= 171.2102946929 / 1023) 10.0.pow((it * 1023 - 420) / 261.5) * 0.19 - 0.01
                else (it * 1023 - 95) * 0.01125 / (171.2102946929 - 95)
            },
            Footage("vLog", Primaries.V_GAMUT, true, countsAll = true) {
                if (it < 0.181) (it - 0.125) / 5.6 else 10.0.pow((it - 0.598206) / 0.241514) - 0.00873
            },
            Footage("cLog3", Primaries.CINEMA_GAMUT, true, countsAll = true) {
                0.9 * when {
                    it < 0.097465473 -> -(10.0.pow((0.12783901 - it) / 0.36726845) - 1) / 14.98325
                    it <= 0.15277891 -> (it - 0.12512219) / 1.9754798
                    else -> (10.0.pow((it - 0.12240537) / 0.36726845) - 1) / 14.98325
                }
            },
            // Exposure index 800.
            Footage("logC3", Primaries.ARRI_3, true) {
                if (it > 0.1496582) (10.0.pow((it - 0.385537) / 0.2471896) - 0.052272) / 5.555556
                else (it - 0.092809) / 5.367655
            },
            Footage("logC4", Primaries.ARRI_4, true) {
                val a = (2.0.pow(18) - 16) / 117.45
                val b = (1023.0 - 95) / 1023
                val c = 95.0 / 1023
                val s = 7 * ln(2.0) * 2.0.pow(7 - 14 * c / b) / (a * b)
                val t = (2.0.pow(14 * (-c / b) + 6) - 64) / a
                if (it >= 0) (2.0.pow(14 * (it - c) / b + 6) - 64) / a else it * s + t
            },
            Footage("fLog", Primaries.BT2020, true, countsAll = true) {
                if (it < 0.100537775223865) (it - 0.092864) / 8.735631
                else (10.0.pow((it - 0.790453) / 0.344676) - 0.009468) / 0.555556
            },
            Footage("fLog2", Primaries.BT2020, true, countsAll = true) {
                if (it < 0.100686685370811) (it - 0.092864) / 8.799461
                else (10.0.pow((it - 0.384316) / 0.245281) - 0.064829) / 5.555556
            },
            Footage("nLog", Primaries.BT2020, true, countsAll = true) {
                if (it < 452.0 / 1023) (it / (650.0 / 1023)).pow(3) - 0.0075
                else exp((it - 619.0 / 1023) / (150.0 / 1023))
            },
        ).associateBy { it.name }

        /** O-Log2 is Apple Log with another start of its curve. */
        private fun appleLike(level: Double, turn: Double): Double {
            val zero = -0.05641088
            return if (level >= 47.28711236 * (turn - zero).pow(2)) {
                2.0.pow((level - 0.69336945) / 0.08550479) - 0.00964052
            } else {
                zero + (level / 47.28711236).pow(0.5)
            }
        }

        fun camera(name: String): Footage = requireNotNull(cameras[name]) { "Unknown footage $name" }
    }
}

/**
 * Turns footage into the colours of the frame. A normal frame holds BT.709
 * colours as a screen shows them; an HDR frame holds HLG signals.
 */
class FootageConverter : AutoCloseable {
    private val texture = IntArray(1)
    private var loaded: Footage? = null
    private val data =
        ByteBuffer.allocateDirect(Footage.LEVELS * 4).order(ByteOrder.nativeOrder()).asFloatBuffer()

    init {
        GLES30.glGenTextures(1, texture, 0)
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, texture[0])
        GLES30.glTexStorage2D(GLES30.GL_TEXTURE_2D, 1, GLES30.GL_R32F, Footage.LEVELS, 1)
        GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, GLES30.GL_TEXTURE_MIN_FILTER, GLES30.GL_NEAREST)
        GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, GLES30.GL_TEXTURE_MAG_FILTER, GLES30.GL_NEAREST)
    }

    /** Sets up a program that contains [SHADER]. */
    fun use(program: Int, footage: Footage, hdr: Boolean) {
        fun at(name: String) = GLES30.glGetUniformLocation(program, name)
        GLES30.glActiveTexture(GLES30.GL_TEXTURE0 + UNIT)
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, texture[0])
        GLES30.glUniform1i(at("uFootage"), UNIT)
        val fits = if (hdr) footage == Footage.HLG else footage == Footage.SDR
        GLES30.glUniform1i(at("uConvert"), if (fits) 0 else if (hdr) 2 else 1)
        if (fits) return
        if (loaded != footage) {
            loaded = footage
            data.clear()
            data.put(footage.light).flip()
            GLES30.glPixelStorei(GLES30.GL_UNPACK_ALIGNMENT, 4)
            GLES30.glTexSubImage2D(
                GLES30.GL_TEXTURE_2D, 0, 0, 0, Footage.LEVELS, 1, GLES30.GL_RED, GLES30.GL_FLOAT, data,
            )
        }
        val isHlg = footage == Footage.HLG
        GLES30.glUniformMatrix3fv(at("uToFrame"), 1, false, footage.toFrame(hdr), 0)
        GLES30.glUniform1i(at("uIsScene"), if (footage.isScene) 1 else 0)
        GLES30.glUniform1i(at("uIsHlg"), if (isHlg) 1 else 0)
        // Few films use more than 1000 of the 10,000 that PQ could describe.
        val brightest = if (footage.isScene) footage.light.last() else (1 / Footage.PAPER).toFloat()
        GLES30.glUniform1f(at("uBrightest"), brightest)
    }

    override fun close() = GLES30.glDeleteTextures(1, texture, 0)

    companion object {
        private const val UNIT = 6

        /** Needs a precision for floats before it. */
        const val SHADER = """
uniform highp sampler2D uFootage;
// 0: these are the frame's colours, 1: to a normal frame, 2: to an HDR frame.
uniform int uConvert;
uniform mat3 uToFrame;
uniform bool uIsScene;
uniform bool uIsHlg;
uniform float uBrightest;

// Keeps values below 0, which wide colours can have.
vec3 power(vec3 c, float e) { return sign(c) * pow(abs(c), vec3(e)); }

vec3 lightOf(vec3 c) {
  vec3 x = clamp(c, 0.0, 1.0) * 1023.0;
  ivec3 i = min(ivec3(x), 1022);
  vec3 a = vec3(texelFetch(uFootage, ivec2(i.r, 0), 0).r, texelFetch(uFootage, ivec2(i.g, 0), 0).r,
      texelFetch(uFootage, ivec2(i.b, 0), 0).r);
  vec3 b = vec3(texelFetch(uFootage, ivec2(i.r + 1, 0), 0).r, texelFetch(uFootage, ivec2(i.g + 1, 0), 0).r,
      texelFetch(uFootage, ivec2(i.b + 1, 0), 0).r);
  return mix(a, b, x - vec3(i));
}

// Leaves dark and middle tones alone and brings the rest below 1.
float soft(float x) {
  const float start = 0.6;
  float u = min((x - start) / (1.0 - start), (uBrightest - start) / (1.0 - start));
  float w = (uBrightest - start) / (1.0 - start);
  return x <= start ? x : start + (1.0 - start) * u * (1.0 + u / (w * w)) / (1.0 + u);
}

vec3 converted(vec3 c) {
  if (uConvert == 0) return c;
  const vec3 wide = vec3(0.2627, 0.6780, 0.0593);
  vec3 light = lightOf(c);
  // An HLG screen shows bright parts brighter still (ITU-R BT.2100).
  if (uIsHlg) light *= pow(max(dot(light, wide), 0.000001), 0.2) / 0.203;
  light = uToFrame * light;
  if (uConvert == 1) {
    // Halfway between keeping the hue and turning white like film does.
    float high = max(light.r, max(light.g, light.b));
    if (high > 0.6) {
      light = mix(light * soft(high) / high, vec3(soft(light.r), soft(light.g), soft(light.b)), 0.5);
    }
    if (!uIsScene) return power(light, 1.0 / 2.4);
    // What a normal camera does with light (ITU-R BT.709).
    return mix(light * 4.5, 1.099 * power(light, 0.45) - 0.099, step(0.018, light));
  }
  if (uIsScene) {
    light *= 0.265;
  } else {
    light *= 0.203;
    light *= pow(max(dot(light, wide), 0.000001), -1.0 / 6.0);
  }
  light = clamp(light, 0.0, 1.0);
  return mix(sqrt(3.0 * light), 0.17883277 * log(max(12.0 * light - 0.28466892, 0.000001)) + 0.55991073,
      step(1.0 / 12.0, light));
}
"""
    }
}
