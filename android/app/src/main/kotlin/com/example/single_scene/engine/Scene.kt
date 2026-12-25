package com.example.single_scene.engine

/** A timeline ready to render. Times are in microseconds. */
data class Scene(
    val width: Int,
    val height: Int,
    val frameRateNum: Int,
    val frameRateDen: Int,
    /** Bottom to top. Clips in a track are in order and do not overlap. */
    val videoTracks: List<List<SceneClip>>,
    val audioClips: List<SceneClip>,
) {
    val durationUs: Long =
        (videoTracks.flatten() + audioClips).maxOfOrNull { it.startUs + it.durationUs } ?: 0

    val frameCount: Int = ((durationUs * frameRateNum + US * frameRateDen - 1) / (US * frameRateDen)).toInt()

    fun frameTimeUs(frame: Int): Long = frame * US * frameRateDen / frameRateNum

    fun frameTimeNs(frame: Int): Long = frame * 1000L * US * frameRateDen / frameRateNum

    companion object {
        const val US = 1_000_000L

        /** Reads the map sent by the Dart side. */
        fun fromMap(map: Map<*, *>): Scene {
            fun clips(value: Any?) = (value as List<*>).map { SceneClip.fromMap(it as Map<*, *>) }
            return Scene(
                width = map.int("width"),
                height = map.int("height"),
                frameRateNum = map.int("frameRateNum"),
                frameRateDen = map.int("frameRateDen"),
                videoTracks = (map["videoTracks"] as List<*>).map(::clips),
                audioClips = clips(map["audioClips"]),
            )
        }
    }
}

data class SceneClip(
    val path: String,
    val startUs: Long,
    val durationUs: Long,
    val sourceInUs: Long = 0,
    val speed: Double = 1.0,
    val volume: Float = 1f,
    val isImage: Boolean = false,
) {
    fun contains(timeUs: Long) = timeUs >= startUs && timeUs < startUs + durationUs

    fun sourceTimeUs(timeUs: Long) = sourceInUs + ((timeUs - startUs) * speed).toLong()

    companion object {
        fun fromMap(map: Map<*, *>) = SceneClip(
            path = map["path"] as String,
            startUs = map.long("startUs"),
            durationUs = map.long("durationUs"),
            sourceInUs = map.long("sourceInUs"),
            speed = (map["speed"] as Number).toDouble(),
            volume = (map["volume"] as Number).toFloat(),
            isImage = map["isImage"] as Boolean,
        )
    }
}

internal fun Map<*, *>.int(key: String) = (this[key] as Number).toInt()

internal fun Map<*, *>.long(key: String) = (this[key] as Number).toLong()
