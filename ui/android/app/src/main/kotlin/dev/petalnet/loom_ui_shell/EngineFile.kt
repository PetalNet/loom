package dev.petalnet.loom_ui_shell

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Process
import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.InputStream
import java.security.MessageDigest
import java.util.concurrent.Executors

/** Only the known ARM64 library that matches the compiled FRB and UniFFI bindings. */
internal object EngineFile {
    private const val SIZE = 36744984L
    private const val DIGEST = "d8e7fc7f7a56d93634b7fe827ae7f2a8be3a39dd29d4a200a81cb7d959c110da"
    private val expected = DIGEST.chunked(2).map { it.toInt(16).toByte() }.toByteArray()

    fun supported() = Process.is64Bit() && Build.SUPPORTED_64_BIT_ABIS.firstOrNull() == "arm64-v8a"

    private fun location(context: Context) =
        File(context.noBackupFilesDir, "openbubbles-$DIGEST.so")

    fun verify(input: InputStream, copy: FileOutputStream? = null) {
        val digest = MessageDigest.getInstance("SHA-256")
        val buffer = ByteArray(65536)
        var bytes = 0L
        while (true) {
            val n = input.read(buffer)
            if (n < 0) break
            bytes += n
            require(n > 0 && bytes <= SIZE)
            digest.update(buffer, 0, n)
            copy?.write(buffer, 0, n)
        }
        require(bytes == SIZE && MessageDigest.isEqual(digest.digest(), expected))
    }

    fun verified(context: Context): File {
        check(supported())
        val file = location(context)
        verifySaved(file)
        return file
    }

    // Android may alias the app directory (/data/user/0 and /data/data).
    // Reject symlinks at the leaf and check the same descriptor we hash.
    private fun verifySaved(file: File) {
        val flags = OsConstants.O_RDONLY or OsConstants.O_NOFOLLOW or
            OsConstants.O_CLOEXEC or OsConstants.O_NONBLOCK
        val fd = Os.open(file.path, flags, 0)
        try {
            val stat = Os.fstat(fd)
            val writeBits = OsConstants.S_IWUSR or OsConstants.S_IWGRP or OsConstants.S_IWOTH
            check(OsConstants.S_ISREG(stat.st_mode) && (stat.st_mode and writeBits) == 0)
            check(stat.st_size == SIZE)
            // On Android FileInputStream(FileDescriptor) borrows the descriptor.
            FileInputStream(fd).use { verify(it) }
        } finally {
            Os.close(fd)
        }
    }

    fun install(context: Context, input: InputStream) {
        check(supported())
        val target = location(context)
        val tmp = File.createTempFile("engine-", ".tmp", context.noBackupFilesDir)
        try {
            FileOutputStream(tmp).use { out ->
                Os.fchmod(out.fd, OsConstants.S_IRUSR)
                EngineArchive.read(input) { verify(it, out) }
                out.fd.sync()
            }
            verifySaved(tmp)
            Os.rename(tmp.path, target.path)
        } finally {
            tmp.delete()
        }
    }
}

/** No path comes from Dart or the document's name. Import never starts the worker. */
internal class EnginePicker(private val activity: Activity) {
    private var channel: MethodChannel? = null
    private var waiting: MethodChannel.Result? = null

    fun register(messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, "dev.petalnet.loom/engine_file").also { bridge ->
            bridge.setMethodCallHandler { call, response ->
                when (call.method) {
                    "status" -> io.execute {
                        val status = if (!EngineFile.supported()) "unsupported" else try {
                            EngineFile.verified(activity.applicationContext)
                            "ready"
                        } catch (e: ErrnoException) {
                            if (e.errno == OsConstants.ENOENT) "missing" else "unreadable"
                        } catch (_: IllegalArgumentException) {
                            "mismatch"
                        } catch (_: IllegalStateException) {
                            "unsafe"
                        } catch (_: Exception) {
                            "unreadable"
                        }
                        response.success(status)
                    }
                    "import" -> {
                        if (waiting != null || !EngineFile.supported()) {
                            response.error("unavailable", null, null)
                            return@setMethodCallHandler
                        }
                        waiting = response
                        try {
                            activity.startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                                addCategory(Intent.CATEGORY_OPENABLE)
                                putExtra(Intent.EXTRA_LOCAL_ONLY, true)
                                type = "*/*"
                            }, REQUEST)
                        } catch (_: Exception) {
                            waiting = null
                            response.error("picker_unavailable", null, null)
                        }
                    }
                    else -> response.notImplemented()
                }
            }
        }
    }

    fun onActivityResult(code: Int, result: Int, data: Intent?): Boolean {
        if (code != REQUEST) return false
        val reply = waiting ?: return true
        waiting = null
        val uri = data?.data
        if (result != Activity.RESULT_OK || uri == null) {
            reply.success(false)
            return true
        }
        val context = activity.applicationContext
        io.execute {
            try {
                require(uri.scheme == "content")
                requireNotNull(context.contentResolver.openInputStream(uri)).use {
                    EngineFile.install(context, it)
                }
                reply.success(true)
            } catch (e: ImportProblem) {
                reply.error(e.code, null, null)
            } catch (_: IllegalArgumentException) {
                reply.error("wrong_engine", null, null)
            } catch (_: Exception) {
                reply.error("engine_unavailable", null, null)
            }
        }
        return true
    }

    fun detach() {
        channel?.setMethodCallHandler(null)
        channel = null
        waiting?.success(false)
        waiting = null
    }

    companion object {
        private const val REQUEST = 6149
        private val io = Executors.newSingleThreadExecutor()
    }
}
