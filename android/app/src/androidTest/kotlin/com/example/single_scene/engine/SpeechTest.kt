package com.example.single_scene.engine

import android.Manifest
import android.util.Log
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.example.single_scene.SpeechToText
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

/** Skipped on devices without an English speech model of their own. */
@RunWith(AndroidJUnit4::class)
class SpeechTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val speech = SpeechToText(instrumentation.targetContext)

    private fun languages(): List<String> {
        val answers = LinkedBlockingQueue<List<String>>()
        instrumentation.runOnMainSync { speech.languages(answers::add) }
        return checkNotNull(answers.poll(10, TimeUnit.SECONDS)) { "No answer about languages" }
    }

    @Test
    fun explainsWhenThereIsNoModel() {
        assumeTrue("This device has a speech model", languages().isEmpty())
        val scene = Scene(320, 240, 30, 1, emptyList(), emptyList())
        val answers = LinkedBlockingQueue<Result<List<SpeechToText.Word>>>()
        instrumentation.runOnMainSync { speech.start(scene, "en-US", {}, answers::add) }
        val answer = answers.poll(10, TimeUnit.SECONDS)
        instrumentation.runOnMainSync { speech.cancel() }
        assertTrue("Answer: $answer", answer?.isFailure == true)
    }

    @Test
    fun findsWordsAndTheirTimes() {
        val languages = languages()
        Log.i("SpeechTest", "Installed: $languages")
        val english = languages.firstOrNull { it.startsWith("en") }
        assumeTrue("No English speech model on this device", english != null)
        val file = File(instrumentation.targetContext.filesDir, "speech.mp4")
        instrumentation.context.assets.open("speech.mp4").use { from -> file.outputStream().use { from.copyTo(it) } }
        // The file holds a sentence, a pause, and another sentence from 5 s.
        val clip = SceneClip(file.path, 1_000_000, 8_000_000)
        val scene = Scene(320, 240, 30, 1, emptyList(), listOf(clip))
        val answers = LinkedBlockingQueue<Result<List<SpeechToText.Word>>>()
        instrumentation.uiAutomation.adoptShellPermissionIdentity(Manifest.permission.RECORD_AUDIO)
        try {
            instrumentation.runOnMainSync { speech.start(scene, english!!, {}, answers::add) }
            val words = checkNotNull(answers.poll(40, TimeUnit.SECONDS)) { "No words in time" }.getOrThrow()
            Log.i("SpeechTest", words.joinToString { "${it.timeUs / 1000} ${it.text}" })
            fun at(word: String) = words.first { it.text.lowercase().startsWith(word) }.timeUs / 1e6
            assertTrue("morning at ${at("morning")}", at("morning") in 0.8..2.2)
            assertTrue("second at ${at("second")}", at("second") in 5.5..7.5)
        } finally {
            instrumentation.uiAutomation.dropShellPermissionIdentity()
            instrumentation.runOnMainSync { speech.cancel() }
        }
    }
}
