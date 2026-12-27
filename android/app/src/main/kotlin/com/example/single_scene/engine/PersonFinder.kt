package com.example.single_scene.engine

import android.opengl.GLES30
import java.nio.ByteBuffer
import java.nio.ByteOrder
import org.tensorflow.lite.Interpreter

/**
 * Where people or an object are in one picture: its colours, with the likelihood as alpha. Or how
 * near everything is.
 */
class PersonMask(val size: Int = SIZE) : AutoCloseable {
    val texture = IntArray(1)

    /** Whether alpha is how much of a place is people, and no likelihood that wants a clear edge. */
    var isSoft = false

    /** Whether anything was found out about the moment that it is about. */
    var isKnown = true

    /** The still picture that this was made from, which needs no second look. */
    var still: Any? = null

    init {
        GLES30.glGenTextures(1, texture, 0)
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, texture[0])
        GLES30.glTexStorage2D(GLES30.GL_TEXTURE_2D, 1, GLES30.GL_RGBA8, size, size)
        for (name in intArrayOf(GLES30.GL_TEXTURE_MIN_FILTER, GLES30.GL_TEXTURE_MAG_FILTER)) {
            GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, name, GLES30.GL_NEAREST)
        }
    }

    private val upload = ByteBuffer.allocateDirect(size * size * 4)

    fun upload(pixels: ByteArray) {
        upload.clear()
        upload.put(pixels).flip()
        GLES30.glActiveTexture(GLES30.GL_TEXTURE0)
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, texture[0])
        GLES30.glPixelStorei(GLES30.GL_UNPACK_ALIGNMENT, 4)
        GLES30.glTexSubImage2D(
            GLES30.GL_TEXTURE_2D, 0, 0, 0, size, size, GLES30.GL_RGBA, GLES30.GL_UNSIGNED_BYTE, upload,
        )
    }

    override fun close() = GLES30.glDeleteTextures(1, texture, 0)

    companion object {
        const val SIZE = 256
    }
}

/** Finds people in pictures, on the phone itself. The model is explained in tool/person_model. */
class PersonFinder : AutoCloseable {
    private val small = SmallPicture(SIZE)
    private val model = Interpreter(
        PersonFinder::class.java.getResourceAsStream("/person.tflite")!!.use { it.readBytes() }.let {
            ByteBuffer.allocateDirect(it.size).order(ByteOrder.nativeOrder()).put(it).apply { rewind() }
        },
        Interpreter.Options().setNumThreads(4),
    )
    private val input = floats(3)
    private val output = floats(1)
    private val colors = FloatArray(SIZE * SIZE * 3)
    private val answers = FloatArray(SIZE * SIZE)

    private fun floats(channels: Int) =
        ByteBuffer.allocateDirect(SIZE * SIZE * channels * 4).order(ByteOrder.nativeOrder())

    fun find(picture: Picture, footage: Footage?, hdr: Boolean, into: PersonMask) {
        val pixels = small.bytes(picture, footage, hdr)
        var at = 0
        for (i in 0 until SIZE * SIZE * 4) {
            if (i and 3 != 3) colors[at++] = LEVELS[pixels[i].toInt() and 255]
        }
        // Whole arrays at once, because single values are slow to copy.
        input.asFloatBuffer().put(colors)
        output.rewind()
        model.run(input, output)
        output.rewind()
        output.asFloatBuffer().get(answers)
        MainPeople.keep(answers, SIZE)
        for (i in 0 until SIZE * SIZE) pixels[i * 4 + 3] = (answers[i] * 255 + 0.5f).toInt().toByte()
        into.upload(pixels)
    }

    override fun close() {
        model.close()
        small.close()
    }

    private companion object {
        const val SIZE = PersonMask.SIZE
        val LEVELS = FloatArray(256) { it / 255f }
    }
}

/** Leaves out people far behind, who would come and go as small pieces. */
internal object MainPeople {
    /** Changes [likely], a square with sides of [size], to 0 for people much smaller than the largest. */
    fun keep(likely: FloatArray, size: Int) {
        val group = IntArray(likely.size)
        val queue = IntArray(likely.size)
        val sizes = arrayListOf(0)

        /** Marks what is connected to the queued places, and returns how many there are. */
        fun spread(queued: Int, mark: Int, least: Float): Int {
            var end = queued
            var at = 0
            while (at < end) {
                val i = queue[at++]
                val x = i % size
                for (next in intArrayOf(
                    if (x > 0) i - 1 else -1, if (x < size - 1) i + 1 else -1, i - size, i + size,
                )) {
                    if (next !in likely.indices || group[next] != 0 || likely[next] < least) continue
                    group[next] = mark
                    queue[end++] = next
                }
            }
            return end
        }
        for (i in likely.indices) {
            if (group[i] != 0 || likely[i] < 0.5f) continue
            group[i] = sizes.size
            queue[0] = i
            sizes += spread(1, sizes.size, 0.5f)
        }
        val largest = sizes.max()
        if (largest == 0) return
        val kept = sizes.map { it * SMALLEST >= largest }
        if (kept.drop(1).all { it }) return
        // Soft edges belong to the person they touch.
        var queued = 0
        for (i in likely.indices) if (group[i] != 0 && kept[group[i]]) queue[queued++] = i
        val ours = sizes.size
        spread(queued, ours, 0.02f)
        for (i in likely.indices) if (group[i] != ours && !(group[i] != 0 && kept[group[i]])) likely[i] = 0f
    }

    /** Someone this many times smaller than the largest person is left out. */
    private const val SMALLEST = 6
}
