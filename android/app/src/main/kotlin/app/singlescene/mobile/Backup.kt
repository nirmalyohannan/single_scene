package app.singlescene.mobile

import java.io.File
import java.io.FilterInputStream
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.util.concurrent.CancellationException
import java.util.zip.Deflater
import java.util.zip.ZipEntry
import java.util.zip.ZipInputStream
import java.util.zip.ZipOutputStream

/**
 * Projects in one zip file, which is written and read as a stream, so it can be
 * anywhere that the phone's file browser reaches. Media cannot be made smaller
 * without losing quality, so nothing is compressed.
 */
object Backup {
    const val INFO = "single-scene-backup.json"

    /** What may be in a project. Anything else in a file is left out. */
    private val name = Regex("""[A-Za-z0-9_][A-Za-z0-9_.-]*""")

    private fun isAllowed(path: String): Boolean {
        if (path == INFO || path in listOf("looks.json", "textstyles.json", "playlists.json")) return true
        val parts = path.split('/')
        if (parts.any { !name.matches(it) }) return false
        return when (parts.size) {
            2 -> parts[1] == "project.json" || parts[1] == "history.json"
            3 -> parts[1] == "media" || parts[1] == "chats" && parts[2].endsWith(".json")
            4 -> parts[1] == "chats"
            else -> false
        }
    }

    /**
     * Writes [info], the files [extra] and the project [folders], which are called 0, 1 and
     * so on. [onProgress] gets the part that is done and returns false to stop.
     */
    fun write(
        output: OutputStream, info: String, folders: List<File>, extra: List<File>, onProgress: (Float) -> Boolean,
    ) {
        val files = extra.filter { it.isFile }.map { it.name to it } + folders.flatMapIndexed { i, folder ->
            folder.walkTopDown().filter { it.isFile }
                .map { "$i/${it.relativeTo(folder).invariantSeparatorsPath}" to it }
                .filter { isAllowed(it.first) }
        }
        val total = files.sumOf { it.second.length() }.coerceAtLeast(1)
        var done = 0L
        val buffer = ByteArray(1 shl 18)
        ZipOutputStream(output.buffered(1 shl 18)).use { zip ->
            zip.setLevel(Deflater.NO_COMPRESSION)
            zip.putNextEntry(ZipEntry(INFO))
            zip.write(info.toByteArray())
            zip.closeEntry()
            for ((path, file) in files) {
                zip.putNextEntry(ZipEntry(path))
                file.inputStream().use { input ->
                    while (true) {
                        if (!onProgress(done.toFloat() / total)) throw CancellationException("Cancelled")
                        val count = input.read(buffer)
                        if (count < 0) break
                        zip.write(buffer, 0, count)
                        done += count
                    }
                }
                zip.closeEntry()
            }
        }
        onProgress(1f)
    }

    /**
     * Unpacks a backup into the new folder [target]. [size] is that of the file, or 0. Nothing
     * is left if it fails.
     */
    fun read(input: InputStream, size: Long, target: File, onProgress: (Float) -> Boolean) {
        check(!target.exists() && target.mkdirs()) { "Cannot make a folder" }
        val counted = Counted(input)
        try {
            val buffer = ByteArray(1 shl 18)
            var first = true
            ZipInputStream(counted.buffered(1 shl 18)).use { zip ->
                while (true) {
                    val entry = zip.nextEntry ?: break
                    // Tells other zip files apart before gigabytes of them are copied.
                    if (first && entry.name != INFO) throw IOException("This is not a backup of Single Scene")
                    first = false
                    if (entry.isDirectory || !isAllowed(entry.name)) continue
                    val file = File(target, entry.name)
                    file.parentFile!!.mkdirs()
                    file.outputStream().use { output ->
                        while (true) {
                            val part = if (size > 0) (counted.count.toFloat() / size).coerceAtMost(1f) else 0f
                            if (!onProgress(part)) throw CancellationException("Cancelled")
                            val count = zip.read(buffer)
                            if (count < 0) break
                            output.write(buffer, 0, count)
                        }
                    }
                }
            }
            if (first) throw IOException("This is not a backup of Single Scene")
        } catch (e: Exception) {
            target.deleteRecursively()
            throw e
        }
    }

    private class Counted(input: InputStream) : FilterInputStream(input) {
        var count = 0L
        override fun read(): Int = super.read().also { if (it >= 0) count++ }
        override fun read(b: ByteArray, off: Int, len: Int): Int =
            super.read(b, off, len).also { if (it > 0) count += it }
    }
}
