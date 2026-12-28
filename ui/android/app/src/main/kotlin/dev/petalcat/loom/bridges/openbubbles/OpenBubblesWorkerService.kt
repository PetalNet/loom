package dev.petalcat.loom.bridges.openbubbles

import android.app.Service
import android.content.Intent
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import android.os.Process
import dev.petalnet.loom_ui_shell.CrashReport
import dev.petalnet.loom_ui_shell.FaultSpool
import dev.petalcat.loom.openbubbles.LoomOpenBubblesPlugin
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.UUID

/** Only this child process owns original FRB/UniFFI handles. It never initializes Loom's core. */
class OpenBubblesWorkerService : Service() {
    private val main = Handler(Looper.getMainLooper())
    private val receiver = Messenger(Handler(Looper.getMainLooper()) { message -> receive(message); true })
    private val pipes = WorkerPipes(main)
    private var peer: Messenger? = null
    private var peerDeath: IBinder.DeathRecipient? = null
    private var session: String? = null
    private var engine: FlutterEngine? = null
    private var channel: MethodChannel? = null
    private var ready = false
    private var stopping = false
    private var failed = false
    private val incoming = WorkerAdmission()
    private val requestTimers = mutableMapOf<String, Runnable>()
    private data class CoreCall(val result: MethodChannel.Result, val timer: Runnable)
    private val coreCalls = LinkedHashMap<String, CoreCall>()

    override fun onCreate() {
        super.onCreate()
        check(OpenBubblesBroker.isWorkerProcess(this)) { "worker_process_required" }
    }

    override fun onBind(intent: Intent): IBinder = receiver.binder

    private fun receive(message: Message) {
        if (message.sendingUid != Process.myUid()) { WorkerPipes.discard(message); return }
        val epoch = message.data.getString(WorkerProtocol.SESSION)
        if (message.what == WorkerProtocol.HELLO) {
            hello(message, epoch)
            return
        }
        if (epoch == null || epoch != session) { WorkerPipes.discard(message); return }
        when (message.what) {
            WorkerProtocol.STOP -> stopAdmission(epoch)
            WorkerProtocol.TERMINATE -> if (stopping) terminateOwnedProcess()
            WorkerProtocol.REQUEST -> receiveRequest(message, epoch)
            WorkerProtocol.CORE_RESPONSE -> {
                val id = message.data.getString(WorkerProtocol.ID)
                if (id == null || !coreCalls.containsKey(id)) { WorkerPipes.discard(message); return }
                val isError = message.arg1 != 0
                pipes.receive(message, id) { value ->
                    if (isError) finishCore(id, null, "worker_core_failed")
                    else finishCore(id, value.getOrNull(), if (value.isFailure) "worker_pipe_failed" else null)
                }
            }
            else -> WorkerPipes.discard(message)
        }
    }

    private fun hello(message: Message, epoch: String?) {
        if (!WorkerFrames.validId(epoch) || message.replyTo == null) return
        // A new owner cannot take over a live process, including after an isolate detaches.
        if (session != null && (session != epoch || peer?.binder != message.replyTo.binder)) return
        if (session == null) {
            session = epoch
            peer = message.replyTo
            val death = IBinder.DeathRecipient { main.post { terminateOwnedProcess() } }
            peerDeath = death
            try { peer!!.binder.linkToDeath(death, 0) }
            catch (_: Exception) { terminateOwnedProcess(); return }
        }
        if (message.data.getBoolean(WorkerProtocol.START) && !stopping) startEngine()
        if (ready) sendReady()
    }

    private fun startEngine() {
        if (engine != null || stopping) return
        try {
            val loader = FlutterInjector.instance().flutterLoader()
            loader.startInitialization(applicationContext)
            loader.ensureInitializationComplete(applicationContext, null)
            // This process must never auto-register the main Loom storage/core
            // plugins. Only the original engine's inert platform channel belongs here.
            val owned = FlutterEngine(applicationContext, null, false)
            owned.plugins.add(LoomOpenBubblesPlugin())
            engine = owned
            channel = MethodChannel(owned.dartExecutor.binaryMessenger, WorkerProtocol.CHANNEL).also {
                it.setMethodCallHandler(::fromDart)
            }
            owned.dartExecutor.executeDartEntrypoint(
                DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "openBubblesWorkerMain"),
            )
        } catch (error: Exception) {
            // Classes and lines only, for an opted-in report (#96).
            val version = packageManager.getPackageInfo(packageName, 0).versionName ?: "dev"
            FaultSpool.keep(filesDir, CrashReport.java(error, version, "openbubbles").toString())
            // No account or native diagnostics cross this boundary. Process death tells the
            // broker that this owner failed, without reusing a partially initialized runtime.
            terminateOwnedProcess()
        }
    }

    private fun fromDart(call: MethodCall, result: MethodChannel.Result) {
        // Heard even while stopping: the app sends it later, if reports are on.
        if (call.method == "fault") {
            FaultSpool.keep(filesDir, call.arguments as? String)
            result.success(null)
            return
        }
        if (stopping || failed) { result.error("worker_stopping", "Local connection needs to restart.", null); return }
        when (call.method) {
            "ready" -> {
                ready = true
                result.success(null)
                sendReady()
            }
            "core" -> {
                val payload = call.arguments as? String
                val target = peer
                val epoch = session
                if (payload == null || payload.length > WorkerFrames.MAX_BYTES || target == null || epoch == null ||
                    coreCalls.size >= WorkerFrames.MAX_PENDING) {
                    result.error("worker_core_unavailable", "Local storage is unavailable.", null)
                    return
                }
                val id = UUID.randomUUID().toString()
                val timer = Runnable { finishCore(id, null, "worker_core_timeout") }
                coreCalls[id] = CoreCall(result, timer)
                main.postDelayed(timer, WorkerFrames.DEFAULT_TIMEOUT_MS)
                pipes.send(target, WorkerProtocol.CORE, epoch, id, payload) { finishCore(id, null, "worker_pipe_failed") }
            }
            else -> result.notImplemented()
        }
    }

    private fun receiveRequest(message: Message, epoch: String) {
        val id = message.data.getString(WorkerProtocol.ID)
        if (stopping || failed || !ready || id == null || !incoming.admit(id)) { WorkerPipes.discard(message); return }
        val timer = Runnable { reply(epoch, id, null, "worker_request_timeout") }
        requestTimers[id] = timer
        main.postDelayed(timer, WorkerFrames.MAX_TIMEOUT_MS)
        pipes.receive(message, id) { payload ->
            if (epoch != session || !incoming.contains(id)) return@receive
            val value = payload.getOrNull()
            val target = channel
            if (value == null || target == null || stopping) { reply(epoch, id, null, "worker_unavailable"); return@receive }
            target.invokeMethod("request", value, object : MethodChannel.Result {
                override fun success(result: Any?) {
                    if (result is String && result.length <= WorkerFrames.MAX_BYTES) reply(epoch, id, result, null)
                    else reply(epoch, id, null, "worker_invalid_response")
                }
                override fun error(code: String, message: String?, details: Any?) {
                    reply(epoch, id, null, "worker_request_failed")
                }
                override fun notImplemented() { reply(epoch, id, null, "worker_command_unsupported") }
            })
        }
    }

    private fun reply(epoch: String, id: String, payload: String?, error: String?) {
        if (epoch != session || !incoming.finish(id)) return
        requestTimers.remove(id)?.let { main.removeCallbacks(it) }
        pipes.cancel(id)
        val target = peer ?: return
        pipes.send(target, WorkerProtocol.RESPONSE, epoch, id, payload ?: error ?: "worker_request_failed", error != null) { }
        if (error == "worker_request_timeout") failed = true
    }

    private fun finishCore(id: String, payload: String?, error: String?) {
        val pending = coreCalls.remove(id) ?: return
        main.removeCallbacks(pending.timer)
        pipes.cancel(id)
        if (error == null && payload != null) pending.result.success(payload)
        else pending.result.error(error ?: "worker_core_failed", "Local storage request did not complete.", null)
        if (error == "worker_core_timeout") failed = true
    }

    private fun sendReady() {
        val epoch = session ?: return
        try { peer?.send(WorkerProtocol.control(WorkerProtocol.READY, epoch).apply { arg2 = Process.myPid() }) }
        catch (_: Exception) { terminateOwnedProcess() }
    }

    private fun stopAdmission(epoch: String) {
        stopping = true
        ready = false
        incoming.clear()
        requestTimers.values.forEach { main.removeCallbacks(it) }; requestTimers.clear()
        coreCalls.keys.toList().forEach { finishCore(it, null, "worker_stopping") }
        pipes.close()
        // The original close functions do not join their tasks. Keep their engine/callbacks
        // alive until the broker terminates this exact process after receiving this ack.
        try { peer?.send(WorkerProtocol.control(WorkerProtocol.STOPPED, epoch).apply { arg2 = Process.myPid() }) }
        catch (_: Exception) { terminateOwnedProcess() }
    }

    private fun terminateOwnedProcess() {
        if (OpenBubblesBroker.isWorkerProcess(this)) Process.killProcess(Process.myPid())
    }

    override fun onDestroy() {
        // A bound service unexpectedly destroyed must not leave the original native runtime
        // running without its owner. No other application process can enter this branch.
        pipes.close()
        super.onDestroy()
        terminateOwnedProcess()
    }
}
