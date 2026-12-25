package com.example.single_scene.engine

import android.os.Bundle
import android.util.Log
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/** Exports a two-layer scene. tool/check_export.sh compares it with ffmpeg. */
@RunWith(AndroidJUnit4::class)
class ExportTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val files = instrumentation.targetContext.filesDir

    private fun clip(name: String): String {
        val file = File(files, name)
        instrumentation.context.assets.open(name).use { input ->
            file.outputStream().use { input.copyTo(it) }
        }
        return file.path
    }

    @Test
    fun twoLayers() {
        val frames = 60
        val encoder = EncoderChoice.find(1920, 1080, 30f)!!.copy(bitRate = 40_000_000)
        val start = System.nanoTime()
        GlContext().use { gl ->
            VideoReader(clip("a_sdr.mp4")).use { a ->
                VideoReader(clip("b_sdr.mp4")).use { b ->
                    Compositor(1920, 1080).use { compositor ->
                        val out = File(files, "export.mp4").path
                        MediaWriter(out, 1920, 1080, 30f, encoder, hasAudio = false).use { writer ->
                            val window = gl.createWindow(writer.surface)
                            gl.makeCurrent(window)
                            for (i in 0 until frames) {
                                a.seekTo(i * 1_000_000L / 30)
                                // The second layer starts one second into its clip.
                                b.seekTo((i + 30) * 1_000_000L / 30)
                                compositor.begin()
                                compositor.draw(a, LayerLook(gain = 0.8f))
                                compositor.draw(
                                    b,
                                    LayerLook(
                                        left = 0.5f, top = 0.1f, width = 0.4f, height = 0.4f,
                                        opacity = 0.75f,
                                    ),
                                )
                                compositor.output()
                                gl.present(window, i * 1_000_000_000L / 30)
                                writer.drain()
                            }
                            writer.finish(0)
                            gl.destroyWindow(window)
                        }
                    }
                }
            }
        }
        val ms = (System.nanoTime() - start) / 1_000_000
        instrumentation.sendStatus(0, Bundle().apply { putString("exportMs", "$ms") })
        Log.i("ExportTest", "$frames frames in $ms ms")
    }
}
