package com.example.single_scene.engine

import java.io.File
import java.util.concurrent.CancellationException

object Exporter {
    /**
     * Writes [scene] to [path]. The file appears only when it is complete.
     * [onProgress] gets 0 to 1 and returns false to cancel.
     */
    fun export(scene: Scene, path: String, onProgress: (Float) -> Boolean = { true }) {
        require(scene.frameCount > 0) { "The timeline is empty" }
        val partial = File("$path.partial")
        try {
            write(scene, partial.path, onProgress)
            check(partial.renameTo(File(path))) { "Cannot save the finished file" }
        } finally {
            partial.delete()
        }
    }

    /** Generous on purpose: this must not be where quality is lost. */
    fun videoBitRate(width: Int, height: Int, framesPerSecond: Float): Int =
        (width.toDouble() * height * framesPerSecond * BITS_PER_PIXEL)
            .coerceIn(8_000_000.0, 160_000_000.0).toInt()

    private fun write(scene: Scene, path: String, onProgress: (Float) -> Boolean) {
        val fps = scene.frameRateNum.toFloat() / scene.frameRateDen
        val hasAudio = scene.audioClips.isNotEmpty()
        val encoder = checkNotNull(EncoderChoice.find(scene.width, scene.height, fps)) {
            "This device cannot export ${scene.width} × ${scene.height}"
        }
        GlContext().use { gl ->
            Compositor(scene.width, scene.height).use { compositor ->
                SceneRenderer(scene, compositor).use { renderer ->
                    AudioMixer(scene).use { mixer ->
                        MediaWriter(
                            path, scene.width, scene.height, fps,
                            encoder, hasAudio,
                        ).use { writer ->
                            val window = gl.createWindow(writer.surface)
                            gl.makeCurrent(window)
                            var sample = 0L
                            for (frame in 0 until scene.frameCount) {
                                if (!onProgress(frame.toFloat() / scene.frameCount)) {
                                    throw CancellationException("Export cancelled")
                                }
                                renderer.render(scene.frameTimeUs(frame))
                                compositor.output()
                                gl.present(window, scene.frameTimeNs(frame))
                                val until = minOf(
                                    mixer.sampleCount,
                                    scene.frameTimeUs(frame + 1) * AudioMixer.RATE / Scene.US,
                                )
                                if (hasAudio && until > sample) {
                                    val samples = FloatArray(((until - sample) * 2).toInt())
                                    mixer.mix(sample, samples)
                                    writer.writeAudio(samples, sample)
                                    sample = until
                                }
                                writer.drain()
                            }
                            writer.finish(sample)
                            gl.destroyWindow(window)
                        }
                    }
                }
            }
        }
        onProgress(1f)
    }

    private const val BITS_PER_PIXEL = 0.4
}
