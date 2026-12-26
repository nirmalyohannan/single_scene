package com.example.single_scene.engine

import java.nio.ByteBuffer

/**
 * Some decoders turn HDR video into normal colours when an app wants to draw
 * it, and nothing switches that off. They leave it alone if the video itself
 * does not say that it is HDR. This changes what they are told, not the file.
 */
object HdrLabel {
    /** Primaries BT.2020, a kind of HDR, and the matrix BT.2020, as in an HEVC header. */
    private val labels = setOf(0x091209, 0x091009)
    private const val PLAIN = 0x090109
    private const val HEADER = 33

    /**
     * Hides the label in the headers near the start of [data]. Returns whether
     * there was one. The numbers can start at any bit.
     */
    fun hide(data: ByteBuffer, from: Int = 0, until: Int = data.limit()): Boolean {
        var found = false
        var at = from
        while (at + 4 < until) {
            val starts = data[at].toInt() == 0 && data[at + 1].toInt() == 0 && data[at + 2].toInt() == 1
            if (starts && (data[at + 3].toInt() shr 1 and 0x3F) == HEADER) {
                found = hideIn(data, at + 5, until) || found
            }
            at++
        }
        return found
    }

    private fun hideIn(data: ByteBuffer, from: Int, until: Int): Boolean {
        fun bit(i: Int) = data[i shr 3].toInt() shr (7 - (i and 7)) and 1
        var seen = 0
        for (i in from * 8 until until * 8) {
            // The next header or picture begins.
            if (i and 7 == 0 && i / 8 + 2 < until && data[i / 8].toInt() == 0 &&
                data[i / 8 + 1].toInt() == 0 && data[i / 8 + 2].toInt() == 1
            ) return false
            seen = (seen shl 1 or bit(i)) and 0xFFFFFF
            if (i - from * 8 < 23 || seen !in labels) continue
            for (k in 0 until 24) {
                val place = i - 23 + k
                val mask = 1 shl (7 - (place and 7))
                val old = data[place shr 3].toInt()
                val on = PLAIN shr (23 - k) and 1 == 1
                data.put(place shr 3, (if (on) old or mask else old and mask.inv()).toByte())
            }
            return true
        }
        return false
    }
}
