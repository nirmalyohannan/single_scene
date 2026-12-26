package com.example.single_scene.engine

import android.graphics.BitmapFactory
import android.graphics.pdf.PdfDocument
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

/** Files that the user attaches for the AI. */
@RunWith(AndroidJUnit4::class)
class FilesTest {
    private val folder = InstrumentationRegistry.getInstrumentation().targetContext.cacheDir

    private fun <T> zip(vararg parts: Pair<String, String>, use: (File) -> T): T {
        val file = File(folder, "test.zip")
        try {
            ZipOutputStream(file.outputStream()).use { out ->
                for ((name, text) in parts) {
                    out.putNextEntry(ZipEntry(name))
                    out.write(text.toByteArray())
                }
            }
            return use(file)
        } finally {
            file.delete()
        }
    }

    @Test
    fun pdfPagesBecomePictures() {
        val file = File(folder, "test.pdf")
        try {
            PdfDocument().run {
                for (i in 1..5) finishPage(startPage(PdfDocument.PageInfo.Builder(300, 600, i).create()))
                file.outputStream().use(::writeTo)
                close()
            }
            val some = PdfPages.of(file.path, 3, 3)
            assertEquals(5, some.count)
            assertEquals(2, some.pictures.size)
            val picture = BitmapFactory.decodeByteArray(some.pictures[0], 0, some.pictures[0].size)
            assertEquals(700 to 1400, picture.width to picture.height)
            assertEquals(0, PdfPages.of(file.path, 9, 3).pictures.size)
            assertEquals(5, PdfPages.of(file.path, 0, 0).count)
            file.writeText("%PDF broken")
            assertThrows(Exception::class.java) { PdfPages.of(file.path, 0, 1) }
        } finally {
            file.delete()
        }
    }

    @Test
    fun officeFilesBecomeText() {
        val word = "<w:document><w:body><w:p><w:r><w:t>Shot 1 &amp; 2</w:t></w:r></w:p>\n" +
            "<w:p><w:r><w:t xml:space=\"preserve\">Slow </w:t></w:r><w:r><w:t>pan &#8211; left</w:t></w:r></w:p></w:body></w:document>"
        assertEquals("Shot 1 & 2\nSlow pan – left", zip("word/document.xml" to word, use = DocumentText::of))

        val slide = { text: String -> "<p:sld><a:p><a:r><a:t>$text</a:t></a:r></a:p></p:sld>" }
        assertEquals(
            "Slide 1\nOne\n\nSlide 2\nTwo\n\nSlide 3\nTen",
            zip(
                "ppt/presentation.xml" to "", "ppt/slides/slide10.xml" to slide("Ten"),
                "ppt/slides/slide1.xml" to slide("One"), "ppt/slides/slide2.xml" to slide("Two"),
                "ppt/slides/_rels/slide1.xml.rels" to "", use = DocumentText::of,
            ),
        )

        val sheet = "<worksheet><sheetData><row r=\"1\"><c r=\"A1\" t=\"s\"><v>1</v></c><c r=\"B1\"/><c r=\"C1\"><v>2.5</v></c></row>" +
            "<row r=\"2\"><c r=\"A2\" t=\"inlineStr\"><is><t>In</t></is></c></row></sheetData></worksheet>"
        assertEquals(
            "Sheet 1\nScene\t\t2.5\nIn",
            zip(
                "xl/workbook.xml" to "", "xl/worksheets/sheet1.xml" to sheet,
                "xl/sharedStrings.xml" to "<sst><si><t>No</t></si><si><r><t>Sce</t></r><r><t>ne</t></r></si></sst>",
                use = DocumentText::of,
            ),
        )
        assertTrue(zip("a/b.txt" to "x", use = DocumentText::of)!!.contains("a/b.txt"))
        val none = File(folder, "none").apply { writeText("PK") }
        assertNull(DocumentText.of(none))
        none.delete()
    }
}
