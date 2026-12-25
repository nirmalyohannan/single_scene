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
        val visible = scene.videoTracks.mapNotNull { track ->
            track.firstOrNull { it.contains(timeUs) }
        }
        closeAllExcept(visible)
        compositor.begin()
        for (clip in visible) {
            val source = clip.sourceTimeUs(timeUs)
            val opacity = clip.opacity.at(source)
            if (opacity <= 0) continue
            val picture = open.getOrPut(clip.id) {
                clip.path to if (clip.isImage) ImagePicture(clip.path) else VideoReader(clip.path)
            }.second
            (picture as? VideoReader)?.seekTo(source)
            compositor.draw(picture, look(clip, picture.aspect, source, opacity))
        }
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
        )
    }

    override fun close() {
        open.values.forEach { (it.second as AutoCloseable).close() }
        open.clear()
    }
}
