package com.example.single_scene.engine

/** Draws any moment of a scene. Preview and export share it. */
class SceneRenderer(private val scene: Scene, val compositor: Compositor) : AutoCloseable {
    private val open = LinkedHashMap<SceneClip, Picture>()

    /** Leaves the finished frame in the compositor. */
    fun render(timeUs: Long) {
        closeUnused(timeUs)
        compositor.begin()
        for (track in scene.videoTracks) {
            val clip = track.firstOrNull { it.contains(timeUs) } ?: continue
            val picture = open.getOrPut(clip) {
                if (clip.isImage) ImagePicture(clip.path) else VideoReader(clip.path)
            }
            (picture as? VideoReader)?.seekTo(clip.sourceTimeUs(timeUs))
            compositor.draw(picture, fit(picture.aspect))
        }
    }

    /** Phones have few hardware decoders, so keep only what is on screen. */
    private fun closeUnused(timeUs: Long) {
        val iterator = open.entries.iterator()
        while (iterator.hasNext()) {
            val (clip, picture) = iterator.next()
            if (!clip.contains(timeUs)) {
                (picture as AutoCloseable).close()
                iterator.remove()
            }
        }
    }

    /** Shows the whole picture, centred. */
    private fun fit(aspect: Float): LayerLook {
        val frame = scene.width.toFloat() / scene.height
        val width = if (aspect > frame) 1f else aspect / frame
        val height = if (aspect > frame) frame / aspect else 1f
        return LayerLook(
            left = (1 - width) / 2, top = (1 - height) / 2, width = width, height = height,
        )
    }

    override fun close() {
        open.values.forEach { (it as AutoCloseable).close() }
        open.clear()
    }
}
