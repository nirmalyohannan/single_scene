package com.example.single_scene.engine

import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import java.nio.ByteOrder

/** Interleaved samples. [first] counts sample frames from the start of the file. */
class SoundBlock(val rate: Int, val channels: Int, val first: Long, val samples: FloatArray, val frames: Int)

/**
 * Decodes a file's sound in order, about from [fromUs] to [untilUs]. Does
 * nothing if it has none.
 */
fun readSound(
    path: String, fromUs: Long = 0, untilUs: Long = Long.MAX_VALUE, onBlock: (SoundBlock) -> Unit,
) {
    val extractor = MediaExtractor()
    var codec: MediaCodec? = null
    try {
        extractor.setDataSource(path)
        val track = (0 until extractor.trackCount).firstOrNull {
            extractor.getTrackFormat(it).mime.startsWith("audio/")
        } ?: return
        extractor.selectTrack(track)
        val input = extractor.getTrackFormat(track)
        if (fromUs > 0) extractor.seekTo(fromUs, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
        codec = MediaCodec.createDecoderByType(input.mime)
        codec.configure(input, null, null, 0)
        codec.start()
        decode(codec, extractor, input, untilUs, onBlock)
    } finally {
        codec?.release()
        extractor.release()
    }
}

private fun decode(
    codec: MediaCodec, extractor: MediaExtractor, input: MediaFormat, untilUs: Long,
    onBlock: (SoundBlock) -> Unit,
) {
    var format = input
    var samples = FloatArray(0)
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
        if (info.presentationTimeUs >= untilUs) return
        if (info.size > 0) {
            val isFloat = format.getInteger(
                MediaFormat.KEY_PCM_ENCODING, AudioFormat.ENCODING_PCM_16BIT,
            ) == AudioFormat.ENCODING_PCM_FLOAT
            val channels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
            val rate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            val buffer = codec.getOutputBuffer(index)!!.order(ByteOrder.nativeOrder())
            buffer.position(info.offset).limit(info.offset + info.size)
            val count = info.size / if (isFloat) 4 else 2
            if (samples.size < count) samples = FloatArray(count)
            if (isFloat) {
                buffer.asFloatBuffer().get(samples, 0, count)
            } else {
                val shorts = buffer.asShortBuffer()
                for (i in 0 until count) samples[i] = shorts.get(i) / 32768f
            }
            val first = Math.round(info.presentationTimeUs * rate / 1e6)
            onBlock(SoundBlock(rate, channels, first, samples, count / channels))
        }
        codec.releaseOutputBuffer(index, false)
        // Counted after the block was used, which can take longer than decoding.
        deadline = System.nanoTime() + STALL_NS
        if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) return
    }
}

private const val STALL_NS = 10_000_000_000L
