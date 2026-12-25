package com.example.single_scene

import android.content.Context
import android.content.Intent
import android.media.AudioFormat
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.speech.RecognitionListener
import android.speech.RecognitionPart
import android.speech.RecognitionSupport
import android.speech.RecognitionSupportCallback
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import androidx.annotation.RequiresApi
import com.example.single_scene.engine.AudioMixer
import com.example.single_scene.engine.Scene
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.CancellationException
import kotlin.concurrent.thread

/**
 * Finds the words in a scene's sound with the speech model that is already on
 * the phone. Sends nothing out and downloads nothing. Use it on the main thread.
 */
class SpeechToText(private val context: Context) {
    class Word(val timeUs: Long, val text: String)

    private var running: Job? = null

    /** Languages that are ready to use now. Empty if the phone has none. */
    fun languages(onDone: (List<String>) -> Unit) {
        // Older versions cannot say when each word was spoken.
        if (Build.VERSION.SDK_INT < 34 || !SpeechRecognizer.isOnDeviceRecognitionAvailable(context)) {
            return onDone(emptyList())
        }
        val recognizer = SpeechRecognizer.createOnDeviceSpeechRecognizer(context)
        var answered = false
        fun answer(languages: List<String>) {
            if (answered) return
            answered = true
            recognizer.destroy()
            onDone(languages.sorted())
        }
        // Some devices name a model that does not exist, and then never answer.
        Handler(Looper.getMainLooper()).postDelayed({ answer(emptyList()) }, 3_000)
        recognizer.checkRecognitionSupport(
            request(), context.mainExecutor,
            object : RecognitionSupportCallback {
                override fun onSupportResult(support: RecognitionSupport) =
                    answer(support.installedOnDeviceLanguages)

                override fun onError(error: Int) = answer(emptyList())
            },
        )
    }

    @RequiresApi(34)
    fun start(
        scene: Scene,
        language: String,
        onProgress: (Double) -> Unit,
        onDone: (Result<List<Word>>) -> Unit,
    ) {
        cancel()
        running = Job(scene, language, onProgress, onDone).also { it.start() }
    }

    /** The answer is then a [CancellationException]. */
    fun cancel() {
        if (Build.VERSION.SDK_INT >= 34) running?.finish(Result.failure(CancellationException()))
    }

    @RequiresApi(34)
    private fun request() = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
        .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
        .putExtra(RecognizerIntent.EXTRA_REQUEST_WORD_TIMING, true)
        .putExtra(RecognizerIntent.EXTRA_ENABLE_FORMATTING, RecognizerIntent.FORMATTING_OPTIMIZE_QUALITY)

    @RequiresApi(34)
    private inner class Job(
        private val scene: Scene,
        private val language: String,
        private val onProgress: (Double) -> Unit,
        private val onDone: (Result<List<Word>>) -> Unit,
    ) : RecognitionListener {
        private val recognizer = SpeechRecognizer.createOnDeviceSpeechRecognizer(context)
        private val input: ParcelFileDescriptor
        private val output: ParcelFileDescriptor
        private val words = ArrayList<Word>()
        private var heard = false

        @Volatile private var closed = false
        @Volatile private var soundError: Throwable? = null

        init {
            val pipe = ParcelFileDescriptor.createPipe()
            input = pipe[0]
            output = pipe[1]
        }

        fun start() {
            recognizer.setRecognitionListener(this)
            recognizer.startListening(
                request()
                    .putExtra(RecognizerIntent.EXTRA_LANGUAGE, language)
                    .putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE, input)
                    .putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_CHANNEL_COUNT, 1)
                    .putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_ENCODING, AudioFormat.ENCODING_PCM_16BIT)
                    .putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_SAMPLING_RATE, RATE)
                    // Goes on through pauses until the sound ends.
                    .putExtra(RecognizerIntent.EXTRA_SEGMENTED_SESSION, RecognizerIntent.EXTRA_AUDIO_SOURCE),
            )
            thread(name = "speech sound") {
                try {
                    writeSound()
                } catch (_: IOException) {
                    // The recognizer stopped listening, and says why itself.
                } catch (e: Exception) {
                    soundError = e
                }
            }
        }

        private fun writeSound() = ParcelFileDescriptor.AutoCloseOutputStream(output).use { stream ->
            AudioMixer(scene).use { mixer ->
                val floats = FloatArray(4800 * 2)
                val bytes = ByteBuffer.allocate(1600 * 2).order(ByteOrder.LITTLE_ENDIAN)
                var first = 0L
                while (first < mixer.sampleCount && !closed) {
                    mixer.mix(first, floats)
                    bytes.clear()
                    // 48 kHz stereo to 16 kHz mono: 6 values make one.
                    for (i in 0 until 1600) {
                        var sum = 0f
                        for (j in 0 until 6) sum += floats[i * 6 + j]
                        bytes.putShort((sum / 6 * 32767).toInt().toShort())
                    }
                    stream.write(bytes.array())
                    first += 4800
                    val part = (first.toDouble() / mixer.sampleCount).coerceAtMost(1.0)
                    context.mainExecutor.execute { if (!closed) onProgress(part) }
                }
            }
        }

        private fun add(results: Bundle) {
            if (!results.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull().isNullOrBlank()) {
                heard = true
            }
            val parts = results.getParcelableArrayList(
                SpeechRecognizer.RECOGNITION_PARTS, RecognitionPart::class.java,
            ) ?: return
            for (part in parts) {
                val text = (part.formattedText ?: part.rawText).trim()
                if (text.isNotEmpty()) words += Word(part.timestampMillis * 1000, text)
            }
        }

        fun finish(result: Result<List<Word>>) {
            if (closed) return
            closed = true
            running = null
            // With no reader left, a waiting writer stops too.
            input.close()
            recognizer.destroy()
            onDone(result)
        }

        private fun finishWithWords() {
            val problem = soundError
            when {
                problem != null -> finish(Result.failure(problem))
                heard && words.isEmpty() ->
                    finish(Result.failure(IllegalStateException("This phone's speech model gives no word times")))
                else -> finish(Result.success(words.sortedBy { it.timeUs }))
            }
        }

        override fun onSegmentResults(segmentResults: Bundle) = add(segmentResults)
        override fun onEndOfSegmentedSession() = finishWithWords()
        override fun onResults(results: Bundle) {
            add(results)
            finishWithWords()
        }

        override fun onError(error: Int) = when (error) {
            // Silence is not a fault.
            SpeechRecognizer.ERROR_NO_MATCH, SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> finishWithWords()
            else -> finish(Result.failure(soundError ?: IllegalStateException(describe(error))))
        }

        private fun describe(error: Int) = when (error) {
            SpeechRecognizer.ERROR_LANGUAGE_NOT_SUPPORTED,
            SpeechRecognizer.ERROR_LANGUAGE_UNAVAILABLE -> "This language is not on the phone"
            SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> "Speech needs the microphone permission"
            SpeechRecognizer.ERROR_RECOGNIZER_BUSY -> "The phone's speech model is busy"
            else -> "The phone's speech model stopped (error $error)"
        }

        override fun onReadyForSpeech(params: Bundle?) {}
        override fun onBeginningOfSpeech() {}
        override fun onRmsChanged(rmsdB: Float) {}
        override fun onBufferReceived(buffer: ByteArray?) {}
        override fun onEndOfSpeech() {}
        override fun onPartialResults(partialResults: Bundle?) {}
        override fun onEvent(eventType: Int, params: Bundle?) {}
    }

    private companion object {
        const val RATE = 16_000
    }
}
