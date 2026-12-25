package com.example.single_scene.engine

/** Draws any moment of a scene. Preview and export share it. */
class SceneRenderer(private var scene: Scene, val compositor: Compositor) : AutoCloseable {
    /** By clip id, so an edited clip keeps its decoder. */
    private val open = LinkedHashMap<String, Pair<String, Picture>>()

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
            val picture = open.getOrPut(clip.id) {
                clip.path to if (clip.isImage) ImagePicture(clip.path) else VideoReader(clip.path)
            }.second
            (picture as? VideoReader)?.seekTo(
                clip.pictureTimeUs(source),
                backwards = clip.reversed && clip.freezeUs == null,
            )
            val look = look(clip, picture.aspect, source, opacity)
            compositor.draw(
                picture,
                look.copy(
                    left = look.left + layer.shift,
                    blend = layer.blend ?: look.blend,
                    from = layer.from,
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
            if (visible.none { it.id == id && it.path == value.first }) {
                (value.second as AutoCloseable).close()
                iterator.remove()
            }
        }
    }

    /** Fits the cropped picture to the frame, then applies the clip's own placement. */
    private fun look(clip: SceneClip, aspect: Float, sourceUs: Long, opacity: Double): LayerLook {
        val crop = clip.crop
        val shape = aspect * (1 - crop.left - crop.right) / (1 - crop.top - crop.bottom)
        val frame = scene.width.toFloat() / scene.height
        val scale = clip.scale.at(sourceUs).toFloat()
        val width = scale * if (shape > frame) 1f else shape / frame
        val height = scale * if (shape > frame) frame / shape else 1f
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
        )
    }

    override fun close() {
        open.values.forEach { (it.second as AutoCloseable).close() }
        open.clear()
    }
}
