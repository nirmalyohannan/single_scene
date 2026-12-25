package com.example.single_scene.engine

import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin

/** Fourier transform of [size] complex numbers, a power of two. */
class Fft(val size: Int) {
    private val cosines = FloatArray(size / 2) { cos(2 * PI * it / size).toFloat() }
    private val sines = FloatArray(size / 2) { sin(2 * PI * it / size).toFloat() }
    private val order = IntArray(size) {
        Integer.reverse(it) ushr (32 - Integer.numberOfTrailingZeros(size))
    }

    init {
        require(Integer.bitCount(size) == 1 && size >= 2)
    }

    /** Works in place. The inverse gives the values times [size]. */
    fun transform(re: FloatArray, im: FloatArray, inverse: Boolean = false) {
        for (i in 0 until size) {
            val j = order[i]
            if (j <= i) continue
            re[i] = re[j].also { re[j] = re[i] }
            im[i] = im[j].also { im[j] = im[i] }
        }
        var half = 1
        while (half < size) {
            val step = size / half / 2
            for (start in 0 until size step half * 2) {
                for (k in 0 until half) {
                    val c = cosines[k * step]
                    val s = if (inverse) sines[k * step] else -sines[k * step]
                    val a = start + k
                    val b = a + half
                    val x = re[b] * c - im[b] * s
                    val y = re[b] * s + im[b] * c
                    re[b] = re[a] - x
                    im[b] = im[a] - y
                    re[a] += x
                    im[a] += y
                }
            }
            half *= 2
        }
    }
}
