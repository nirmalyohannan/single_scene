package com.example.single_scene.engine

/** Colour changes of a clip, as numbers for the shader. See gradeOf in media_engine.dart. */
class Grade(
    /** Factor for the light of each colour: exposure and white balance. */
    val light: FloatArray = floatArrayOf(1f, 1f, 1f),
    val brightness: Float = 0f,
    val contrast: Float = 0f,
    val highlights: Float = 0f,
    val shadows: Float = 0f,
    val whites: Float = 0f,
    val blacks: Float = 0f,
    val saturation: Float = 0f,
    val vibrance: Float = 0f,
    val fade: Float = 0f,
    val sharpen: Float = 0f,
    val denoise: Float = 0f,
    val vignette: Float = 0f,
    val lift: FloatArray = floatArrayOf(0f, 0f, 0f),
    val gamma: FloatArray = floatArrayOf(1f, 1f, 1f),
    val gain: FloatArray = floatArrayOf(1f, 1f, 1f),
    val offset: FloatArray = floatArrayOf(0f, 0f, 0f),
    /** Hue, saturation and luminance for each of 8 hue bands, or null. */
    val hsl: FloatArray? = null,
    /** Red, green and blue for each of 256 input levels, or null. */
    val curves: FloatArray? = null,
    /** A .cube file, or null. */
    val lutPath: String? = null,
    val lutStrength: Float = 1f,
    /** Before all other changes instead of after them. */
    val lutFirst: Boolean = false,
    val strength: Float = 1f,
    /** Hue and its width in degrees, softness, least saturation, least and most light, inverted. */
    val range: FloatArray? = null,
    /** Turns what the range leaves out grey, to see it while choosing. */
    val showRange: Boolean = false,
) {
    companion object {
        fun from(map: Map<*, *>?): Grade? {
            if (map == null) return null
            fun one(key: String) = (map[key] as Number).toFloat()
            fun many(key: String) = (map[key] as List<*>?)?.let { list ->
                FloatArray(list.size) { (list[it] as Number).toFloat() }
            }
            return Grade(
                light = many("light")!!,
                brightness = one("brightness"),
                contrast = one("contrast"),
                highlights = one("highlights"),
                shadows = one("shadows"),
                whites = one("whites"),
                blacks = one("blacks"),
                saturation = one("saturation"),
                vibrance = one("vibrance"),
                fade = one("fade"),
                sharpen = one("sharpen"),
                denoise = one("denoise"),
                vignette = one("vignette"),
                lift = many("lift")!!,
                gamma = many("gamma")!!,
                gain = many("gain")!!,
                offset = many("offset")!!,
                hsl = many("hsl"),
                curves = many("curves"),
                lutPath = map["lutPath"] as String?,
                lutStrength = (map["lutStrength"] as Number?)?.toFloat() ?: 1f,
                lutFirst = map["lutFirst"] as Boolean? ?: false,
                strength = one("strength"),
                range = many("range"),
                showRange = map["showRange"] as Boolean? ?: false,
            )
        }
    }
}
