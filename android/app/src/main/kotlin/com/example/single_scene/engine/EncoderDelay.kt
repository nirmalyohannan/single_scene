package com.example.single_scene.engine

import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import java.nio.ByteOrder
import kotlin.math.abs

/**
 * An AAC encoder starts with a little silence, but says that it belongs to the start of the
 * sound. Everything would be heard about 40 ms late.
 */
object EncoderDelay {
    /** Tried once with a click, because not every phone has the same encoder. */
    val samples: Int by lazy { runCatching { measured() }.getOrDefault(USUAL).takeIf { it in 0..4096 } ?: USUAL }

    fun format() = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, AudioMixer.RATE, 2).apply {
        setInteger(MediaFormat.KEY_BIT_RATE, 256_000)
        setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
    }

    /** Corrects the time of a packet. Returns whether it is still needed. */
    fun correct(info: MediaCodec.BufferInfo): Boolean {
        info.presentationTimeUs -= samples * Scene.US / AudioMixer.RATE
        // Rounded times can be just below 0.
        if (info.presentationTimeUs in -100L..0L) info.presentationTimeUs = 0
        return info.presentationTimeUs >= 0
    }

    private fun measured(): Int {
        val encoder = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
        var decoder: MediaCodec? = null
        try {
            encoder.configure(format(), null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            encoder.start()
            val info = MediaCodec.BufferInfo()
            val packets = ArrayDeque<ByteArray>()
            var fed = 0
            var fedPackets = 0
            var heard = 0
            var loudest = 0
            var place = -1
            val deadline = System.nanoTime() + 2_000_000_000L
            while (heard < CLICK + 6144 && System.nanoTime() < deadline) {
                val input = encoder.dequeueInputBuffer(0)
                if (input >= 0) {
                    val buffer = encoder.getInputBuffer(input)!!.order(ByteOrder.nativeOrder())
                    val count = minOf(1024, buffer.remaining() / 4)
                    for (i in fed until fed + count) repeat(2) { buffer.putShort(if (i == CLICK) 30_000 else 0) }
                    encoder.queueInputBuffer(input, 0, count * 4, fed * Scene.US / AudioMixer.RATE, 0)
                    fed += count
                }
                val made = encoder.dequeueOutputBuffer(info, 1_000)
                if (made == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    val format = encoder.outputFormat
                    decoder = MediaCodec.createDecoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
                    decoder.configure(format, null, null, 0)
                    decoder.start()
                } else if (made >= 0) {
                    if (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0 && info.size > 0) {
                        val data = encoder.getOutputBuffer(made)!!
                        data.position(info.offset).limit(info.offset + info.size)
                        packets += ByteArray(info.size).also { data.get(it) }
                    }
                    encoder.releaseOutputBuffer(made, false)
                }
                val codec = decoder ?: continue
                while (packets.isNotEmpty()) {
                    val index = codec.dequeueInputBuffer(0)
                    if (index < 0) break
                    val packet = packets.removeFirst()
                    codec.getInputBuffer(index)!!.put(packet)
                    codec.queueInputBuffer(index, 0, packet.size, fedPackets++ * 1024L * Scene.US / AudioMixer.RATE, 0)
                }
                val index = codec.dequeueOutputBuffer(info, 1_000)
                if (index < 0) continue
                val sound = codec.getOutputBuffer(index)!!.order(ByteOrder.nativeOrder())
                sound.position(info.offset).limit(info.offset + info.size)
                val values = sound.asShortBuffer()
                for (i in 0 until values.remaining() / 2) {
                    val v = abs(values.get(i * 2).toInt())
                    if (v > loudest) {
                        loudest = v
                        place = heard + i
                    }
                }
                heard += values.remaining() / 2
                codec.releaseOutputBuffer(index, false)
            }
            return if (loudest > 1_000) place - CLICK else USUAL
        } finally {
            encoder.release()
            decoder?.release()
        }
    }

    private const val CLICK = 6000
    private const val USUAL = 2048
}
