package app.singlescene.mobile.engine

import java.util.concurrent.Callable
import java.util.concurrent.Executors
import java.util.concurrent.Future
import java.util.concurrent.TimeUnit

/** Draws any moment of a scene. Preview and export share it. */
class SceneRenderer(private var scene: Scene, compositor: Compositor) : AutoCloseable {
    var compositor = compositor
        private set

    /** By clip id, so an edited clip keeps its decoder. */
    private val open = LinkedHashMap<String, Pair<Any, Picture>>()

    /** Videos that are about to be shown. Starting a decoder takes too long for one frame. */
    private val coming = LinkedHashMap<String, Pair<Any, Future<VideoReader>>>()
    private val finder = lazy { PersonFinder() }
    private val people = HashMap<String, PersonMask>()
    private val found = lazy { FoundMaps() }

    /** What was found before, by clip and file. */
    private val maps = HashMap<Pair<String, FoundFile>, PersonMask>()
    private val smooth = HashMap<String, SmoothMotion>()
    private val steadiers = LinkedHashMap<Hold, Steadier>()
    private val helper = Executors.newSingleThreadExecutor()

    init {
        // Asked here, because the helper cannot.
        VideoCopy.isSupported
    }

    /** Switches to an edited scene of the same size. */
    fun update(next: Scene) {
        scene = next
    }

    /** Switches to a scene of another size, and what draws it. Videos stay open. */
    fun resize(next: Scene, with: Compositor) {
        scene = next
        compositor = with
        // These are drawn for one size.
        open.entries.removeAll { (_, value) ->
            (value.second is CanvasPicture).also { if (it) close(value.second) }
        }
    }

    /** Leaves the finished frame in the compositor. */
    fun render(timeUs: Long) {
        val layers = scene.videoTracks.flatMapIndexed { i, track ->
            layersAt(track, timeUs, isLowest = i == 0)
        }
        val visible = layers.map { it.clip }
        reuse(visible, timeUs)
        closeAllExcept(visible)
        prepare(visible, timeUs)
        compositor.hdr = scene.hdr
        compositor.begin()
        for (layer in layers) {
            val clip = layer.clip
            val passing = layer.passing
            // Transitions use footage beyond the cut. Where there is none, the
            // first or last frame stays.
            val source = clip.sourceTimeUs(timeUs)
            val opacity = clip.opacity.at(source) * if (clip.isAdjustment) layer.adjusting else passing.opacity
            if (opacity <= 0) continue
            if (clip.isAdjustment) {
                val effects = Effects.of(clip, source, timeUs)
                if (clip.grade != null || effects != null) {
                    compositor.adjust(clip.grade, opacity.toFloat(), passing.cut, mask(clip, source), effects)
                }
                continue
            }
            val picture = open.getOrPut(clip.id) {
                clip.pictureKey to when {
                    clip.text != null -> TextPicture(clip.text, scene.width, scene.height)
                    clip.drawing != null -> DrawingPicture(clip.drawing, scene.width, scene.height)
                    clip.nested != null -> NestedPicture(clip.nested)
                    clip.isImage -> ImagePicture(clip.path)
                    else -> prepared(clip) ?: VideoReader(clip.path)
                }
            }.second
            val still = (picture as? VideoReader)?.let { show(it, clip, source) } ?: picture
            if (picture is NestedPicture) picture.show(clip.nested!!, clip.pictureTimeUs(source))
            var look = look(clip, picture, source, opacity)
            val people = if (clip.needsPeople) peopleIn(clip, picture, still, source) else null
            if (clip.onlyPeople) look = look.copy(people = people)
            clip.mask?.followed?.let { look = look.copy(people = map(clip, it, picture, still, source)) }
            val blur = clip.focusBlur.at(source).toFloat()
            if (clip.depth != null && blur > 0) {
                val near = map(clip, clip.depth, picture, still, source, isDepth = true)
                look = look.copy(focus = Focus(near, clip.focusAt.at(source).toFloat(), blur))
            }
            clip.steady?.let { look = look.copy(steady = steadierOf(it).at(shownUs(clip, picture, still, source) + it.file.offsetUs)) }
            if (picture is TextPicture) look = picture.move(clip, timeUs, look)
            if (picture is DrawingPicture) picture.reveal(clip.drawn.at(source))
            compositor.draw(
                still,
                look.copy(
                    left = look.left + passing.shiftX,
                    top = look.top + passing.shiftY,
                    blend = passing.blend ?: look.blend,
                    cut = passing.cut,
                    white = passing.white,
                    swing = passing.swing,
                    effects = Effects.of(
                        clip, source, timeUs, more = passing.effects + ((picture as? TextPicture)?.effects ?: emptyMap()),
                    ),
                    areas = clip.areas.mapNotNull { area ->
                        val effects = Effects.of(clip, source, timeUs, area.effects)
                        if (area.grade == null && effects == null) return@mapNotNull null
                        AreaLook(
                            area.mask(source), area.grade, effects,
                            area.shape.followed?.let { map(clip, it, picture, still, source) }
                                ?: people.takeIf { area.shape.name == MaskShape.PEOPLE },
                        )
                    },
                ),
            )
        }
    }

    /** Finds what [reader] shows at a moment, or makes it from the frames before and after. */
    private fun show(reader: VideoReader, clip: SceneClip, sourceUs: Long): Picture {
        val timeUs = clip.pictureTimeUs(sourceUs)
        val backwards = clip.reversed && clip.freezeUs == null
        if (!clip.smooth || clip.freezeUs != null) {
            reader.seekTo(timeUs, backwards)
            return reader
        }
        reader.seekBetween(timeUs, backwards)
        val next = reader.following ?: return reader
        val (from, to) = reader.span
        // Only if the video has fewer frames than are shown. A longer pause is not a movement.
        val step = Scene.US.toDouble() * scene.frameRateDen / scene.frameRateNum * clip.speedAt(sourceUs.toDouble())
        val part = (timeUs - from).toFloat() / (to - from)
        if (step > (to - from) * 0.8 || to - from > 250_000 || part < 0.02f || part > 0.98f) {
            return if (part > 0.98f) next else reader
        }
        val zoom = clip.scale.at(sourceUs) / minOf(
            1 - clip.crop.left - clip.crop.right, 1 - clip.crop.top - clip.crop.bottom,
        )
        val longest = (maxOf(compositor.width, compositor.height) * maxOf(1.0, zoom)).toInt()
        return smooth.getOrPut(clip.id) { SmoothMotion() }.between(reader, next, from to to, part, longest)
    }

    private fun peopleIn(clip: SceneClip, own: Picture, picture: Picture, sourceUs: Long): PersonMask {
        clip.people?.let { file ->
            map(clip, file, own, picture, sourceUs, isPeople = true).let { if (it.isKnown) return it }
        }
        val mask = people.getOrPut(clip.id) { PersonMask() }
        val still = if (clip.isImage) clip.pictureKey to scene.hdr else null
        if (still == null || still != mask.still) {
            finder.value.find(picture, clip.footage, scene.hdr, mask)
            mask.still = still
        }
        return mask
    }

    /** Shows what was found in the frame of [still], which [picture] was made for. */
    private fun map(
        clip: SceneClip, file: FoundFile, picture: Picture, still: Picture, sourceUs: Long, isDepth: Boolean = false,
        isPeople: Boolean = false,
    ): PersonMask {
        val map = maps.getOrPut(clip.id to file) { if (isPeople) PersonMask(EdgeFinder.SIZE).also { it.isSoft = true } else PersonMask() }
        val timeUs = shownUs(clip, picture, still, sourceUs)
        val key = Triple(clip.pictureKey, if (clip.isImage) 0 else timeUs, scene.hdr)
        if (map.still != key) {
            map.isKnown = found.value.show(
                file.path, timeUs + file.offsetUs, isDepth, isDepth || isPeople, still, clip.footage, scene.hdr, map,
            )
            map.still = key
        }
        return map
    }

    /** The moment of the file that is shown. A made picture is between two frames, and so is what was found there. */
    private fun shownUs(clip: SceneClip, picture: Picture, still: Picture, sourceUs: Long) =
        (picture as? VideoReader)?.takeIf { it === still }?.shownUs ?: clip.pictureTimeUs(sourceUs)

    private fun steadierOf(steady: Hold) = steadiers.getOrPut(steady) {
        // While a value is changed, there are many of them.
        if (steadiers.size >= 12) steadiers.remove(steadiers.keys.first())
        val path = steadiers.entries.firstOrNull { it.key.file.path == steady.file.path }?.value?.path
        Steadier(path ?: CameraPath.read(steady.file.path), steady.strength, steady.still)
    }

    /** A clip, and what a transition does to it at this moment, which is [t] of the way. */
    private class Layer(val clip: SceneClip, val passing: Passing = Passing(false), private val t: Double = 1.0) {
        /** For a clip that only changes what is below it. That cannot move, so it fades instead. */
        val adjusting get() = passing.opacity *
            if (passing.shiftX == 0f && passing.shiftY == 0f) 1.0 else if (passing.isNext) t else 1 - t
    }

    private fun layersAt(track: List<SceneClip>, timeUs: Long, isLowest: Boolean): List<Layer> {
        for (i in 1 until track.size) {
            val next = track[i]
            val half = next.transitionHalfUs
            if (half <= 0 || timeUs < next.startUs - half || timeUs >= next.startUs + half) continue
            val before = track[i - 1]
            val t = (timeUs - next.startUs + half).toDouble() / (2 * half)
            return Transitions.at(next.transition!!, t, isLowest).map { Layer(if (it.isNext) next else before, it, t) }
        }
        val clip = track.firstOrNull { it.contains(timeUs) } ?: return emptyList()
        val sinceUs = timeUs - clip.startUs
        val leftUs = clip.startUs + clip.durationUs - timeUs
        return listOf(
            when {
                sinceUs < clip.introUs ->
                    Layer(clip, Transitions.edge(clip.intro!!, sinceUs.toDouble() / clip.introUs, isIntro = true))
                leftUs < clip.outroUs ->
                    Layer(clip, Transitions.edge(clip.outro!!, leftUs.toDouble() / clip.outroUs, isIntro = false))
                else -> Layer(clip)
            },
        )
    }

    /** A clip that was only split goes on with the decoder of its first part. */
    private fun reuse(visible: List<SceneClip>, timeUs: Long) {
        for (clip in visible) {
            if (clip.id in open || !clip.isVideo && clip.nested == null || clip.reversed) continue
            val sourceUs = clip.pictureTimeUs(clip.sourceTimeUs(timeUs))
            val old = open.entries.firstOrNull { (id, value) ->
                value.first == clip.pictureKey && visible.none { it.id == id } &&
                    (clip.nested != null || (value.second as? VideoReader)?.isJustBefore(sourceUs) == true)
            } ?: continue
            open.remove(old.key)
            open[clip.id] = old.value
        }
    }

    /** Starts the decoders of clips that are shown soon. */
    private fun prepare(visible: List<SceneClip>, timeUs: Long) {
        val soon = scene.videoTracks.mapNotNull { track ->
            track.firstOrNull { it.startUs > timeUs }?.takeIf { next ->
                next.startUs - next.transitionHalfUs <= timeUs + AHEAD_US && next.isVideo && next.id !in open &&
                    visible.none { it.continuesIn(next) }
            }
        }
        coming.entries.removeAll { (id, value) ->
            val unwanted = (soon + visible).none { it.id == id && it.pictureKey == value.first }
            if (unwanted) discard(value.second)
            unwanted
        }
        for (clip in soon) {
            if (clip.id in coming) continue
            val from = clip.pictureTimeUs(clip.sourceTimeUs(clip.startUs - clip.transitionHalfUs))
            coming[clip.id] = clip.pictureKey to helper.submit(
                Callable { VideoReader(clip.path).also { if (!clip.reversed) it.prepare(from) } },
            )
        }
    }

    private fun prepared(clip: SceneClip): VideoReader? =
        coming.remove(clip.id)?.let { (key, reader) ->
            if (key == clip.pictureKey) runCatching { reader.get() }.getOrNull()
            else null.also { discard(reader) }
        }

    /** It was never drawn, so nothing of it belongs to this thread. */
    private fun discard(reader: Future<VideoReader>) {
        helper.execute { runCatching { reader.get().close() } }
    }

    private fun close(picture: Picture) {
        if (picture is VideoReader) helper.execute(picture.detach()) else (picture as AutoCloseable).close()
    }

    /** Phones have few hardware decoders, so keep only what is on screen. */
    private fun closeAllExcept(visible: List<SceneClip>) {
        people.entries.removeAll { (id, mask) ->
            (visible.none { it.id == id && it.needsPeople }).also { if (it) mask.close() }
        }
        maps.entries.removeAll { (key, map) ->
            val (id, file) = key
            (visible.none { it.id == id && (file == it.depth || file == it.people || file in it.objects) }).also { if (it) map.close() }
        }
        if (found.isInitialized()) found.value.keepOnly(maps.keys.map { it.second.path }.toSet())
        smooth.entries.removeAll { (id, motion) ->
            (visible.none { it.id == id && it.smooth }).also { if (it) motion.close() }
        }
        val iterator = open.entries.iterator()
        while (iterator.hasNext()) {
            val (id, value) = iterator.next()
            if (visible.none { it.id == id && it.pictureKey == value.first }) {
                close(value.second)
                iterator.remove()
            }
        }
    }

    private companion object {
        const val AHEAD_US = 1_500_000L
    }

    /** Fits the cropped picture to the frame, then applies the clip's own placement. */
    private fun look(clip: SceneClip, picture: Picture, sourceUs: Long, opacity: Double): LayerLook {
        val crop = clip.crop
        val shape = picture.aspect * (1 - crop.left - crop.right) / (1 - crop.top - crop.bottom)
        val frame = scene.width.toFloat() / scene.height
        val scale = clip.scale.at(sourceUs).toFloat()
        // Text and drawings have a size of their own; everything else is fitted to the frame.
        val width = scale * if (picture is CanvasPicture) picture.across * (1 - crop.left - crop.right)
        else if (shape > frame) 1f else shape / frame
        val height = scale * if (picture is CanvasPicture) picture.down * (1 - crop.top - crop.bottom)
        else if (shape > frame) frame / shape else 1f
        return LayerLook(
            left = 0.5f + clip.x.at(sourceUs).toFloat() - width / 2,
            top = 0.5f + clip.y.at(sourceUs).toFloat() - height / 2,
            width = width,
            height = height,
            rotation = clip.rotation.at(sourceUs).toFloat(),
            tilt = tilt(clip, sourceUs),
            // The edges of words and drawings are not seen.
            corners = if (picture is CanvasPicture) 0f else clip.corners.at(sourceUs).toFloat(),
            crop = crop,
            flipX = clip.flipX,
            flipY = clip.flipY,
            opacity = opacity.toFloat(),
            blend = clip.blend,
            grade = clip.grade,
            mask = mask(clip, sourceUs),
            key = clip.key,
            footage = clip.footage,
        )
    }

    private fun tilt(clip: SceneClip, sourceUs: Long): Tilt? {
        val (x, y, across, down) = listOf(clip.tiltX, clip.tiltY, clip.skewX, clip.skewY).map { it.at(sourceUs).toFloat() }
        if (x == 0f && y == 0f && across == 0f && down == 0f) return null
        return Tilt(x, y, across, down, clip.perspective.at(sourceUs).toFloat())
    }

    private fun mask(clip: SceneClip, sourceUs: Long): Mask? = clip.mask?.let { shape ->
        fun now(value: Animated) = value.at(sourceUs).toFloat()
        Mask(
            shape, now(clip.maskX), now(clip.maskY), now(clip.maskWidth), now(clip.maskHeight),
            now(clip.maskRotation), now(clip.maskRound), now(clip.maskFeather),
        )
    }

    override fun close() {
        open.values.forEach { close(it.second) }
        open.clear()
        people.values.forEach { it.close() }
        people.clear()
        maps.values.forEach { it.close() }
        maps.clear()
        if (found.isInitialized()) found.value.close()
        smooth.values.forEach { it.close() }
        smooth.clear()
        if (finder.isInitialized()) finder.value.close()
        coming.values.forEach { discard(it.second) }
        coming.clear()
        // Whoever comes next needs the decoders.
        helper.shutdown()
        helper.awaitTermination(5, TimeUnit.SECONDS)
    }
}
