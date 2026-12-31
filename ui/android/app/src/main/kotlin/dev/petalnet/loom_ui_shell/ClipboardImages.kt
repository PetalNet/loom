package dev.petalnet.loom_ui_shell

import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.ContentResolver
import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException

/**
 * Reads image URIs from Android's system clipboard on explicit user paste
 * (context-menu Paste or hardware Ctrl+V). Keyboard rich-content insertion
 * (Gboard/Samsung clipboard bar, GIFs, stickers) arrives separately through
 * Flutter's `TextField.contentInsertionConfiguration`.
 *
 * `ClipboardManager` is accessed on the main thread; reading bytes from
 * `ContentResolver` runs on a background thread so large images never block
 * the UI.
 */
class ClipboardImages(
    private val context: Context,
    messenger: BinaryMessenger,
) {
    private val channel = MethodChannel(messenger, "dev.petalnet.loom/clipboard_image")
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "hasImage" -> result.success(hasImage())
                "read" -> read(result)
                else -> result.notImplemented()
            }
        }
    }

    fun detach() {
        channel.setMethodCallHandler(null)
        worker.shutdown()
    }

    /**
     * Checks `primaryClipDescription` only so Android 12+ does not show a
     * "pasted from ..." toast when merely opening the text selection menu.
     */
    private fun hasImage(): Boolean = runCatching {
        val clipboard = context.getSystemService(ClipboardManager::class.java) ?: return false
        if (!clipboard.hasPrimaryClip()) return false
        clipboard.primaryClipDescription?.hasMimeType("image/*") == true
    }.getOrDefault(false)

    private fun read(result: MethodChannel.Result) {
        val snapshot = runCatching {
            val clipboard = context.getSystemService(ClipboardManager::class.java) ?: return@runCatching null
            val clip = clipboard.primaryClip ?: return@runCatching null
            val description = clip.description
            val mimeTypes = List(description.mimeTypeCount) { index -> description.getMimeType(index) }
            val uris = buildList {
                for (i in 0 until clip.itemCount) {
                    clip.getItemAt(i).uri?.let { add(it) }
                }
            }
            if (uris.isEmpty()) null else Pair(uris, mimeTypes)
        }.getOrNull()

        if (snapshot == null) {
            result.success(null)
            return
        }

        val (uris, descriptionMimes) = snapshot
        val hasImageDescription = descriptionMimes.any {
            ClipDescription.compareMimeTypes(it, "image/*")
        }
        val resolver = context.contentResolver
        try {
            worker.execute {
                var sawImage = false
                val items = mutableListOf<Map<String, Any?>>()
                for (uri in uris) {
                    val mime = resolveImageMime(resolver, descriptionMimes, uri) ?: continue
                    sawImage = true
                    val bytes = readBytes(resolver, uri, mime) ?: continue
                    if (bytes.isEmpty()) continue
                    items.add(
                        mapOf(
                            "bytes" to bytes,
                            "mime" to mime,
                            "name" to queryDisplayName(resolver, uri),
                        ),
                    )
                }
                // null = clipboard had no image; empty list = had an image that could not be read.
                val payload: List<Map<String, Any?>>? = when {
                    items.isNotEmpty() -> items
                    sawImage || hasImageDescription -> emptyList()
                    else -> null
                }
                main.post { result.success(payload) }
            }
        } catch (_: RejectedExecutionException) {
            result.success(null)
        }
    }

    private fun resolveImageMime(
        resolver: ContentResolver,
        descriptionMimes: List<String>,
        uri: Uri,
    ): String? {
        fun clean(raw: String?): String? =
            raw?.substringBefore(';')?.trim()?.lowercase()?.takeIf { it.startsWith("image/") }

        val fromResolver = clean(runCatching { resolver.getType(uri) }.getOrNull())
        if (fromResolver != null && fromResolver != "image/*") return fromResolver

        val fromStreams = runCatching { resolver.getStreamTypes(uri, "image/*") }
            .getOrNull()
            ?.firstNotNullOfOrNull { clean(it)?.takeIf { m -> m != "image/*" } }
        if (fromStreams != null) return fromStreams

        val fromDescription = descriptionMimes
            .firstNotNullOfOrNull { clean(it)?.takeIf { m -> m != "image/*" } }
        if (fromDescription != null) return fromDescription

        if (fromResolver == "image/*" || descriptionMimes.any { clean(it) == "image/*" }) {
            return "image/*"
        }
        return null
    }

    private fun readBytes(resolver: ContentResolver, uri: Uri, mime: String): ByteArray? = try {
        val stream: InputStream = runCatching { resolver.openInputStream(uri) }.getOrNull()
            ?: runCatching {
                val afd = resolver.openTypedAssetFileDescriptor(uri, mime, null) ?: return@runCatching null
                try {
                    afd.createInputStream()
                } catch (e: Exception) {
                    runCatching { afd.close() }
                    throw e
                }
            }.getOrNull()
            ?: return null
        stream.use { input ->
            val out = ByteArrayOutputStream()
            val buffer = ByteArray(16 * 1024)
            var total = 0
            while (true) {
                val read = input.read(buffer)
                if (read < 0) break
                total += read
                if (total > MAX_CLIPBOARD_BYTES) return null
                out.write(buffer, 0, read)
            }
            out.toByteArray()
        }
    } catch (_: SecurityException) {
        null
    } catch (_: Exception) {
        null
    } catch (_: OutOfMemoryError) {
        null
    }

    private fun queryDisplayName(resolver: ContentResolver, uri: Uri): String? = runCatching {
        resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
            val column = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
            if (column >= 0 && cursor.moveToFirst()) {
                cursor.getString(column)?.trim()?.takeIf { it.isNotEmpty() }
            } else {
                null
            }
        }
    }.getOrNull()

    private companion object {
        private const val MAX_CLIPBOARD_BYTES = 64 * 1024 * 1024
    }
}
