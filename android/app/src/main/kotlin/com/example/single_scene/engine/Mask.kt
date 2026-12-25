package com.example.single_scene.engine

import kotlin.math.max
import kotlin.math.min

/** The kind of a clip's mask: "line", "band", "circle" or "rectangle". */
data class MaskShape(val name: String, val inverted: Boolean = false) {
    companion object {
        fun from(list: List<*>?) = list?.let { MaskShape(it[0] as String, it[1] as Boolean) }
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
