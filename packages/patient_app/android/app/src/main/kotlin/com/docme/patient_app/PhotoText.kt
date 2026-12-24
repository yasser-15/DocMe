package com.docme.patient_app

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import android.os.Handler
import android.os.Looper
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import kotlin.concurrent.thread
import kotlin.math.max

/**
 * `read(path)`: the photo upright, at a sensible size and as a new JPEG, together with
 * the lines of text in it. A new JPEG carries none of the original's metadata, such as
 * where it was taken. The text is recognised on the phone.
 */
class PhotoText : MethodChannel.MethodCallHandler {
    private val main = Handler(Looper.getMainLooper())

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val path = call.arguments as? String
        if (call.method != "read" || path == null) return result.notImplemented()
        thread {
            try {
                val photo = upright(path)
                val jpeg = ByteArrayOutputStream()
                    .also { photo.compress(Bitmap.CompressFormat.JPEG, 80, it) }
                    .toByteArray()
                main.post { recognise(photo, jpeg, result) }
            } catch (e: Exception) {
                main.post { result.error("unreadable", null, null) }
            } catch (e: OutOfMemoryError) {
                main.post { result.error("unreadable", null, null) }
            }
        }
    }

    private fun recognise(photo: Bitmap, jpeg: ByteArray, result: MethodChannel.Result) {
        val recognizer = TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
        recognizer.process(InputImage.fromBitmap(photo, 0))
            .addOnCompleteListener { task ->
                recognizer.close()
                // Without text the photo is still of use, so this is not an error.
                val blocks = if (task.isSuccessful) task.result.textBlocks else emptyList()
                val lines = blocks.flatMap { it.lines }.mapNotNull { line ->
                    line.boundingBox?.let {
                        mapOf(
                            "text" to line.text,
                            "left" to it.left.toDouble(),
                            "top" to it.top.toDouble(),
                            "right" to it.right.toDouble(),
                            "bottom" to it.bottom.toDouble(),
                        )
                    }
                }
                result.success(mapOf("jpeg" to jpeg, "lines" to lines))
            }
    }

    private fun upright(path: String): Bitmap {
        val size = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(path, size)
        val options = BitmapFactory.Options().apply {
            inSampleSize = max(1, max(size.outWidth, size.outHeight) / LONG_SIDE)
        }
        val photo = requireNotNull(BitmapFactory.decodeFile(path, options))
        val degrees = when (
            ExifInterface(path)
                .getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
        ) {
            ExifInterface.ORIENTATION_ROTATE_90 -> 90f
            ExifInterface.ORIENTATION_ROTATE_180 -> 180f
            ExifInterface.ORIENTATION_ROTATE_270 -> 270f
            else -> 0f
        }
        val scale = minOf(1f, LONG_SIDE.toFloat() / max(photo.width, photo.height))
        val matrix = Matrix().apply {
            postScale(scale, scale)
            postRotate(degrees)
        }
        return Bitmap.createBitmap(photo, 0, 0, photo.width, photo.height, matrix, true)
    }

    private companion object {
        /** Small print on an A4 page stays readable, and the file stays under 3 MB. */
        const val LONG_SIDE = 2400
    }
}
