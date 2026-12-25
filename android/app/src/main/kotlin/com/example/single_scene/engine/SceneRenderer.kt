package com.example.single_scene.engine

/** Draws any moment of a scene. Preview and export share it. */
class SceneRenderer(private var scene: Scene, val compositor: Compositor) : AutoCloseable {
    /** By clip id, so an edited clip keeps its decoder. */
    private val open = LinkedHashMap<String, Pair<Any, Picture>>()

    /** Switches to an edited scene of the same size. */
    fun update(next: Scene) {
        scene = next
    }

    /** Leaves the finished frame in the compositor. */
    fun render(timeUs: Long) {
        val layers = scene.videoTracks.flatMapIndexed { i, track ->
            layersAt(track, timeUs, isLowest = i == 0)
        }
        closeAllExcept(layers.map { it.clip })
        compositor.begin()
        for (layer in layers) {
            val clip = layer.clip
            // Transitions use footage beyond the cut. Where there is none, the
            // first or last frame stays.
            val source = clip.sourceTimeUs(timeUs)
            val opacity = clip.opacity.at(source) * layer.opacity
            if (opacity <= 0) continue
            if (clip.isAdjustment) {
                val effects = Effects.of(clip, source, timeUs)
                if (clip.grade != null || effects != null) {
                    compositor.adjust(clip.grade, opacity.toFloat(), layer.from, mask(clip, source), effects)
                }
                continue
            }
            val picture = open.getOrPut(clip.id) {
                clip.pictureKey to when {
                    clip.text != null -> TextPicture(clip.text, scene.width, scene.height)
                    clip.drawing != null -> DrawingPicture(clip.drawing, scene.width, scene.height)
                    clip.isImage -> ImagePicture(clip.path)
                    else -> VideoReader(clip.path)
                }
            }.second
            (picture as? VideoReader)?.seekTo(
                clip.pictureTimeUs(source),
                backwards = clip.reversed && clip.freezeUs == null,
            )
            var look = look(clip, picture, source, opacity)
            if (picture is TextPicture) look = move(picture, clip, timeUs, look)
            if (picture is DrawingPicture) picture.reveal(clip.drawn.at(source))
            compositor.draw(
                picture,
                look.copy(
                    left = look.left + layer.shift,
                    blend = layer.blend ?: look.blend,
                    from = layer.from,
                    effects = Effects.of(clip, source, timeUs),
                ),
            )
        }
    }

    /** A clip, and what a transition does to it at this moment. */
    private class Layer(
        val clip: SceneClip,
        val opacity: Double = 1.0,
        /** Sideways, in frame widths. */
        val shift: Float = 0f,
        /** Only the frame to the right of this is drawn, from 0 to 1. */
        val from: Float = 0f,
        val blend: String? = null,
    )

    private fun layersAt(track: List<SceneClip>, timeUs: Long, isLowest: Boolean): List<Layer> {
        for (i in 1 until track.size) {
            val next = track[i]
            val half = next.transitionHalfUs
            if (half <= 0 || timeUs < next.startUs - half || timeUs >= next.startUs + half) continue
            val before = track[i - 1]
            val t = (timeUs - next.startUs + half).toDouble() / (2 * half)
            return when (next.transition) {
                // Nothing is below the lowest track, so an exact mix is possible.
                "dissolve" -> if (isLowest) {
                    listOf(Layer(before, 1 - t), Layer(next, t, blend = "add"))
                } else {
                    listOf(Layer(before), Layer(next, t))
                }
                "black" -> listOf(
                    if (t < 0.5) Layer(before, 1 - 2 * t) else Layer(next, 2 * t - 1),
                )
                "slide" -> listOf(
                    Layer(before, shift = -t.toFloat()), Layer(next, shift = 1 - t.toFloat()),
                )
                "wipe" -> listOf(Layer(before), Layer(next, from = 1 - t.toFloat()))
                else -> error("Unknown transition ${next.transition}")
            }
        }
        return listOfNotNull(track.firstOrNull { it.contains(timeUs) }?.let { Layer(it) })
    }

    /** Phones have few hardware decoders, so keep only what is on screen. */
    private fun closeAllExcept(visible: List<SceneClip>) {
        val iterator = open.entries.iterator()
        while (iterator.hasNext()) {
            val (id, value) = iterator.next()
            if (visible.none { it.id == id && it.pictureKey == value.first }) {
                (value.second as AutoCloseable).close()
                iterator.remove()
            }
        }
    }

    /** Applies how text appears and leaves. */
    private fun move(picture: TextPicture, clip: SceneClip, timeUs: Long, look: LayerLook): LayerLook {
        val style = clip.text!!
        val length = minOf(MOTION_US, clip.durationUs / 2).toDouble()
        val since = timeUs - clip.startUs
        val until = clip.startUs + clip.durationUs - timeUs
        var part = 1.0
        var next = look
        for ((motion, time) in listOf(style.motionIn to since, style.motionOut to until)) {
            // Typing takes as long as the words need, within half of the clip.
            val full = if (motion == "type") {
                minOf(style.text.length * TYPE_US, clip.durationUs / 2).toDouble()
            } else length
            val t = (time / full).coerceIn(0.0, 1.0)
            if (motion == "none" || t >= 1) continue
            val eased = (1 - (1 - t) * (1 - t)).toFloat()
            when (motion) {
                "type" -> part = minOf(part, t)
                "fade" -> next = next.copy(opacity = next.opacity * t.toFloat())
                "rise" -> next = next.copy(
                    opacity = next.opacity * eased, top = next.top + 0.04f * (1 - eased),
                )
                "pop" -> {
                    // Grows a little too far, then settles.
                    val u = (t - 1).toFloat()
                    val size = 1 + 2.7f * u * u * u + 1.7f * u * u
                    next = next.copy(
                        opacity = next.opacity * minOf(1f, eased * 2),
                        left = next.left + next.width * (1 - size) / 2,
                        top = next.top + next.height * (1 - size) / 2,
                        width = next.width * size,
                        height = next.height * size,
                    )
                }
                else -> error("Unknown motion $motion")
            }
        }
        picture.reveal(part)
        return next
    }

    private companion object {
        const val MOTION_US = 400_000L
        const val TYPE_US = 50_000L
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
            crop = crop,
            flipX = clip.flipX,
            flipY = clip.flipY,
            opacity = opacity.toFloat(),
            blend = clip.blend,
            grade = clip.grade,
            mask = mask(clip, sourceUs),
            key = clip.key,
        )
    }

    private fun mask(clip: SceneClip, sourceUs: Long): Mask? = clip.mask?.let { shape ->
        fun now(value: Animated) = value.at(sourceUs).toFloat()
        Mask(
            shape, now(clip.maskX), now(clip.maskY), now(clip.maskWidth), now(clip.maskHeight),
            now(clip.maskRotation), now(clip.maskRound), now(clip.maskFeather),
        )
    }

    override fun close() {
        open.values.forEach { (it.second as AutoCloseable).close() }
        open.clear()
    }
}
