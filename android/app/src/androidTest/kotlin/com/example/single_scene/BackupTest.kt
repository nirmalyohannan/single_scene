package com.example.single_scene

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.util.concurrent.CancellationException
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream
import kotlin.random.Random

@RunWith(AndroidJUnit4::class)
class BackupTest {
    private val base = File(InstrumentationRegistry.getInstrumentation().targetContext.cacheDir, "backup_test")
        .apply { deleteRecursively(); mkdirs() }

    private fun File.fill(path: String, data: ByteArray) = File(this, path).apply { parentFile!!.mkdirs(); writeBytes(data) }

    @Test
    fun comesBackTheSame() {
        val movie = Random(1).nextBytes(3_000_000)
        val project = File(base, "p1").apply {
            fill("project.json", "{}".toByteArray())
            fill("media/a.mp4", movie)
            fill("chats/c.json", "[]".toByteArray())
            fill("chats/c/note.txt", "hello".toByteArray())
            fill("proxies/m.mp4", ByteArray(100))
            fill("project.json.new", ByteArray(9))
        }
        val out = ByteArrayOutputStream()
        val parts = mutableListOf<Float>()
        Backup.write(out, "info", listOf(project), listOf(File(base, "looks.json"))) { parts += it; true }
        assertEquals(1f, parts.last())
        assertTrue(parts.zipWithNext().all { (a, b) -> b >= a })
        val target = File(base, "back")
        Backup.read(ByteArrayInputStream(out.toByteArray()), out.size().toLong(), target) { true }
        val found = target.walkTopDown().filter { it.isFile }.map { it.relativeTo(target).path }.toSet()
        assertEquals(
            setOf(Backup.INFO, "0/project.json", "0/media/a.mp4", "0/chats/c.json", "0/chats/c/note.txt"), found,
        )
        assertArrayEquals(movie, File(target, "0/media/a.mp4").readBytes())

        // Stopping leaves nothing.
        target.deleteRecursively()
        assertThrows(CancellationException::class.java) {
            Backup.read(ByteArrayInputStream(out.toByteArray()), out.size().toLong(), target) { it < 0.5f }
        }
        assertTrue(!target.exists())
    }

    @Test
    fun takesNothingElse() {
        fun zip(vararg names: String) = ByteArrayOutputStream().also { out ->
            ZipOutputStream(out).use { zip ->
                for (name in names) {
                    zip.putNextEntry(ZipEntry(name))
                    zip.write(1)
                    zip.closeEntry()
                }
            }
        }.toByteArray()

        val target = File(base, "in/back")
        assertThrows(IOException::class.java) { Backup.read(ByteArrayInputStream(zip("photo.jpg")), 0, target) { true } }
        assertThrows(IOException::class.java) { Backup.read(ByteArrayInputStream(ByteArray(50)), 0, target) { true } }
        assertTrue(!target.exists())
        // Android itself may refuse such names, which is as good.
        runCatching {
            Backup.read(
                ByteArrayInputStream(
                    zip(Backup.INFO, "../evil", "0/../../evil", "/evil", "0/media/../../../evil", "0/lib/evil.so", "0/media/ok"),
                ), 0, target,
            ) { true }
        }.onSuccess { assertTrue(File(target, "0/media/ok").exists()) }
        assertTrue(base.walkTopDown().none { it.name.startsWith("evil") })
    }
}
