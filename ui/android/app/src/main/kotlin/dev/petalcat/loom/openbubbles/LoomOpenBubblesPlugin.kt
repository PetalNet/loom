package dev.petalcat.loom.openbubbles

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors
import uniffi.rust_lib_bluebubbles.setupKeystore

/** Private engine adapter. Loading this plugin does not start Apple services. */
class LoomOpenBubblesPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private var channel: MethodChannel? = null
    private lateinit var context: Context
    private val main = Handler(Looper.getMainLooper())

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, "dev.petalcat.loom/openbubbles")
            .also { it.setMethodCallHandler(this) }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
        // Native Keystore is an upstream process singleton. It must outlive a
        // Flutter engine reattachment; dropping its callbacks would be unsafe.
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "alertsIncoming" || call.method == "alertsBackgroundEnabled") {
            NativeSession.worker.execute {
                val posted = runCatching {
                    check(dev.petalcat.loom.bridges.openbubbles.OpenBubblesBroker.isWorkerProcess(context))
                    if (call.method == "alertsBackgroundEnabled") IMessageAlerts.backgroundEnabled(context)
                    else IMessageAlerts.run(context, call)
                }.getOrDefault(false)
                main.post { result.success(posted) }
            }
            return
        }
        if (call.method.startsWith("history") || call.method.startsWith("media")) {
            NativeSession.worker.execute {
                try {
                    check(dev.petalcat.loom.bridges.openbubbles.OpenBubblesBroker.isWorkerProcess(context))
                    val value = NativeSession.history(call)
                    main.post { result.success(value) }
                } catch (_: Exception) {
                    main.post { result.error("history_unavailable", "Cannot access staged history.", null) }
                }
            }
            return
        }
        if (call.method == "verifiedEngine") {
            NativeSession.worker.execute {
                try {
                    check(dev.petalcat.loom.bridges.openbubbles.OpenBubblesBroker.isWorkerProcess(context))
                    val file = dev.petalnet.loom_ui_shell.EngineFile.verified(context)
                    System.setProperty("uniffi.component.rust_lib_bluebubbles.libraryOverride", file.path)
                    main.post { result.success(file.path) }
                } catch (_: Exception) {
                    main.post { result.error("engine_required", "Import a compatible OpenBubbles engine.", null) }
                }
            }
            return
        }
        if (call.method != "initializeKeystore") {
            result.notImplemented()
            return
        }
        val aliases = try {
            EngineKeyAliases(call.argument<String>("instanceId") ?: "")
        } catch (_: IllegalArgumentException) {
            result.error("invalid_instance", "Choose a valid local connection.", null)
            return
        }
        NativeSession.worker.execute {
            try {
                val path = NativeSession.initialize(context, aliases)
                main.post { result.success(path) }
            } catch (_: InstanceInUse) {
                main.post {
                    result.error("engine_instance_in_use", "Another local iMessage connection is active.", null)
                }
            } catch (_: LinkageError) {
                NativeSession.failed = true
                main.post {
                    result.error("engine_incompatible", "This engine does not match the private build.", null)
                }
            } catch (_: Exception) {
                NativeSession.failed = true
                main.post {
                    result.error("engine_keystore_unavailable", "The local iMessage key store could not be opened.", null)
                }
            }
        }
    }
}

private class InstanceInUse : Exception()

private object NativeSession {
    val worker = Executors.newSingleThreadExecutor { task ->
        Thread(task, "loom-openbubbles-keystore").apply { isDaemon = true }
    }
    var failed = false
    private var instance: String? = null
    private var statePath: String? = null
    private var keystore: AndroidNativeKeystore? = null

    fun history(call: MethodCall): Any? {
        check(!failed)
        val directory = File(checkNotNull(statePath))
        return if (call.method.startsWith("media")) LiveMediaStore(directory, call).run()
        else HistoryJournalStore(directory, call).run()
    }

    // Only the single worker accesses this state. A partial upstream singleton
    // initialization cannot be retried safely; it requires a process restart.
    fun initialize(context: Context, aliases: EngineKeyAliases): String {
        check(!failed)
        if (instance != null && instance != aliases.instanceId) throw InstanceInUse()
        statePath?.let { return it }
        val root = File(context.noBackupFilesDir, "local-bridges/openbubbles").canonicalFile
        val directory = File(root, aliases.instanceId)
        check(directory.canonicalFile.parentFile == root)
        check(directory.mkdirs() || directory.isDirectory)
        check(directory.setReadable(false, false) && directory.setReadable(true, true))
        check(directory.setWritable(false, false) && directory.setWritable(true, true))
        check(directory.setExecutable(false, false) && directory.setExecutable(true, true))
        val keys = AndroidNativeKeystore(context, aliases)
        // Exact upstream UniFFI binding checks all ABI checksums before it calls
        // Rust. No Apple account, hardware import, logger or push connection here.
        setupKeystore(directory.path, keys)
        keystore = keys
        instance = aliases.instanceId
        statePath = directory.path
        return directory.path
    }
}
