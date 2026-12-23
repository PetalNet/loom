package dev.petalnet.loom_ui_shell

import android.graphics.Bitmap
import android.graphics.ImageDecoder
import android.media.MediaMetadataRetriever
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.ByteArrayOutputStream
import java.io.File
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * The small preview sent with a photo or video: a video's poster frame or a
 * downscaled photo. Answers null when the file cannot be read, so the
 * attachment still goes out without one.
 */
class MediaThumbnails(messenger: BinaryMessenger) {
    init {
        MethodChannel(
            messenger, "dev.petalnet.loom/media_thumbnail",
            StandardMethodCodec.INSTANCE, messenger.makeBackgroundTaskQueue()
        ).setMethodCallHandler { call, result ->
            if (call.method != "render") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val made = try {
                val args = call.arguments as List<*>
                render(
                    args[0] as String, args[1] as Boolean, args[2] as String,
                    args[3] as Int, args[4] as Int,
                )
            } catch (_: Exception) {
                null
            } catch (_: OutOfMemoryError) {
                null
            }
            result.success(made)
        }
    }

    private fun render(
        path: String, video: Boolean, output: String, maxWidth: Int, maxHeight: Int,
    ): List<Any>? {
        val source = (if (video) frame(path) else photo(path, max(maxWidth, maxHeight)))
            ?: return null
        try {
            if (source.width <= 0 || source.height <= 0) return null
            val scale = min(
                1.0,
                min(maxWidth.toDouble() / source.width, maxHeight.toDouble() / source.height),
            )
            val width = max(1, (source.width * scale).roundToInt())
            val height = max(1, (source.height * scale).roundToInt())
            val scaled = Bitmap.createScaledBitmap(source, width, height, true)
            try {
                val bytes = ByteArrayOutputStream()
                val format =
                    if (output == "image/png") Bitmap.CompressFormat.PNG
                    else Bitmap.CompressFormat.JPEG
                if (!scaled.compress(format, 80, bytes)) return null
                return listOf(bytes.toByteArray(), width, height)
            } finally {
                if (scaled !== source) scaled.recycle()
            }
        } finally {
            source.recycle()
        }
    }

    /** A representative frame, already turned the way the video plays. */
    private fun frame(path: String): Bitmap? {
        val retriever = MediaMetadataRetriever()
        try {
            retriever.setDataSource(path)
            return retriever.frameAtTime
        } finally {
            retriever.release()
        }
    }

    /**
     * The photo turned as its EXIF data says, decoded no larger than needed
     * to fill a [side] by [side] box. ImageDecoder arrived in Android 9;
     * older phones send the photo without a preview.
     */
    private fun photo(path: String, side: Int): Bitmap? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) return null
        return ImageDecoder.decodeBitmap(ImageDecoder.createSource(File(path))) { decoder, info, _ ->
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            var sample = 1
            while (min(info.size.width, info.size.height) / (sample * 2) >= side) sample *= 2
            decoder.setTargetSampleSize(sample)
        }
    }
}
