package dev.petalnet.loom_ui_shell

import android.app.Activity
import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.InputStream
import java.util.concurrent.Executors

// Pull from the Android document provider. file_selector's Android backend
// would first copy the entire plaintext archive into the app's cache.
class OpenBubblesPicker(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "dev.petalnet.loom/openbubbles_backup")
    private val io = Executors.newSingleThreadExecutor()
    private var waiting: MethodChannel.Result? = null
    private var chosen: Uri? = null
    private var closed = false
    private var reading = false
    private var stream: InputStream? = null // IO thread only

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "pick" -> pick(result)
                "read" -> read(result)
                "release" -> {
                    chosen = null
                    io.execute {
                        release()
                        result.success(null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun pick(result: MethodChannel.Result) {
        if (waiting != null || chosen != null || reading) {
            result.error("busy", null, null)
            return
        }
        waiting = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            putExtra(Intent.EXTRA_LOCAL_ONLY, true)
            type = "*/*"
        }
        try {
            activity.startActivityForResult(intent, REQUEST)
        } catch (_: Exception) {
            waiting = null
            result.error("picker_unavailable", null, null)
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST) return false
        val result = waiting ?: return true
        waiting = null
        val uri = data?.data
        when {
            resultCode != Activity.RESULT_OK -> result.success(false)
            uri == null || uri.scheme != ContentResolver.SCHEME_CONTENT ->
                result.error("invalid_document", null, null)
            else -> {
                chosen = uri
                result.success(true)
            }
        }
        return true
    }

    private fun read(result: MethodChannel.Result) {
        val uri = chosen
        if (uri == null || reading) {
            result.error("unavailable", null, null)
            return
        }
        reading = true
        io.execute {
            try {
                val source = stream ?: checkNotNull(activity.contentResolver.openInputStream(uri))
                    .also { stream = it }
                val chunk = ByteArray(256 * 1024)
                val count = source.read(chunk)
                check(count != 0)
                val bytes = when (count) {
                    -1 -> null
                    chunk.size -> chunk
                    else -> chunk.copyOf(count)
                }
                activity.runOnUiThread {
                    reading = false
                    if (!closed) result.success(bytes)
                }
            } catch (_: Exception) {
                release()
                activity.runOnUiThread {
                    reading = false
                    if (!closed) result.error("read_failed", null, null)
                }
            }
        }
    }

    private fun release() {
        runCatching { stream?.close() }
        stream = null
    }

    fun close() {
        if (closed) return
        closed = true
        channel.setMethodCallHandler(null)
        waiting?.success(false)
        waiting = null
        chosen = null
        io.execute { release() }
        io.shutdown()
    }

    private companion object {
        const val REQUEST = 0x4C42
    }
}
