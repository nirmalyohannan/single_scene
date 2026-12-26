package com.example.single_scene.engine

import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import java.io.ByteArrayOutputStream
import java.io.File

/** Pages of a PDF as JPEG pictures, and how many it has in all. */
class PdfPages private constructor(val count: Int, val pictures: List<ByteArray>) {
    companion object {
        private const val LONGEST = 1400

        /** [first] counts from 0. Throws if it is no PDF or has a password. */
        fun of(path: String, first: Int, count: Int): PdfPages =
            ParcelFileDescriptor.open(File(path), ParcelFileDescriptor.MODE_READ_ONLY).use { file ->
                PdfRenderer(file).use { pdf ->
                    val last = minOf(first + count, pdf.pageCount)
                    PdfPages(pdf.pageCount, (first until last).map { picture(pdf, it) })
                }
            }

        private fun picture(pdf: PdfRenderer, index: Int): ByteArray = pdf.openPage(index).use { page ->
            val scale = LONGEST.toFloat() / maxOf(page.width, page.height, 1)
            val bitmap = Bitmap.createBitmap(
                (page.width * scale).toInt().coerceAtLeast(1),
                (page.height * scale).toInt().coerceAtLeast(1),
                Bitmap.Config.ARGB_8888,
            )
            try {
                bitmap.eraseColor(Color.WHITE)
                page.render(bitmap, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                ByteArrayOutputStream().also { bitmap.compress(Bitmap.CompressFormat.JPEG, 85, it) }.toByteArray()
            } finally {
                bitmap.recycle()
            }
        }
    }
}
