package app.singlescene.mobile.engine

/** A timeline ready to render. Times are in microseconds. */
data class Scene(
    val width: Int,
    val height: Int,
    val frameRateNum: Int,
    val frameRateDen: Int,
    /** Bottom to top. Clips in a track are in order and do not overlap. */
    val videoTracks: List<List<SceneClip>>,
    val audioClips: List<SceneClip>,
    val hdr: Boolean = false,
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
                hdr = map["hdr"] as Boolean? ?: false,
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
    val isImage: Boolean = false,
    /** Stays the same while a clip is edited, so its decoder can be kept. */
    val id: String = "$path@$startUs",
    val x: Animated = Animated(0.0),
    val y: Animated = Animated(0.0),
    val scale: Animated = Animated(1.0),
    val rotation: Animated = Animated(0.0),
    /** Leaning in space and slanting, in degrees. */
    val tiltX: Animated = Animated(0.0),
    val tiltY: Animated = Animated(0.0),
    val skewX: Animated = Animated(0.0),
    val skewY: Animated = Animated(0.0),
    val perspective: Animated = Animated(0.5),
    /** How round its corners are, from 0 to 1. */
    val corners: Animated = Animated(0.0),
    val opacity: Animated = Animated(1.0),
    val volume: Animated = Animated(1.0),
    val crop: Crop = Crop(),
    val flipX: Boolean = false,
    val flipY: Boolean = false,
    val blend: String = "normal",
    val fadeInUs: Long = 0,
    val fadeOutUs: Long = 0,
    /** How this clip takes over from the one before it, or null for a cut. */
    val transition: String? = null,
    /** The transition lasts this long on each side of the cut. */
    val transitionHalfUs: Long = 0,
    /** How it appears and leaves, within its own time, or null. See [Transitions.edge]. */
    val intro: String? = null,
    val introUs: Long = 0,
    val outro: String? = null,
    val outroUs: Long = 0,
    /** Replaces [speed] if set. */
    val retime: Retime? = null,
    /** The footage clock then counts from the end of the media. */
    val reversed: Boolean = false,
    val mediaDurationUs: Long = 0,
    /** Shows only this moment of the media. */
    val freezeUs: Long? = null,
    val grade: Grade? = null,
    /** Set for camera log, which files do not state. */
    val footage: Footage? = null,
    /** Has no picture: its grade changes what is below it. */
    val isAdjustment: Boolean = false,
    val text: TextStyle? = null,
    val drawing: DrawingShape? = null,
    /** How much of the drawing is there, from 0 to 1. */
    val drawn: Animated = Animated(1.0),
    val mask: MaskShape? = null,
    val maskX: Animated = Animated(0.0),
    val maskY: Animated = Animated(0.0),
    val maskWidth: Animated = Animated(0.6),
    val maskHeight: Animated = Animated(0.6),
    val maskRotation: Animated = Animated(0.0),
    val maskRound: Animated = Animated(0.0),
    val maskFeather: Animated = Animated(0.0),
    val key: ChromaKey? = null,
    /** Amounts from 0 to 1 by name, as in ClipProp in animation.dart. */
    val effects: Map<String, Animated> = emptyMap(),
    /** The same for sound, except sndPitch, which is in semitones. */
    val sounds: Map<String, Animated> = emptyMap(),
    /** Whether a change of speed leaves the notes as they are. */
    val keepPitch: Boolean = false,
    /** Another timeline that is shown or heard instead of a file. */
    val nested: Scene? = null,
    /** Everything but people is see-through. */
    val onlyPeople: Boolean = false,
    /** Tells where the people are more exactly than the usual model, which is used where this knows nothing. */
    val people: FoundFile? = null,
    /** Whether pictures are made between the frames of a slow video. */
    val smooth: Boolean = false,
    /** Parts with colours and effects of their own, the lowest first. */
    val areas: List<SceneArea> = emptyList(),
    /** Tells how near everything is. */
    val depth: FoundFile? = null,
    /** How much of what is not at [focusAt] is blurred. There 1 is the nearest thing and 0 the furthest. */
    val focusBlur: Animated = Animated(0.0),
    val focusAt: Animated = Animated(1.0),
    /** Holds the picture still although the camera moved. */
    val steady: Hold? = null,
) {
    /** Changes when its open picture can no longer be used. */
    val pictureKey: Any get() = text ?: drawing ?: nested?.let { "$path ${it.width} ${it.height}" } ?: path

    /** Whether the people in its picture have to be found. */
    val needsPeople get() = onlyPeople || areas.any { it.shape.name == MaskShape.PEOPLE }

    /** The files of the objects in its picture that have to be known. */
    val objects get() = (areas.map { it.shape } + listOfNotNull(mask)).mapNotNull { it.followed }.distinct()

    val isVideo get() = !isImage && !isAdjustment && text == null && drawing == null && nested == null

    /** Whether [next] shows the footage that follows this clip, as after a split. */
    fun continuesIn(next: SceneClip) = next.pictureKey == pictureKey && !reversed && !next.reversed &&
        freezeUs == null && next.freezeUs == null && next.transitionHalfUs == 0L &&
        kotlin.math.abs(next.sourceInUs - sourceTimeUs(startUs + durationUs)) < 100_000

    fun contains(timeUs: Long) = timeUs >= startUs && timeUs < startUs + durationUs

    /** The footage clock [offsetUs] after the clip's start. Keyframes use it. */
    fun clockUs(offsetUs: Double): Double =
        retime?.advance(sourceInUs.toDouble(), offsetUs) ?: (sourceInUs + offsetUs * speed)

    fun sourceTimeUs(timeUs: Long) = clockUs((timeUs - startUs).toDouble()).toLong()

    /** The media time whose frame is shown at [clockUs]. */
    fun pictureTimeUs(clockUs: Long): Long = maxOf(
        0,
        // Backwards, a frame is shown from its end, so look just before it.
        freezeUs ?: if (reversed) mediaDurationUs - clockUs - 2_000 else clockUs,
    )

    fun speedAt(clockUs: Double) = retime?.speedAt(clockUs) ?: speed

    fun soundAt(name: String, clockUs: Double) = sounds[name]?.at(clockUs.toLong()) ?: 0.0

    companion object {
        private fun amounts(props: Map<*, *>, start: String) =
            props.entries.filter { (it.key as String).startsWith(start) }
                .associate { (name, value) -> name as String to Animated.from(value, 0.0) }

        fun fromMap(map: Map<*, *>): SceneClip {
            val props = map["props"] as Map<*, *>
            return SceneClip(
            path = map["path"] as String,
            startUs = map.long("startUs"),
            durationUs = map.long("durationUs"),
            sourceInUs = map.long("sourceInUs"),
            speed = (map["speed"] as Number).toDouble(),
            isImage = map["isImage"] as Boolean,
            id = map["id"] as String,
            x = Animated.from(props["x"], 0.0),
            y = Animated.from(props["y"], 0.0),
            scale = Animated.from(props["scale"], 1.0),
            rotation = Animated.from(props["rotation"], 0.0),
            tiltX = Animated.from(props["tiltX"], 0.0),
            tiltY = Animated.from(props["tiltY"], 0.0),
            skewX = Animated.from(props["skewX"], 0.0),
            skewY = Animated.from(props["skewY"], 0.0),
            perspective = Animated.from(props["perspective"], 0.5),
            corners = Animated.from(props["corners"], 0.0),
            opacity = Animated.from(props["opacity"], 1.0),
            volume = Animated.from(props["volume"], 1.0),
            crop = Crop.from(map["crop"] as List<*>),
            flipX = map["flipX"] as Boolean,
            flipY = map["flipY"] as Boolean,
            blend = map["blend"] as String,
            fadeInUs = map.long("fadeInUs"),
            fadeOutUs = map.long("fadeOutUs"),
            transition = map["transition"] as String?,
            transitionHalfUs = (map["transitionHalfUs"] as Number?)?.toLong() ?: 0,
            intro = map["intro"] as String?,
            introUs = (map["introUs"] as Number?)?.toLong() ?: 0,
            outro = map["outro"] as String?,
            outroUs = (map["outroUs"] as Number?)?.toLong() ?: 0,
            retime = Retime.from(map["speedCurve"] as List<*>),
            reversed = map["reversed"] as Boolean,
            mediaDurationUs = map.long("mediaDurationUs"),
            freezeUs = (map["freezeUs"] as Number?)?.toLong(),
            footage = (map["footage"] as String?)?.let(Footage::camera),
            grade = Grade.from(map["grade"] as Map<*, *>?),
            isAdjustment = map["isAdjustment"] as Boolean? ?: false,
            text = TextStyle.from(map["text"] as Map<*, *>?),
            drawing = DrawingShape.from(map["drawing"] as Map<*, *>?),
            drawn = Animated.from(props["drawn"], 1.0),
            mask = MaskShape.from(map["mask"] as List<*>?),
            maskX = Animated.from(props["maskX"], 0.0),
            maskY = Animated.from(props["maskY"], 0.0),
            maskWidth = Animated.from(props["maskWidth"], 0.6),
            maskHeight = Animated.from(props["maskHeight"], 0.6),
            maskRotation = Animated.from(props["maskRotation"], 0.0),
            maskRound = Animated.from(props["maskRound"], 0.0),
            maskFeather = Animated.from(props["maskFeather"], 0.0),
            key = ChromaKey.from(map["key"] as List<*>?),
            effects = amounts(props, "fx"),
            sounds = amounts(props, "snd"),
            keepPitch = map["keepPitch"] as Boolean? ?: false,
            onlyPeople = map["onlyPeople"] as Boolean? ?: false,
            people = FoundFile.from(map["people"] as Map<*, *>?),
            smooth = map["smooth"] as Boolean? ?: false,
            areas = (map["areas"] as List<*>?)?.map { SceneArea.fromMap(it as Map<*, *>) } ?: emptyList(),
            depth = FoundFile.from(map["depth"] as Map<*, *>?),
            focusBlur = Animated.from(props["focusBlur"], 0.0),
            focusAt = Animated.from(props["focusAt"], 1.0),
            steady = Hold.from(map["steady"] as Map<*, *>?),
            nested = (map["nested"] as Map<*, *>?)?.let(Scene::fromMap),
            )
        }
    }
}

/** A part of a clip's picture, over time. Its values use the clip's footage clock. */
data class SceneArea(
    val shape: MaskShape,
    val props: Map<String, Animated> = emptyMap(),
    val grade: Grade? = null,
) {
    val effects = props.filterKeys { it.startsWith("fx") }

    fun mask(sourceUs: Long): Mask {
        fun now(name: String, usual: Float) = props[name]?.at(sourceUs)?.toFloat() ?: usual
        return Mask(
            shape, now("maskX", 0f), now("maskY", 0f), now("maskWidth", 0.6f), now("maskHeight", 0.6f),
            now("maskRotation", 0f), now("maskRound", 0f), now("maskFeather", 0f),
        )
    }

    companion object {
        fun fromMap(map: Map<*, *>) = SceneArea(
            MaskShape.from(map["mask"] as List<*>)!!,
            (map["props"] as Map<*, *>).entries.associate { (name, value) -> name as String to Animated.from(value, 0.0) },
            Grade.from(map["grade"] as Map<*, *>?),
        )
    }
}

/** Parts cut off the upright picture, each from 0 to 1 of its size. */
data class Crop(
    val left: Float = 0f,
    val top: Float = 0f,
    val right: Float = 0f,
    val bottom: Float = 0f,
) {
    companion object {
        fun from(list: List<*>): Crop {
            val (left, top, right, bottom) = list.map { (it as Number).toFloat() }
            return Crop(left, top, right, bottom)
        }
    }
}

internal fun Map<*, *>.int(key: String) = (this[key] as Number).toInt()

internal fun Map<*, *>.long(key: String) = (this[key] as Number).toLong()
