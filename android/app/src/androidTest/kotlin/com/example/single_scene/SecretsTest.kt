package com.example.single_scene

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

@RunWith(AndroidJUnit4::class)
class SecretsTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext

    @Test
    fun keepsSecretsUnreadable() {
        val secrets = Secrets(context)
        val file = File(context.noBackupFilesDir, "secrets/test")
        try {
            assertNull(secrets.load("test"))
            secrets.save("test", "not-a-real-key")
            assertEquals("not-a-real-key", Secrets(context).load("test"))
            assertFalse(String(file.readBytes(), Charsets.ISO_8859_1).contains("real"))
            // Damaged is the same as none.
            file.writeBytes(file.readBytes().also { it[it.size - 1] = (it.last() + 1).toByte() })
            assertNull(secrets.load("test"))
        } finally {
            secrets.delete("test")
        }
        assertNull(secrets.load("test"))
    }
}
