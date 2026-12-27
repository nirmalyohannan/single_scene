package com.example.single_scene.engine

import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PathMeasure

/** One stroke's lines, as Stroke.lines in drawing.dart gives them. */
data class Stroke(
    /** x and y of each point by turns, in parts of the frame's height from the middle. */
    val lines: List<List<Float>>,
    val color: Int,
    val width: Float,
    val filled: Boolean,
)

/** See Drawing in drawing.dart. */
data class DrawingShape(val strokes: List<Stroke>, val reachX: Float, val reachY: Float) {
    companion object {
        fun from(map: Map<*, *>?): DrawingShape? = map?.let {
            DrawingShape(
                (it["strokes"] as List<*>).map { entry ->
                    val stroke = entry as Map<*, *>
                    Stroke(
                        (stroke["lines"] as List<*>).map { line -> (line as DoubleArray).map { v -> v.toFloat() } },
                        Color.parseColor(stroke["color"] as String),
                        (stroke["width"] as Number).toFloat(),
                        stroke["filled"] as Boolean,
                    )
                },
                (it["reachX"] as Number).toFloat(),
                (it["reachY"] as Number).toFloat(),
            )
        }
    }
}

/** A drawing in a texture, sharp for a frame of the given size. */
class DrawingPicture(private val shape: DrawingShape, frameWidth: Int, frameHeight: Int) :
    CanvasPicture(shape.reachX * 2 * UNITS, shape.reachY * 2 * UNITS, frameWidth, frameHeight) {
    private val paths = shape.strokes.map { stroke ->
        stroke.lines.map { line ->
            Path().apply {
                moveTo(line[0] * UNITS, line[1] * UNITS)
                for (i in 2 until line.size step 2) lineTo(line[i] * UNITS, line[i + 1] * UNITS)
                // A dot has no length, but its round ends are still drawn.
                if (stroke.filled) close()
            }
        }
    }
    private val lengths = paths.map { lines -> lines.map { PathMeasure(it, false).length.coerceAtLeast(1f) } }
    private val total = lengths.sumOf { it.sum().toDouble() }

    /** Shows this part of it, from 0 to 1. */
    fun reveal(part: Double) {
        val steps = Math.round(part.coerceIn(0.0, 1.0) * 1000).toInt()
        redraw(steps) { draw(it, steps) }
    }

    private fun draw(canvas: Canvas, steps: Int) {
        canvas.translate(shape.reachX * UNITS, shape.reachY * UNITS)
        var left = (total * steps / 1000).toFloat()
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        paint.strokeCap = Paint.Cap.ROUND
        paint.strokeJoin = Paint.Join.ROUND
        for ((i, stroke) in shape.strokes.withIndex()) {
            if (left <= 0) return
            paint.color = stroke.color
            paint.strokeWidth = stroke.width * UNITS
            // One path, so a see-through colour is not doubled where lines meet.
            val visible = Path()
            for ((k, path) in paths[i].withIndex()) {
                if (left <= 0) break
                val length = lengths[i][k]
                if (left >= length) visible.addPath(path)
                else PathMeasure(path, false).getSegment(0f, left, visible, true)
                left -= length
            }
            // A shape is filled once its outline is complete.
            paint.style = if (stroke.filled && left >= 0) Paint.Style.FILL_AND_STROKE else Paint.Style.STROKE
            canvas.drawPath(visible, paint)
        }
    }
}
