package com.example.single_scene.engine

import kotlin.math.abs

/**
 * Turns the mix down for a moment where it would be too loud for the file,
 * instead of cutting its peaks off. Leaves everything else exactly as it is.
 */
class Limiter {
    /** The allowed gain of each sample and [LOOK] before it. */
    private var gains = FloatArray(0)
    private val past = FloatArray(LOOK - 1) { 1f }
    private var release = 1f
    private var resting = true

    /** [ahead] is stereo and has [LOOK] more frames than [out] gets. */
    fun apply(ahead: FloatArray, out: FloatArray) {
        val frames = out.size / 2
        val loud = (0 until (frames + LOOK) * 2).any { abs(ahead[it]) > TOP }
        if (!loud && resting) {
            ahead.copyInto(out, 0, 0, out.size)
            return
        }
        val n = frames + LOOK
        if (gains.size < n) gains = FloatArray(n)
        gains.fill(1f, 0, n)
        for (i in 0 until n) {
            val peak = maxOf(abs(ahead[i * 2]), abs(ahead[i * 2 + 1]))
            if (peak <= TOP) continue
            val gain = TOP / peak
            for (k in maxOf(0, i - LOOK + 1)..i) if (gain < gains[k]) gains[k] = gain
        }
        // The average over LOOK samples goes down smoothly before each peak.
        var sum = 0.0
        for (gain in past) sum += gain
        for (i in 0 until frames) {
            release = minOf(gains[i], release + (1.0002f - release) * RELEASE, 1f)
            sum += release
            val gain = (sum / LOOK).toFloat()
            out[i * 2] = (ahead[i * 2] * gain).coerceIn(-1f, 1f)
            out[i * 2 + 1] = (ahead[i * 2 + 1] * gain).coerceIn(-1f, 1f)
            sum -= past[(past0 + i) % past.size]
            past[(past0 + i) % past.size] = release
        }
        past0 = (past0 + frames) % past.size
        resting = past.all { it == 1f }
    }

    private var past0 = 0

    companion object {
        const val LOOK = 240
        private const val TOP = 1f
        private const val RELEASE = 1f / 4_800
    }
}
