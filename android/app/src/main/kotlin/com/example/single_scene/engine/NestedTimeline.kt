package com.example.single_scene.engine

import kotlin.math.floor

/** Another timeline, drawn into a texture of its own as if it were a video. */
class NestedPicture private constructor(private val surface: Surface, first: Scene) :
    Picture by surface, AutoCloseable {
    private val compositor = Compositor(first.width, first.height)
    private val renderer = SceneRenderer(first, compositor)
    override var footage = Footage.SDR
        private set

    constructor(scene: Scene) : this(Surface(scene.width, scene.height), scene)

    /** [scene] can be edited, but must keep its size. */
    fun show(scene: Scene, timeUs: Long) {
        renderer.update(scene)
        renderer.render(timeUs)
        footage = if (scene.hdr) Footage.HLG else Footage.SDR
        compositor.copyUpright(surface)
    }

    override fun close() {
        renderer.close()
        compositor.close()
        surface.close()
    }
}

/** Sound that is read at positions which move steadily. */
interface SoundReader : AutoCloseable {
    val left: Float
    val right: Float
    fun read(seconds: Double, speed: Double, backwards: Boolean)
}

/** The mixed sound of another timeline, as if it were a file. Only forward. */
class NestedSound(private val scene: Scene) : SoundReader {
    private var mixer: AudioMixer? = null
    override var left = 0f
        private set
    override var right = 0f
        private set

    /** Stereo samples from [base] on. */
    private var data = FloatArray((KEPT + BLOCK * 8) * 2)
    private var base = 0L
    private var count = 0
    private val block = FloatArray(BLOCK * 2)

    override fun read(seconds: Double, speed: Double, backwards: Boolean) {
        val position = seconds * AudioMixer.RATE
        // At its own speed every sample is used exactly as it was mixed.
        if (speed == 1.0) {
            val at = Math.round(position)
            load(at)
            left = sample(at, 0)
            right = sample(at, 1)
            return
        }
        val middle = floor(position).toLong()
        val part = (position - middle).toFloat()
        load(middle + 2)
        left = between(middle, part, 0)
        right = between(middle, part, 1)
    }

    private fun load(until: Long) {
        if (mixer == null || until < base + 4 || until > base + count + AudioMixer.RATE) {
            mixer?.close()
            mixer = AudioMixer(scene)
            // A little earlier, because time stretching looks back.
            base = maxOf(0, until - KEPT / 2)
            count = 0
        }
        while (base + count <= until) {
            if (count + BLOCK > data.size / 2) {
                val gone = count - KEPT
                data.copyInto(data, 0, gone * 2, count * 2)
                base += gone
                count = KEPT
            }
            mixer!!.mix(base + count, block)
            block.copyInto(data, count * 2)
            count += BLOCK
        }
    }

    private fun sample(at: Long, side: Int): Float {
        val i = at - base
        return if (at < 0 || i < 0 || i >= count) 0f else data[(i * 2).toInt() + side]
    }

    /** A smooth curve through four samples. */
    private fun between(at: Long, t: Float, side: Int): Float {
        val a = sample(at - 1, side)
        val b = sample(at, side)
        val c = sample(at + 1, side)
        val d = sample(at + 2, side)
        return b + 0.5f * t * (c - a + t * (2 * a - 5 * b + 4 * c - d + t * (3 * (b - c) + d - a)))
    }

    override fun close() {
        mixer?.close()
        mixer = null
    }

    private companion object {
        const val BLOCK = 2048
        const val KEPT = 32_768
    }
}
