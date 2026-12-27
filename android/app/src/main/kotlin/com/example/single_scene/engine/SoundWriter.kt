package com.example.single_scene.engine

import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder

/** Writes 48 kHz stereo sound to a file of its own. */
class SoundWriter(path: String) : AutoCloseable {
    private val muxer = MediaMuxer(path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
    private val codec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
    private val info = MediaCodec.BufferInfo()
    private var track = -1
    private var written = 0L
    private var isDone = false

    init {
        codec.configure(EncoderDelay.format(), null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        codec.start()
    }

    fun write(samples: FloatArray) {
        var done = 0
        while (done < samples.size) {
            val index = input()
            val buffer = codec.getInputBuffer(index)!!.order(ByteOrder.nativeOrder())
            buffer.clear()
            val count = minOf(samples.size - done, buffer.remaining() / 2) and 1.inv()
            for (i in done until done + count) buffer.putShort(Math.round(samples[i].coerceIn(-1f, 1f) * 32767f).toShort())
            codec.queueInputBuffer(index, 0, count * 2, timeUs(), 0)
            written += count / 2
            done += count
        }
    }

    private fun timeUs() = written * Scene.US / AudioMixer.RATE

    private fun input(): Int {
        val deadline = System.nanoTime() + STALL_NS
        while (true) {
            val index = codec.dequeueInputBuffer(2_000)
            if (index >= 0) return index
            check(System.nanoTime() < deadline) { "The audio encoder stopped responding" }
            drain(0)
        }
    }

    private fun drain(waitUs: Long) {
        while (!isDone) {
            val index = codec.dequeueOutputBuffer(info, waitUs)
            if (index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                track = muxer.addTrack(codec.outputFormat)
                muxer.start()
                continue
            }
            if (index < 0) return
            val isSound = info.size > 0 && info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0
            if (isSound && EncoderDelay.correct(info)) muxer.writeSampleData(track, codec.getOutputBuffer(index)!!, info)
            if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) isDone = true
            codec.releaseOutputBuffer(index, false)
        }
    }

    fun finish() {
        codec.queueInputBuffer(input(), 0, 0, timeUs(), MediaCodec.BUFFER_FLAG_END_OF_STREAM)
        val deadline = System.nanoTime() + STALL_NS
        while (!isDone) {
            check(System.nanoTime() < deadline) { "The audio encoder stopped responding" }
            drain(5_000)
        }
        muxer.stop()
    }

    override fun close() {
        codec.release()
        muxer.release()
    }

    private companion object {
        const val STALL_NS = 30_000_000_000L
    }
}

/** Makes a new file from a part of another one, with a changed sound. The pictures are not touched. */
object NewSound {
    /**
     * [make] writes the new sound of a part of the file, from one moment to another. Returns the
     * moment of the original at which [target] starts.
     */
    fun make(
        path: String, fromUs: Long, untilUs: Long, target: String, make: (fromUs: Long, untilUs: Long, target: String) -> Unit,
    ): Long {
        val partial = File("$target.partial")
        val sound = File("$target.sound")
        try {
            val video = MediaExtractor()
            try {
                video.setDataSource(path)
                val track = (0 until video.trackCount).firstOrNull { video.getTrackFormat(it).mime.startsWith("video/") }
                val startUs = if (track == null) fromUs else {
                    // A copy can only start where a picture does not need an earlier one.
                    video.selectTrack(track)
                    video.seekTo(fromUs, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
                    check(video.sampleTime >= 0) { "The video has no pictures here" }
                    minOf(video.sampleTime, fromUs)
                }
                make(startUs, untilUs, sound.path)
                if (track == null) check(sound.renameTo(partial)) else join(video, track, startUs, untilUs, sound.path, partial.path)
                check(partial.renameTo(File(target))) { "Cannot save the new file" }
                return startUs
            } finally {
                video.release()
            }
        } finally {
            partial.delete()
            sound.delete()
        }
    }

    private fun join(video: MediaExtractor, track: Int, startUs: Long, untilUs: Long, sound: String, target: String) {
        val audio = MediaExtractor()
        val muxer = MediaMuxer(target, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        try {
            audio.setDataSource(sound)
            audio.selectTrack(0)
            val format = video.getTrackFormat(track)
            muxer.setOrientationHint(format.getInteger(MediaFormat.KEY_ROTATION, 0))
            val pictures = muxer.addTrack(format)
            val sounds = muxer.addTrack(audio.getTrackFormat(0))
            muxer.start()
            val info = MediaCodec.BufferInfo()
            var data = ByteBuffer.allocateDirect(maxOf(1 shl 20, format.getInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 0)))
            fun copy(from: MediaExtractor, to: Int, shiftUs: Long) {
                val size = from.sampleSize.toInt()
                if (size > data.capacity()) data = ByteBuffer.allocateDirect(size)
                data.clear()
                from.readSampleData(data, 0)
                val isKey = from.sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC != 0
                info.set(0, size, from.sampleTime - shiftUs, if (isKey) MediaCodec.BUFFER_FLAG_KEY_FRAME else 0)
                muxer.writeSampleData(to, data, info)
            }
            while (true) {
                val shown = video.sampleTime
                // Pictures are stored a little out of order, so go on a little longer.
                val more = shown in 0 until untilUs + 500_000
                val heard = audio.sampleTime
                if (!more && heard < 0) break
                if (more && (heard < 0 || shown - startUs <= heard)) {
                    // The first ones can belong to pictures before the start.
                    if (shown >= startUs) copy(video, pictures, startUs)
                    video.advance()
                } else {
                    copy(audio, sounds, 0)
                    audio.advance()
                }
            }
            muxer.stop()
        } finally {
            audio.release()
            muxer.release()
        }
    }
}
