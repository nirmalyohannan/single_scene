package com.example.single_scene.engine

import android.graphics.Bitmap
import android.opengl.GLES30
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.CancellationException

/** One step of drawing: a fragment shader that fills a surface. */
class Pass(fragment: String) : AutoCloseable {
    private val program = Compositor.program(Compositor.OUTPUT_VERTEX, "#version 300 es\n$fragment")
    private val vertices = IntArray(1)
    private val quad = IntArray(1)
    private val places = HashMap<String, Int>()

    init {
        GLES30.glGenVertexArrays(1, vertices, 0)
        GLES30.glBindVertexArray(vertices[0])
        GLES30.glGenBuffers(1, quad, 0)
        GLES30.glBindBuffer(GLES30.GL_ARRAY_BUFFER, quad[0])
        val corners = ByteBuffer.allocateDirect(32).order(ByteOrder.nativeOrder()).asFloatBuffer()
        corners.put(floatArrayOf(0f, 0f, 1f, 0f, 0f, 1f, 1f, 1f)).flip()
        GLES30.glBufferData(GLES30.GL_ARRAY_BUFFER, 32, corners, GLES30.GL_STATIC_DRAW)
        GLES30.glEnableVertexAttribArray(0)
        GLES30.glVertexAttribPointer(0, 2, GLES30.GL_FLOAT, false, 0, 0)
    }

    private fun at(name: String) = places.getOrPut(name) { GLES30.glGetUniformLocation(program, name) }

    /**
     * [values] are numbers, up to four together, or three rows of a matrix. Only [part] of the
     * target changes: left, top, width and height in pixels. [layers] are pictures with several layers.
     */
    fun draw(
        target: Surface, pictures: Map<String, Int>, values: Map<String, FloatArray> = emptyMap(),
        blend: Boolean = false, part: IntArray? = null, layers: Map<String, Int> = emptyMap(),
    ) {
        GLES30.glUseProgram(program)
        for ((unit, picture) in pictures.entries.withIndex()) {
            GLES30.glActiveTexture(GLES30.GL_TEXTURE0 + unit)
            GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, picture.value)
            GLES30.glUniform1i(at(picture.key), unit)
        }
        for ((i, picture) in layers.entries.withIndex()) {
            GLES30.glActiveTexture(GLES30.GL_TEXTURE0 + pictures.size + i)
            GLES30.glBindTexture(GLES30.GL_TEXTURE_2D_ARRAY, picture.value)
            GLES30.glUniform1i(at(picture.key), pictures.size + i)
        }
        for ((name, v) in values) when (v.size) {
            1 -> GLES30.glUniform1f(at(name), v[0])
            2 -> GLES30.glUniform2fv(at(name), 1, v, 0)
            3 -> GLES30.glUniform3fv(at(name), 1, v, 0)
            4 -> GLES30.glUniform4fv(at(name), 1, v, 0)
            else -> GLES30.glUniformMatrix3fv(at(name), 1, true, v, 0)
        }
        target.bind()
        if (blend) GLES30.glEnable(GLES30.GL_BLEND) else GLES30.glDisable(GLES30.GL_BLEND)
        part?.let {
            GLES30.glEnable(GLES30.GL_SCISSOR_TEST)
            GLES30.glScissor(it[0], it[1], it[2], it[3])
        }
        GLES30.glBindVertexArray(vertices[0])
        GLES30.glDrawArrays(GLES30.GL_TRIANGLE_STRIP, 0, 4)
        if (part != null) GLES30.glDisable(GLES30.GL_SCISSOR_TEST)
        Compositor.checkGl("pass")
    }

    override fun close() {
        GLES30.glDeleteBuffers(1, quad, 0)
        GLES30.glDeleteVertexArrays(1, vertices, 0)
        GLES30.glDeleteProgram(program)
    }
}

/** The values of a surface, four for each place, from its first row on. */
internal fun Surface.floats(): FloatArray {
    bind()
    val data = ByteBuffer.allocateDirect(codedWidth * codedHeight * 16).order(ByteOrder.nativeOrder())
    GLES30.glReadPixels(0, 0, codedWidth, codedHeight, GLES30.GL_RGBA, GLES30.GL_FLOAT, data)
    Compositor.checkGl("read")
    return FloatArray(codedWidth * codedHeight * 4).also { data.asFloatBuffer().get(it) }
}

/** Fills a surface with values like those of [floats]. */
internal fun Surface.put(values: FloatArray) {
    val data = ByteBuffer.allocateDirect(values.size * 4).order(ByteOrder.nativeOrder())
    data.asFloatBuffer().put(values)
    GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, textures[0])
    GLES30.glTexSubImage2D(GLES30.GL_TEXTURE_2D, 0, 0, 0, codedWidth, codedHeight, GLES30.GL_RGBA, GLES30.GL_FLOAT, data)
    Compositor.checkGl("write")
}

/** Changes the pictures of a video one after the other. */
interface Change : AutoCloseable {
    /** The size of the result as a multiple of the original. */
    val scale: Int get() = 1

    /** How many of the first pictures it wants to see before, from the last of them to the first. */
    val looksAhead: Int get() = 0

    fun ahead(picture: Surface, timeUs: Long) = Unit

    /** How many pictures there are afterwards for each one now. */
    val times: Int get() = 1

    /** Gives [use] new pictures that come before [picture], with their moments. */
    fun between(picture: Surface, timeUs: Long, use: (Surface, Long) -> Unit) = Unit

    /** The changed picture. Its first row is the top. [onPart] hears how much is done, if it takes long. */
    fun change(picture: Surface, timeUs: Long, onPart: (Float) -> Unit = {}): Surface
}

/**
 * Makes a new file from a part of a video or from a photo, with every picture changed. The
 * moments of the pictures and the sound stay.
 */
object Remake {
    /**
     * Writes [target], and returns the moment of the original at which it starts. [isLog] keeps
     * ten bits for footage that needs them later. [begin] makes the change for a size.
     */
    fun make(
        footing: Footing,
        target: String,
        isLog: Boolean,
        onProgress: (Float) -> Boolean,
        begin: (width: Int, height: Int, fps: Float) -> Change,
    ): Long {
        val facts = checkNotNull(probeMedia(footing.path)) { "The file cannot be read" }
        fun report(part: Float) {
            if (!onProgress(part)) throw CancellationException("Cancelled")
        }
        val partial = File("$target.partial")
        try {
            val start = if (footing.isImage) {
                photo(footing, facts, partial, ::report, begin)
                0L
            } else {
                video(footing, facts, partial.path, isLog, ::report, begin)
            }
            check(partial.renameTo(File(target))) { "Cannot save the new file" }
            report(1f)
            return start
        } finally {
            partial.delete()
        }
    }

    private fun photo(
        footing: Footing, facts: MediaFacts, target: File, report: (Float) -> Unit,
        begin: (Int, Int, Float) -> Change,
    ) = GlContext().use {
        val shrink = minOf(1f, LARGEST_PHOTO / maxOf(facts.width, facts.height))
        val width = Math.round(facts.width * shrink)
        val height = Math.round(facts.height * shrink)
        Frames(width, height, hdr = false).use { frames ->
            begin(width, height, 0f).use { change ->
                val changed = ImagePicture(footing.path).use { change.change(frames.of(it), 0, report) }
                val across = width * change.scale
                val down = height * change.scale
                Compositor(across, down).use { out ->
                    out.begin()
                    out.draw(changed, LayerLook())
                    val bitmap = Bitmap.createBitmap(across, down, Bitmap.Config.ARGB_8888)
                    bitmap.copyPixelsFromBuffer(ByteBuffer.wrap(out.pixels(across, down)))
                    target.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
                    bitmap.recycle()
                }
            }
        }
    }

    private fun video(
        footing: Footing, facts: MediaFacts, target: String, isLog: Boolean, report: (Float) -> Unit,
        begin: (Int, Int, Float) -> Change,
    ): Long = GlContext(facts.isHdr || isLog).use { gl ->
        val times = footing.times(all = true)
        val lastUs = maxOf(footing.untilUs, times.last() + 1)
        // Some videos have their first picture a little later than their sound.
        val startUs = minOf(times[0], footing.fromUs)
        val fps = if (times.size < 2) 30f else (times.size - 1) * 1e6f / (times.last() - times.first())
        Frames(facts.width, facts.height, facts.isHdr).use { frames ->
            VideoReader(footing.path).use { reader ->
                begin(facts.width, facts.height, fps).use { change ->
                    val across = facts.width * change.scale
                    val down = facts.height * change.scale
                    val settings = ExportSettings(quality = if (change.scale == 1) Quality.BEST else Quality.HIGH)
                    val encoder = checkNotNull(EncoderChoice.find(across, down, fps * change.times, facts.isHdr || isLog, settings)) {
                        "This phone cannot make a video of $across × $down"
                    }
                    val before = minOf(change.looksAhead, times.size)
                    // Looking takes about half as long as changing.
                    val first = before * 0.5f / (before * 0.5f + times.size)
                    for (i in (0 until before).reversed()) {
                        report(first * (before - 1 - i) / before)
                        reader.seekTo(times[i], backwards = true)
                        change.ahead(frames.of(reader), times[i])
                    }
                    val sound = Scene(
                        16, 16, 30, 1, emptyList(),
                        if (!facts.hasAudio) emptyList() else {
                            listOf(SceneClip(footing.path, 0, lastUs - startUs, sourceInUs = startUs))
                        },
                    )
                    Compositor(across, down).use { out ->
                        out.hdr = facts.isHdr
                        AudioMixer(sound).use { mixer ->
                            MediaWriter(target, across, down, fps * change.times, encoder, facts.hasAudio, plain = !facts.isHdr).use { writer ->
                                val window = gl.createWindow(writer.surface)
                                gl.makeCurrent(window)
                                var sample = 0L
                                for ((i, timeUs) in times.withIndex()) {
                                    fun part(done: Float) = report(first + (1 - first) * (i + done) / times.size)
                                    part(0f)
                                    reader.seekTo(timeUs)
                                    fun write(changed: Surface, atUs: Long) {
                                        // A model may have used the chip in between.
                                        gl.makeCurrent(window)
                                        out.begin()
                                        out.draw(changed, LayerLook(footage = if (facts.isHdr) Footage.HLG else Footage.SDR))
                                        out.output(forScreen = false)
                                        gl.present(window, (atUs - startUs) * 1000)
                                        writer.drain()
                                    }
                                    val picture = frames.of(reader)
                                    change.between(picture, timeUs, ::write)
                                    write(change.change(picture, timeUs, ::part), timeUs)
                                    val until = minOf(
                                        mixer.sampleCount,
                                        ((times.getOrNull(i + 1) ?: lastUs) - startUs) * AudioMixer.RATE / Scene.US,
                                    )
                                    if (facts.hasAudio && until > sample) {
                                        val samples = FloatArray(((until - sample) * 2).toInt())
                                        mixer.mix(sample, samples)
                                        writer.writeAudio(samples, sample)
                                        sample = until
                                    }
                                }
                                writer.finish(sample)
                                gl.destroyWindow(window)
                            }
                        }
                    }
                }
            }
        }
        startUs
    }

    /** Turns pictures upright, with the levels that the file has. */
    private class Frames(width: Int, height: Int, private val hdr: Boolean) : AutoCloseable {
        private val drawn = Compositor(width, height).also { it.hdr = hdr }
        private val upright = Surface(width, height)

        fun of(picture: Picture): Surface {
            drawn.begin()
            drawn.draw(picture, LayerLook())
            drawn.copyUpright(upright)
            return upright
        }

        override fun close() {
            drawn.close()
            upright.close()
        }
    }

    private const val LARGEST_PHOTO = 4096f
}
