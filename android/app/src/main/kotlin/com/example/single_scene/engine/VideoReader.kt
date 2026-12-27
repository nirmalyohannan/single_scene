package com.example.single_scene.engine

import android.graphics.ImageFormat
import android.media.Image
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaCodecInfo.CodecProfileLevel
import android.media.MediaCodecList
import android.media.MediaExtractor
import android.media.MediaFormat
import android.opengl.GLES30
import java.nio.ByteBuffer

/**
 * Decodes one video into textures, frame by exact frame.
 *
 * They hold the file's own Y, U and V, because some drivers turn video into
 * RGB with the wrong colour matrix. The compositor converts them instead.
 *
 * It can be made and prepared on any thread. Everything else belongs to the
 * drawing thread.
 */
class VideoReader(private val path: String) : Picture, AutoCloseable {
    override val textures get() = current!!.ids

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
    override val footage: Footage
    override val storage: Storage
    override var plane = Picture.ONE_BYTE
        private set

    private val extractor = MediaExtractor()
    private val track: Int
    private val codec: MediaCodec
    private val trackFormat: MediaFormat
    private val info = MediaCodec.BufferInfo()
    private var copy: ByteBuffer = ByteBuffer.allocateDirect(0)

    /** The fast way, where the graphics chip can do it. */
    private val direct: VideoCopy?
    private val tenBit: Boolean
    private val hidesHdr: Boolean

    private var inputDone = false
    private var outputDone = false

    /** Decoded but later than the last requested time. */
    private var nextBuffer = NONE
    private var nextTimeUs = 0L

    /** Frames in textures, in order and without gaps. Only backwards keeps several. */
    private val kept = ArrayDeque<Frame>()
    private val spare = ArrayDeque<Frame>()
    private var current: Frame? = null

    /** The time that [kept] covers. */
    private var keptFromUs = 0L
    private var keptUntilUs = 0L

    /** Time between frames, to know which ones are worth keeping. */
    private var gapUs: Long
    private val backwardsCapacity: Int

    init {
        extractor.setDataSource(path)
        track = (0 until extractor.trackCount).firstOrNull {
            extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)!!.startsWith("video/")
        } ?: throw IllegalArgumentException("No video in $path")
        extractor.selectTrack(track)
        trackFormat = extractor.getTrackFormat(track)
        rotation = trackFormat.getInteger(MediaFormat.KEY_ROTATION, 0)

        val transfer = trackFormat.getInteger(MediaFormat.KEY_COLOR_TRANSFER, 0)
        footage = when (transfer) {
            MediaFormat.COLOR_TRANSFER_HLG -> Footage.HLG
            MediaFormat.COLOR_TRANSFER_ST2084 -> Footage.PQ
            else -> Footage.SDR
        }
        tenBit = footage != Footage.SDR || hasTenBits(trackFormat)
        // Without the label in the header, there is no way to get HDR unchanged
        // from the decoder except through memory.
        hidesHdr = footage != Footage.SDR && trackFormat.getByteBuffer("csd-0")?.let { HdrLabel.hide(it) } == true
        direct = if (VideoCopy.isSupported && (hidesHdr || footage == Footage.SDR)) VideoCopy() else null
        storage = if (direct != null) Storage.PACKED else Storage.PLANES

        gapUs = 1_000_000L / trackFormat.getInteger(MediaFormat.KEY_FRAME_RATE, 30).coerceAtLeast(1)
        val bytes = trackFormat.getInteger(MediaFormat.KEY_WIDTH) *
            trackFormat.getInteger(MediaFormat.KEY_HEIGHT) *
            (if (direct != null) 4L else if (tenBit) 3L else 2L)
        backwardsCapacity = (BACKWARDS_BYTES / bytes).coerceIn(4, 16).toInt()

        codec = decoderFor(trackFormat)
        if (direct == null) {
            trackFormat.setInteger(
                MediaFormat.KEY_COLOR_FORMAT,
                if (tenBit) MediaCodecInfo.CodecCapabilities.COLOR_FormatYUVP010
                else MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420Flexible,
            )
        }
        val told = MediaFormat(trackFormat)
        if (hidesHdr) {
            told.setInteger(MediaFormat.KEY_COLOR_TRANSFER, MediaFormat.COLOR_TRANSFER_SDR_VIDEO)
            told.removeKey(MediaFormat.KEY_HDR_STATIC_INFO)
        }
        codec.configure(told, direct?.surface, null, 0)
        codec.start()
    }

    /** One picture in textures. */
    private inner class Frame {
        val ids = IntArray(if (storage == Storage.PACKED) 1 else 3)
        val sizes = Array(3) { intArrayOf(0, 0) }
        var timeUs = 0L

        init {
            GLES30.glGenTextures(ids.size, ids, 0)
            for (id in ids) {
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
        }
    }

    /**
     * Puts the frame shown at [timeUs] into the textures. Past the end, the
     * last frame stays. Going forward is cheap; going back seeks, unless
     * [backwards] says to expect more of it and keep a run of frames.
     */
    fun seekTo(timeUs: Long, backwards: Boolean = false) {
        // Container timestamps are rounded, so allow a small difference.
        val limit = timeUs + TOLERANCE_US
        if (kept.isNotEmpty() && limit < keptFromUs) restartAt(timeUs)
        else if (limit > reachedUs + JUMP_US && nextSyncBefore(timeUs) > reachedUs) restartAt(timeUs)
        if (kept.isEmpty() || limit >= keptUntilUs) {
            decodeUntil(limit, if (backwards) backwardsCapacity else 1)
        }
        current = kept.lastOrNull { it.timeUs <= limit } ?: kept.firstOrNull() ?: current
    }

    /** The frame that follows the current one, after [seekBetween]. */
    var following: Picture? = null
        private set

    /** Times of the current frame and the one after it. */
    var span = 0L to 0L
        private set

    /** Like [seekTo], but also has the frame after it ready in [following], if there is one. */
    fun seekBetween(timeUs: Long, backwards: Boolean = false) {
        seekTo(timeUs, backwards)
        following = null
        val shown = current ?: return
        if (kept.lastOrNull() === shown && keptUntilUs != Long.MAX_VALUE) {
            decodeUntil(keptUntilUs, if (backwards) backwardsCapacity else 2)
        }
        val next = kept.getOrNull(kept.indexOf(shown) + 1) ?: return
        span = shown.timeUs to next.timeUs
        following = object : Picture by this {
            override val textures = next.ids
        }
    }

    /** Shows the frame after the current one, and returns its time, or null after the last. */
    fun step(): Long? {
        if (nextBuffer == NONE && !decodeNext()) return null
        val timeUs = nextTimeUs
        keep(nextBuffer, timeUs, 1)
        nextBuffer = NONE
        current = kept.last()
        return timeUs
    }

    /** The time of the current frame. */
    val shownUs get() = current?.timeUs ?: 0

    /** Whether it has more levels than 8 bits can hold. */
    val isHdr get() = footage != Footage.SDR

    /** The latest time that was decoded. */
    private var reachedUs = 0L

    /** Looks for places to start decoding, without moving [extractor]. */
    private val index = lazy {
        MediaExtractor().also {
            it.setDataSource(path)
            it.selectTrack(track)
        }
    }

    private fun nextSyncBefore(timeUs: Long): Long = index.value.run {
        seekTo(timeUs, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
        sampleTime
    }

    /** Decodes up to the frame at [timeUs], so that [seekTo] has it at once. */
    fun prepare(timeUs: Long) {
        if (timeUs > JUMP_US) restartAt(timeUs)
        while (decodeNext() && nextTimeUs + gapUs * 3 / 2 < timeUs) {
            codec.releaseOutputBuffer(nextBuffer, false)
            nextBuffer = NONE
        }
    }

    /** Whether [timeUs] follows soon after what is shown now. */
    fun isJustBefore(timeUs: Long) = kept.isNotEmpty() && timeUs + TOLERANCE_US >= keptFromUs &&
        timeUs <= reachedUs + JUMP_US

    private fun decodeUntil(limit: Long, capacity: Int) {
        var chosen = NONE
        var chosenTimeUs = 0L
        while (true) {
            if (nextBuffer == NONE && !decodeNext()) break
            if (nextTimeUs > limit && (chosen != NONE || kept.isNotEmpty())) break
            if (chosen != NONE) {
                if (nextTimeUs > chosenTimeUs) gapUs = nextTimeUs - chosenTimeUs
                if (capacity > 1 && chosenTimeUs > limit - capacity * gapUs) {
                    keep(chosen, chosenTimeUs, capacity)
                } else {
                    codec.releaseOutputBuffer(chosen, false)
                    // This frame is skipped, so older ones no longer connect.
                    forgetKept()
                }
            }
            chosen = nextBuffer
            chosenTimeUs = nextTimeUs
            nextBuffer = NONE
        }
        if (chosen != NONE) keep(chosen, chosenTimeUs, capacity)
        if (kept.isEmpty()) return
        // Before the first frame there is nothing better to show.
        keptFromUs = if (kept.first().timeUs > limit) Long.MIN_VALUE else kept.first().timeUs
        keptUntilUs = if (nextBuffer == NONE) Long.MAX_VALUE else nextTimeUs
    }

    /** Uploads a decoded frame, replacing the oldest if there are [capacity]. */
    private fun keep(buffer: Int, timeUs: Long, capacity: Int) {
        while (kept.size >= capacity) spare.addLast(kept.removeFirst())
        val frame = spare.removeLastOrNull() ?: Frame()
        val format = codec.getOutputFormat(buffer)
        if (direct != null) {
            codec.releaseOutputBuffer(buffer, true)
            receive(direct, format, frame)
        } else {
            val image = checkNotNull(codec.getOutputImage(buffer)) { "The decoder gave no picture" }
            image.use { upload(it, format, frame) }
            codec.releaseOutputBuffer(buffer, false)
        }
        frame.timeUs = timeUs
        kept.addLast(frame)
    }

    private fun forgetKept() {
        spare.addAll(kept)
        kept.clear()
    }

    private fun receive(copy: VideoCopy, format: MediaFormat, frame: Frame) {
        val left = format.getInteger("crop-left", 0)
        val top = format.getInteger("crop-top", 0)
        codedWidth = format.getInteger("crop-right", format.getInteger(MediaFormat.KEY_WIDTH) - 1) - left + 1
        codedHeight = format.getInteger("crop-bottom", format.getInteger(MediaFormat.KEY_HEIGHT) - 1) - top + 1
        setColor(format, codedHeight)
        if (frame.sizes[0][0] != codedWidth || frame.sizes[0][1] != codedHeight) {
            frame.sizes[0] = intArrayOf(codedWidth, codedHeight)
            GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, frame.ids[0])
            GLES30.glTexImage2D(
                GLES30.GL_TEXTURE_2D, 0, if (tenBit) GLES30.GL_RGB10_A2 else GLES30.GL_RGBA8,
                codedWidth, codedHeight, 0, GLES30.GL_RGBA,
                if (tenBit) GLES30.GL_UNSIGNED_INT_2_10_10_10_REV else GLES30.GL_UNSIGNED_BYTE, null,
            )
        }
        copy.into(frame.ids[0], left, top, codedWidth, codedHeight)

    }

    private fun upload(image: Image, format: MediaFormat, frame: Frame) {
        // 10-bit planes have two bytes for each value.
        val bytes = if (image.format == ImageFormat.YCBCR_P010) 2 else 1
        plane = if (bytes == 2) Picture.TEN_BITS else Picture.ONE_BYTE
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
            val (external, internal) = when (plane.pixelStride) {
                1 -> GLES30.GL_RED to GLES30.GL_R8
                2 -> GLES30.GL_RG to GLES30.GL_RG8
                else -> GLES30.GL_RGBA to GLES30.GL_RGBA8
            }

            // The last row may be shorter than the stride, so copy to a full buffer.
            val size = plane.rowStride * height
            if (copy.capacity() < size) copy = ByteBuffer.allocateDirect(size)
            copy.clear()
            copy.put(plane.buffer.duplicate().apply { limit(minOf(limit(), position() + size)) })
            copy.clear()

            GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, frame.ids[i])
            GLES30.glPixelStorei(GLES30.GL_UNPACK_ROW_LENGTH, plane.rowStride / plane.pixelStride)
            if (frame.sizes[i][0] != width || frame.sizes[i][1] != height) {
                frame.sizes[i] = intArrayOf(width, height)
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
        // Levels are counted from 0 to 255, or to 1023 in steps of a quarter.
        val top = if (tenBit) 1023f / 4 else 255f
        val y = if (full) 1f else top / 219f
        val c = if (full) 1f else top / 224f
        val kg = 1 - kr - kb
        yuvOffset = floatArrayOf(if (full) 0f else 16f / top, 128f / top, 128f / top)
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
        reachedUs = maxOf(0, extractor.sampleTime)
        forgetKept()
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
            reachedUs = maxOf(reachedUs, nextTimeUs)
            return true
        }
        return false
    }

    private fun feed() {
        val index = codec.dequeueInputBuffer(0)
        if (index < 0) return
        val data = codec.getInputBuffer(index)!!
        val size = extractor.readSampleData(data, 0)
        if (hidesHdr && size > 0 && extractor.sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC != 0) {
            HdrLabel.hide(data, 0, minOf(size, 4096))
        }
        if (size < 0) {
            codec.queueInputBuffer(index, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
            inputDone = true
        } else {
            codec.queueInputBuffer(index, 0, size, extractor.sampleTime, 0)
            extractor.advance()
        }
    }

    /** Closes what belongs to the drawing thread, and gives back the slow rest. */
    fun detach(): () -> Unit {
        direct?.detach()
        for (frame in kept + spare) GLES30.glDeleteTextures(frame.ids.size, frame.ids, 0)
        return ::stop
    }

    private fun stop() {
        // A decoder that failed cannot be stopped, only released. Its own error is
        // reported where it happened.
        runCatching { codec.stop() }
        codec.release()
        direct?.close()
        extractor.release()
        if (index.isInitialized()) index.value.release()
    }

    override fun close() = detach()()

    private companion object {
        const val NONE = -1
        const val TOLERANCE_US = 1_000L

        /** Decoding this much is quicker than starting somewhere else. */
        const val JUMP_US = 400_000L
        const val BACKWARDS_BYTES = 96_000_000L
        const val STALL_NS = 10_000_000_000L

        fun hasTenBits(format: MediaFormat): Boolean {
            val profile = format.getInteger(MediaFormat.KEY_PROFILE, 0)
            return when (format.getString(MediaFormat.KEY_MIME)) {
                MediaFormat.MIMETYPE_VIDEO_HEVC -> profile in setOf(
                    CodecProfileLevel.HEVCProfileMain10, CodecProfileLevel.HEVCProfileMain10HDR10,
                    CodecProfileLevel.HEVCProfileMain10HDR10Plus,
                )
                MediaFormat.MIMETYPE_VIDEO_AV1 -> profile != 0 && profile != CodecProfileLevel.AV1ProfileMain8
                MediaFormat.MIMETYPE_VIDEO_VP9 ->
                    profile > CodecProfileLevel.VP9Profile1
                MediaFormat.MIMETYPE_VIDEO_AVC -> profile == CodecProfileLevel.AVCProfileHigh10
                MediaFormat.MIMETYPE_VIDEO_DOLBY_VISION -> true
                else -> false
            }
        }

        /** Dolby Vision from phones is HEVC with extra information, which is left out. */
        fun decoderFor(format: MediaFormat): MediaCodec {
            if (format.getString(MediaFormat.KEY_MIME) == MediaFormat.MIMETYPE_VIDEO_DOLBY_VISION) {
                format.setString(MediaFormat.KEY_MIME, MediaFormat.MIMETYPE_VIDEO_HEVC)
                format.removeKey(MediaFormat.KEY_PROFILE)
                format.removeKey(MediaFormat.KEY_LEVEL)
            }
            // The usual decoder for a type may know only its 8-bit kind.
            return MediaCodecList(MediaCodecList.REGULAR_CODECS).findDecoderForFormat(format)
                ?.let(MediaCodec::createByCodecName)
                ?: MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!)
        }
    }
}
