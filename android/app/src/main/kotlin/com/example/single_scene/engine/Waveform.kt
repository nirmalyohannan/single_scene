package com.example.single_scene.engine

import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import java.io.File
import java.nio.ByteOrder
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
        val extractor = MediaExtractor()
        var codec: MediaCodec? = null
        try {
            extractor.setDataSource(path)
            val track = (0 until extractor.trackCount).firstOrNull {
                extractor.getTrackFormat(it).mime.startsWith("audio/")
            } ?: return ByteArray(0)
            extractor.selectTrack(track)
            val input = extractor.getTrackFormat(track)
            codec = MediaCodec.createDecoderByType(input.mime)
            codec.configure(input, null, null, 0)
            codec.start()
            return peaksOf(codec, extractor, input)
        } finally {
            codec?.release()
            extractor.release()
        }
    }

    private fun peaksOf(codec: MediaCodec, extractor: MediaExtractor, input: MediaFormat): ByteArray {
        var format = input
        var peaks = ByteArray(1024)
        var count = 0
        val info = MediaCodec.BufferInfo()
        var inputDone = false
        var deadline = System.nanoTime() + STALL_NS
        while (true) {
            check(System.nanoTime() < deadline) { "The audio decoder stopped responding" }
            while (!inputDone) {
                val index = codec.dequeueInputBuffer(0)
                if (index < 0) break
                val size = extractor.readSampleData(codec.getInputBuffer(index)!!, 0)
                inputDone = size < 0
                codec.queueInputBuffer(
                    index, 0, maxOf(0, size), maxOf(0, extractor.sampleTime),
                    if (inputDone) MediaCodec.BUFFER_FLAG_END_OF_STREAM else 0,
                )
                extractor.advance()
            }
            val index = codec.dequeueOutputBuffer(info, 5_000)
            if (index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) format = codec.outputFormat
            if (index < 0) continue
            deadline = System.nanoTime() + STALL_NS
            if (info.size > 0) {
                val isFloat = format.getInteger(
                    MediaFormat.KEY_PCM_ENCODING, AudioFormat.ENCODING_PCM_16BIT,
                ) == AudioFormat.ENCODING_PCM_FLOAT
                val channels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                val rate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                val buffer = codec.getOutputBuffer(index)!!.order(ByteOrder.nativeOrder())
                buffer.position(info.offset).limit(info.offset + info.size)
                val floats = if (isFloat) buffer.asFloatBuffer() else null
                val shorts = if (isFloat) null else buffer.asShortBuffer()
                val first = info.presentationTimeUs * rate / 1_000_000
                for (i in 0 until (floats?.remaining() ?: shorts!!.remaining())) {
                    val at = ((first + i / channels) * PER_SECOND / rate).toInt()
                    if (at < 0) continue
                    if (at >= peaks.size) peaks = peaks.copyOf(maxOf(at + 1, peaks.size * 2))
                    val level = abs(floats?.get(i) ?: (shorts!!.get(i) / 32768f))
                    val byte = (level * 255).toInt().coerceAtMost(255)
                    if (byte > peaks[at].toInt() and 0xFF) peaks[at] = byte.toByte()
                    count = maxOf(count, at + 1)
                }
            }
            codec.releaseOutputBuffer(index, false)
            if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) return peaks.copyOf(count)
        }
    }

    private const val STALL_NS = 10_000_000_000L
}
