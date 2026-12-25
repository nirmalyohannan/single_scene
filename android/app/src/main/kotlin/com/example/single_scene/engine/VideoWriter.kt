package com.example.single_scene.engine

import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.media.MediaMuxer
import android.view.Surface

/** Encodes frames drawn on [surface] into an MP4 file. */
class VideoWriter(
    path: String,
    width: Int,
    height: Int,
    framesPerSecond: Int,
    bitRate: Int,
    mime: String = MediaFormat.MIMETYPE_VIDEO_HEVC,
) : AutoCloseable {
    private val codec = MediaCodec.createEncoderByType(mime)
    private val muxer = MediaMuxer(path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
    private val info = MediaCodec.BufferInfo()
    private var track = -1
    val surface: Surface

    init {
        val format = MediaFormat.createVideoFormat(mime, width, height).apply {
            setInteger(
                MediaFormat.KEY_COLOR_FORMAT,
                MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface,
            )
            setInteger(MediaFormat.KEY_BIT_RATE, bitRate)
            setInteger(MediaFormat.KEY_FRAME_RATE, framesPerSecond)
            setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1)
            setInteger(MediaFormat.KEY_COLOR_STANDARD, MediaFormat.COLOR_STANDARD_BT709)
            setInteger(MediaFormat.KEY_COLOR_RANGE, MediaFormat.COLOR_RANGE_LIMITED)
            setInteger(MediaFormat.KEY_COLOR_TRANSFER, MediaFormat.COLOR_TRANSFER_SDR_VIDEO)
        }
        codec.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        surface = codec.createInputSurface()
        codec.start()
    }

    /** Writes whatever the encoder has finished. Call after every frame. */
    fun drain() = drain(untilEnd = false)

    fun finish() {
        codec.signalEndOfInputStream()
        drain(untilEnd = true)
        muxer.stop()
    }

    private fun drain(untilEnd: Boolean) {
        val deadline = System.nanoTime() + 30_000_000_000L
        while (true) {
            check(System.nanoTime() < deadline) { "The encoder stopped responding" }
            val index = codec.dequeueOutputBuffer(info, if (untilEnd) 10_000 else 0)
            when {
                index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                    track = muxer.addTrack(codec.outputFormat)
                    muxer.start()
                }
                index >= 0 -> {
                    val config = info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0
                    if (info.size > 0 && !config) {
                        muxer.writeSampleData(track, codec.getOutputBuffer(index)!!, info)
                    }
                    codec.releaseOutputBuffer(index, false)
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) return
                }
                !untilEnd -> return
            }
        }
    }

    override fun close() {
        codec.release()
        surface.release()
        muxer.release()
    }
}
