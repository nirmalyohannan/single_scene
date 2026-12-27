package com.example.single_scene.engine

import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.CancellationException

/** A touch on the upright picture, in parts of its size: on the object, or on what is not part of it. */
class Touch(val x: Float, val y: Float, val isObject: Boolean)

/**
 * Finds the object that was touched, and the same object in other frames. The model is EdgeTAM,
 * in the five parts of MediaPipe's object tracker; tool/smart_models tells how they work together.
 */
class ObjectFinder(folder: File) : AutoCloseable {
    private val gl = GlContext()
    private val small = SmallPicture(SIDE)
    private val encoder = GpuModel(File(folder, "encoder.tflite"))
    private val decoder = GpuModel(File(folder, "decoder.tflite"))
    private val memory = GpuModel(File(folder, "memory.tflite"))
    private val prompt = GpuModel(File(folder, "prompt.tflite"), onProcessor = true)

    /** What the encoder made of the picture at [seen]. */
    private var features = emptyList<FloatArray>()
    private var seen: Any? = null
    private var memories = FloatArray(MEMORIES * 64)
    private var remembered = FloatArray(MEMORIES)
    private val nothing: FloatArray

    init {
        val dense = floats(File(folder, "no_mask.bin"))
        decoder["dense_embeddings"] = FloatArray(32 * 32 * 256) { dense[it % 256] }
        decoder["vision_pos_enc"] = floats(File(folder, "positions.bin"))
        // Not used by the model, but it wants them.
        decoder["memory_position_encoding"] = FloatArray(MEMORIES * 64)
        nothing = prompted(emptyList())
    }

    private fun floats(file: File) = file.readBytes().let { bytes ->
        FloatArray(bytes.size / 4).also {
            ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN).asFloatBuffer().get(it)
        }
    }

    private fun prompted(touches: List<Touch>): FloatArray {
        prompt["points"] = FloatArray(16) { i ->
            touches.getOrNull(i / 2)?.let { (if (i % 2 == 0) it.x else it.y) * SIDE } ?: 0f
        }
        prompt["point_labels"] = FloatArray(8) { i ->
            touches.getOrNull(i)?.let { if (it.isObject) 1f else 0f } ?: -1f
        }
        return prompt.run("sparse_embeddings").single()
    }

    private fun look(picture: Picture, footage: Footage?) {
        val pixels = small.bytes(picture, footage)
        val image = FloatArray(SIDE * SIDE * 3)
        var at = 0
        for (i in pixels.indices) if (i and 3 != 3) image[at++] = (pixels[i].toInt() and 255).toFloat()
        encoder["image"] = image
        features = encoder.run("vision_features", "high_res_feats_0", "high_res_feats_1")
    }

    /** Scores of the object in the picture that was looked at last, and remembers how it looks. */
    private fun decide(sparse: FloatArray, isFirst: Boolean): FloatArray {
        val first = floatArrayOf(if (isFirst) 1f else 0f)
        decoder["vision_features"] = features[0]
        decoder["high_res_feats_0"] = features[1]
        decoder["high_res_feats_1"] = features[2]
        decoder["memory_features"] = memories
        decoder["memory_mask"] = remembered
        decoder["sparse_embeddings"] = sparse
        decoder["is_reference_frame"] = first
        val (scores, visible, token) =
            decoder.run("low_res_mask_logits", "object_score_logits", "sam_output_token", "iou_predictions")
        memory["vision_features"] = features[0]
        memory["mask_logits"] = scores
        memory["sam_output_token"] = token
        memory["object_score_logits"] = visible
        memory["is_reference_frame"] = first
        memory["current_memories"] = memories
        memory["current_memory_mask"] = remembered
        val (next, mask) = memory.run("updated_memories", "updated_memory_mask")
        memories = next
        remembered = mask
        // Behind something else, or out of the picture.
        if (visible[0] < 0) scores.fill(-16f)
        return scores
    }

    private fun begin(picture: Picture, footing: Footing, atUs: Long, touches: List<Touch>): FloatArray {
        require(touches.size in 1..8 && touches.any { it.isObject }) { "Touch the object first" }
        val now = Triple(footing.path, atUs, footing.footage)
        if (seen != now) {
            look(picture, footing.footage)
            seen = now
        }
        memories = FloatArray(MEMORIES * 64)
        remembered = FloatArray(MEMORIES)
        return decide(prompted(touches), isFirst = true)
    }

    private fun <T> open(footing: Footing, use: (Picture) -> T): T {
        val picture = footing.open()
        try {
            return use(picture)
        } finally {
            (picture as AutoCloseable).close()
        }
    }

    private fun packed(scores: FloatArray) = ByteArray(scores.size) { FoundMaps.packed(scores[it]) }

    /** What the touches select in one frame: how likely each of [MAP] by [MAP] places is part of it. */
    fun preview(footing: Footing, atUs: Long, touches: List<Touch>): ByteArray = open(footing) { picture ->
        (picture as? VideoReader)?.seekTo(atUs)
        val scores = begin(picture, footing, atUs, touches)
        ByteArray(scores.size) { (FoundMaps.likely(scores[it] * 8 + 128) * 255).toInt().toByte() }
    }

    /** Follows the object from the frame at [atUs] to both ends of the part. */
    fun follow(footing: Footing, atUs: Long, touches: List<Touch>, target: String, onProgress: (Float) -> Boolean) =
        open(footing) { picture ->
            val times = footing.times()
            val writer = FindingWriter(MAP)
            val start = times.indexOfLast { it <= atUs + 1_000 }.coerceAtLeast(0)
            var done = 0
            fun add(i: Int, scores: FloatArray) {
                writer.add(times[i], packed(scores))
                if (!onProgress(++done / times.size.toFloat())) throw CancellationException("Cancelled")
            }
            val video = picture as? VideoReader
            video?.seekTo(times[start])
            add(start, begin(picture, footing, times[start], touches))
            val learned = memories to remembered
            for (i in start + 1 until times.size) {
                video!!.seekTo(times[i])
                look(picture, footing.footage)
                add(i, decide(nothing, isFirst = false))
            }
            memories = learned.first
            remembered = learned.second
            for (i in start - 1 downTo 0) {
                video!!.seekTo(times[i], backwards = true)
                look(picture, footing.footage)
                add(i, decide(nothing, isFirst = false))
            }
            seen = null
            writer.save(target)
        }

    override fun close() {
        listOf(encoder, decoder, memory, prompt).forEach { it.close() }
        small.close()
        gl.close()
    }

    companion object {
        const val MAP = 128
        private const val SIDE = 512
        private const val MEMORIES = 1088
    }
}
