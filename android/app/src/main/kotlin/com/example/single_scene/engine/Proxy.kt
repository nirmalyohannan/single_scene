package com.example.single_scene.engine

import java.io.File
import java.util.concurrent.CancellationException

/**
 * A small copy of a video for the preview only. It has the same frames at the same times, and
 * every few of them can be shown without decoding others, so going back and forth is quick.
 */
object Proxy {
    /** Lines of the shorter side. */
    const val LINES = 720

    /** Writes the copy to [target], which appears when it is complete. */
    fun make(path: String, target: String, onProgress: (Float) -> Boolean = { true }) {
        val facts = checkNotNull(probeMedia(path)) { "The video cannot be read" }
        val shrink = minOf(1f, LINES.toFloat() / minOf(facts.width, facts.height))
        val width = Math.round(facts.width * shrink / 2) * 2
        val height = Math.round(facts.height * shrink / 2) * 2
        val partial = File("$target.partial")
        try {
            write(path, partial.path, width, height, facts, onProgress)
            check(partial.renameTo(File(target))) { "Cannot save the small copy" }
        } finally {
            partial.delete()
        }
    }

    private fun write(
        path: String, target: String, width: Int, height: Int, facts: MediaFacts, onProgress: (Float) -> Boolean,
    ) = GlContext(facts.isHdr).use { gl ->
        val settings = ExportSettings(quality = Quality.SMALL)
        val encoder = checkNotNull(EncoderChoice.find(width, height, 30f, facts.isHdr, settings)) {
            "This device cannot make a small copy"
        }
        Compositor(width, height).use { compositor ->
            VideoReader(path).use { reader ->
                MediaWriter(target, width, height, 30f, encoder, hasAudio = false, keyFrames = 0.25f).use { writer ->
                    val window = gl.createWindow(writer.surface)
                    gl.makeCurrent(window)
                    compositor.hdr = facts.isHdr
                    var first = true
                    while (true) {
                        val timeUs = reader.step() ?: break
                        if (!onProgress((timeUs.toFloat() / facts.durationUs).coerceIn(0f, 1f))) {
                            throw CancellationException("Cancelled")
                        }
                        compositor.begin()
                        // Levels of camera log stay as they are, so the clip can still say what they mean.
                        compositor.draw(reader, LayerLook())
                        compositor.output(forScreen = false)
                        // Files always start at 0. A later first frame is shown from there on anyway.
                        gl.present(window, if (first) 0 else timeUs * 1000)
                        first = false
                        writer.drain()
                    }
                    check(!first) { "The video has no pictures" }
                    writer.finish(0)
                    gl.destroyWindow(window)
                }
            }
        }
        onProgress(1f)
    }
}
