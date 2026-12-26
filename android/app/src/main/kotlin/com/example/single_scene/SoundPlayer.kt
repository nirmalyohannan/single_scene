package com.example.single_scene

import android.media.AudioAttributes
import android.media.MediaPlayer

/** Plays one file or internet address on its own, to hear it before it is used. */
class SoundPlayer {
    private var player: MediaPlayer? = null

    fun play(path: String, fromMs: Long = 0) {
        stop()
        val next = MediaPlayer()
        try {
            next.setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                    .build(),
            )
            next.setDataSource(path)
            next.setOnPreparedListener {
                if (fromMs > 0) it.seekTo(fromMs, MediaPlayer.SEEK_CLOSEST)
                it.start()
            }
            next.setOnCompletionListener { if (player === it) stop() }
            next.setOnErrorListener { it, _, _ ->
                if (player === it) stop()
                true
            }
            next.prepareAsync()
            player = next
        } catch (e: Exception) {
            next.release()
            throw e
        }
    }

    fun stop() {
        player?.release()
        player = null
    }
}
