package app.singlescene.mobile.engine

import android.opengl.GLES30
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.cos
import kotlin.math.sin

/** Where and how a picture is drawn. Position and size are 0 to 1 of the frame. */
data class LayerLook(
    val left: Float = 0f,
    val top: Float = 0f,
    val width: Float = 1f,
    val height: Float = 1f,
    /** Clockwise around the middle, in degrees. */
    val rotation: Float = 0f,
    val tilt: Tilt? = null,
    /** How round its corners are: 1 is half of the shorter side. */
    val corners: Float = 0f,
    val crop: Crop = Crop(),
    val flipX: Boolean = false,
    val flipY: Boolean = false,
    val opacity: Float = 1f,
    val blend: String = "normal",
    val cut: Cut? = null,
    /** How much of it is plain white, from 0 to 1. */
    val white: Float = 0f,
    /** Moves everything that the layer shows. */
    val swing: Swing? = null,
    val gain: Float = 1f,
    val grade: Grade? = null,
    val mask: Mask? = null,
    val key: ChromaKey? = null,
    /** Only the people or the object that it found are drawn. */
    val people: PersonMask? = null,
    /** Replaces what the picture says about its colours. */
    val footage: Footage? = null,
    val effects: Effects? = null,
    val areas: List<AreaLook> = emptyList(),
    val focus: Focus? = null,
    /** Where each place of the picture is read instead, as from [Steadier.at]. Before cropping and mirroring. */
    val steady: FloatArray? = null,
)

/**
 * A picture that leans in space, before it is turned: its top and its right side go back by [x] and [y] degrees.
 * Then its lower edge is pushed right and its right edge down. [near] is 0 for a viewer far away and 1 for a close one.
 */
data class Tilt(
    val x: Float, val y: Float, val skewX: Float = 0f, val skewY: Float = 0f, val near: Float = 0.5f,
)

/** What a lens leaves sharp. [near] tells how near everything is, and 1 [at] the nearest. */
class Focus(val near: PersonMask, val at: Float, val blur: Float)

/** What changes in one part of a layer, on top of the changes of the whole layer. */
data class AreaLook(
    val mask: Mask,
    val grade: Grade? = null,
    val effects: Effects? = null,
    /** Set if the part is where people or an object are, whatever the place of [mask]. */
    val people: PersonMask? = null,
)

/**
 * Draws layers into a 16-bit float image, then to the screen or an encoder.
 * Preview and export both use this class, so they look the same.
 */
class Compositor(val width: Int, val height: Int) : AutoCloseable {
    /** Whether the frame holds HLG signals instead of BT.709 colours. */
    var hdr = false
    private val converter = FootageConverter()
    private val layerProgram = program(LAYER_VERTEX, LAYER_FRAGMENT)
    private val outputProgram = program(OUTPUT_VERTEX, OUTPUT_FRAGMENT)
    private val image = IntArray(1)
    private val target = IntArray(1)
    private val quad = IntArray(1)
    private val vertices = IntArray(1)
    private val curves = IntArray(1)

    /** A copy of what is about to change, made when first needed. */
    private var below: Surface? = null

    /** One layer alone, before it goes on the frame. */
    private val alone = lazy { Surface(width, height) }
    private val lens = lazy { Lens(width, height, vertices[0]) }
    private val effectPass = lazy { EffectPass(width, height, vertices[0]) }
    private val swingPass = lazy { SwingPass(width, height, vertices[0]) }
    private val luts = LinkedHashMap<String, LoadedLut>()

    /** Drawn masks by their points: the texture, and half the size of the shape. */
    private val fields = LinkedHashMap<List<Float>, Triple<Int, Float, Float>>()
    private val curveData =
        ByteBuffer.allocateDirect(256 * 3 * 4).order(ByteOrder.nativeOrder()).asFloatBuffer()

    init {
        GLES30.glGenTextures(1, image, 0)
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, image[0])
        GLES30.glTexStorage2D(GLES30.GL_TEXTURE_2D, 1, GLES30.GL_RGBA16F, width, height)
        for (filter in intArrayOf(GLES30.GL_TEXTURE_MIN_FILTER, GLES30.GL_TEXTURE_MAG_FILTER)) {
            GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, filter, GLES30.GL_LINEAR)
        }
        GLES30.glGenFramebuffers(1, target, 0)
        GLES30.glBindFramebuffer(GLES30.GL_FRAMEBUFFER, target[0])
        GLES30.glFramebufferTexture2D(
            GLES30.GL_FRAMEBUFFER, GLES30.GL_COLOR_ATTACHMENT0, GLES30.GL_TEXTURE_2D, image[0], 0,
        )
        val status = GLES30.glCheckFramebufferStatus(GLES30.GL_FRAMEBUFFER)
        check(status == GLES30.GL_FRAMEBUFFER_COMPLETE) { "Float images are not supported here" }

        GLES30.glGenTextures(1, curves, 0)
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, curves[0])
        GLES30.glTexStorage2D(GLES30.GL_TEXTURE_2D, 1, GLES30.GL_RGB16F, 256, 1)
        for ((name, value) in listOf(
            GLES30.GL_TEXTURE_MIN_FILTER to GLES30.GL_LINEAR,
            GLES30.GL_TEXTURE_MAG_FILTER to GLES30.GL_LINEAR,
            GLES30.GL_TEXTURE_WRAP_S to GLES30.GL_CLAMP_TO_EDGE,
            GLES30.GL_TEXTURE_WRAP_T to GLES30.GL_CLAMP_TO_EDGE,
        )) {
            GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, name, value)
        }

        GLES30.glGenVertexArrays(1, vertices, 0)
        GLES30.glBindVertexArray(vertices[0])
        GLES30.glGenBuffers(1, quad, 0)
        GLES30.glBindBuffer(GLES30.GL_ARRAY_BUFFER, quad[0])
        val corners = floatArrayOf(0f, 0f, 1f, 0f, 0f, 1f, 1f, 1f)
        val data = ByteBuffer.allocateDirect(32).order(ByteOrder.nativeOrder()).asFloatBuffer()
        data.put(corners).flip()
        GLES30.glBufferData(GLES30.GL_ARRAY_BUFFER, 32, data, GLES30.GL_STATIC_DRAW)
        GLES30.glEnableVertexAttribArray(0)
        GLES30.glVertexAttribPointer(0, 2, GLES30.GL_FLOAT, false, 0, 0)
        checkGl("setup")
    }

    /** Starts a new black frame. */
    fun begin() {
        GLES30.glBindFramebuffer(GLES30.GL_FRAMEBUFFER, target[0])
        GLES30.glViewport(0, 0, width, height)
        GLES30.glClearColor(0f, 0f, 0f, 1f)
        GLES30.glClear(GLES30.GL_COLOR_BUFFER_BIT)
        GLES30.glEnable(GLES30.GL_BLEND)
    }

    /** Draws on top of what is already there. */
    fun draw(picture: Picture, look: LayerLook) {
        useFrame()
        val effects = look.effects
        val moved = effects?.move(look, width.toFloat() / height) ?: look
        val changes = effects?.changesPicture == true
        if (!changes && look.areas.isEmpty() && look.focus == null && look.swing == null) return paint(picture, moved)
        var layer = alone.value
        layer.clear()
        GLES30.glDisable(GLES30.GL_BLEND)
        paint(picture, moved.copy(opacity = 1f, blend = "normal", cut = null, white = 0f))
        look.focus?.let { focus ->
            val glass = lens.value
            glass.near.clear()
            GLES30.glDisable(GLES30.GL_BLEND)
            paint(
                picture,
                moved.copy(
                    opacity = 1f, blend = "normal", cut = null, white = 0f, gain = 1f, key = null, grade = null, mask = null,
                    people = focus.near,
                ),
                isDepth = true,
            )
            layer = glass.run(layer, focus)
        }
        for (area in look.areas) paintArea(layer, picture, moved, area)
        var result = if (changes) effectPass.value.run(layer, effects!!) else layer
        look.swing?.let { result = swingPass.value.run(result, it) }
        useFrame()
        paint(
            result,
            LayerLook(
                footage = own, flipY = true, opacity = look.opacity, blend = look.blend, cut = look.cut, white = look.white,
            ),
        )
    }

    /** Changes a part of what [layer] shows of a [picture] that was drawn there with [look]. */
    private fun paintArea(layer: Surface, picture: Picture, look: LayerLook, area: AreaLook) {
        layer.bind()
        val before = copyInto()
        val after = if (area.effects?.changesPicture == true) effectPass.value.run(before, area.effects) else before
        layer.bind()
        GLES30.glDisable(GLES30.GL_BLEND)
        paint(
            picture,
            look.copy(
                opacity = 1f, blend = "normal", cut = null, white = 0f, gain = 1f, key = null,
                grade = area.grade, mask = area.mask, people = area.people,
            ),
            over = before to after,
        )
    }

    /** Copies what is drawn on now. */
    private fun copyInto(): Surface {
        val bound = IntArray(1)
        GLES30.glGetIntegerv(GLES30.GL_DRAW_FRAMEBUFFER_BINDING, bound, 0)
        // Making one changes what is drawn on.
        val copy = below ?: Surface(width, height).also { below = it }
        GLES30.glBindFramebuffer(GLES30.GL_FRAMEBUFFER, bound[0])
        GLES30.glActiveTexture(GLES30.GL_TEXTURE0)
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, copy.textures[0])
        GLES30.glCopyTexSubImage2D(GLES30.GL_TEXTURE_2D, 0, 0, 0, 0, 0, width, height)
        return copy
    }

    /** Copies the frame. OpenGL images start at the bottom, pictures at the top. */
    fun copyUpright(to: Surface) {
        to.bind()
        GLES30.glBindFramebuffer(GLES30.GL_READ_FRAMEBUFFER, target[0])
        GLES30.glBlitFramebuffer(
            0, 0, width, height, 0, height, width, 0, GLES30.GL_COLOR_BUFFER_BIT, GLES30.GL_NEAREST,
        )
        checkGl("copy")
    }

    /** The meaning of colours that are already the frame's. */
    private val own get() = if (hdr) Footage.HLG else Footage.SDR

    /** Goes back to drawing on the frame. */
    private fun useFrame() {
        GLES30.glBindFramebuffer(GLES30.GL_FRAMEBUFFER, target[0])
        GLES30.glViewport(0, 0, width, height)
        GLES30.glEnable(GLES30.GL_BLEND)
    }

    /**
     * Draws a picture. With [over], what was there before and the same with other effects,
     * it only tells which part of the first changes to the graded second.
     */
    private fun paint(
        picture: Picture, look: LayerLook, over: Pair<Surface, Surface>? = null, isDepth: Boolean = false,
    ) {
        // The colours are already multiplied by opacity. The frame stays solid.
        val mixing = 1 + MIXES.indexOf(look.blend)
        // These need to know what is there, which only a copy can tell.
        val there = if (mixing > 0) copyInto() else over?.first
        val (from, to) = if (mixing > 0) GLES30.GL_ONE to GLES30.GL_ONE_MINUS_SRC_ALPHA else when (look.blend) {
            "normal" -> GLES30.GL_ONE to GLES30.GL_ONE_MINUS_SRC_ALPHA
            "add" -> GLES30.GL_ONE to GLES30.GL_ONE
            "screen" -> GLES30.GL_ONE to GLES30.GL_ONE_MINUS_SRC_COLOR
            "multiply" -> GLES30.GL_DST_COLOR to GLES30.GL_ONE_MINUS_SRC_ALPHA
            else -> error("Unknown blend ${look.blend}")
        }
        GLES30.glBlendFuncSeparate(from, to, GLES30.GL_ZERO, GLES30.GL_ONE)
        GLES30.glUseProgram(layerProgram)
        fun at(name: String) = GLES30.glGetUniformLocation(layerProgram, name)
        for ((i, name) in arrayOf("uY", "uU", "uV").withIndex()) {
            GLES30.glActiveTexture(GLES30.GL_TEXTURE0 + i)
            // An RGB picture has one texture; the shader ignores the others.
            GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, picture.textures.getOrElse(i) { 0 })
            GLES30.glUniform1i(at(name), i)
        }
        GLES30.glUniformMatrix3fv(at("uYuvToRgb"), 1, false, picture.yuvToRgb, 0)
        GLES30.glUniform3fv(at("uYuvOffset"), 1, picture.yuvOffset, 0)
        GLES30.glUniform4fv(at("uCrop"), 1, picture.crop, 0)
        GLES30.glUniform2f(
            at("uPixel"), 1f / picture.codedWidth, 1f / picture.codedHeight,
        )
        GLES30.glUniform1i(at("uStorage"), picture.storage.ordinal)
        GLES30.glUniform2fv(at("uPlane"), 1, picture.plane, 0)
        converter.use(layerProgram, look.footage ?: picture.footage, hdr)
        GLES30.glUniform1i(at("uTurns"), picture.rotation / 90)
        GLES30.glUniform4f(at("uRect"), look.left, look.top, look.width, look.height)
        val angle = Math.toRadians(look.rotation.toDouble())
        GLES30.glUniform2f(at("uTurn"), cos(angle).toFloat(), sin(angle).toFloat())
        GLES30.glUniform1f(at("uAspect"), width.toFloat() / height)
        fun turn(name: String, degrees: Float) = Math.toRadians(degrees.toDouble()).let {
            GLES30.glUniform2f(at(name), cos(it).toFloat(), sin(it).toFloat())
        }
        turn("uTiltX", look.tilt?.x ?: 0f)
        turn("uTiltY", look.tilt?.y ?: 0f)
        fun slant(degrees: Float?) = kotlin.math.tan(Math.toRadians((degrees ?: 0f).toDouble())).toFloat()
        GLES30.glUniform3f(at("uSlant"), slant(look.tilt?.skewX), slant(look.tilt?.skewY), NEAREST * (look.tilt?.near ?: 0f))
        val wide = look.width * width / height
        GLES30.glUniform3f(at("uCorners"), wide, look.height, look.corners * minOf(wide, look.height) / 2)
        GLES30.glUniform1i(at("uMix"), mixing)
        // Start and direction of each axis, after cropping and mirroring.
        val across = 1 - look.crop.left - look.crop.right
        val down = 1 - look.crop.top - look.crop.bottom
        GLES30.glUniform4f(
            at("uPart"),
            if (look.flipX) 1 - look.crop.right else look.crop.left,
            if (look.flipY) 1 - look.crop.bottom else look.crop.top,
            if (look.flipX) -across else across,
            if (look.flipY) -down else down,
        )
        val s = look.steady
        GLES30.glUniform1i(at("uSharp"), if (s == null) 0 else 1)
        // By columns.
        GLES30.glUniformMatrix3fv(
            at("uSteady"), 1, false,
            if (s == null) floatArrayOf(1f, 0f, 0f, 0f, 1f, 0f, 0f, 0f, 1f) else floatArrayOf(s[0], s[3], 0f, s[1], s[4], 0f, s[2], s[5], 1f), 0,
        )
        GLES30.glUniform1f(at("uOpacity"), look.opacity)
        GLES30.glUniform1f(at("uGain"), look.gain)
        GLES30.glUniform1f(at("uFrameHeight"), height.toFloat())
        setMask(look, ::at)
        setKey(look.key, ::at)
        // 6 belongs to the FootageConverter.
        GLES30.glActiveTexture(GLES30.GL_TEXTURE7)
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, look.people?.texture?.get(0) ?: 0)
        GLES30.glUniform1i(at("uPeople"), 7)
        GLES30.glUniform1i(at("uOnlyPeople"), if (look.people == null || isDepth) 0 else 1)
        GLES30.glUniform1i(at("uShowNear"), if (isDepth) 1 else 0)
        val inverted = look.people != null && look.mask?.shape?.let { it.isFound && it.inverted } == true
        GLES30.glUniform1i(at("uNoPeople"), if (inverted) 1 else 0)
        GLES30.glUniform1i(at("uSoftPeople"), if (look.people?.isSoft == true) 1 else 0)
        GLES30.glUniform1i(at("uIsArea"), if (over == null) 0 else 1)
        GLES30.glUniform2f(at("uFrame"), 1f / width, 1f / height)
        for ((unit, name, surface) in listOf(Triple(9, "uBefore", there), Triple(10, "uAfter", over?.second))) {
            GLES30.glActiveTexture(GLES30.GL_TEXTURE0 + unit)
            GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, surface?.textures?.get(0) ?: 0)
            GLES30.glUniform1i(at(name), unit)
        }
        setGrade(look.grade, ::at)
        GLES30.glBindVertexArray(vertices[0])
        GLES30.glUniform1i(at("uCut"), look.cut?.let { cut -> 1 + CUTS.indexOf(cut.shape).also { check(it >= 0) } } ?: 0)
        GLES30.glUniform1f(at("uCutPart"), look.cut?.part ?: 1f)
        // The brightest light of an HDR frame would be blinding.
        GLES30.glUniform2f(at("uWhite"), look.white, if (hdr) 0.75f else 1f)
        GLES30.glDrawArrays(GLES30.GL_TRIANGLE_STRIP, 0, 4)
        checkGl("draw")
    }

    /** Changes everything drawn so far. */
    fun adjust(
        grade: Grade?, opacity: Float, cut: Cut? = null, mask: Mask? = null, effects: Effects? = null,
    ) {
        GLES30.glBindFramebuffer(GLES30.GL_FRAMEBUFFER, target[0])
        val copy = copyInto()
        // OpenGL images start at the bottom.
        val changed = if (effects?.changesPicture == true) effectPass.value.run(copy, effects) else copy
        useFrame()
        val whole = LayerLook(flipY = true, footage = own)
        val place = effects?.move(whole, width.toFloat() / height) ?: whole
        paint(changed, place.copy(opacity = opacity, grade = grade, cut = cut, mask = mask))
    }

    /** Lengths are parts of the frame's height, so turning does not skew them. */
    private fun setMask(look: LayerLook, at: (String) -> Int) {
        val mask = look.mask?.takeIf { !it.shape.isFound }
        GLES30.glUniform1i(
            at("uMask"), if (mask == null) 0 else 1 + MASKS.indexOf(mask.shape.name).also { check(it >= 0) },
        )
        // The shader must find a texture here even when it does not read it.
        val field = mask?.shape?.points?.takeIf { it.isNotEmpty() }?.let(::fieldOf)
        GLES30.glActiveTexture(GLES30.GL_TEXTURE8)
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, field?.first ?: 0)
        GLES30.glUniform1i(at("uMaskField"), 8)
        if (mask == null) return
        val across = look.width * width / height
        val down = look.height
        val side = minOf(across, down)
        val angle = Math.toRadians(mask.rotation.toDouble())
        GLES30.glUniform4f(at("uMaskArea"), across, down, mask.x * across, mask.y * down)
        GLES30.glUniform2f(at("uMaskHalf"), mask.width * side / 2, mask.height * side / 2)
        GLES30.glUniform2f(at("uMaskTurn"), cos(angle).toFloat(), sin(angle).toFloat())
        GLES30.glUniform3f(
            at("uMaskEdge"),
            mask.round * minOf(mask.width, mask.height) * side / 2,
            mask.feather * side,
            if (mask.shape.inverted) 1f else 0f,
        )
        // How much larger the drawn shape is now, on average.
        val grown = field?.let { kotlin.math.sqrt(mask.width * mask.height / (4 * it.second * it.third)) * side } ?: 1f
        GLES30.glUniform1f(at("uMaskGrown"), grown)
    }

    private fun fieldOf(points: List<Float>) = fields.getOrPut(points) {
        if (fields.size >= 8) {
            GLES30.glDeleteTextures(1, intArrayOf(fields.remove(fields.keys.first())!!.first), 0)
        }
        val field = MaskField(points)
        val id = IntArray(1)
        GLES30.glGenTextures(1, id, 0)
        GLES30.glActiveTexture(GLES30.GL_TEXTURE8)
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, id[0])
        val data = ByteBuffer.allocateDirect(field.distances.size * 4).order(ByteOrder.nativeOrder()).asFloatBuffer()
        data.put(field.distances).flip()
        GLES30.glPixelStorei(GLES30.GL_UNPACK_ALIGNMENT, 4)
        GLES30.glTexImage2D(
            GLES30.GL_TEXTURE_2D, 0, GLES30.GL_R16F, MaskField.SIZE, MaskField.SIZE, 0,
            GLES30.GL_RED, GLES30.GL_FLOAT, data,
        )
        for ((name, value) in listOf(
            GLES30.GL_TEXTURE_MIN_FILTER to GLES30.GL_LINEAR,
            GLES30.GL_TEXTURE_MAG_FILTER to GLES30.GL_LINEAR,
            GLES30.GL_TEXTURE_WRAP_S to GLES30.GL_CLAMP_TO_EDGE,
            GLES30.GL_TEXTURE_WRAP_T to GLES30.GL_CLAMP_TO_EDGE,
        )) {
            GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, name, value)
        }
        checkGl("mask")
        Triple(id[0], field.halfWidth, field.halfHeight)
    }

    private fun setKey(key: ChromaKey?, at: (String) -> Int) {
        GLES30.glUniform1i(at("uHasKey"), if (key == null) 0 else 1)
        if (key == null) return
        GLES30.glUniform3f(at("uKey"), key.red, key.green, key.blue)
        GLES30.glUniform3f(at("uKeyHow"), key.strength, key.edge, key.spill)
    }

    private fun setGrade(grade: Grade?, at: (String) -> Int) {
        // The shader must find a texture here even when it does not read it.
        GLES30.glActiveTexture(GLES30.GL_TEXTURE3)
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, curves[0])
        GLES30.glUniform1i(at("uCurves"), 3)
        GLES30.glUniform1i(at("uLut"), 4)
        GLES30.glUniform1i(at("uRow"), 5)
        GLES30.glUniform1f(at("uStrength"), if (grade?.showRange == true) 1f else grade?.strength ?: 0f)
        GLES30.glUniform1i(at("uLutSize"), 0)
        if (grade == null) return
        GLES30.glUniform1i(at("uHasRange"), if (grade.range != null) 1 else 0)
        GLES30.glUniform1i(at("uShowRange"), if (grade.showRange) 1 else 0)
        grade.range?.let {
            GLES30.glUniform3f(at("uRangeHue"), it[0], it[1], it[2])
            GLES30.glUniform4f(at("uRange"), it[3], it[4], it[5], it[6])
        }
        GLES30.glUniform3fv(at("uLight"), 1, grade.light, 0)
        GLES30.glUniform1f(at("uBrightness"), grade.brightness)
        GLES30.glUniform1f(at("uContrast"), grade.contrast)
        GLES30.glUniform4f(
            at("uTones"), grade.highlights, grade.shadows, grade.whites, grade.blacks,
        )
        GLES30.glUniform2f(at("uColorful"), grade.saturation, grade.vibrance)
        GLES30.glUniform3f(at("uStyle"), grade.fade, grade.sharpen, grade.vignette)
        GLES30.glUniform1f(at("uDenoise"), grade.denoise)
        GLES30.glUniform3fv(at("uLift"), 1, grade.lift, 0)
        GLES30.glUniform3fv(at("uGamma"), 1, grade.gamma, 0)
        GLES30.glUniform3fv(at("uWheelGain"), 1, grade.gain, 0)
        GLES30.glUniform3fv(at("uOffset"), 1, grade.offset, 0)
        grade.lutPath?.let { path ->
            val lut = luts.getOrPut(path) { load(Lut.read(path)) }
            GLES30.glActiveTexture(if (lut.isCube) GLES30.GL_TEXTURE4 else GLES30.GL_TEXTURE5)
            GLES30.glBindTexture(lut.target, lut.texture)
            GLES30.glUniform1i(at("uLutSize"), lut.size)
            GLES30.glUniform1i(at("uLutIsCube"), if (lut.isCube) 1 else 0)
            GLES30.glUniform3fv(at("uLutLow"), 1, lut.low, 0)
            GLES30.glUniform3fv(at("uLutHigh"), 1, lut.high, 0)
            GLES30.glUniform1f(at("uLutStrength"), grade.lutStrength)
            GLES30.glUniform1i(at("uLutFirst"), if (grade.lutFirst) 1 else 0)
            GLES30.glActiveTexture(GLES30.GL_TEXTURE3)
        }
        GLES30.glUniform1i(at("uHasHsl"), if (grade.hsl != null) 1 else 0)
        grade.hsl?.let { GLES30.glUniform3fv(at("uHsl"), 8, it, 0) }
        GLES30.glUniform1i(at("uHasCurves"), if (grade.curves != null) 1 else 0)
        grade.curves?.let {
            curveData.clear()
            curveData.put(it).flip()
            GLES30.glPixelStorei(GLES30.GL_UNPACK_ALIGNMENT, 4)
            GLES30.glTexSubImage2D(
                GLES30.GL_TEXTURE_2D, 0, 0, 0, 256, 1, GLES30.GL_RGB, GLES30.GL_FLOAT, curveData,
            )
        }
    }

    private class LoadedLut(
        val texture: Int, val size: Int, val isCube: Boolean, val low: FloatArray, val high: FloatArray,
    ) {
        val target get() = if (isCube) GLES30.GL_TEXTURE_3D else GLES30.GL_TEXTURE_2D
    }

    private fun load(lut: Lut): LoadedLut {
        // The largest table takes 17 MB, and a scene rarely uses many.
        if (luts.size >= 4) {
            val oldest = luts.keys.first()
            GLES30.glDeleteTextures(1, intArrayOf(luts.remove(oldest)!!.texture), 0)
        }
        val id = IntArray(1)
        GLES30.glGenTextures(1, id, 0)
        val loaded = LoadedLut(id[0], lut.size, lut.isCube, lut.low, lut.high)
        GLES30.glActiveTexture(if (lut.isCube) GLES30.GL_TEXTURE4 else GLES30.GL_TEXTURE5)
        GLES30.glBindTexture(loaded.target, id[0])
        GLES30.glPixelStorei(GLES30.GL_UNPACK_ALIGNMENT, 4)
        if (lut.isCube) {
            GLES30.glTexImage3D(
                loaded.target, 0, GLES30.GL_RGB16F, lut.size, lut.size, lut.size, 0,
                GLES30.GL_RGB, GLES30.GL_FLOAT, lut.values,
            )
        } else {
            GLES30.glTexImage2D(
                loaded.target, 0, GLES30.GL_RGB16F, lut.size, 1, 0,
                GLES30.GL_RGB, GLES30.GL_FLOAT, lut.values,
            )
        }
        // The shader reads exact entries and mixes them itself.
        GLES30.glTexParameteri(loaded.target, GLES30.GL_TEXTURE_MIN_FILTER, GLES30.GL_NEAREST)
        GLES30.glTexParameteri(loaded.target, GLES30.GL_TEXTURE_MAG_FILTER, GLES30.GL_NEAREST)
        checkGl("colour table")
        return loaded
    }

    /** Copies the finished frame to the current window. */
    fun output(windowWidth: Int = width, windowHeight: Int = height, forScreen: Boolean = true) {
        GLES30.glBindFramebuffer(GLES30.GL_FRAMEBUFFER, 0)
        drawOutput(windowWidth, windowHeight, forScreen)
    }

    /** An HDR frame is turned into normal colours [forScreen], but not for an encoder. */
    private fun drawOutput(across: Int, down: Int, forScreen: Boolean) {
        GLES30.glViewport(0, 0, across, down)
        GLES30.glDisable(GLES30.GL_BLEND)
        GLES30.glUseProgram(outputProgram)
        GLES30.glActiveTexture(GLES30.GL_TEXTURE0)
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, image[0])
        GLES30.glUniform1i(GLES30.glGetUniformLocation(outputProgram, "uImage"), 0)
        converter.use(outputProgram, own, hdr && !forScreen)
        GLES30.glUniform1f(
            GLES30.glGetUniformLocation(outputProgram, "uStep"), if (hdr && !forScreen) 1 / 1023f else 1 / 255f,
        )
        GLES30.glBindVertexArray(vertices[0])
        GLES30.glDrawArrays(GLES30.GL_TRIANGLE_STRIP, 0, 4)
        checkGl("output")
    }

    /** The finished frame in another size, as RGBA bytes from top to bottom. */
    fun pixels(across: Int, down: Int, forScreen: Boolean = true): ByteArray {
        val texture = IntArray(1)
        val frame = IntArray(1)
        GLES30.glGenTextures(1, texture, 0)
        GLES30.glGenFramebuffers(1, frame, 0)
        try {
            GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, texture[0])
            GLES30.glTexStorage2D(GLES30.GL_TEXTURE_2D, 1, GLES30.GL_RGBA8, across, down)
            GLES30.glBindFramebuffer(GLES30.GL_FRAMEBUFFER, frame[0])
            GLES30.glFramebufferTexture2D(
                GLES30.GL_FRAMEBUFFER, GLES30.GL_COLOR_ATTACHMENT0, GLES30.GL_TEXTURE_2D, texture[0], 0,
            )
            drawOutput(across, down, forScreen)
            val data = ByteBuffer.allocateDirect(across * down * 4)
            GLES30.glReadPixels(0, 0, across, down, GLES30.GL_RGBA, GLES30.GL_UNSIGNED_BYTE, data)
            checkGl("read")
            // OpenGL starts at the bottom.
            val bytes = ByteArray(across * down * 4)
            for (y in 0 until down) {
                data.position((down - 1 - y) * across * 4)
                data.get(bytes, y * across * 4, across * 4)
            }
            return bytes
        } finally {
            GLES30.glDeleteFramebuffers(1, frame, 0)
            GLES30.glDeleteTextures(1, texture, 0)
        }
    }

    override fun close() {
        GLES30.glDeleteFramebuffers(1, target, 0)
        GLES30.glDeleteTextures(1, image, 0)
        GLES30.glDeleteTextures(1, curves, 0)
        below?.close()
        if (alone.isInitialized()) alone.value.close()
        converter.close()
        if (effectPass.isInitialized()) effectPass.value.close()
        if (swingPass.isInitialized()) swingPass.value.close()
        if (lens.isInitialized()) lens.value.close()
        for (field in fields.values) GLES30.glDeleteTextures(1, intArrayOf(field.first), 0)
        for (lut in luts.values) GLES30.glDeleteTextures(1, intArrayOf(lut.texture), 0)
        GLES30.glDeleteBuffers(1, quad, 0)
        GLES30.glDeleteVertexArrays(1, vertices, 0)
        GLES30.glDeleteProgram(layerProgram)
        GLES30.glDeleteProgram(outputProgram)
    }

    companion object {
        /** About 30,000 pixels: enough for scopes and quick to count. */
        fun scopeSize(width: Int, height: Int): Pair<Int, Int> {
            val scale = kotlin.math.sqrt(30_000.0 / (width * height))
            return (width * scale).toInt().coerceAtLeast(1) to (height * scale).toInt().coerceAtLeast(1)
        }

        /** In the order of the shader's numbers, from 1. */
        private val MASKS = listOf("line", "band", "circle", "rectangle", "free")
        private val CUTS =
            listOf("wipe", "wipeRight", "wipeUp", "wipeDown", "diagonal", "doors", "circle", "clock", "blinds")

        /** Ways of blending that the shader does itself, in the order of its numbers, from 1. */
        private val MIXES = listOf(
            "overlay", "softLight", "hardLight", "lighten", "darken", "dodge", "burn", "difference", "color", "luminosity",
        )

        /** So near that no corner of a tilted picture comes behind the viewer. The same as in placement.dart. */
        private const val NEAREST = 1.2f

        private const val LAYER_VERTEX = """#version 300 es
layout(location = 0) in vec2 aCorner;
uniform vec4 uRect;
uniform vec4 uCrop;
uniform int uTurns;
uniform vec4 uPart;
uniform mat3 uSteady;
uniform vec2 uTurn;
uniform vec2 uTiltX;
uniform vec2 uTiltY;
uniform vec3 uSlant;
uniform float uAspect;
out vec2 vTexture;
out vec2 vCorner;
out vec2 vUpright;
void main() {
  // Turn in pixels, or the picture would be skewed in a frame that is not square.
  vec2 size = uRect.zw * vec2(uAspect, 1.0);
  vec2 d = (aCorner - 0.5) * size;
  // Away from the viewer is below 0.
  float z = d.y * uTiltX.y * uTiltY.x - d.x * uTiltY.y;
  d = vec2(d.x * uTiltY.x + d.y * uTiltX.y * uTiltY.y, d.y * uTiltX.x);
  d += vec2(uSlant.x * d.y, uSlant.y * d.x);
  float w = 1.0 - z * uSlant.z / max(max(size.x, size.y), 0.00001);
  d = vec2(d.x * uTurn.x - d.y * uTurn.y, d.x * uTurn.y + d.y * uTurn.x);
  // Divided by w later, which also keeps the picture straight on its way.
  vec2 p = (uRect.xy + uRect.zw * 0.5) * w + d / vec2(uAspect, 1.0);
  gl_Position = vec4(p.x * 2.0 - w, w - p.y * 2.0, 0.0, w);
  vCorner = aCorner;
  vec2 u = (uSteady * vec3(uPart.xy + aCorner * uPart.zw, 1.0)).xy;
  vUpright = u;
  vec2 t = u;
  if (uTurns == 1) t = vec2(u.y, 1.0 - u.x);
  if (uTurns == 2) t = 1.0 - u;
  if (uTurns == 3) t = vec2(1.0 - u.y, u.x);
  vTexture = uCrop.xy + t * uCrop.zw;
}"""
        private const val LAYER_FRAGMENT = """#version 300 es
precision highp float;
uniform sampler2D uY;
uniform sampler2D uU;
uniform sampler2D uV;
uniform int uStorage;
uniform vec2 uPlane;
uniform mat3 uYuvToRgb;
uniform vec3 uYuvOffset;
uniform vec4 uCrop;
uniform vec2 uPixel;
uniform float uOpacity;
uniform float uGain;
uniform sampler2D uCurves;
uniform float uStrength;
uniform vec3 uLight;
uniform float uBrightness;
uniform float uContrast;
uniform vec4 uTones;
uniform vec2 uColorful;
uniform vec3 uStyle;
uniform vec3 uLift;
uniform vec3 uGamma;
uniform vec3 uWheelGain;
uniform vec3 uOffset;
uniform bool uHasRange;
uniform bool uShowRange;
uniform vec3 uRangeHue;
uniform vec4 uRange;
uniform bool uHasHsl;
uniform vec3 uHsl[8];
uniform bool uHasCurves;
uniform float uFrameHeight;
uniform float uDenoise;
uniform highp sampler3D uLut;
uniform sampler2D uRow;
uniform int uLutSize;
uniform bool uLutIsCube;
uniform vec3 uLutLow;
uniform vec3 uLutHigh;
uniform float uLutStrength;
uniform bool uLutFirst;
uniform vec3 uCorners;
uniform int uMask;
uniform vec4 uMaskArea;
uniform vec2 uMaskHalf;
uniform vec2 uMaskTurn;
uniform vec3 uMaskEdge;
uniform sampler2D uMaskField;
uniform float uMaskGrown;
uniform bool uOnlyPeople;
uniform sampler2D uPeople;
uniform bool uNoPeople;
uniform bool uSoftPeople;
uniform bool uShowNear;
uniform bool uIsArea;
uniform sampler2D uBefore;
uniform int uMix;
uniform sampler2D uAfter;
uniform vec2 uFrame;
uniform int uCut;
uniform float uCutPart;
uniform vec2 uWhite;
uniform bool uHasKey;
uniform vec3 uKey;
uniform vec3 uKeyHow;
in vec2 vTexture;
in vec2 vCorner;
in vec2 vUpright;
out vec4 color;
${FootageConverter.SHADER}
uniform bool uSharp;

// Between pixels without the blur of a plain mean, for pictures that are moved a little.
vec4 sharp(vec2 at) {
  vec2 p = at / uPixel - 0.5;
  vec2 f = fract(p);
  p = floor(p);
  vec2 a = f * (-0.5 + f * (1.0 - 0.5 * f));
  vec2 b = 1.0 + f * f * (-2.5 + 1.5 * f);
  vec2 c = f * (0.5 + f * (2.0 - 1.5 * f));
  vec2 d = f * f * (-0.5 + 0.5 * f);
  vec2 bc = b + c;
  vec2 low = uCrop.xy + uPixel * 0.5;
  vec2 high = uCrop.xy + uCrop.zw - uPixel * 0.5;
  vec2 m = clamp((p + 0.5 + c / bc) * uPixel, low, high);
  vec2 l = clamp((p - 0.5) * uPixel, low, high);
  vec2 h = clamp((p + 2.5) * uPixel, low, high);
  vec4 sum = texture(uY, m) * bc.x * bc.y
      + texture(uY, vec2(l.x, m.y)) * a.x * bc.y + texture(uY, vec2(h.x, m.y)) * d.x * bc.y
      + texture(uY, vec2(m.x, l.y)) * bc.x * a.y + texture(uY, vec2(m.x, h.y)) * bc.x * d.y;
  return sum / (bc.x * bc.y + (a.x + d.x) * bc.y + bc.x * (a.y + d.y));
}

vec4 read(vec2 at) {
  // Never blend in the padding outside the visible picture.
  vec2 p = clamp(at, uCrop.xy + uPixel * 0.5, uCrop.xy + uCrop.zw - uPixel * 0.5);
  // 4:2:0 chroma sits on the left luma sample, half a pixel from the middle.
  vec2 q = min(p + vec2(uPixel.x * 0.5, 0.0), uCrop.xy + uCrop.zw - uPixel);
  vec4 first = uSharp ? sharp(p) : texture(uY, p);
  if (uStorage == 1) return first;
  vec3 yuv = uStorage == 2 ? first.rgb
      : vec3(dot(first.rg, uPlane), dot(texture(uU, q).rg, uPlane), dot(texture(uV, q).rg, uPlane));
  return vec4(uYuvToRgb * (yuv - uYuvOffset), 1.0);
}

// What is graded, a little way from this pixel.
vec4 near(vec2 way) {
  return uIsArea ? texture(uAfter, gl_FragCoord.xy * uFrame + way) : read(vTexture + way);
}

// An area starts from the layer, whose colours are the frame's already.
vec3 framed(vec3 c) { return uIsArea ? c : converted(c); }

// Averages nearby pixels that look alike, so grain goes and edges stay.
vec4 calm(vec4 middle, vec2 dx, vec2 dy) {
  // Steps of one pixel of the source or of the frame, whichever is larger.
  vec2 stride = uIsArea ? uFrame : max(uPixel, abs(dx) + abs(dy));
  float reach = 0.02 + 0.13 * uDenoise;
  vec4 sum = middle;
  float total = 1.0;
  for (int x = -2; x <= 2; x++) {
    for (int y = -2; y <= 2; y++) {
      if (x == 0 && y == 0) continue;
      vec4 other = near(vec2(x, y) * stride);
      vec3 d = (other.rgb - middle.rgb) / reach;
      float w = exp(-0.5 * dot(d, d) - 0.12 * float(x * x + y * y));
      sum += other * w;
      total += w;
    }
  }
  return sum / total;
}

vec3 row(vec3 at) {
  ivec3 i = ivec3(at);
  ivec3 j = min(i + 1, uLutSize - 1);
  vec3 a = vec3(texelFetch(uRow, ivec2(i.r, 0), 0).r, texelFetch(uRow, ivec2(i.g, 0), 0).g,
      texelFetch(uRow, ivec2(i.b, 0), 0).b);
  vec3 b = vec3(texelFetch(uRow, ivec2(j.r, 0), 0).r, texelFetch(uRow, ivec2(j.g, 0), 0).g,
      texelFetch(uRow, ivec2(j.b, 0), 0).b);
  return mix(a, b, at - vec3(i));
}

// Mixes the 4 entries around a colour that keep greys free of tints.
vec3 cube(vec3 at) {
  ivec3 i = min(ivec3(at), uLutSize - 2);
  vec3 f = at - vec3(i);
  // From the lowest corner to the highest, along the largest part first.
  ivec3 one = f.r >= f.g && f.r >= f.b ? ivec3(1, 0, 0)
      : f.g >= f.b ? ivec3(0, 1, 0) : ivec3(0, 0, 1);
  ivec3 last = f.b <= f.r && f.b <= f.g ? ivec3(0, 0, 1)
      : f.g <= f.r ? ivec3(0, 1, 0) : ivec3(1, 0, 0);
  float high = max(f.r, max(f.g, f.b));
  float low = min(f.r, min(f.g, f.b));
  float middle = f.r + f.g + f.b - high - low;
  return texelFetch(uLut, i, 0).rgb * (1.0 - high)
      + texelFetch(uLut, i + one, 0).rgb * (high - middle)
      + texelFetch(uLut, i + 1 - last, 0).rgb * (middle - low)
      + texelFetch(uLut, i + 1, 0).rgb * low;
}

vec3 looked(vec3 c) {
  if (uLutSize == 0) return c;
  vec3 at = clamp((c - uLutLow) / (uLutHigh - uLutLow), 0.0, 1.0) * float(uLutSize - 1);
  return mix(c, uLutIsCube ? cube(at) : row(at), uLutStrength);
}

float lumaOf(vec3 c) { return dot(c, vec3(0.2126, 0.7152, 0.0722)); }

vec3 bands(float hue) {
  const float at[9] = float[9](0.0, 30.0, 60.0, 120.0, 180.0, 240.0, 280.0, 320.0, 360.0);
  for (int i = 0; i < 8; i++) {
    if (hue < at[i + 1]) {
      return mix(uHsl[i], uHsl[(i + 1) % 8], (hue - at[i]) / (at[i + 1] - at[i]));
    }
  }
  return uHsl[0];
}

// In degrees.
float hueOf(vec3 c, float high, float chroma) {
  float hue = high == c.r ? (c.g - c.b) / chroma
      : high == c.g ? 2.0 + (c.b - c.r) / chroma
      : 4.0 + (c.r - c.g) / chroma;
  return mod(hue * 60.0, 360.0);
}

// How much of the grade a colour gets, from 0 to 1.
float ranged(vec3 c) {
  float high = max(c.r, max(c.g, c.b));
  float chroma = high - min(c.r, min(c.g, c.b));
  float soft = uRangeHue.z;
  float part = 1.0;
  if (uRangeHue.y < 180.0) {
    // Almost grey pixels have a random hue.
    part = smoothstep(0.02, 0.06, chroma);
    if (chroma > 0.0001) {
      float d = abs(hueOf(c, high, chroma) - uRangeHue.x);
      d = min(d, 360.0 - d);
      part *= 1.0 - smoothstep(uRangeHue.y, uRangeHue.y + 1.0 + soft * 40.0, d);
    }
  }
  if (uRange.x > 0.0) {
    part *= smoothstep(uRange.x * (1.0 - soft) - 0.001, uRange.x, chroma);
  }
  float y = lumaOf(c);
  float edge = 0.002 + soft * 0.3;
  if (uRange.y > 0.0) part *= smoothstep(uRange.y - edge, uRange.y, y);
  if (uRange.z < 1.0) part *= 1.0 - smoothstep(uRange.z, uRange.z + edge, y);
  return uRange.w > 0.5 ? 1.0 - part : part;
}

vec3 hsl(vec3 c) {
  float high = max(c.r, max(c.g, c.b));
  float chroma = high - min(c.r, min(c.g, c.b));
  if (chroma < 0.0001) return c;
  float hue = hueOf(c, high, chroma);
  vec3 change = bands(hue);
  float luma = lumaOf(c);
  // The colour of the new hue, with the strength and brightness of the old one.
  float h = mod(hue + change.x * 30.0, 360.0) / 60.0;
  vec3 pure = clamp(abs(mod(h + vec3(0.0, 4.0, 2.0), 6.0) - 3.0) - 1.0, 0.0, 1.0);
  vec3 color = (pure - lumaOf(pure)) * chroma * (1.0 + change.y);
  // Greys have no hue, so they must not change.
  float weight = clamp(chroma * 2.0, 0.0, 1.0);
  return luma + color + change.z * 0.3 * weight;
}

vec3 graded(vec3 c) {
  if (uLutFirst) c = looked(c);
  c = power(power(c, 2.4) * uLight, 1.0 / 2.4);
  c = power(c, exp2(-uBrightness));
  c = uContrast > 0.0
      ? mix(c, smoothstep(0.0, 1.0, c), uContrast)
      : mix(c, 0.5 + (c - 0.5) * 0.4, -uContrast);
  // Weights chosen so that darker input never becomes lighter than lighter input.
  float y = clamp(lumaOf(c), 0.0, 1.0);
  float d = 1.0 - y;
  c *= 1.0 + uTones.x * (uTones.x > 0.0 ? 0.9 : 2.0) * d * y * y
      + uTones.y * (uTones.y > 0.0 ? 2.0 : 0.9) * d * d * d
      + uTones.z * 0.3 * y;
  c += uTones.w * 0.15 * d * d;
  c = c * uWheelGain + uLift * (1.0 - c) + uOffset;
  c = vec3(power(c.rrr, uGamma.r).r, power(c.ggg, uGamma.g).g, power(c.bbb, uGamma.b).b);
  if (uHasCurves) {
    vec3 x = (clamp(c, 0.0, 1.0) * 255.0 + 0.5) / 256.0;
    c = vec3(
        texture(uCurves, vec2(x.r, 0.5)).r,
        texture(uCurves, vec2(x.g, 0.5)).g,
        texture(uCurves, vec2(x.b, 0.5)).b);
  }
  float chroma = max(c.r, max(c.g, c.b)) - min(c.r, min(c.g, c.b));
  float vivid = (1.0 + uColorful.x) * (1.0 + uColorful.y * clamp(1.0 - chroma, 0.0, 1.0));
  c = mix(vec3(lumaOf(c)), c, vivid);
  if (uHasHsl) c = hsl(c);
  if (!uLutFirst) c = looked(c);
  return c * (1.0 - 0.25 * uStyle.x) + 0.12 * uStyle.x;
}

// How much of the mask covers this pixel.
float masked() {
  vec2 q = (vCorner - 0.5) * uMaskArea.xy - uMaskArea.zw;
  q = vec2(q.x * uMaskTurn.x + q.y * uMaskTurn.y, q.y * uMaskTurn.x - q.x * uMaskTurn.y);
  // Distance to the edge, below 0 inside.
  float d = q.y;
  if (uMask == 2) d = abs(q.y) - uMaskHalf.y;
  if (uMask == 3) {
    vec2 r = max(uMaskHalf, 0.00001);
    float k = length(q / r);
    d = k < 0.001 ? -min(r.x, r.y) : k * (k - 1.0) / length(q / (r * r));
  }
  if (uMask == 4) {
    vec2 e = abs(q) - uMaskHalf + uMaskEdge.x;
    d = length(max(e, 0.0)) + min(max(e.x, e.y), 0.0) - uMaskEdge.x;
  }
  if (uMask == 5) {
    // From -1 to 1 where distances are known. Further out, add the way there.
    vec2 r = max(uMaskHalf, 0.00001) * ${1 + MaskField.MARGIN};
    vec2 near = clamp(q, -r, r);
    d = texture(uMaskField, near / r * 0.5 + 0.5).r * uMaskGrown + length(q - near);
  }
  float part = clamp(0.5 - d / max(uMaskEdge.y, 1.0 / uFrameHeight), 0.0, 1.0);
  part = part * part * (3.0 - 2.0 * part);
  return uMaskEdge.z > 0.5 ? 1.0 - part : part;
}

// How much of this pixel is within the part of the frame that a transition shows.
float cutOut() {
  if (uCutPart <= 0.0) return 0.0;
  if (uCutPart >= 1.0) return 1.0;
  // In heights of the frame, from the top left.
  float wide = uFrame.y / uFrame.x;
  vec2 p = vec2(gl_FragCoord.x, 1.0 / uFrame.y - gl_FragCoord.y) * uFrame.y;
  vec2 q = p - vec2(wide, 1.0) * 0.5;
  // Distance to the edge, above 0 inside.
  float d = p.x - (1.0 - uCutPart) * wide;
  if (uCut == 2) d = uCutPart * wide - p.x;
  if (uCut == 3) d = p.y - (1.0 - uCutPart);
  if (uCut == 4) d = uCutPart - p.y;
  if (uCut == 5) d = (uCutPart * (wide + 1.0) - p.x - p.y) * 0.7071;
  if (uCut == 6) d = uCutPart * wide * 0.5 - abs(q.x);
  if (uCut == 7) d = uCutPart * length(vec2(wide, 1.0)) * 0.5 - length(q);
  if (uCut == 8) d = (uCutPart * 6.2832 - mod(atan(q.x, -q.y), 6.2832)) * length(q);
  if (uCut == 9) d = (uCutPart - fract(p.y * 8.0)) / 8.0;
  return clamp(d / uFrame.y + 0.5, 0.0, 1.0);
}

// How likely a pixel belongs to a person, or how near it is. The answer is much smaller than the
// picture, so of the answers nearby those for a similar colour count most.
float found(vec3 c) {
  vec2 at = vUpright * vec2(textureSize(uPeople, 0)) - 0.5;
  ivec2 last = textureSize(uPeople, 0) - 1;
  ivec2 first = ivec2(floor(at));
  float sum = 0.0;
  float total = 0.0;
  for (int x = -1; x <= 2; x++) {
    for (int y = -1; y <= 2; y++) {
      ivec2 i = first + ivec2(x, y);
      vec4 near = texelFetch(uPeople, clamp(i, ivec2(0), last), 0);
      vec2 d = at - vec2(i);
      vec3 e = near.rgb - c;
      float w = exp(-0.6 * dot(d, d)) * (exp(-60.0 * dot(e, e)) + 0.001);
      sum += near.a * w;
      total += w;
    }
  }
  return sum / total;
}

// A colour without its brightness: blue and red differences.
vec2 tint(vec3 c) {
  float y = lumaOf(c);
  return vec2((c.b - y) / 1.8556, (c.r - y) / 1.5748);
}

// How much of the key colour is in a colour: 1 for the key itself, 0 for grey.
// Shadows on the screen have the same hue, so they count too.
float keyed(vec3 c) {
  vec2 k = tint(uKey);
  vec2 t = tint(c) / dot(k, k);
  return dot(t, k) - abs(t.x * k.y - t.y * k.x);
}

// Takes back what leans towards the key's hue, however little, but keeps the
// brightness. Screen light on skin is more yellow than the screen itself.
vec3 withoutSpill(vec3 c) {
  vec2 k = tint(uKey);
  vec2 t = tint(c);
  t -= k * max(dot(t, k) / dot(k, k), 0.0) * uKeyHow.z;
  float y = lumaOf(c);
  float r = y + 1.5748 * t.y;
  float b = y + 1.8556 * t.x;
  return vec3(r, (y - 0.2126 * r - 0.0722 * b) / 0.7152, b);
}

vec3 dodged(vec3 below, vec3 top) {
  return mix(min(below / max(1.0 - top, 0.0001), 1.0), vec3(0.0), lessThanEqual(below, vec3(0.0)));
}

vec3 hardLit(vec3 below, vec3 top) {
  return mix(2.0 * below * top, 1.0 - 2.0 * (1.0 - below) * (1.0 - top), step(0.5, top));
}

// The colour of one with the brightness of the other.
vec3 relit(vec3 c, float y) {
  c += y - lumaOf(c);
  float low = min(c.r, min(c.g, c.b));
  float high = max(c.r, max(c.g, c.b));
  if (low < 0.0) c = y + (c - y) * y / max(y - low, 0.0001);
  if (high > 1.0) c = y + (c - y) * (1.0 - y) / max(high - y, 0.0001);
  return c;
}

// The usual formulas of photo editors.
vec3 mixed(vec3 below, vec3 top) {
  below = clamp(below, 0.0, 1.0);
  top = clamp(top, 0.0, 1.0);
  if (uMix == 1) return hardLit(top, below);
  if (uMix == 2) {
    vec3 d = mix(((16.0 * below - 12.0) * below + 4.0) * below, sqrt(below), step(0.25, below));
    return mix(below - (1.0 - 2.0 * top) * below * (1.0 - below), below + (2.0 * top - 1.0) * (d - below), step(0.5, top));
  }
  if (uMix == 3) return hardLit(below, top);
  if (uMix == 4) return max(below, top);
  if (uMix == 5) return min(below, top);
  if (uMix == 6) return dodged(below, top);
  if (uMix == 7) return 1.0 - dodged(1.0 - below, 1.0 - top);
  if (uMix == 8) return abs(below - top);
  if (uMix == 9) return relit(top, lumaOf(below));
  return relit(below, lumaOf(top));
}

void main() {
  // One sample reads 2 by 2 pixels. When shrinking further, average more
  // samples, or fine detail would flicker.
  vec2 dx = dFdx(vTexture);
  vec2 dy = dFdy(vTexture);
  float shrink = max(length(dx / uPixel), length(dy / uPixel));
  int n = clamp(int(ceil(shrink * 0.5 - 0.01)), 1, 8);
  vec4 sum = vec4(0.0);
  for (int i = 0; i < n; i++) {
    for (int j = 0; j < n; j++) {
      vec2 o = (vec2(i, j) + 0.5) / float(n) - 0.5;
      sum += read(vTexture + o.x * dx + o.y * dy);
    }
  }
  sum /= float(n * n);
  vec3 raw = sum.rgb;
  if (sum.a > 0.0) sum.rgb = converted(sum.rgb / sum.a) * sum.a;
  // Smooth edges: the part of this pixel that the picture covers.
  vec2 inside = min(vCorner, 1.0 - vCorner) / fwidth(vCorner) + 0.5;
  float cover = clamp(min(inside.x, inside.y), 0.0, 1.0) * uOpacity;
  if (uCorners.z > 0.0) {
    vec2 e = abs(vCorner - 0.5) * uCorners.xy - uCorners.xy * 0.5 + uCorners.z;
    float d = length(max(e, 0.0)) - uCorners.z;
    // Straight edges are smooth already.
    if (min(e.x, e.y) > 0.0) cover *= clamp(0.5 - d / max(fwidth(d), 0.00001), 0.0, 1.0);
  }
  if (uMask > 0) cover *= masked();
  if (uCut > 0) cover *= cutOut();
  if (uShowNear) {
    color = sum.a > 0.0 ? vec4(found(sum.rgb / sum.a)) : vec4(0.0);
    return;
  }
  if (uOnlyPeople && sum.a > 0.0) {
    float part = found(sum.rgb / sum.a);
    if (!uSoftPeople) part = smoothstep(0.2, 0.8, part);
    cover *= uNoPeople ? 1.0 - part : part;
  }
  if (uIsArea) {
    sum = near(vec2(0.0));
    raw = sum.rgb;
    dx = vec2(uFrame.x, 0.0);
    dy = vec2(0.0, uFrame.y);
  }
  if (uHasKey && sum.a > 0.0) {
    vec3 c = sum.rgb / sum.a;
    float gone = 1.0 - uKeyHow.x;
    float kept = 1.0 - smoothstep(gone * (1.0 - uKeyHow.y) - 0.001, gone, keyed(c));
    sum.rgb = withoutSpill(c) * sum.a;
    cover *= kept;
  }
  vec3 c = sum.rgb * uGain;
  if (uStrength > 0.0 && sum.a > 0.0) {
    // Grade the colour itself, or see-through parts would be tinted.
    c /= sum.a;
    vec3 g = c;
    if (uDenoise > 0.0) {
      g = framed(calm(vec4(raw, sum.a), dx, dy).rgb / sum.a);
      if (uHasKey) g = withoutSpill(g);
    }
    if (uStyle.y > 0.0) {
      // The same part of the frame at every size, so the preview is right.
      vec2 across = dx * uFrameHeight / 1080.0;
      vec2 down = dy * uFrameHeight / 1080.0;
      vec3 around = near(across).rgb + near(-across).rgb + near(down).rgb + near(-down).rgb;
      if (uIsArea) around /= sum.a;
      g += uStyle.y * 1.5 * lumaOf(c - framed(around * 0.25));
    }
    g = graded(g);
    float far = length(vCorner - 0.5) / 0.7071;
    g *= 1.0 - uStyle.z * 0.8 * smoothstep(0.3, 1.0, far);
    float part = uHasRange ? ranged(c) : 1.0;
    c = uShowRange ? mix(vec3(lumaOf(c) * 0.35), c, part) : mix(c, g, uStrength * part);
    c *= sum.a;
  }
  c = mix(c, vec3(uWhite.y * sum.a), uWhite.x);
  color = vec4(c, sum.a) * cover;
  if (uMix > 0 && color.a > 0.0) {
    color.rgb = mixed(texture(uBefore, gl_FragCoord.xy * uFrame).rgb, color.rgb / color.a) * color.a;
  }
  if (uIsArea) color = mix(texture(uBefore, gl_FragCoord.xy * uFrame), vec4(c, sum.a), cover);
}"""
        internal const val OUTPUT_VERTEX = """#version 300 es
layout(location = 0) in vec2 aCorner;
out vec2 vTexture;
void main() {
  gl_Position = vec4(aCorner * 2.0 - 1.0, 0.0, 1.0);
  vTexture = aCorner;
}"""

        // Dither hides banding when 16-bit values become 8-bit or 10-bit.
        private const val OUTPUT_FRAGMENT = """#version 300 es
precision highp float;
uniform sampler2D uImage;
uniform float uStep;
in vec2 vTexture;
out vec4 color;
${FootageConverter.SHADER}
void main() {
  float n = fract(52.9829189 * fract(dot(gl_FragCoord.xy, vec2(0.06711056, 0.00583715))));
  vec3 c = converted(texture(uImage, vTexture).rgb);
  color = vec4(clamp(c, 0.0, 1.0) + (n - 0.5) * uStep, 1.0);
}"""

        internal fun program(vertex: String, fragment: String): Int {
            val program = GLES30.glCreateProgram()
            for ((type, source) in listOf(
                GLES30.GL_VERTEX_SHADER to vertex,
                GLES30.GL_FRAGMENT_SHADER to fragment,
            )) {
                val shader = GLES30.glCreateShader(type)
                GLES30.glShaderSource(shader, source)
                GLES30.glCompileShader(shader)
                val ok = IntArray(1)
                GLES30.glGetShaderiv(shader, GLES30.GL_COMPILE_STATUS, ok, 0)
                check(ok[0] != 0) { "Shader: ${GLES30.glGetShaderInfoLog(shader)}" }
                GLES30.glAttachShader(program, shader)
                GLES30.glDeleteShader(shader)
            }
            GLES30.glLinkProgram(program)
            val ok = IntArray(1)
            GLES30.glGetProgramiv(program, GLES30.GL_LINK_STATUS, ok, 0)
            check(ok[0] != 0) { "Program: ${GLES30.glGetProgramInfoLog(program)}" }
            return program
        }

        internal fun checkGl(step: String) {
            val error = GLES30.glGetError()
            check(error == GLES30.GL_NO_ERROR) { "GL $step failed: 0x${Integer.toHexString(error)}" }
        }
    }
}
