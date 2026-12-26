package com.example.single_scene.engine

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer

/** Finished frames of a scene as JPEG pictures, in normal colours. */
fun stillsOf(scene: Scene, timesUs: List<Long>): List<ByteArray> =
    buildList { framesOf(scene, timesUs) { _, frame -> add(jpeg(frame)) } }

/** Calls [use] with each frame. The bitmap is used again for the next one. */
private fun framesOf(scene: Scene, timesUs: List<Long>, use: (Int, Bitmap) -> Unit) = GlContext().use {
    Compositor(scene.width, scene.height).use { compositor ->
        SceneRenderer(scene, compositor).use { renderer ->
            val bitmap = Bitmap.createBitmap(scene.width, scene.height, Bitmap.Config.ARGB_8888)
            timesUs.forEachIndexed { i, time ->
                renderer.render(time)
                bitmap.copyPixelsFromBuffer(ByteBuffer.wrap(compositor.pixels(scene.width, scene.height)))
                use(i, bitmap)
            }
        }
    }
}

private fun jpeg(bitmap: Bitmap): ByteArray = ByteArrayOutputStream().use {
    bitmap.compress(Bitmap.CompressFormat.JPEG, 85, it)
    it.toByteArray()
}

/** Finished frames in one JPEG picture, in rows, each with its label. */
fun contactSheetOf(scene: Scene, timesUs: List<Long>, labels: List<String>, columns: Int): ByteArray {
    val rows = (timesUs.size + columns - 1) / columns
    val strip = 28
    val high = scene.height + strip
    val sheet = Bitmap.createBitmap(scene.width * columns, high * rows, Bitmap.Config.ARGB_8888)
    val canvas = Canvas(sheet)
    canvas.drawColor(Color.BLACK)
    val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.WHITE
        textSize = 20f
    }
    framesOf(scene, timesUs) { i, frame ->
        val x = (i % columns * scene.width).toFloat()
        val y = (i / columns * high).toFloat()
        canvas.drawText(labels[i], x + 4, y + 21, paint)
        canvas.drawBitmap(frame, x, y + strip, null)
    }
    return jpeg(sheet)
}
