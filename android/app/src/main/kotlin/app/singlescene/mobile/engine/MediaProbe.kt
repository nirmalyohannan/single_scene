package app.singlescene.mobile.engine

import android.graphics.BitmapFactory
import android.media.ExifInterface
import android.media.MediaExtractor
import android.media.MediaFormat

/** Facts about a media file, with the size as it is seen after rotation. */
data class MediaFacts(
    val kind: String,
    val durationUs: Long,
    val width: Int,
    val height: Int,
    val hasAudio: Boolean,
    val isHdr: Boolean = false,
) {
    fun toMap() = mapOf(
        "kind" to kind,
        "durationUs" to durationUs,
        "width" to width,
        "height" to height,
        "hasAudio" to hasAudio,
        "isHdr" to isHdr,
    )
}

/** Returns null if the file is not usable media. */
fun probeMedia(path: String): MediaFacts? = probeImage(path) ?: probeTracks(path)

private fun probeImage(path: String): MediaFacts? {
    val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeFile(path, options)
    if (options.outWidth <= 0 || options.outHeight <= 0) return null
    val sideways = imageRotation(path) % 180 != 0
    return MediaFacts(
        kind = "image",
        durationUs = 0,
        width = if (sideways) options.outHeight else options.outWidth,
        height = if (sideways) options.outWidth else options.outHeight,
        hasAudio = false,
    )
}

/** Formats and rates of a file, for people to read. Unknown ones are null. */
fun fileFacts(path: String): Map<String, Any?> {
    val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeFile(path, options)
    options.outMimeType?.let { return mapOf("picture" to it.substringAfter('/').uppercase()) }
    val extractor = MediaExtractor()
    try {
        extractor.setDataSource(path)
        val formats = (0 until extractor.trackCount).map(extractor::getTrackFormat)
        val video = formats.firstOrNull { it.mime.startsWith("video/") }
        val audio = formats.firstOrNull { it.mime.startsWith("audio/") }
        fun MediaFormat.number(key: String) = if (containsKey(key)) getNumber(key) else null
        return mapOf(
            "picture" to video?.mime?.let(::formatName),
            "sound" to audio?.mime?.let(::formatName),
            "framesPerSecond" to video?.number(MediaFormat.KEY_FRAME_RATE)?.toDouble(),
            "sampleRate" to audio?.number(MediaFormat.KEY_SAMPLE_RATE)?.toInt(),
            "channels" to audio?.number(MediaFormat.KEY_CHANNEL_COUNT)?.toInt(),
        )
    } catch (_: java.io.IOException) {
        return emptyMap()
    } finally {
        extractor.release()
    }
}

private fun formatName(mime: String) = when (mime) {
    MediaFormat.MIMETYPE_VIDEO_AVC -> "H.264"
    MediaFormat.MIMETYPE_VIDEO_HEVC -> "HEVC"
    MediaFormat.MIMETYPE_VIDEO_DOLBY_VISION -> "Dolby Vision"
    MediaFormat.MIMETYPE_VIDEO_AV1 -> "AV1"
    MediaFormat.MIMETYPE_VIDEO_VP9 -> "VP9"
    MediaFormat.MIMETYPE_AUDIO_AAC -> "AAC"
    MediaFormat.MIMETYPE_AUDIO_MPEG -> "MP3"
    MediaFormat.MIMETYPE_AUDIO_RAW -> "PCM"
    else -> mime.substringAfter('/').uppercase()
}

internal fun imageRotation(path: String): Int =
    when (
        runCatching {
            ExifInterface(path).getAttributeInt(ExifInterface.TAG_ORIENTATION, 0)
        }.getOrDefault(0)
    ) {
        ExifInterface.ORIENTATION_ROTATE_90 -> 90
        ExifInterface.ORIENTATION_ROTATE_180 -> 180
        ExifInterface.ORIENTATION_ROTATE_270 -> 270
        else -> 0
    }

private fun probeTracks(path: String): MediaFacts? {
    val extractor = MediaExtractor()
    try {
        extractor.setDataSource(path)
        val formats = (0 until extractor.trackCount).map(extractor::getTrackFormat)
        val video = formats.firstOrNull { it.mime.startsWith("video/") }
        val audio = formats.firstOrNull { it.mime.startsWith("audio/") }
        val main = video ?: audio ?: return null
        val sideways = video != null && video.getInteger(MediaFormat.KEY_ROTATION, 0) % 180 != 0
        val width = video?.getInteger(MediaFormat.KEY_WIDTH) ?: 0
        val height = video?.getInteger(MediaFormat.KEY_HEIGHT) ?: 0
        return MediaFacts(
            kind = if (video != null) "video" else "audio",
            durationUs = main.getLong(MediaFormat.KEY_DURATION, 0),
            width = if (sideways) height else width,
            height = if (sideways) width else height,
            hasAudio = audio != null,
            isHdr = video?.getInteger(MediaFormat.KEY_COLOR_TRANSFER, 0) in
                setOf(MediaFormat.COLOR_TRANSFER_HLG, MediaFormat.COLOR_TRANSFER_ST2084),
        )
    } catch (_: java.io.IOException) {
        return null
    } finally {
        extractor.release()
    }
}

internal val MediaFormat.mime: String get() = getString(MediaFormat.KEY_MIME)!!
