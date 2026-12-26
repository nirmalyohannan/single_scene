package com.example.single_scene.engine

import android.media.MediaCodecInfo
import android.media.MediaCodecInfo.CodecProfileLevel
import android.media.MediaCodecList
import android.media.MediaFormat

enum class Quality(val bitsPerPixel: Double) {
    /** For sending. Fine moving detail can suffer. */
    SMALL(0.1),

    /** Generous on purpose: this must not be where quality is lost. */
    HIGH(0.4),

    /** For editing the result again. */
    BEST(0.8);

    fun bitRate(width: Int, height: Int, framesPerSecond: Float): Int =
        (width.toDouble() * height * framesPerSecond * bitsPerPixel)
            .coerceIn(20_000_000 * bitsPerPixel, 240_000_000.0).toInt()
}

/** What the user chose for an export. Without [mime], the best format is taken. */
data class ExportSettings(val mime: String? = null, val quality: Quality = Quality.HIGH) {
    companion object {
        fun from(map: Map<*, *>) = ExportSettings(
            map["mime"] as String?, Quality.valueOf((map["quality"] as String).uppercase()),
        )
    }
}

/** An encoder on this device that can handle a given export. */
data class EncoderChoice(val name: String, val mime: String, val bitRate: Int, val hdr: Boolean = false) {
    companion object {
        /** Prefers HEVC, which keeps more detail, then H.264. Null if neither fits. */
        fun find(
            width: Int,
            height: Int,
            framesPerSecond: Float,
            hdr: Boolean = false,
            settings: ExportSettings = ExportSettings(),
        ): EncoderChoice? {
            val wanted = settings.quality.bitRate(width, height, framesPerSecond)
            val encoders = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos
                .filter { it.isEncoder }
                .sortedByDescending { it.isHardwareAccelerated }
            val formats = settings.mime?.let(::listOf)
                ?: listOf(MediaFormat.MIMETYPE_VIDEO_HEVC, MediaFormat.MIMETYPE_VIDEO_AVC)
            for (mime in formats) {
                // H.264 has 10 bits only on paper: phones do not play it.
                if (hdr && mime != MediaFormat.MIMETYPE_VIDEO_HEVC) continue
                for (encoder in encoders) {
                    if (mime !in encoder.supportedTypes) continue
                    val abilities = encoder.getCapabilitiesForType(mime)
                    val video = abilities.videoCapabilities
                    val surface = MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface
                    if (hdr && abilities.profileLevels.none { it.profile == CodecProfileLevel.HEVCProfileMain10 }) {
                        continue
                    }
                    // Speed is not checked: a slow export is still a good export.
                    if (surface in abilities.colorFormats && video.isSizeSupported(width, height)) {
                        return EncoderChoice(encoder.name, mime, video.bitrateRange.clamp(wanted), hdr)
                    }
                }
            }
            return null
        }
    }
}
