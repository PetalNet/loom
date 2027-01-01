package dev.petalnet.loom_ui_shell

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Process
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors

// One consumer, after the session is unlocked. A warm notification is just a
// nudge: the same pull handles a cold launch before Dart starts listening.
internal class IncomingShares {
    private val pending = ArrayDeque<Intent>()
    private val worker = Executors.newSingleThreadExecutor()
    private var channel: MethodChannel? = null

    fun offer(intent: Intent?) {
        if (intent == null || intent.action !in listOf(Intent.ACTION_SEND, Intent.ACTION_SEND_MULTIPLE)) return
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
        if (pending.size >= 8) pending.removeFirst()
        pending.addLast(Intent(intent))
        channel?.invokeMethod("available", null)
    }

    fun attach(context: Context, messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, "dev.petalnet.loom/incoming_share").also {
            it.setMethodCallHandler { call, result ->
                if (call.method != "take") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val intent = pending.removeFirstOrNull()
                if (intent == null) {
                    result.success(null)
                    return@setMethodCallHandler
                }
                worker.execute {
                    try {
                        result.success(readShare(context, intent))
                    } catch (_: TooLarge) {
                        result.error("size", "Share up to 20 files and 32 MB at a time.", null)
                    } catch (_: Exception) {
                        result.error("read", "Couldn’t open this share. Try sharing it again.", null)
                    }
                }
            }
        }
    }

    fun detach() {
        channel?.setMethodCallHandler(null)
        channel = null
        worker.shutdown()
    }
}

private class TooLarge : Exception()

@Suppress("DEPRECATION")
internal fun readShare(context: Context, intent: Intent): Map<String, Any> {
    val clip = intent.clipData
    val items = List(clip?.itemCount ?: 0) { clip!!.getItemAt(it) }
    val text = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()
        ?: items.mapNotNull { it.text }.joinToString("\n")
    // Android often mirrors EXTRA_STREAM into ClipData. Never send both.
    val streams = when {
        !intent.hasExtra(Intent.EXTRA_STREAM) -> items.mapNotNull { it.uri }
        intent.action == Intent.ACTION_SEND_MULTIPLE ->
            requireNotNull(intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM))
        else -> listOf(requireNotNull(intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)))
    }
    require(text.isNotBlank() || streams.isNotEmpty())
    if (streams.size > 20) throw TooLarge()
    var remaining = 32 * 1024 * 1024
    val resolver = context.contentResolver
    val files = streams.mapIndexed { index, uri ->
        // Never lend another app Loom's own access to contacts or local files.
        require(uri.scheme == "content" && !uri.authority.isNullOrBlank())
        require(context.checkUriPermission(uri, Process.myPid(), Process.myUid(),
            Intent.FLAG_GRANT_READ_URI_PERMISSION) == PackageManager.PERMISSION_GRANTED)
        val mime = listOf(resolver.getType(uri), intent.type).filterNotNull()
            .firstOrNull { '/' in it && '*' !in it } ?: "application/octet-stream"
        val extension = MimeTypeMap.getSingleton().getExtensionFromMimeType(mime)
        val name = runCatching {
            resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
                if (it.moveToFirst()) it.getString(it.getColumnIndexOrThrow(OpenableColumns.DISPLAY_NAME)) else null
            }
        }.getOrNull()?.substringAfterLast('/')?.substringAfterLast('\\')
            ?.filterNot { it.isISOControl() }?.trim()?.take(200)?.takeUnless { it.isBlank() || it == "." || it == ".." }
            ?: "Attachment ${index + 1}" + (extension?.let { ".$it" } ?: "")
        val bytes = requireNotNull(resolver.openInputStream(uri)).use { input ->
            val out = ByteArrayOutputStream()
            val buffer = ByteArray(16384)
            while (true) {
                val read = input.read(buffer)
                if (read < 0) break
                remaining -= read
                if (remaining < 0) throw TooLarge()
                out.write(buffer, 0, read)
            }
            out.toByteArray()
        }
        mapOf("name" to name, "mime" to mime, "bytes" to bytes)
    }
    val room = intent.getStringExtra(Intent.EXTRA_SHORTCUT_ID).orEmpty()
    return mapOf("text" to text, "files" to files, "room" to room)
}
