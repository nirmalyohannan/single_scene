package com.example.single_scene.engine

import java.io.File
import java.util.concurrent.CancellationException
import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.ln

/** Lets a model look at every frame of a part of a video, or at a photo. */
private fun lookAt(
    footing: Footing, model: File, side: Int, onProgress: (Float) -> Boolean, save: () -> Unit,
    use: (timeUs: Long, pixels: ByteArray, model: GpuModel) -> Unit,
) = GlContext().use {
    SmallPicture(side).use { small ->
        GpuModel(model).use { finder ->
            val picture = footing.open()
            try {
                val times = footing.times()
                for ((i, timeUs) in times.withIndex()) {
                    if (!onProgress(i.toFloat() / times.size)) throw CancellationException("Cancelled")
                    (picture as? VideoReader)?.seekTo(timeUs)
                    use(timeUs, small.bytes(picture, footing.footage), finder)
                }
                save()
                onProgress(1f)
            } finally {
                (picture as AutoCloseable).close()
            }
        }
    }
}

/** Finds how much of each place is people, with MODNet. Hair keeps its soft edge. */
object EdgeFinder {
    const val SIZE = 512

    fun find(model: File, footing: Footing, target: String, onProgress: (Float) -> Boolean) {
        val writer = FindingWriter(SIZE)
        val count = SIZE * SIZE
        var before: FloatArray? = null
        lookAt(footing, model, SIZE, onProgress, { writer.save(target) }) { timeUs, pixels, finder ->
            val now = finder.run(FloatArray(count * 3) { ((pixels[it % count * 4 + it / count].toInt() and 255) - 127.5f) / 127.5f })
            MainPeople.keep(now, SIZE)
            // Small changes are mostly the model's doubt, which would flicker.
            before?.let { old ->
                for (i in now.indices) now[i] += (old[i] - now[i]) * 0.5f * (1 - abs(now[i] - old[i]) / 0.2f).coerceIn(0f, 1f)
            }
            before = now
            writer.add(timeUs, ByteArray(count) { (now[it].coerceIn(0f, 1f) * 255 + 0.5f).toInt().toByte() })
        }
    }
}

/** Finds the hair, the skin and the clothes of people, all at once. */
object BodyFinder {
    private const val SIZE = 256
    private const val CLASSES = 6

    /** What the model calls each of them: hair, skin of the body and of the face, clothes. */
    private val PARTS = listOf(intArrayOf(1), intArrayOf(2, 3), intArrayOf(4))

    /** [targets] are for hair, skin and clothes, in this order. */
    fun find(model: File, footing: Footing, targets: List<String>, onProgress: (Float) -> Boolean) {
        require(targets.size == PARTS.size)
        val writers = targets.map { FindingWriter(SIZE) }
        val before = arrayOfNulls<FloatArray>(PARTS.size)
        lookAt(footing, model, SIZE, onProgress, { writers.forEachIndexed { i, w -> w.save(targets[i]) } }) { timeUs, pixels, finder ->
            var at = 0
            val input = FloatArray(SIZE * SIZE * 3)
            for (i in pixels.indices) if (i and 3 != 3) input[at++] = ((pixels[i].toInt() and 255) - 127.5f) / 127.5f
            val answer = finder.run(input)
            for ((k, part) in PARTS.withIndex()) {
                val now = FloatArray(SIZE * SIZE) { i -> score(answer, i * CLASSES, part) }
                before[k]?.let { old ->
                    for (i in now.indices) now[i] += (old[i] - now[i]) * 0.5f * (1 - abs(now[i] - old[i]) / 4).coerceIn(0f, 1f)
                }
                before[k] = now
                writers[k].add(timeUs, ByteArray(now.size) { FoundMaps.packed(now[it]) })
            }
        }
    }

    /** How much more likely [part] is than all the rest: 0 if both are the same. */
    private fun score(answer: FloatArray, at: Int, part: IntArray): Float {
        var most = answer[at]
        for (c in 1 until CLASSES) most = maxOf(most, answer[at + c])
        var ours = 1e-7f
        var others = 1e-7f
        for (c in 0 until CLASSES) exp(answer[at + c] - most).let { if (c in part) ours += it else others += it }
        return ln(ours / others)
    }
}
