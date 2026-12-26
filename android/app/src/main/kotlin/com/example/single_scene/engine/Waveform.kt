package com.example.single_scene.engine

import java.io.File
import java.util.concurrent.Callable
import java.util.concurrent.ExecutionException
import java.util.concurrent.Executors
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

    /** Long sounds are read in several places at once, because one decoder is slow. */
    fun measure(path: String): ByteArray {
        val lengthUs = probeMedia(path)?.durationUs ?: 0
        val parts = (lengthUs / PART_US).toInt().coerceIn(1, 4)
        if (parts == 1) return measure(path, 0, Long.MAX_VALUE)
        val pool = Executors.newFixedThreadPool(parts)
        try {
            val found = (0 until parts).map { i ->
                pool.submit(
                    Callable {
                        val until = if (i == parts - 1) Long.MAX_VALUE else lengthUs * (i + 1) / parts
                        measure(path, lengthUs * i / parts, until)
                    },
                )
            }.map { it.get() }
            // Parts overlap a little, and each is silent outside its own time.
            val peaks = ByteArray(found.maxOf { it.size })
            for (part in found) {
                for (i in part.indices) {
                    if (part[i].toInt() and 0xFF > peaks[i].toInt() and 0xFF) peaks[i] = part[i]
                }
            }
            return peaks
        } catch (e: ExecutionException) {
            throw e.cause ?: e
        } finally {
            pool.shutdownNow()
        }
    }

    private fun measure(path: String, fromUs: Long, untilUs: Long): ByteArray {
        var peaks = ByteArray(1024)
        var count = 0
        readSound(path, fromUs, untilUs) { block ->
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

    private const val PART_US = 30_000_000L
}
