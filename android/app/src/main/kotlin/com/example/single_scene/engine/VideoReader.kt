package com.example.single_scene.engine

import android.media.Image
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.opengl.GLES30
import java.nio.ByteBuffer

/**
 * Decodes one video into Y, U and V textures, frame by exact frame.
 *
 * The planes are uploaded unconverted because some drivers turn video into RGB
 * with the wrong colour matrix. The compositor converts them instead.
 */
class VideoReader(path: String) : Picture, AutoCloseable {
    /** Y, U and V. */
    override val textures = IntArray(3)

    /** Column-major matrix from stored YUV to RGB, and the value to subtract first. */
    override var yuvToRgb = FloatArray(9)
        private set
    override var yuvOffset = FloatArray(3)
        private set

    /** Visible part of the picture: left, top, width, height, from 0 to 1. */
    override var crop = floatArrayOf(0f, 0f, 1f, 1f)
        private set
    override var codedWidth = 0
        private set
    override var codedHeight = 0
        private set

    override val rotation: Int
    override val isRgb = false

    private val extractor = MediaExtractor()
    private val codec: MediaCodec
    private val trackFormat: MediaFormat
    private val info = MediaCodec.BufferInfo()
    private val planeSizes = Array(3) { intArrayOf(0, 0) }
    private var copy: ByteBuffer = ByteBuffer.allocateDirect(0)

    private var inputDone = false
    private var outputDone = false

    /** Decoded but later than the last requested time. */
    private var nextBuffer = NONE
    private var nextTimeUs = 0L
    private var shownTimeUs = Long.MIN_VALUE

    init {
        extractor.setDataSource(path)
        val track = (0 until extractor.trackCount).firstOrNull {
            extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)!!.startsWith("video/")
        } ?: throw IllegalArgumentException("No video in $path")
        extractor.selectTrack(track)
        trackFormat = extractor.getTrackFormat(track)
        rotation = trackFormat.getInteger(MediaFormat.KEY_ROTATION, 0)

        GLES30.glGenTextures(3, textures, 0)
        for (id in textures) {
            GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, id)
            for ((name, value) in listOf(
                GLES30.GL_TEXTURE_WRAP_S to GLES30.GL_CLAMP_TO_EDGE,
                GLES30.GL_TEXTURE_WRAP_T to GLES30.GL_CLAMP_TO_EDGE,
                GLES30.GL_TEXTURE_MIN_FILTER to GLES30.GL_LINEAR,
                GLES30.GL_TEXTURE_MAG_FILTER to GLES30.GL_LINEAR,
            )) {
                GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, name, value)
            }
        }

        codec = MediaCodec.createDecoderByType(trackFormat.getString(MediaFormat.KEY_MIME)!!)
        trackFormat.setInteger(
            MediaFormat.KEY_COLOR_FORMAT,
            MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420Flexible,
        )
        codec.configure(trackFormat, null, null, 0)
        codec.start()
    }

    /**
     * Puts the frame shown at [timeUs] into the textures. Past the end, the
     * last frame stays. Going forward is cheap; going back seeks.
     */
    fun seekTo(timeUs: Long) {
        if (timeUs < shownTimeUs) restartAt(timeUs)
        // Container timestamps are rounded, so allow a small difference.
        val limit = timeUs + TOLERANCE_US
        var chosen = NONE
        var chosenTimeUs = 0L
        while (true) {
            if (nextBuffer == NONE && !decodeNext()) break
            if (nextTimeUs > limit && (chosen != NONE || shownTimeUs != Long.MIN_VALUE)) break
            if (chosen != NONE) codec.releaseOutputBuffer(chosen, false)
            chosen = nextBuffer
            chosenTimeUs = nextTimeUs
            nextBuffer = NONE
        }
        if (chosen == NONE) return
        val image = checkNotNull(codec.getOutputImage(chosen)) { "The decoder gave no picture" }
        image.use { upload(it, codec.getOutputFormat(chosen)) }
        codec.releaseOutputBuffer(chosen, false)
        shownTimeUs = chosenTimeUs
    }

    private fun upload(image: Image, format: MediaFormat) {
        // 10-bit video needs 16-bit planes, which come with HDR support.
        check(image.planes[0].pixelStride == 1) { "10-bit video is not supported yet" }
        codedWidth = image.width
        codedHeight = image.height
        val visible = image.cropRect
        crop = floatArrayOf(
            visible.left.toFloat() / image.width,
            visible.top.toFloat() / image.height,
            visible.width().toFloat() / image.width,
            visible.height().toFloat() / image.height,
        )
        setColor(format, visible.height())

        GLES30.glPixelStorei(GLES30.GL_UNPACK_ALIGNMENT, 1)
        image.planes.forEachIndexed { i, plane ->
            val width = if (i == 0) image.width else (image.width + 1) / 2
            val height = if (i == 0) image.height else (image.height + 1) / 2
            // Interleaved chroma is read as pairs; the shader uses the first of each.
            val pairs = plane.pixelStride == 2
            val external = if (pairs) GLES30.GL_RG else GLES30.GL_RED
            val internal = if (pairs) GLES30.GL_RG8 else GLES30.GL_R8

            // The last row may be shorter than the stride, so copy to a full buffer.
            val size = plane.rowStride * height
            if (copy.capacity() < size) copy = ByteBuffer.allocateDirect(size)
            copy.clear()
            copy.put(plane.buffer.duplicate().apply { limit(minOf(limit(), position() + size)) })
            copy.clear()

            GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, textures[i])
            GLES30.glPixelStorei(GLES30.GL_UNPACK_ROW_LENGTH, plane.rowStride / plane.pixelStride)
            if (planeSizes[i][0] != width || planeSizes[i][1] != height) {
                planeSizes[i] = intArrayOf(width, height)
                GLES30.glTexImage2D(
                    GLES30.GL_TEXTURE_2D, 0, internal, width, height, 0, external,
                    GLES30.GL_UNSIGNED_BYTE, copy,
                )
            } else {
                GLES30.glTexSubImage2D(
                    GLES30.GL_TEXTURE_2D, 0, 0, 0, width, height, external,
                    GLES30.GL_UNSIGNED_BYTE, copy,
                )
            }
        }
        GLES30.glPixelStorei(GLES30.GL_UNPACK_ROW_LENGTH, 0)
    }

    /** Uses the file's colour tags. Untagged video follows the usual convention by size. */
    private fun setColor(output: MediaFormat, visibleHeight: Int) {
        fun tag(key: String) = trackFormat.getInteger(key, output.getInteger(key, 0))
        val (kr, kb) = when (matrixOf(tag(MediaFormat.KEY_COLOR_STANDARD))) {
            MediaFormat.COLOR_STANDARD_BT709 -> 0.2126f to 0.0722f
            MediaFormat.COLOR_STANDARD_BT2020 -> 0.2627f to 0.0593f
            MediaFormat.COLOR_STANDARD_BT601_PAL,
            MediaFormat.COLOR_STANDARD_BT601_NTSC,
            -> 0.299f to 0.114f
            else -> if (visibleHeight >= 720) 0.2126f to 0.0722f else 0.299f to 0.114f
        }
        val full = tag(MediaFormat.KEY_COLOR_RANGE) == MediaFormat.COLOR_RANGE_FULL
        val y = if (full) 1f else 255f / 219f
        val c = if (full) 1f else 255f / 224f
        val kg = 1 - kr - kb
        yuvOffset = floatArrayOf(if (full) 0f else 16f / 255f, 128f / 255f, 128f / 255f)
        yuvToRgb = floatArrayOf(
            y, y, y,
            0f, -2 * kb * (1 - kb) / kg * c, 2 * (1 - kb) * c,
            2 * (1 - kr) * c, -2 * kr * (1 - kr) / kg * c, 0f,
        )
    }

    /**
     * Files that state only part of their colour information get an internal
     * Android code, 64 + primaries + 7 * matrix, instead of a public constant.
     */
    private fun matrixOf(standard: Int): Int =
        if (standard !in 64 until 64 + 49) standard
        else when ((standard - 64) / 7) {
            1 -> MediaFormat.COLOR_STANDARD_BT709
            2, 3 -> MediaFormat.COLOR_STANDARD_BT601_NTSC
            5, 6 -> MediaFormat.COLOR_STANDARD_BT2020
            else -> 0
        }

    private fun restartAt(timeUs: Long) {
        codec.flush()
        extractor.seekTo(timeUs, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
        nextBuffer = NONE
        shownTimeUs = Long.MIN_VALUE
        inputDone = false
        outputDone = false
    }

    /** Fills [nextBuffer]. Returns false at the end of the video. */
    private fun decodeNext(): Boolean {
        val deadline = System.nanoTime() + STALL_NS
        while (!outputDone) {
            check(System.nanoTime() < deadline) { "The decoder stopped responding" }
            if (!inputDone) feed()
            val index = codec.dequeueOutputBuffer(info, 5_000)
            if (index < 0) continue
            if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) outputDone = true
            if (info.size == 0) {
                codec.releaseOutputBuffer(index, false)
                continue
            }
            nextBuffer = index
            nextTimeUs = info.presentationTimeUs
            return true
        }
        return false
    }

    private fun feed() {
        val index = codec.dequeueInputBuffer(0)
        if (index < 0) return
        val size = extractor.readSampleData(codec.getInputBuffer(index)!!, 0)
        if (size < 0) {
            codec.queueInputBuffer(index, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
            inputDone = true
        } else {
            codec.queueInputBuffer(index, 0, size, extractor.sampleTime, 0)
            extractor.advance()
        }
    }

    override fun close() {
        codec.stop()
        codec.release()
        extractor.release()
        GLES30.glDeleteTextures(3, textures, 0)
    }

    private companion object {
        const val NONE = -1
        const val TOLERANCE_US = 1_000L
        const val STALL_NS = 10_000_000_000L
    }
}
