package com.leonardocascianelli.hidphone.platform

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import com.google.android.gms.tasks.Task
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.Text
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import com.leonardocascianelli.hidphone.agentkit.PhoneError
import com.leonardocascianelli.hidphone.agentkit.ScreenReader
import com.leonardocascianelli.hidphone.agentkit.Screenshot
import com.leonardocascianelli.hidphone.agentkit.TextLine
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlin.math.roundToInt
import kotlin.time.Duration
import kotlin.time.Duration.Companion.seconds

/**
 * A [ScreenReader] over ML Kit's text recognition, which runs on the phone with its model in the app.
 *
 * ML Kit loads its model at the first read, so the app calls [warmUp] at its start, as iOS warms up Vision, and the
 * first `find` of a run does not pay for the load.
 *
 * @param limit how long one read may take before it throws [PhoneError]. Vision's reads took 0.05 to 0.15 s on the
 * Mac after the first; ML Kit's are not measured, so the limit is wider than the 2 s of iOS.
 */
class MlKitScreenReader(private val limit: Duration = 5.seconds) : ScreenReader {
    private val recognizer = TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)

    override suspend fun lines(screen: Screenshot): List<TextLine> {
        val image = withContext(Dispatchers.Default) {
            BitmapFactory.decodeByteArray(screen.jpeg, 0, screen.jpeg.size)
        } ?: throw PhoneError("the screenshot is not an image")
        val width = image.width
        val height = image.height
        val task = process(image)
        // Stop or the limit ends the wait, not ML Kit's read, which goes on with the bitmap until its task completes.
        val text = withTimeoutOrNull(limit) { await(task) }
            ?: throw PhoneError("the text of the screenshot was not read within $limit")
        return lines(text, width, height)
    }

    /** Reads one drawn word in the background, so that ML Kit loads its model now. */
    fun warmUp() {
        val word = Bitmap.createBitmap(320, 96, Bitmap.Config.ARGB_8888)
        Canvas(word).apply {
            drawColor(Color.WHITE)
            drawText("Settings", 24f, 64f, Paint().apply { color = Color.BLACK; textSize = 40f; isAntiAlias = true })
        }
        process(word)
    }

    /** Starts ML Kit's read of [image]; the bitmap is recycled when the read completes, however it ends. */
    private fun process(image: Bitmap): Task<Text> =
        recognizer.process(InputImage.fromBitmap(image, 0)).addOnCompleteListener { image.recycle() }

    private suspend fun await(task: Task<Text>): Text = suspendCancellableCoroutine { continuation ->
        task.addOnSuccessListener { continuation.resume(it) }
            .addOnFailureListener {
                continuation.resumeWithException(PhoneError("cannot read the text of the screenshot: ${it.message}"))
            }
    }

    /** Each line with its box 0..1000 on the screenshot, top-left origin, top to bottom, then left to right. */
    private fun lines(text: Text, width: Int, height: Int): List<TextLine> {
        fun unit(value: Int, size: Int): Int = (value * 1000.0 / size).roundToInt().coerceIn(0, 1000)
        return text.textBlocks.flatMap { it.lines }.mapNotNull { line ->
            val box = line.boundingBox ?: return@mapNotNull null
            TextLine(
                line.text,
                listOf(unit(box.left, width), unit(box.top, height), unit(box.right, width), unit(box.bottom, height)),
                line.confidence.toDouble().takeIf { it > 0 } ?: 1.0,
            )
        }.sortedWith(compareBy({ it.box[1] }, { it.box[0] }))
    }
}
