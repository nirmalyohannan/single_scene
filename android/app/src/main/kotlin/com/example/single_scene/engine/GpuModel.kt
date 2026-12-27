package com.example.single_scene.engine

import com.google.ai.edge.litert.Accelerator
import com.google.ai.edge.litert.CompiledModel
import com.google.ai.edge.litert.TensorBuffer
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.abs
import org.tensorflow.lite.Interpreter

/**
 * A model that runs on the graphics chip, whoever made it. There is no quiet way back to the
 * processor, which would take minutes instead of seconds.
 */
class GpuModel(file: File, onProcessor: Boolean = false) : AutoCloseable {
    private val model = CompiledModel.create(
        file.path,
        CompiledModel.Options(if (onProcessor) Accelerator.CPU else Accelerator.GPU).disableAutoFallbackToCpu().apply {
            // Preparing a model for the chip takes seconds. The next time it is there already.
            gpuOptions = CompiledModel.GpuOptions(
                serializationDir = File(file.parentFile, "prepared").apply { mkdirs() }.path,
                modelCacheKey = file.nameWithoutExtension,
                serializeProgramCache = true,
            )
        },
    )
    private val inputs = LinkedHashMap<String, TensorBuffer>()
    private val outputs = LinkedHashMap<String, TensorBuffer>()

    init {
        check(onProcessor || model.isNonCpuFullyAccelerated()) { "The graphics chip cannot run this model" }
    }

    /** For models with one input and one output, whatever they are called. */
    private val single = lazy { model.createInputBuffers() to model.createOutputBuffers() }

    fun run(input: FloatArray): FloatArray {
        val (ins, outs) = single.value
        ins[0].writeFloat(input)
        model.run(ins, outs)
        return outs[0].readFloat()
    }

    /** For models with several inputs or outputs, in the model's own order. */
    fun runAll(vararg input: FloatArray): List<FloatArray> {
        val (ins, outs) = single.value
        input.forEachIndexed { i, values -> ins[i].writeFloat(values) }
        model.run(ins, outs)
        return outs.map { it.readFloat() }
    }

    operator fun set(input: String, values: FloatArray) =
        inputs.getOrPut(input) { model.createInputBuffer(input) }.writeFloat(values)

    /** Runs with the inputs that were set, and returns the outputs in the order of [names], which must be all. */
    fun run(vararg names: String): List<FloatArray> {
        for (name in names) outputs.getOrPut(name) { model.createOutputBuffer(name) }
        model.run(inputs, outputs)
        return names.map { outputs.getValue(it).readFloat() }
    }

    override fun close() {
        (inputs.values + outputs.values).forEach { it.close() }
        if (single.isInitialized()) single.value.let { (a, b) -> (a + b).forEach { it.close() } }
        model.close()
    }

    companion object {
        /**
         * Whether this phone runs models quickly and correctly, tried with the small one that
         * finds people. [folder] keeps the answer, and remembers if trying ended the app.
         */
        fun isPossible(folder: File, version: String): Boolean {
            val note = File(folder, "gpu_models")
            val known = if (note.exists()) note.readText() else ""
            if (known.startsWith("$version ")) return known.endsWith(" yes")
            note.writeText("$version trying")
            val works = runCatching { works(folder) }.getOrDefault(false)
            note.writeText("$version ${if (works) "yes" else "no"}")
            return works
        }

        private fun works(folder: File): Boolean {
            val bytes = GpuModel::class.java.getResourceAsStream("/person.tflite")!!.use { it.readBytes() }
            val size = PersonMask.SIZE
            val input = FloatArray(size * size * 3) { ((it / 3 % size) / size.toFloat() + it % 3 * 0.2f) % 1f }
            val expected = ByteBuffer.allocateDirect(size * size * 4).order(ByteOrder.nativeOrder())
            Interpreter(ByteBuffer.allocateDirect(bytes.size).order(ByteOrder.nativeOrder()).put(bytes).apply { rewind() })
                .use { model ->
                    val given = ByteBuffer.allocateDirect(input.size * 4).order(ByteOrder.nativeOrder())
                    given.asFloatBuffer().put(input)
                    model.run(given, expected)
                }
            val place = File(folder, "gpu_trial").apply { mkdirs() }
            val file = File(place, "model.tflite")
            try {
                file.writeBytes(bytes)
                GpuModel(file).use { model ->
                    model.run(input)
                    val start = System.nanoTime()
                    val got = model.run(input)
                    val took = (System.nanoTime() - start) / 1_000_000
                    expected.rewind()
                    val right = expected.asFloatBuffer()
                    val off = got.indices.sumOf { abs(got[it] - right[it]).toDouble() } / got.size
                    return off < 0.03 && took < SLOWEST_MS
                }
            } finally {
                place.deleteRecursively()
            }
        }

        /** Flagship chips need about 5 ms. With more than this, following an object takes minutes. */
        private const val SLOWEST_MS = 40
    }
}
