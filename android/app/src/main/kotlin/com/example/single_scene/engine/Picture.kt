package com.example.single_scene.engine

/** How a picture is stored in its textures. */
enum class Storage {
    /** Y, U and V each in a texture. */
    PLANES,

    /** RGB with premultiplied alpha in one texture. */
    RGB,

    /** Y, U and V in the red, green and blue of one texture. */
    PACKED,
}

/** A picture the compositor can draw: its textures and how to read them. */
interface Picture {
    val textures: IntArray
    val yuvToRgb: FloatArray
    val yuvOffset: FloatArray

    /** Visible part: left, top, width, height, from 0 to 1. */
    val crop: FloatArray
    val codedWidth: Int
    val codedHeight: Int

    /** Clockwise turn needed to show the picture upright. */
    val rotation: Int

    val storage: Storage

    /** The value of a plane is its red times the first plus its green times the second. */
    val plane: FloatArray get() = ONE_BYTE

    /** What its colours mean, unless the clip says otherwise. */
    val footage: Footage get() = Footage.SDR

    /** Width divided by height, once upright. */
    val aspect: Float
        get() {
            val w = codedWidth * crop[2]
            val h = codedHeight * crop[3]
            return if (rotation % 180 == 0) w / h else h / w
        }

    companion object {
        val ONE_BYTE = floatArrayOf(1f, 0f)

        /** Ten bits at the top of two bytes, low byte first. */
        val TEN_BITS = floatArrayOf(255f / (64 * 1023), 256 * 255f / (64 * 1023))
    }
}
