package com.example.single_scene

import android.content.Context
import android.net.Uri
import android.provider.OpenableColumns
import java.io.File
import java.util.UUID

/** Copies of files from the phone's file browser, which only lends them. */
object PickedFiles {
    private fun folder(context: Context) = File(context.cacheDir, "picked")

    /** Deletes copies left when the app was ended before it moved them. */
    fun clear(context: Context) {
        folder(context).deleteRecursively()
    }

    /** Returns the name, and the path or why it could not be read. */
    fun copy(context: Context, uri: Uri): Map<String, String?> {
        var name = "file"
        val target = File(folder(context).apply { mkdirs() }, UUID.randomUUID().toString())
        try {
            context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
                if (it.moveToFirst()) name = it.getString(0) ?: name
            }
            checkNotNull(context.contentResolver.openInputStream(uri)) { "It cannot be opened" }.use { input ->
                target.outputStream().use { input.copyTo(it, 1 shl 16) }
            }
            return mapOf("name" to name, "path" to target.path)
        } catch (e: Exception) {
            target.delete()
            return mapOf("name" to name, "error" to (e.message ?: "$e"))
        }
    }
}
