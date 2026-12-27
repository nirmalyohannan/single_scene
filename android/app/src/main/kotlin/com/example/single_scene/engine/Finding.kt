package com.example.single_scene.engine

import android.media.MediaExtractor
import android.media.MediaFormat
import android.opengl.GLES30
import java.io.ByteArrayOutputStream
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.util.concurrent.CancellationException
import java.util.zip.Deflater
import java.util.zip.Inflater
import kotlin.math.exp

/** Small maps of a picture at many moments: where an object is, or how near everything is. */
class FindingWriter(private val size: Int) {
    private val frames = java.util.TreeMap<Long, ByteArray>()

    fun add(timeUs: Long, map: ByteArray) {
        require(map.size == size * size)
        val packer = Deflater(6)
        packer.setInput(map)
        packer.finish()
        val out = ByteArrayOutputStream()
        val part = ByteArray(8192)
        while (!packer.finished()) out.write(part, 0, packer.deflate(part))
        packer.end()
        frames[timeUs] = out.toByteArray()
    }

    /** Writes [path] in one step, so half a file is never found there. */
    fun save(path: String) {
        check(frames.isNotEmpty()) { "Nothing was found" }
        val partial = File("$path.partial")
        partial.parentFile?.mkdirs()
        DataOutputStream(partial.outputStream().buffered()).use { out ->
            out.writeInt(MAGIC)
            out.writeInt(size)
            out.writeInt(frames.size)
            var at = 12L + frames.size * 20L
            for ((timeUs, data) in frames) {
                out.writeLong(timeUs)
                out.writeLong(at)
                out.writeInt(data.size)
                at += data.size
            }
            for (data in frames.values) out.write(data)
        }
        check(partial.renameTo(File(path))) { "Cannot save what was found" }
    }

    internal companion object {
        const val MAGIC = 0x53534631
    }
}

/** Reads what [FindingWriter] wrote. Between two moments it takes a mix of both. */
class FindingReader(path: String) : AutoCloseable {
    private val file = RandomAccessFile(path, "r")
    val size: Int
    val times: LongArray
    private val places: LongArray
    private val lengths: IntArray
    private val recent = LinkedHashMap<Int, ByteArray>()

    init {
        val head = ByteArray(12)
        file.readFully(head)
        val start = ByteBuffer.wrap(head)
        require(start.int == FindingWriter.MAGIC) { "This is not a finding" }
        size = start.int
        val count = start.int
        require(size in 1..1024 && count in 1..10_000_000 && file.length() >= 12 + count * 20L) { "The finding is damaged" }
        val index = ByteArray(count * 20)
        file.readFully(index)
        times = LongArray(count)
        places = LongArray(count)
        lengths = IntArray(count)
        DataInputStream(index.inputStream()).use {
            for (i in 0 until count) {
                times[i] = it.readLong()
                places[i] = it.readLong()
                lengths[i] = it.readInt()
            }
        }
    }

    private fun frame(i: Int): ByteArray = recent.remove(i)?.also { recent[i] = it } ?: run {
        val data = ByteArray(lengths[i])
        file.seek(places[i])
        file.readFully(data)
        val map = ByteArray(size * size)
        val unpacker = Inflater()
        unpacker.setInput(data)
        var at = 0
        while (at < map.size) {
            val got = unpacker.inflate(map, at, map.size - at)
            check(got > 0) { "The finding is damaged" }
            at += got
        }
        unpacker.end()
        if (recent.size >= 3) recent.remove(recent.keys.first())
        recent[i] = map
        map
    }

    /** The values at a moment, from 0 to 255, or null where nobody looked. */
    fun at(timeUs: Long, holds: Boolean): FloatArray? {
        val found = times.binarySearch(timeUs)
        val after = if (found >= 0) found else -found - 1
        val before = if (found >= 0) found else after - 1
        fun only(i: Int) = frame(i).let { map -> FloatArray(map.size) { map[it].toUByte().toFloat() } }
        if (times.size == 1 && holds) return only(0)
        if (before < 0) return if (holds || times[0] - timeUs < NEAR_US) only(0) else null
        if (after >= times.size) return if (holds || timeUs - times.last() < NEAR_US) only(times.size - 1) else null
        if (before == after) return only(before)
        val part = (timeUs - times[before]).toFloat() / (times[after] - times[before])
        // Rounded times of the same frame.
        if (part < 0.05f) return only(before)
        if (part > 0.95f) return only(after)
        val a = frame(before)
        val b = frame(after)
        return FloatArray(a.size) { a[it].toUByte().toFloat() * (1 - part) + b[it].toUByte().toFloat() * part }
    }

    /** The middle value around a place, from 0 to 1. */
    fun around(timeUs: Long, x: Float, y: Float): Float {
        val map = at(timeUs, holds = true)!!
        val near = size / 40
        val column = (x * size).toInt().coerceIn(near, size - 1 - near)
        val row = (y * size).toInt().coerceIn(near, size - 1 - near)
        return (row - near..row + near).flatMap { r -> (column - near..column + near).map { map[r * size + it] } }
            .sorted().let { it[it.size / 2] } / 255
    }

    override fun close() = file.close()

    private companion object {
        const val NEAR_US = 100_000L
    }
}

/** Draws pictures as a small square, for models. Upright and in normal colours. */
class SmallPicture(private val size: Int) : AutoCloseable {
    private val small = Compositor(size, size)

    fun bytes(picture: Picture, footage: Footage?, hdr: Boolean = false): ByteArray {
        small.hdr = hdr
        small.begin()
        small.draw(picture, LayerLook(footage = footage))
        return small.pixels(size, size, forScreen = false)
    }

    override fun close() = small.close()
}

/** Puts what was found before into textures, together with the picture that it belongs to. */
class FoundMaps : AutoCloseable {
    private val small = HashMap<Int, SmallPicture>()
    private val readers = HashMap<String, FindingReader>()

    /** Returns whether anything is known about this moment. [isLinear] is for values that are no scores. */
    fun show(
        path: String, timeUs: Long, holds: Boolean, isLinear: Boolean, picture: Picture, footage: Footage?, hdr: Boolean,
        into: PersonMask,
    ): Boolean {
        val reader = readers.getOrPut(path) { FindingReader(path) }
        val map = reader.at(timeUs, holds = holds || reader.times.size == 1)
        val n = into.size
        val pixels = small.getOrPut(n) { SmallPicture(n) }.bytes(picture, footage, hdr)
        val from = reader.size
        for (y in 0 until n) {
            val v = ((y + 0.5f) * from / n - 0.5f).coerceIn(0f, from - 1f)
            val row = v.toInt().coerceAtMost(from - 2)
            val fy = v - row
            for (x in 0 until n) {
                var alpha = 0f
                if (map != null) {
                    val u = ((x + 0.5f) * from / n - 0.5f).coerceIn(0f, from - 1f)
                    val column = u.toInt().coerceAtMost(from - 2)
                    val fx = u - column
                    val i = row * from + column
                    val value = (map[i] * (1 - fx) + map[i + 1] * fx) * (1 - fy) +
                        (map[i + from] * (1 - fx) + map[i + from + 1] * fx) * fy
                    alpha = if (isLinear) value / 255 else likely(value)
                }
                pixels[(y * n + x) * 4 + 3] = (alpha * 255 + 0.5f).toInt().toByte()
            }
        }
        into.upload(pixels)
        return map != null
    }

    /** Closes the files of findings that are no longer shown. */
    fun keepOnly(paths: Set<String>) = readers.entries.removeAll { (path, reader) ->
        (path !in paths).also { if (it) reader.close() }
    }

    override fun close() {
        readers.values.forEach { it.close() }
        small.values.forEach { it.close() }
    }

    companion object {
        /** Scores around 0, where the edge is, keep most detail. */
        fun packed(score: Float) = (score * 8 + 128).coerceIn(0f, 255f).toInt().toByte()
        fun likely(packed: Float) = 1 / (1 + exp((128 - packed) / 8))
    }
}

/** A part of a file that a model looks at. */
class Footing(
    val path: String,
    val isImage: Boolean,
    val fromUs: Long = 0,
    val untilUs: Long = 0,
    val footage: Footage? = null,
) {
    /** When the frames of the part are shown. Of fast videos every second one, for the mix of both is as good. */
    fun times(all: Boolean = false): LongArray {
        if (isImage) return longArrayOf(0)
        val extractor = MediaExtractor()
        try {
            extractor.setDataSource(path)
            val track = (0 until extractor.trackCount).first {
                extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)!!.startsWith("video/")
            }
            extractor.selectTrack(track)
            extractor.seekTo(fromUs, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
            val found = ArrayList<Long>()
            while (true) {
                val timeUs = extractor.sampleTime
                // Frames are stored a little out of order.
                if (timeUs < 0 || timeUs > untilUs + 1_000_000) break
                found += timeUs
                extractor.advance()
            }
            found.sort()
            val first = found.indexOfLast { it <= fromUs + 1_000 }.coerceAtLeast(0)
            val part = found.drop(first).filterIndexed { i, timeUs -> i == 0 || timeUs <= untilUs }
            check(part.isNotEmpty()) { "The video has no pictures here" }
            val gapUs = if (part.size > 1) (part.last() - part.first()) / (part.size - 1) else 0
            if (all || gapUs == 0L || gapUs > 22_000) return part.toLongArray()
            return part.filterIndexed { i, _ -> i % 2 == 0 || i == part.size - 1 }.toLongArray()
        } finally {
            extractor.release()
        }
    }

    fun open(): Picture = if (isImage) ImagePicture(path) else VideoReader(path)
}

/** Finds how near everything is, in every frame of a part of a video. */
object DepthFinder {
    fun find(model: File, footing: Footing, target: String, onProgress: (Float) -> Boolean) = GlContext().use {
        SmallPicture(SIZE).use { small ->
            GpuModel(model).use { depth ->
                val picture = footing.open()
                try {
                    val times = footing.times()
                    val writer = FindingWriter(SIZE)
                    val input = FloatArray(SIZE * SIZE * 3)
                    var before: FloatArray? = null
                    var low = 0f
                    var high = 0f
                    for ((i, timeUs) in times.withIndex()) {
                        if (!onProgress(i.toFloat() / times.size)) throw CancellationException("Cancelled")
                        (picture as? VideoReader)?.seekTo(timeUs)
                        val pixels = small.bytes(picture, footing.footage)
                        var at = 0
                        for (p in 0 until SIZE * SIZE * 4) {
                            val c = p and 3
                            if (c != 3) input[at++] = ((pixels[p].toInt() and 255) / 255f - MEAN[c]) / SPREAD[c]
                        }
                        val near = depth.run(input)
                        // The model's scale changes from frame to frame, so take that of most of the picture.
                        val sorted = near.copyOf().also { it.sort() }
                        val l = sorted[near.size / 50]
                        val h = sorted[near.size - 1 - near.size / 50]
                        low = if (before == null) l else low + (l - low) * FOLLOW
                        high = if (before == null) h else high + (h - high) * FOLLOW
                        val range = maxOf(high - low, 1e-3f)
                        val now = FloatArray(near.size) { ((near[it] - low) / range).coerceIn(0f, 1f) }
                        // Small changes are mostly the model's doubt, which would flicker.
                        before?.let { old ->
                            for (p in now.indices) {
                                val change = kotlin.math.abs(now[p] - old[p])
                                val keep = 0.6f * (1 - change / 0.12f).coerceIn(0f, 1f)
                                now[p] = now[p] * (1 - keep) + old[p] * keep
                            }
                        }
                        before = now
                        writer.add(timeUs, ByteArray(now.size) { (now[it] * 255 + 0.5f).toInt().toByte() })
                    }
                    writer.save(target)
                    onProgress(1f)
                } finally {
                    (picture as AutoCloseable).close()
                }
            }
        }
    }

    private const val SIZE = 256
    private const val FOLLOW = 0.12f
    private val MEAN = floatArrayOf(0.485f, 0.456f, 0.406f)
    private val SPREAD = floatArrayOf(0.229f, 0.224f, 0.225f)
}
