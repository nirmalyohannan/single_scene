package com.example.single_scene.engine

/** A fixed value, or one that follows keyframes placed in the media's own time. */
class Animated private constructor(
    private val fixed: Double,
    private val times: LongArray,
    private val values: DoubleArray,
    private val easings: List<String>,
) {
    constructor(fixed: Double) : this(fixed, LongArray(0), DoubleArray(0), emptyList())

    /** Each key is a time in microseconds, a value and an easing name. */
    constructor(vararg keys: Triple<Long, Double, String>) : this(
        0.0,
        LongArray(keys.size) { keys[it].first },
        DoubleArray(keys.size) { keys[it].second },
        keys.map { it.third },
    )

    val moves get() = times.isNotEmpty()

    fun at(sourceUs: Long): Double {
        if (times.isEmpty()) return fixed
        if (sourceUs <= times[0]) return values[0]
        for (i in 1 until times.size) {
            if (sourceUs >= times[i]) continue
            val t = (sourceUs - times[i - 1]).toDouble() / (times[i] - times[i - 1])
            return values[i - 1] + (values[i] - values[i - 1]) * ease(easings[i - 1], t)
        }
        return values.last()
    }

    companion object {
        /** The same formulas as Easing in animation.dart. */
        private fun ease(name: String, t: Double) = when (name) {
            "linear" -> t
            "hold" -> 0.0
            "easeInOut" -> t * t * (3 - 2 * t)
            "easeIn" -> t * t
            "easeOut" -> t * (2 - t)
            else -> error("Unknown easing $name")
        }

        /** Reads a number or a list of [time, value, easing]. */
        fun from(value: Any?, initial: Double): Animated = when (value) {
            null -> Animated(initial)
            is Number -> Animated(value.toDouble())
            else -> Animated(
                *(value as List<*>).map {
                    val key = it as List<*>
                    Triple((key[0] as Number).toLong(), (key[1] as Number).toDouble(), key[2] as String)
                }.toTypedArray(),
            )
        }
    }
}
