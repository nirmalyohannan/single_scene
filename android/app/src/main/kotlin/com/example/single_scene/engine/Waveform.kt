package com.example.single_scene.engine

import java.io.File
import kotlin.math.abs

/** The loudest sample in each hundredth of a second of a file's sound. */
object Waveform {
    const val PER_SECOND = 100

    /** One byte each, 0 to 255. Kept next to the media, because decoding takes a while. */
    fun of(path: String): ByteArray {
        val saved = File("$path.peaks")
        if (saved.exists()) return saved.readBytes()
        val peaks = measure(path)
        val next = File("$path.peaks.new")
        next.writeBytes(peaks)
        next.renameTo(saved)
        return peaks
    }

    fun measure(path: String): ByteArray {
        var peaks = ByteArray(1024)
        var count = 0
        readSound(path) { block ->
            for (i in 0 until block.frames * block.channels) {
                val at = ((block.first + i / block.channels) * PER_SECOND / block.rate).toInt()
                if (at < 0) continue
                if (at >= peaks.size) peaks = peaks.copyOf(maxOf(at + 1, peaks.size * 2))
                val byte = (abs(block.samples[i]) * 255).toInt().coerceAtMost(255)
                if (byte > peaks[at].toInt() and 0xFF) peaks[at] = byte.toByte()
                count = maxOf(count, at + 1)
            }
        }
        return peaks.copyOf(count)
    }
}
