package app.singlescene.mobile

import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import java.io.File
import java.nio.ByteBuffer
import java.util.concurrent.CancellationException

/** Puts the picture of one file and the sound of another into a third, bit for bit. */
object Joiner {
    /** Files of both kinds end like the [picture]. [goOn] is asked often, and can stop it. */
    fun join(picture: String, sound: String?, out: String, goOn: () -> Boolean = { true }) {
        val webm = File(picture).extension == "webm"
        val muxer = MediaMuxer(
            out,
            if (webm) MediaMuxer.OutputFormat.MUXER_OUTPUT_WEBM else MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4,
        )
        val parts = ArrayList<Part>()
        try {
            parts += Part(picture, "video/", muxer)
            if (sound != null) parts += Part(sound, "audio/", muxer)
            muxer.start()
            // Always the one that is behind, so that players find both close together.
            while (true) {
                if (!goOn()) throw CancellationException("Cancelled")
                val next = parts.filter { it.time >= 0 }.minByOrNull { it.time } ?: break
                next.copy(muxer)
            }
            muxer.stop()
        } catch (e: Exception) {
            File(out).delete()
            throw e
        } finally {
            parts.forEach { it.extractor.release() }
            muxer.release()
        }
    }

    private class Part(path: String, kind: String, muxer: MediaMuxer) {
        val extractor = MediaExtractor().apply { setDataSource(path) }
        private val track: Int
        private val info = MediaCodec.BufferInfo()
        private val buffer: ByteBuffer

        /** Of the next sample, or -1. Each question to the extractor goes to another process and takes a while. */
        var time = 0L
            private set

        init {
            val i = (0 until extractor.trackCount).firstOrNull {
                extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)!!.startsWith(kind)
            }
            checkNotNull(i) { "A file from YouTube has no ${kind.dropLast(1)}" }
            extractor.selectTrack(i)
            val format = extractor.getTrackFormat(i)
            track = muxer.addTrack(format)
            val most = if (format.containsKey(MediaFormat.KEY_MAX_INPUT_SIZE)) format.getInteger(MediaFormat.KEY_MAX_INPUT_SIZE) else 0
            buffer = ByteBuffer.allocateDirect(maxOf(most, if (kind == "video/") 1 shl 23 else 1 shl 18))
            time = extractor.sampleTime
        }

        fun copy(muxer: MediaMuxer) {
            val read = extractor.readSampleData(buffer, 0)
            val isKey = extractor.sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC != 0
            info.set(0, read, time, if (isKey) MediaCodec.BUFFER_FLAG_KEY_FRAME else 0)
            muxer.writeSampleData(track, buffer, info)
            time = if (extractor.advance()) extractor.sampleTime else -1
        }
    }
}
