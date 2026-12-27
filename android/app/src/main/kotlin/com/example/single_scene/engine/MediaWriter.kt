package com.example.single_scene.engine

import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.media.MediaMuxer
import android.view.Surface
import java.nio.ByteBuffer
import java.nio.ByteOrder

/** Encodes frames drawn on [surface], and optional sound, into an MP4 file. */
class MediaWriter(
    path: String,
    width: Int,
    height: Int,
    framesPerSecond: Float,
    encoder: EncoderChoice,
    hasAudio: Boolean,
    /** Seconds between frames that can be decoded on their own. */
    keyFrames: Float = 1f,
    /** Says that the colours are normal ones, even with ten bits. */
    plain: Boolean = !encoder.hdr,
) : AutoCloseable {
    private class Encoder(val codec: MediaCodec) {
        var track = -1
        var done = false
    }

    private class Packet(val encoder: Encoder, val data: ByteBuffer, val info: MediaCodec.BufferInfo)

    private val muxer = MediaMuxer(path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
    private val video = Encoder(MediaCodec.createByCodecName(encoder.name))
    private val audio =
        if (hasAudio) Encoder(MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)) else null
    private val encoders = listOfNotNull(video, audio)
    private val info = MediaCodec.BufferInfo()
    private var muxing = false

    /** Finished data that arrived before the muxer knew every track. */
    private val early = ArrayList<Packet>()
    val surface: Surface

    init {
        val format = MediaFormat.createVideoFormat(encoder.mime, width, height).apply {
            setInteger(
                MediaFormat.KEY_COLOR_FORMAT,
                MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface,
            )
            setInteger(MediaFormat.KEY_BIT_RATE, encoder.bitRate)
            setFloat(MediaFormat.KEY_FRAME_RATE, framesPerSecond)
            setFloat(MediaFormat.KEY_I_FRAME_INTERVAL, keyFrames)
            setInteger(MediaFormat.KEY_COLOR_RANGE, MediaFormat.COLOR_RANGE_LIMITED)
            if (encoder.hdr) {
                setInteger(MediaFormat.KEY_PROFILE, MediaCodecInfo.CodecProfileLevel.HEVCProfileMain10)
            }
            if (!plain) {
                setInteger(MediaFormat.KEY_COLOR_STANDARD, MediaFormat.COLOR_STANDARD_BT2020)
                setInteger(MediaFormat.KEY_COLOR_TRANSFER, MediaFormat.COLOR_TRANSFER_HLG)
            } else {
                setInteger(MediaFormat.KEY_COLOR_STANDARD, MediaFormat.COLOR_STANDARD_BT709)
                setInteger(MediaFormat.KEY_COLOR_TRANSFER, MediaFormat.COLOR_TRANSFER_SDR_VIDEO)
            }
        }
        video.codec.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        surface = video.codec.createInputSurface()
        video.codec.start()
        audio?.codec?.apply {
            val sound =
                MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, AudioMixer.RATE, 2)
            sound.setInteger(MediaFormat.KEY_BIT_RATE, AUDIO_BIT_RATE)
            sound.setInteger(
                MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC,
            )
            configure(sound, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            start()
        }
    }

    /** Adds stereo samples. [firstSample] counts from the start of the file. */
    fun writeAudio(samples: FloatArray, firstSample: Long) {
        val codec = audio!!.codec
        var done = 0
        while (done < samples.size) {
            val index = awaitInput(codec)
            val buffer = codec.getInputBuffer(index)!!.order(ByteOrder.nativeOrder())
            buffer.clear()
            val count = minOf(samples.size - done, buffer.remaining() / 2) and 1.inv()
            for (i in done until done + count) {
                buffer.putShort(Math.round(samples[i] * 32767f).toShort())
            }
            codec.queueInputBuffer(index, 0, count * 2, sampleTimeUs(firstSample + done / 2), 0)
            done += count
        }
    }

    private fun awaitInput(codec: MediaCodec): Int {
        val deadline = System.nanoTime() + STALL_NS
        while (true) {
            check(System.nanoTime() < deadline) { "The audio encoder stopped responding" }
            val index = codec.dequeueInputBuffer(2_000)
            if (index >= 0) return index
            drain()
        }
    }

    private fun sampleTimeUs(sample: Long) = sample * Scene.US / AudioMixer.RATE

    /** Writes whatever is finished. Call after every frame. */
    fun drain() = encoders.forEach { drain(it, 0) }

    fun finish(sampleCount: Long) {
        video.codec.signalEndOfInputStream()
        audio?.codec?.let {
            it.queueInputBuffer(
                awaitInput(it), 0, 0, sampleTimeUs(sampleCount), MediaCodec.BUFFER_FLAG_END_OF_STREAM,
            )
        }
        val deadline = System.nanoTime() + STALL_NS
        while (encoders.any { !it.done }) {
            check(System.nanoTime() < deadline) { "The encoder stopped responding" }
            encoders.forEach { drain(it, 5_000) }
        }
        muxer.stop()
    }

    private fun drain(encoder: Encoder, waitUs: Long) {
        while (!encoder.done) {
            val index = encoder.codec.dequeueOutputBuffer(info, waitUs)
            if (index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                encoder.track = muxer.addTrack(encoder.codec.outputFormat)
                if (encoders.all { it.track >= 0 }) startMuxer()
                continue
            }
            if (index < 0) return
            val config = info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0
            if (info.size > 0 && !config) {
                val data = encoder.codec.getOutputBuffer(index)!!
                if (muxing) muxer.writeSampleData(encoder.track, data, info) else hold(encoder, data)
            }
            if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) encoder.done = true
            encoder.codec.releaseOutputBuffer(index, false)
        }
    }

    private fun startMuxer() {
        muxer.start()
        muxing = true
        early.forEach { muxer.writeSampleData(it.encoder.track, it.data, it.info) }
        early.clear()
    }

    private fun hold(encoder: Encoder, data: ByteBuffer) {
        data.position(info.offset).limit(info.offset + info.size)
        val copy = ByteBuffer.allocateDirect(info.size).apply { put(data); flip() }
        val copyInfo = MediaCodec.BufferInfo().apply {
            set(0, info.size, info.presentationTimeUs, info.flags)
        }
        early.add(Packet(encoder, copy, copyInfo))
    }

    override fun close() {
        encoders.forEach { it.codec.release() }
        surface.release()
        muxer.release()
    }

    private companion object {
        const val AUDIO_BIT_RATE = 256_000
        const val STALL_NS = 30_000_000_000L
    }
}
