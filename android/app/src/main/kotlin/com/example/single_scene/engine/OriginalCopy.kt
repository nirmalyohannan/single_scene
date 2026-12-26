package com.example.single_scene.engine

import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import java.io.File
import java.nio.ByteBuffer
import java.util.concurrent.CancellationException

/** Copies part of a video without decoding it, so nothing can be lost. */
object OriginalCopy {
    /** A video can only be cut where a picture does not need an earlier one. */
    fun isPossible(path: String, fromUs: Long): Boolean {
        val extractor = MediaExtractor()
        try {
            extractor.setDataSource(path)
            val formats = (0 until extractor.trackCount).map(extractor::getTrackFormat)
            val video = formats.indexOfFirst { it.mime.startsWith("video/") }
            if (video < 0 || formats.any { it.isCopied && it.mime !in FITTING }) return false
            extractor.selectTrack(video)
            extractor.seekTo(fromUs, MediaExtractor.SEEK_TO_CLOSEST_SYNC)
            return fromUs == 0L || kotlin.math.abs(extractor.sampleTime - fromUs) <= TOLERANCE_US
        } catch (_: java.io.IOException) {
            return false
        } finally {
            extractor.release()
        }
    }

    /** The file appears only when it is complete. */
    fun run(path: String, fromUs: Long, lengthUs: Long, out: String, onProgress: (Float) -> Boolean) {
        val partial = File("$out.partial")
        val extractor = MediaExtractor()
        val muxer = MediaMuxer(partial.path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        try {
            extractor.setDataSource(path)
            val tracks = HashMap<Int, Int>()
            var room = 1 shl 20
            for (i in 0 until extractor.trackCount) {
                val format = extractor.getTrackFormat(i)
                if (!format.isCopied) continue
                room = maxOf(room, format.getInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 0))
                if (format.mime.startsWith("video/")) {
                    muxer.setOrientationHint(format.getInteger(MediaFormat.KEY_ROTATION, 0))
                }
                tracks[i] = muxer.addTrack(format)
                extractor.selectTrack(i)
            }
            muxer.start()
            extractor.seekTo(fromUs, MediaExtractor.SEEK_TO_CLOSEST_SYNC)
            val startUs = if (fromUs == 0L) 0 else extractor.sampleTime
            val untilUs = startUs + lengthUs - TOLERANCE_US
            // Pictures are stored in the order of decoding. The last one before
            // the end can need some that are shown after it.
            val last = HashMap<Int, Int>()
            val seen = HashMap<Int, Int>()
            fun forEachSample(work: (track: Int, index: Int, timeUs: Long) -> Unit) {
                seen.clear()
                extractor.seekTo(fromUs, MediaExtractor.SEEK_TO_CLOSEST_SYNC)
                while (extractor.sampleTrackIndex >= 0 && extractor.sampleTime < untilUs + REORDER_US) {
                    val track = extractor.sampleTrackIndex
                    val index = seen.merge(track, 1, Int::plus)!!
                    work(track, index, extractor.sampleTime)
                    extractor.advance()
                }
            }
            forEachSample { track, index, timeUs -> if (timeUs < untilUs) last[track] = index }
            var data = ByteBuffer.allocateDirect(room)
            val info = MediaCodec.BufferInfo()
            forEachSample { track, index, timeUs ->
                if (index > (last[track] ?: 0) || timeUs < startUs) return@forEachSample
                val size = extractor.sampleSize.toInt()
                if (size > data.capacity()) data = ByteBuffer.allocateDirect(size)
                data.clear()
                extractor.readSampleData(data, 0)
                val isKey = extractor.sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC != 0
                info.set(0, size, timeUs - startUs, if (isKey) MediaCodec.BUFFER_FLAG_KEY_FRAME else 0)
                muxer.writeSampleData(tracks[track]!!, data, info)
                if (!onProgress(((timeUs - startUs).toFloat() / lengthUs).coerceIn(0f, 1f))) {
                    throw CancellationException("Export cancelled")
                }
            }
            muxer.stop()
            check(partial.renameTo(File(out))) { "Cannot save the finished file" }
        } finally {
            muxer.release()
            extractor.release()
            partial.delete()
        }
    }

    /** Phones also store sensor data, which a copy does not need. */
    private val MediaFormat.isCopied get() = mime.startsWith("video/") || mime.startsWith("audio/")

    private val FITTING = setOf(
        MediaFormat.MIMETYPE_VIDEO_HEVC, MediaFormat.MIMETYPE_VIDEO_AVC, MediaFormat.MIMETYPE_VIDEO_AV1,
        MediaFormat.MIMETYPE_AUDIO_AAC,
    )
    private const val TOLERANCE_US = 1_000L
    private const val REORDER_US = 1_000_000L
}
