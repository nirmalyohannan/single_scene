package com.example.single_scene.engine

import java.io.File
import java.util.zip.ZipFile

/**
 * The words in Word, PowerPoint, Excel, OpenDocument and EPUB files. All of
 * them are zip files with XML. For another zip file, the names of its contents.
 */
object DocumentText {
    /** More than any AI reads, and little enough to keep in memory. */
    private const val LIMIT = 8 * 1024 * 1024

    /** Returns null if the file is no zip file. */
    fun of(file: File): String? {
        val zip = runCatching { ZipFile(file) }.getOrNull() ?: return null
        return zip.use {
            val names = it.entries().asSequence().filter { e -> !e.isDirectory }.map { e -> e.name }.toList()
            fun numbered(start: String) =
                names.filter { n -> n.startsWith(start) && n.endsWith(".xml") && '/' !in n.removePrefix(start) }
                    .sortedBy { n -> n.filter(Char::isDigit).toIntOrNull() ?: 0 }
            when {
                "word/document.xml" in names -> words(read(it, "word/document.xml"))
                "ppt/presentation.xml" in names -> numbered("ppt/slides/slide").withIndex()
                    .joinToString("\n\n") { (i, n) -> "Slide ${i + 1}\n${words(read(it, n))}" }
                "xl/workbook.xml" in names -> {
                    val shared = if ("xl/sharedStrings.xml" in names) {
                        SHARED.findAll(read(it, "xl/sharedStrings.xml")).map { m -> words(m.value) }.toList()
                    } else {
                        emptyList()
                    }
                    numbered("xl/worksheets/sheet").withIndex()
                        .joinToString("\n\n") { (i, n) -> "Sheet ${i + 1}\n${cells(read(it, n), shared)}" }
                }
                "content.xml" in names -> words(read(it, "content.xml"))
                "META-INF/container.xml" in names ->
                    names.filter { n -> n.endsWith("html") || n.endsWith(".htm") }
                        .joinToString("\n\n") { n -> words(read(it, n)) }.take(LIMIT)
                else -> "A zip file with:\n${names.take(500).joinToString("\n")}"
            }
        }
    }

    private fun read(zip: ZipFile, name: String): String = zip.getInputStream(zip.getEntry(name)).use { input ->
        val bytes = ByteArray(LIMIT)
        var size = 0
        while (size < LIMIT) {
            val more = input.read(bytes, size, LIMIT - size)
            if (more < 0) break
            size += more
        }
        String(bytes, 0, size, Charsets.UTF_8)
    }

    private val SHARED = Regex("<si>.*?</si>", RegexOption.DOT_MATCHES_ALL)
    private val ROW = Regex("<row[ >].*?</row>", RegexOption.DOT_MATCHES_ALL)
    private val CELL = Regex("<c( [^>]*?)?(?:/>|>(.*?)</c>)", RegexOption.DOT_MATCHES_ALL)
    private val VALUE = Regex("<v[^>]*>(.*?)</v>", RegexOption.DOT_MATCHES_ALL)
    private val NOT_SHOWN = Regex("<(style|script|head)[ >].*?</\\1>", RegexOption.DOT_MATCHES_ALL)
    private val LINE_END = Regex("</(w:p|a:p|text:p|text:h|table:table-row|p|h[1-6]|li|div|tr)>|<(w:br|br|text:line-break)[^>]*>")
    private val TAB = Regex("<(w:tab|text:tab)/>|</(w:tc|table:table-cell|td)>")
    private val TAG = Regex("<[^>]*>")
    private val CODE = Regex("&(#x?[0-9a-fA-F]+|[a-z]+);")

    private fun cells(sheet: String, shared: List<String>) = ROW.findAll(sheet).joinToString("\n") { row ->
        CELL.findAll(row.value).joinToString("\t") { cell ->
            val (settings, inside) = cell.destructured
            val value = VALUE.find(inside)?.groupValues?.get(1)
            when {
                value == null -> words(inside)
                " t=\"s\"" in settings -> value.toIntOrNull()?.let(shared::getOrNull) ?: ""
                else -> plain(value)
            }
        }
    }

    private fun words(xml: String) = plain(
        xml.replace(NOT_SHOWN, "").replace(Regex("\\s*\\n\\s*"), " ")
            .replace(TAB, "\t").replace(LINE_END, "\n").replace(TAG, ""),
    ).lines().joinToString("\n") { it.trim() }.replace(Regex("\n{3,}"), "\n\n").trim()

    private fun plain(text: String) = text.replace(CODE) {
        when (val code = it.groupValues[1]) {
            "lt" -> "<"
            "gt" -> ">"
            "amp" -> "&"
            "quot" -> "\""
            "apos" -> "'"
            "nbsp" -> " "
            else -> {
                val number = when {
                    code.startsWith("#x") -> code.drop(2).toIntOrNull(16)
                    code.startsWith("#") -> code.drop(1).toIntOrNull()
                    else -> null
                }
                if (number != null && Character.isValidCodePoint(number)) String(Character.toChars(number)) else it.value
            }
        }
    }
}
