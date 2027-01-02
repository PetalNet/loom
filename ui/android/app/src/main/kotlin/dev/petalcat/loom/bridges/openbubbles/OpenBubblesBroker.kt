package dev.petalcat.loom.bridges.openbubbles

import android.app.ActivityManager
import android.app.Application
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.os.Handler
import android.os.Build
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import android.os.Process
import android.os.SystemClock
import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants
import java.io.File
import java.util.UUID
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.CompletableFuture
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit

/** Main-process transport only. The caller owns registry generations and foreground service policy. */
class OpenBubblesBroker(context: Context) {
    private val context = context.applicationContext
    private val main = Handler(Looper.getMainLooper())
    private val receiver = Messenger(Handler(Looper.getMainLooper()) { message -> receive(message); true })
    private var pipes = WorkerPipes(main)
    private var session = UUID.randomUUID().toString()
    @Volatile private var coreEpoch = session
    @Volatile private var coreAllowed = true
    private var peer: Messenger? = null
    private var binding: ServiceConnection? = null
    private var death: IBinder.DeathRecipient? = null
    private var ready = false
    private var stopping = false
    private var failed = false
    private var failureReported = false
    private var deathReported = false
    private var workerPid: Int? = null
    private val ownership = WorkerOwnership()
    private var stopResult: CompletableFuture<Unit>? = null
    private var stopTimer: Runnable? = null
    private data class Pending(val future: CompletableFuture<String>, var payload: String?, val timer: Runnable)
    private val requests = LinkedHashMap<String, Pending>()
    private val incoming = WorkerAdmission()
    private val coreTimers = mutableMapOf<String, Runnable>()
    @Volatile private var coreHandler: ((String) -> CompletableFuture<String>)? = null
    @Volatile private var disconnectHandler: ((String, Boolean) -> Unit)? = null
    private val coreExecutor = ThreadPoolExecutor(
        1, 1, 0L, TimeUnit.MILLISECONDS, ArrayBlockingQueue(WorkerFrames.MAX_PENDING),
        { task -> Thread(task, "loom-ob-core").apply { isDaemon = true } },
        ThreadPoolExecutor.AbortPolicy(),
    )

    init { check(!isWorkerProcess(this.context)) { "worker_cannot_own_core" } }

    private var connected = false
    private var registrationPending = false
    internal val renewing get() = registrationPending && ready && !failed && !stopping
    private var storageError = false
    internal val online get() = connected && ready && !failed && !stopping
    internal fun restoreBackground(): CompletableFuture<String>? {
        if (stopping || failed || requests.isNotEmpty() || !backgroundRunning()) return null
        return request("""{"type":"restore_background"}""", WorkerFrames.MAX_TIMEOUT_MS)
    }
    internal fun saveBackground(value: String) { persist?.invoke(value) }

    private var lastActivity = 0L
    private var persist: ((String) -> Unit)? = null

    // The callback only receives a poll, never a pending command from Dart.
    fun setPersistenceHandler(handler: (String) -> Unit) { persist = handler }

    fun backgroundRunning(): Boolean = LocalMessaging.running(this)

    fun background(enabled: Boolean): CompletableFuture<Boolean> {
        if (!enabled) {
            LocalMessaging.stop(this)
            return CompletableFuture.completedFuture(false)
        }
        if (backgroundRunning()) return CompletableFuture.completedFuture(true)
        if (!connected || !ready || failed || stopping || peer?.binder?.isBinderAlive != true) {
            return CompletableFuture.completedFuture(false)
        }
        return LocalMessaging.start(context, this)
    }

    /** What the user must act on, if anything. */
    internal fun backgroundProblem(): String? =
        if (storageError) "Couldn’t save messages. Open Loom to check." else null

    fun observed(online: Boolean, unavailable: Boolean, renewing: Boolean = false) {
        if (!ready || failed || stopping) return
        registrationPending = renewing
        connected = online
        storageError = unavailable
        LocalMessaging.refresh(this)
    }

    internal fun persistIfIdle() {
        if (!ready || failed || stopping || !backgroundRunning() || requests.isNotEmpty() ||
            SystemClock.elapsedRealtime() - lastActivity < 5_000L) return
        val epoch = session
        request("""{"type":"poll"}""", WorkerFrames.MAX_TIMEOUT_MS).whenComplete { value, error ->
            if (session == epoch && !stopping && !failed && error == null && backgroundRunning()) {
                persist?.invoke(value)
            }
        }
    }

    /** Handler must validate schema, selected backend, instance and generation before any mutation. */
    fun setCoreHandler(handler: (String) -> CompletableFuture<String>) { coreHandler = handler }

    /** Report loss and any later upgrade to confirmed process death. Never restarts here. */
    fun setDisconnectHandler(handler: (String, Boolean) -> Unit) { disconnectHandler = handler }

    /** No automatic retry. Timeout/death can mean that the original engine already dispatched. */
    fun request(payload: String, timeoutMillis: Long = WorkerFrames.DEFAULT_TIMEOUT_MS): CompletableFuture<String> {
        val result = CompletableFuture<String>()
        if (payload.length > WorkerFrames.MAX_BYTES || timeoutMillis !in 1..WorkerFrames.MAX_TIMEOUT_MS) {
            result.completeExceptionally(failure("worker_invalid_request"))
            return result
        }
        main.post {
            if (stopping || failed || requests.size >= WorkerFrames.MAX_PENDING || coreHandler == null) {
                result.completeExceptionally(failure(if (stopping) "worker_stopping" else if (failed) "worker_restart_required" else "worker_unavailable"))
                return@post
            }
            lastActivity = SystemClock.elapsedRealtime()
            val id = UUID.randomUUID().toString()
            val timer = Runnable { finish(id, Result.failure(failure("worker_request_timeout"))) }
            requests[id] = Pending(result, payload, timer)
            main.postDelayed(timer, timeoutMillis)
            if (binding == null) bind()
            if (ready) sendRequest(id)
        }
        return result
    }

    /** Fence the registry before calling this. Completion means the worker process is gone. */
    fun stop(): CompletableFuture<Unit> = stopOwner(recovery = false)

    // A stopped runtime cannot restore itself. Retire its process first,
    // keeping the foreground service and its bounded attempt count. Never
    // cancel another command to do this or carry it over to a new owner.
    internal fun retireRuntime(): CompletableFuture<Unit> = stopOwner(recovery = true)

    private var retiring = false
    private fun stopOwner(recovery: Boolean): CompletableFuture<Unit> {
        val requestedEpoch = session
        val result = CompletableFuture<Unit>()
        main.post {
            if (recovery && (session != requestedEpoch || !backgroundRunning() || online || renewing ||
                    stopping || failed || requests.isNotEmpty())) {
                result.completeExceptionally(failure("worker_busy"))
                return@post
            }
            if (!recovery) LocalMessaging.stop(this)
            stopResult?.let { current ->
                current.whenComplete { _, error -> if (error == null) result.complete(Unit) else result.completeExceptionally(failure("worker_stop_failed")) }
                return@post
            }
            retiring = recovery
            stopping = true
            coreAllowed = false
            stopResult = result
            requests.keys.toList().forEach { finish(it, Result.failure(failure("worker_stopping"))) }
            coreTimers.values.forEach { main.removeCallbacks(it) }
            coreTimers.clear()
            incoming.clear()
            if (binding == null) { finishStop(); return@post }
            val epoch = session
            val timer = Runnable {
                if (session != epoch || stopResult !== result) return@Runnable
                // Without a stop acknowledgement, retain the bound owner for an explicit retry.
                retiring = false
                stopResult?.completeExceptionally(failure("worker_stop_timeout"))
                stopResult = null
                stopTimer = null
            }
            stopTimer = timer
            main.postDelayed(timer, WorkerFrames.DEFAULT_TIMEOUT_MS)
            sendStop()
        }
        return result
    }

    private fun bind() {
        val epoch = session
        val connection = object : ServiceConnection {
            override fun onServiceConnected(name: ComponentName, binder: IBinder) {
                if (binding !== this || session != epoch) return
                if (peer != null && peer?.binder != binder) {
                    reportFailure("worker_owner_changed")
                    return
                }
                val messenger = Messenger(binder)
                peer = messenger
                val recipient = IBinder.DeathRecipient { main.post {
                    if (peer?.binder == binder) lost(epoch, confirmedBinderDeath = true)
                } }
                death = recipient
                try {
                    binder.linkToDeath(recipient, 0)
                    ownership.admit()
                    messenger.send(WorkerProtocol.control(WorkerProtocol.HELLO, epoch, receiver).apply {
                        data.putBoolean(WorkerProtocol.START, !stopping)
                    })
                    if (stopping) sendStop()
                } catch (_: Exception) { lost(epoch) }
            }
            override fun onServiceDisconnected(name: ComponentName) { lost(epoch) }
            override fun onBindingDied(name: ComponentName) { lost(epoch) }
            override fun onNullBinding(name: ComponentName) { lost(epoch) }
        }
        binding = connection
        try {
            if (!context.bindService(Intent(context, OpenBubblesWorkerService::class.java), connection, Context.BIND_AUTO_CREATE)) {
                lost(epoch)
            }
        } catch (_: Exception) { lost(epoch) }
    }

    private fun receive(message: Message) {
        if (message.sendingUid != Process.myUid() || message.data.getString(WorkerProtocol.SESSION) != session) {
            WorkerPipes.discard(message); return
        }
        when (message.what) {
            WorkerProtocol.READY -> {
                if (!validWorkerPid(message.arg2)) { reportFailure("worker_identity_unverified"); return }
                workerPid = message.arg2
                if (stopping) { sendStop(); return }
                ready = true
                requests.keys.toList().forEach(::sendRequest)
            }
            WorkerProtocol.RESPONSE -> {
                val id = message.data.getString(WorkerProtocol.ID)
                if (id == null || !requests.containsKey(id)) { WorkerPipes.discard(message); return }
                val isError = message.arg1 != 0
                pipes.receive(message, id) { response ->
                    if (!isError) finish(id, response)
                    else {
                        finish(id, Result.failure(failure("worker_request_failed")))
                        reportFailure("worker_request_failed")
                    }
                }
            }
            WorkerProtocol.CORE -> receiveCore(message)
            WorkerProtocol.STOPPED -> {
                if (!stopping || stopResult == null || !validWorkerPid(message.arg2)) return
                workerPid = message.arg2
                // STOPPED acknowledges admission closure, not native joins. Exact process death
                // is the ownership boundary because the original library exposes no join API.
                // Reply to the same Binder rather than signaling an externally supplied PID:
                // the child performs its own guarded kill, eliminating PID reuse races.
                try { peer?.send(WorkerProtocol.control(WorkerProtocol.TERMINATE, session)) }
                catch (_: Exception) {
                    lost(session)
                }
                // Binder death, not this acknowledgement, completes Stop.
            }
            else -> WorkerPipes.discard(message)
        }
    }

    private fun sendRequest(id: String) {
        val target = peer ?: return
        val pending = requests[id] ?: return
        val payload = pending.payload ?: return
        pending.payload = null
        pipes.send(target, WorkerProtocol.REQUEST, session, id, payload) {
            finish(id, Result.failure(failure("worker_pipe_failed")))
        }
    }

    private fun receiveCore(message: Message) {
        val id = message.data.getString(WorkerProtocol.ID)
        if (stopping || failed || id == null || !incoming.admit(id)) { WorkerPipes.discard(message); return }
        val epoch = session
        val timer = Runnable { coreFinished(epoch, id, null, "worker_core_timeout") }
        coreTimers[id] = timer
        main.postDelayed(timer, WorkerFrames.DEFAULT_TIMEOUT_MS)
        pipes.receive(message, id) { payload ->
            if (session != epoch || !incoming.contains(id)) return@receive
            val value = payload.getOrNull()
            val handler = coreHandler
            if (value == null || handler == null) { coreFinished(epoch, id, null, "worker_core_unavailable"); return@receive }
            try {
                coreExecutor.execute {
                    try {
                        if (coreEpoch != epoch || !coreAllowed) {
                            main.post { coreFinished(epoch, id, null, "worker_stopping") }
                            return@execute
                        }
                        handler(value).whenComplete { answer, error ->
                            main.post { coreFinished(epoch, id, answer, if (error != null || answer == null) "worker_core_failed" else null) }
                        }
                    } catch (_: Exception) { main.post { coreFinished(epoch, id, null, "worker_core_failed") } }
                }
            } catch (_: Exception) { coreFinished(epoch, id, null, "worker_core_busy") }
        }
    }

    private fun coreFinished(epoch: String, id: String, answer: String?, error: String?) {
        if (session != epoch || !incoming.finish(id)) return
        coreTimers.remove(id)?.let { main.removeCallbacks(it) }
        pipes.cancel(id)
        val target = peer ?: return
        pipes.send(target, WorkerProtocol.CORE_RESPONSE, epoch, id,
            if (error != null) error else answer ?: "worker_core_failed", error != null) { }
        if (error == "worker_core_timeout") reportFailure(error)
    }

    private fun finish(id: String, response: Result<String>) {
        val pending = requests.remove(id) ?: return
        main.removeCallbacks(pending.timer)
        pipes.cancel(id)
        response.fold({ pending.future.complete(it) }, { pending.future.completeExceptionally(it) })
        if (response.exceptionOrNull()?.message in setOf("worker_request_timeout", "worker_pipe_failed")) {
            reportFailure("worker_request_unresolved")
        }
    }

    private fun sendStop() {
        try { peer?.send(WorkerProtocol.control(WorkerProtocol.STOP, session)) }
        catch (_: Exception) { lost(session) }
    }

    private fun lost(epoch: String, confirmedBinderDeath: Boolean = false) {
        if (epoch != session) return
        val binderAlive = if (confirmedBinderDeath) false else try { peer?.binder?.isBinderAlive } catch (_: Exception) { null }
        val processAlive = knownWorkerAlive()
        // isBinderAlive=false is also confirmed hosting-process death. The
        // ServiceConnection callback may reach us before DeathRecipient does.
        val deathConfirmed = WorkerOwnership.confirmsDeath(binderAlive, processAlive)
        val release = ownership.canRelease(binderAlive, processAlive)
        if (!release) {
            requests.keys.toList().forEach { finish(it, Result.failure(failure("worker_connection_lost"))) }
            reportFailure("worker_connection_lost")
            return
        }
        if (stopping) { finishStop(); return }
        requests.keys.toList().forEach { finish(it, Result.failure(failure("worker_died"))) }
        // Only a confirmed death or a never-admitted binding can get here.
        // Release the transport and all previous request IDs. Recovery may
        // only request a fresh, guarded restore, never replay a payload.
        val recover = backgroundRunning()
        resetTransport(keepService = recover)
        failed = false
        failureReported = false
        deathReported = false
        coreAllowed = true
        disconnectHandler?.invoke("worker_died", deathConfirmed)
        if (recover) LocalMessaging.refresh(this)
    }

    private fun finishStop() {
        val result = stopResult
        stopResult = null
        stopTimer?.let { main.removeCallbacks(it) }; stopTimer = null
        resetTransport(keepService = retiring && backgroundRunning())
        if (retiring) disconnectHandler?.invoke("worker_retired", true)
        retiring = false
        stopping = false
        failed = false
        failureReported = false
        deathReported = false
        coreAllowed = true
        result?.complete(Unit)
    }

    private fun reportFailure(code: String, deathConfirmed: Boolean = false) {
        if (stopping) return
        LocalMessaging.stop(this)
        failed = true
        coreAllowed = false
        if (failureReported && (!deathConfirmed || deathReported)) return
        failureReported = true
        deathReported = deathReported || deathConfirmed
        try { disconnectHandler?.invoke(code, deathConfirmed) } catch (_: Exception) { }
    }

    private fun resetTransport(keepService: Boolean = false) {
        if (!keepService) LocalMessaging.stop(this)
        connected = false
        registrationPending = false
        storageError = false
        ready = false
        death?.let { try { peer?.binder?.unlinkToDeath(it, 0) } catch (_: Exception) { } }
        death = null
        peer = null
        workerPid = null
        binding?.let { try { context.unbindService(it) } catch (_: Exception) { } }
        binding = null
        ownership.reset()
        pipes.close(); pipes = WorkerPipes(main)
        coreTimers.values.forEach { main.removeCallbacks(it) }; coreTimers.clear()
        incoming.clear()
        session = UUID.randomUUID().toString()
        coreEpoch = session
    }

    private fun validWorkerPid(pid: Int): Boolean = try {
        pid > 0 && pid != Process.myPid() &&
            context.getSystemService(ActivityManager::class.java).runningAppProcesses?.any {
                it.pid == pid && it.uid == Process.myUid() && it.processName == context.packageName + PROCESS_SUFFIX
            } == true
    } catch (_: Exception) { false }

    private fun knownWorkerAlive(): Boolean? {
        val pid = workerPid ?: return null
        return try {
            // Signal 0 only checks existence/permission. Absence from an ActivityManager
            // snapshot is not strong enough evidence to release a native owner.
            Os.kill(pid, 0)
            true
        } catch (error: ErrnoException) {
            if (error.errno == OsConstants.ESRCH) false else null
        } catch (_: Exception) { null }
    }

    companion object {
        private const val PROCESS_SUFFIX = ":openbubbles"
        fun isWorkerProcess(context: Context): Boolean {
            val name = if (Build.VERSION.SDK_INT >= 28) Application.getProcessName()
                else context.getSystemService(ActivityManager::class.java).runningAppProcesses
                    ?.firstOrNull { it.pid == Process.myPid() }?.processName
            val verified = name ?: try {
                File("/proc/self/cmdline").inputStream().use {
                    val bytes = ByteArray(256)
                    val count = it.read(bytes)
                    if (count <= 0) null else String(bytes, 0, count, Charsets.UTF_8).substringBefore('\u0000')
                }
            } catch (_: Exception) { null }
            check(!verified.isNullOrEmpty()) { "process_identity_unavailable" }
            return verified == context.packageName + PROCESS_SUFFIX
        }
        private fun failure(code: String) = IllegalStateException(code)
    }
}
