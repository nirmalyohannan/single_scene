package com.example.single_scene.engine

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.opengl.EGLSurface
import android.os.Handler
import android.os.HandlerThread
import android.view.Surface
import kotlin.concurrent.thread

/** Shows a scene on a surface. All methods can be called from any thread. */
class PreviewPlayer(
    surface: Surface,
    private var width: Int,
    private var height: Int,
    private val onPosition: (timeUs: Long, playing: Boolean) -> Unit,
    private val onError: (Throwable) -> Unit,
) {
    private val worker = HandlerThread("Preview").apply { start() }
    private val handler = Handler(worker.looper)

    // Used on the worker thread only, like the size.
    private lateinit var gl: GlContext
    private lateinit var window: EGLSurface
    private lateinit var compositor: Compositor
    private var scene: Scene? = null
    private var renderer: SceneRenderer? = null
    @Volatile private var sound: SoundOutput? = null
    val isPlaying get() = sound != null
    private var positionUs = 0L

    @Volatile private var wantedUs = 0L
    @Volatile private var wantedScene: Triple<Scene, Long, LongRange?>? = null

    /** The part that is played, if it is not all of the scene. */
    private var range: LongRange? = null

    init {
        onWorker {
            gl = GlContext()
            window = gl.createWindow(surface)
            gl.makeCurrent(window)
            compositor = Compositor(width, height)
        }
    }

    private fun onWorker(block: () -> Unit) {
        handler.post { runCatching(block).onFailure(onError) }
    }

    /**
     * Shows [next] at [timeUs], or goes on playing it from where it was. While
     * dragging, only the newest scene is drawn. Playing stays in [range] if that is given.
     */
    fun setScene(next: Scene, timeUs: Long, range: LongRange? = null) {
        wantedScene = Triple(next, timeUs, range)
        handler.removeCallbacks(sceneTask)
        handler.post(sceneTask)
    }

    /** Goes on at another size, on what the owner of [surface] gives for it. The sound does not stop. */
    fun resize(surface: Surface, width: Int, height: Int) = onWorker {
        this.width = width
        this.height = height
        // The new surface can be the old one, which takes only one window.
        gl.destroyWindow(window)
        window = gl.createWindow(surface)
        gl.makeCurrent(window)
        val old = compositor
        compositor = Compositor(width, height)
        scene?.copy(width = width, height = height)?.let {
            scene = it
            renderer?.resize(it, compositor)
            show(positionUs)
        }
        old.close()
    }

    private val sceneTask = Runnable {
        runCatching {
            val (wanted, timeUs, part) = wantedScene!!
            range = part
            val next = wanted.copy(width = width, height = height)
            val wasPlaying = sound != null
            stopSound()
            scene = next
            val current = renderer
            if (current == null) renderer = SceneRenderer(next, compositor) else current.update(next)
            show(if (wasPlaying) positionUs else timeUs)
            if (wasPlaying) startPlaying()
        }.onFailure(onError)
    }

    /** While dragging, only the newest position is drawn. */
    fun seek(timeUs: Long) {
        wantedUs = timeUs
        handler.removeCallbacks(seekTask)
        handler.post(seekTask)
    }

    private val seekTask = Runnable {
        runCatching {
            stopSound()
            show(wantedUs)
        }.onFailure(onError)
    }

    /** Gives a small copy of the frame on screen, or null if there is none. */
    fun scopePixels(then: (Map<String, Any>?) -> Unit) {
        val posted = handler.post {
            then(
                runCatching {
                    if (renderer == null) return@runCatching null
                    val (across, down) = Compositor.scopeSize(width, height)
                    mapOf(
                        "width" to across,
                        "height" to down,
                        "bytes" to compositor.pixels(across, down),
                    )
                }.onFailure(onError).getOrNull(),
            )
        }
        if (!posted) then(null)
    }

    fun play() = onWorker(::startPlaying)

    fun pause() = onWorker {
        stopSound()
        onPosition(positionUs, false)
    }

    fun close() {
        handler.removeCallbacksAndMessages(null)
        handler.post {
            stopSound()
            renderer?.close()
            if (::compositor.isInitialized) compositor.close()
            if (::window.isInitialized) gl.destroyWindow(window)
            if (::gl.isInitialized) gl.close()
        }
        worker.quitSafely()
        worker.join()
    }

    private fun startPlaying() {
        val current = scene ?: return
        if (sound != null || current.durationUs == 0L) return
        val fromUs = range?.first ?: 0
        if (positionUs < fromUs || positionUs >= endUs(current) - current.frameTimeUs(1) - 1) positionUs = fromUs
        sound = SoundOutput(current, positionUs, onError)
        handler.post(tick)
    }

    private fun endUs(scene: Scene) = minOf(scene.durationUs, range?.last ?: Long.MAX_VALUE)

    /** The sound card is the clock, so picture and sound stay together. */
    private val tick: Runnable = object : Runnable {
        override fun run() {
            val output = sound ?: return
            val current = scene ?: return
            runCatching {
                val now = output.positionUs()
                val end = endUs(current)
                if (now >= end) {
                    stopSound()
                    // At the end of a part, what follows it would be seen already.
                    show(if (range == null) end else maxOf(range!!.first, end - current.frameTimeUs(1)))
                } else {
                    show(now)
                    handler.postDelayed(this, 4)
                }
            }.onFailure {
                stopSound()
                onError(it)
            }
        }
    }

    private fun show(timeUs: Long) {
        val current = scene ?: return
        positionUs = timeUs.coerceIn(0, current.durationUs)
        // At the very end, keep showing the last frame.
        val lastFrame = maxOf(0, current.frameCount - 1)
        val frame = (positionUs * current.frameRateNum / (Scene.US * current.frameRateDen))
            .toInt().coerceAtMost(lastFrame)
        renderer!!.render(current.frameTimeUs(frame))
        compositor.output()
        gl.present(window, System.nanoTime())
        onPosition(positionUs, sound != null)
    }

    private fun stopSound() {
        handler.removeCallbacks(tick)
        sound?.close()
        sound = null
    }
}

/** Plays a scene's sound from a position. Plays silence if it has none. */
private class SoundOutput(
    scene: Scene,
    private val startUs: Long,
    onError: (Throwable) -> Unit,
) : AutoCloseable {
    @Volatile private var running = true
    private val track: AudioTrack
    private val writer: Thread

    init {
        val format = AudioFormat.Builder()
            .setEncoding(AudioFormat.ENCODING_PCM_FLOAT)
            .setSampleRate(AudioMixer.RATE)
            .setChannelMask(AudioFormat.CHANNEL_OUT_STEREO)
            .build()
        val minimum = AudioTrack.getMinBufferSize(
            AudioMixer.RATE, AudioFormat.CHANNEL_OUT_STEREO, AudioFormat.ENCODING_PCM_FLOAT,
        )
        track = AudioTrack.Builder()
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE)
                    .build(),
            )
            .setAudioFormat(format)
            .setBufferSizeInBytes(minimum * 2)
            .build()
        track.play()
        writer = thread(name = "PreviewSound") {
            runCatching {
                AudioMixer(scene).use { mixer ->
                    val block = FloatArray(BLOCK * 2)
                    var sample = startUs * AudioMixer.RATE / Scene.US
                    while (running) {
                        mixer.mix(sample, block)
                        if (track.write(block, 0, block.size, AudioTrack.WRITE_BLOCKING) < 0) break
                        sample += BLOCK
                    }
                }
            }.onFailure { if (running) onError(it) }
        }
    }

    fun positionUs(): Long {
        val played = track.playbackHeadPosition.toLong() and 0xffffffffL
        return startUs + played * Scene.US / AudioMixer.RATE
    }

    override fun close() {
        running = false
        track.pause()
        track.flush()
        writer.join()
        track.release()
    }

    private companion object {
        const val BLOCK = 1024
    }
}
