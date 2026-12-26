package com.example.single_scene.engine

import android.graphics.Bitmap
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer

/** Finished frames of a scene as JPEG pictures, in normal colours. */
fun stillsOf(scene: Scene, timesUs: List<Long>): List<ByteArray> = GlContext().use {
    Compositor(scene.width, scene.height).use { compositor ->
        SceneRenderer(scene, compositor).use { renderer ->
            val bitmap = Bitmap.createBitmap(scene.width, scene.height, Bitmap.Config.ARGB_8888)
            timesUs.map { time ->
                renderer.render(time)
                bitmap.copyPixelsFromBuffer(ByteBuffer.wrap(compositor.pixels(scene.width, scene.height)))
                ByteArrayOutputStream().use {
                    bitmap.compress(Bitmap.CompressFormat.JPEG, 85, it)
                    it.toByteArray()
                }
            }
        }
    }
}
