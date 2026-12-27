package com.example.single_scene.engine

import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

/** The kind of a mask: "line", "band", "circle", "rectangle", "free", or for areas also "people". */
data class MaskShape(
    val name: String,
    val inverted: Boolean = false,
    /** The corners of a free one: x, y, x, y… in parts of the picture's shorter side, from its own middle. */
    val points: List<Float> = emptyList(),
    /** The file that tells where an object is, and what to add to a time of the video to find it there. */
    val followed: FoundFile? = null,
) {
    /** Whether it is where something is in the picture, instead of having a place of its own. */
    val isFound get() = name == PEOPLE || followed != null

    companion object {
        const val PEOPLE = "people"

        fun from(list: List<*>?) = list?.let {
            MaskShape(
                it[0] as String, it[1] as Boolean,
                (it.getOrNull(2) as? List<*>)?.map { v -> (v as Number).toFloat() } ?: emptyList(),
                FoundFile.from(it.getOrNull(2) as? Map<*, *>),
            )
        }
    }
}

data class FoundFile(val path: String, val offsetUs: Long = 0) {
    companion object {
        fun from(map: Map<*, *>?) = map?.let { FoundFile(it["path"] as String, it.long("offsetUs")) }
    }
}

/**
 * How far each place is from the edge of a free mask, below 0 inside. With it, a drawn shape
 * can be soft, large or turned like the others.
 */
class MaskField(points: List<Float>) {
    /** Half the size of the shape. */
    val halfWidth = points.filterIndexed { i, _ -> i % 2 == 0 }.maxOf { abs(it) }
    val halfHeight = points.filterIndexed { i, _ -> i % 2 == 1 }.maxOf { abs(it) }

    /** Rows from the top. They cover the shape and [MARGIN] around it. */
    val distances = FloatArray(SIZE * SIZE)

    init {
        val n = points.size / 2
        val x = FloatArray(n) { points[it * 2] }
        val y = FloatArray(n) { points[it * 2 + 1] }
        val reachX = halfWidth * (1 + MARGIN)
        val reachY = halfHeight * (1 + MARGIN)
        for (row in 0 until SIZE) {
            val py = ((row + 0.5f) / SIZE * 2 - 1) * reachY
            for (column in 0 until SIZE) {
                val px = ((column + 0.5f) / SIZE * 2 - 1) * reachX
                var nearest = Float.MAX_VALUE
                var inside = false
                var j = n - 1
                for (i in 0 until n) {
                    val ex = x[j] - x[i]
                    val ey = y[j] - y[i]
                    val wx = px - x[i]
                    val wy = py - y[i]
                    val length = ex * ex + ey * ey
                    val t = if (length > 0) ((wx * ex + wy * ey) / length).coerceIn(0f, 1f) else 0f
                    val dx = wx - ex * t
                    val dy = wy - ey * t
                    nearest = min(nearest, dx * dx + dy * dy)
                    if ((y[i] > py) != (y[j] > py) && wx < ex * wy / ey) inside = !inside
                    j = i
                }
                val d = sqrt(nearest)
                distances[row * SIZE + column] = if (inside) -d else d
            }
        }
    }

    companion object {
        const val SIZE = 192
        const val MARGIN = 0.25f
    }
}

/** A mask at one moment, placed on the drawn picture. See ClipProp in animation.dart. */
data class Mask(
    val shape: MaskShape,
    /** From the picture's middle, in parts of its width and height. */
    val x: Float = 0f,
    val y: Float = 0f,
    /** Sizes are parts of the picture's shorter side. */
    val width: Float = 0.6f,
    val height: Float = 0.6f,
    val rotation: Float = 0f,
    val round: Float = 0f,
    val feather: Float = 0f,
)

/** A colour that becomes see-through. Colours are 0 to 1, as recorded. */
class ChromaKey(
    val red: Float,
    val green: Float,
    val blue: Float,
    val strength: Float = 0.5f,
    val edge: Float = 0.3f,
    val spill: Float = 0.5f,
) {
    init {
        require(max(red, max(green, blue)) > min(red, min(green, blue))) { "A grey cannot be keyed" }
    }

    companion object {
        fun from(list: List<*>?): ChromaKey? {
            val v = (list ?: return null).map { (it as Number).toFloat() }
            return ChromaKey(v[0], v[1], v[2], v[3], v[4], v[5])
        }
    }
}
