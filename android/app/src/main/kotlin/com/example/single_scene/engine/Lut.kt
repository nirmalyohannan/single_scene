package com.example.single_scene.engine

import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer

/** A colour table from a .cube file. */
class Lut(
    /** Entries along each side of a cube, or in the one row of a 1D table. */
    val size: Int,
    val isCube: Boolean,
    val low: FloatArray,
    val high: FloatArray,
    /** Red, green and blue of each entry, with red changing fastest. */
    val values: FloatBuffer,
) {
    companion object {
        /** Throws [IllegalArgumentException] with a message for the user. */
        fun read(path: String): Lut = File(path).bufferedReader().use { parse(it.lineSequence()) }

        fun parse(lines: Sequence<String>): Lut {
            var size = 0
            var isCube = false
            val low = floatArrayOf(0f, 0f, 0f)
            val high = floatArrayOf(1f, 1f, 1f)
            var values: FloatBuffer? = null
            var wanted = 0

            fun setSize(value: String, cube: Boolean) {
                require(size == 0) { "Files with both a 1D and a 3D table are not supported" }
                size = value.toIntOrNull() ?: 0
                isCube = cube
                require(size in 2..if (cube) 129 else 4096) { "The table size $value is not supported" }
                wanted = if (cube) size * size * size else size
                values = ByteBuffer.allocateDirect(wanted * 12).order(ByteOrder.nativeOrder()).asFloatBuffer()
            }

            for ((number, raw) in lines.withIndex()) {
                val line = raw.substringBefore('#').trim().removePrefix("\uFEFF")
                if (line.isEmpty()) continue
                val words = line.split(Regex("\\s+"))
                fun numbers(from: Int) = FloatArray(3) { i ->
                    words.getOrNull(from + i)?.toFloatOrNull()?.takeIf { it.isFinite() }
                        ?: throw IllegalArgumentException("Line ${number + 1} is not valid")
                }
                when (words[0].uppercase()) {
                    "TITLE" -> {}
                    "LUT_3D_SIZE" -> setSize(words.getOrElse(1) { "" }, cube = true)
                    "LUT_1D_SIZE" -> setSize(words.getOrElse(1) { "" }, cube = false)
                    "DOMAIN_MIN" -> numbers(1).copyInto(low)
                    "DOMAIN_MAX" -> numbers(1).copyInto(high)
                    "LUT_3D_INPUT_RANGE", "LUT_1D_INPUT_RANGE" -> {
                        low.fill(words.getOrNull(1)?.toFloatOrNull() ?: 0f)
                        high.fill(words.getOrNull(2)?.toFloatOrNull() ?: 1f)
                    }
                    else -> {
                        val target = requireNotNull(values) { "This is not a .cube file" }
                        val entry = numbers(0)
                        require(target.hasRemaining()) { "The table has too many entries" }
                        target.put(entry)
                    }
                }
            }
            val target = requireNotNull(values) { "This is not a .cube file" }
            require(!target.hasRemaining()) {
                "The table is cut short: ${target.position() / 3} of $wanted entries"
            }
            require((0..2).all { high[it] > low[it] }) { "The input range is not valid" }
            target.flip()
            return Lut(size, isCube, low, high, target)
        }
    }
}
