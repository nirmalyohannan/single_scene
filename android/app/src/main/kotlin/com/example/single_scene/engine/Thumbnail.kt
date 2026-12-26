package com.example.single_scene.engine

import android.graphics.Bitmap
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import java.io.ByteArrayOutputStream
import kotlin.math.abs

/**
 * A small JPEG of the video around a moment. A key frame within [reachUs] is
 * good enough and quick. Videos from the internet can have many seconds between
 * them, which would show another shot, so there the exact frame is decoded.
 */
fun thumbnailOf(path: String, timeUs: Long, height: Int, reachUs: Long = 500_000): ByteArray? =
    MediaMetadataRetriever().use { retriever ->
        retriever.setDataSource(path)
        val option = if (hasKeyFrame(path, timeUs, reachUs)) {
            MediaMetadataRetriever.OPTION_CLOSEST_SYNC
        } else {
            MediaMetadataRetriever.OPTION_CLOSEST
        }
        val frame = retriever.getScaledFrameAtTime(timeUs, option, height * 2, height) ?: return null
        ByteArrayOutputStream().use {
            frame.compress(Bitmap.CompressFormat.JPEG, 80, it)
            it.toByteArray()
        }
    }

private fun hasKeyFrame(path: String, timeUs: Long, reachUs: Long): Boolean {
    val extractor = MediaExtractor()
    try {
        extractor.setDataSource(path)
        val track = (0 until extractor.trackCount).firstOrNull {
            extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("video/") == true
        } ?: return true
        extractor.selectTrack(track)
        extractor.seekTo(timeUs, MediaExtractor.SEEK_TO_CLOSEST_SYNC)
        return extractor.sampleTime.let { it < 0 || abs(it - timeUs) <= reachUs }
    } finally {
        extractor.release()
    }
}
