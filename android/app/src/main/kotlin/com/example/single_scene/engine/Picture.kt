package com.example.single_scene.engine

/** A picture the compositor can draw: Y, U and V textures and how to read them. */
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

    /** True if the texture already holds RGB with premultiplied alpha. */
    val isRgb: Boolean

    /** Width divided by height, once upright. */
    val aspect: Float
        get() {
            val w = codedWidth * crop[2]
            val h = codedHeight * crop[3]
            return if (rotation % 180 == 0) w / h else h / w
        }
}
