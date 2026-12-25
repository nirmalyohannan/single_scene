package com.example.single_scene.engine

import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.media.MediaFormat

/** An encoder on this device that can handle a given export. */
data class EncoderChoice(val name: String, val mime: String, val bitRate: Int) {
    companion object {
        /** Prefers HEVC, which keeps more detail, then H.264. Null if neither fits. */
        fun find(width: Int, height: Int, framesPerSecond: Float): EncoderChoice? {
            val wanted = Exporter.videoBitRate(width, height, framesPerSecond)
            val encoders = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos
                .filter { it.isEncoder }
                .sortedByDescending { it.isHardwareAccelerated }
            for (mime in listOf(
                MediaFormat.MIMETYPE_VIDEO_HEVC, MediaFormat.MIMETYPE_VIDEO_AVC,
            )) {
                for (encoder in encoders) {
                    if (mime !in encoder.supportedTypes) continue
                    val abilities = encoder.getCapabilitiesForType(mime)
                    val video = abilities.videoCapabilities
                    val surface = MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface
                    // Speed is not checked: a slow export is still a good export.
                    if (surface in abilities.colorFormats && video.isSizeSupported(width, height)) {
                        return EncoderChoice(encoder.name, mime, video.bitrateRange.clamp(wanted))
                    }
                }
            }
            return null
        }
    }
}
