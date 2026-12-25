package com.example.single_scene

import android.content.Context
import android.media.MediaRecorder
import android.os.Build
import java.io.File

/** Records the microphone to a temporary file. */
class VoiceRecorder(private val context: Context) {
    private var recorder: MediaRecorder? = null
    private val file = File(context.cacheDir, "voice.m4a")

    fun start() {
        cancel()
        @Suppress("DEPRECATION")
        val next = if (Build.VERSION.SDK_INT >= 31) MediaRecorder(context) else MediaRecorder()
        try {
            next.setAudioSource(MediaRecorder.AudioSource.MIC)
            next.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            next.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
            next.setAudioSamplingRate(48_000)
            next.setAudioEncodingBitRate(192_000)
            next.setOutputFile(file)
            next.prepare()
            next.start()
        } catch (e: Exception) {
            next.release()
            throw e
        }
        recorder = next
    }

    /** Returns the file, or null if nothing usable was recorded. */
    fun stop(): String? {
        val current = recorder ?: return null
        recorder = null
        return try {
            current.stop()
            file.path
        } catch (_: RuntimeException) {
            file.delete() // Stopped before the first sound arrived.
            null
        } finally {
            current.release()
        }
    }

    fun cancel() {
        stop()
        file.delete()
    }
}
