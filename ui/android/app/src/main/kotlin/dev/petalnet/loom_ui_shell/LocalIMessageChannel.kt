package dev.petalnet.loom_ui_shell

import android.app.Activity
import android.content.Context
import android.os.Handler
import android.os.Looper
import dev.petalcat.loom.bridges.openbubbles.OpenBubblesBroker
import dev.petalcat.loom.openbubbles.IMessageAlerts
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import java.util.concurrent.CompletableFuture
import java.util.concurrent.Executors
import org.json.JSONObject

class LocalIMessageChannel(private val activity: Activity) {
    // One broker per application, including activity recreation. No references
    // to the old Activity are retained by the worker between requests.
    companion object {
        private var broker: OpenBubblesBroker? = null
        private val io = Executors.newSingleThreadExecutor()
        private var history: LiveHistory? = null
        private var refreshRequired = false // Confined to io.
        private val main = Handler(Looper.getMainLooper())

        private var attached = 0

        // Main-thread only. Boot, sticky restarts and all Flutter activities
        // must own one broker and serialize writes through one snapshot store.
        internal fun shared(app: Context): OpenBubblesBroker {
            check(Looper.myLooper() == Looper.getMainLooper())
            return broker ?: OpenBubblesBroker(app).also { created ->
                created.setCoreHandler {
                    CompletableFuture<String>().apply {
                        completeExceptionally(IllegalStateException("unsupported"))
                    }
                }
                created.setPersistenceHandler { response -> persist(app, created, response) }
                created.setDisconnectHandler { _, _ -> io.execute { history?.disconnect() } }
                broker = created
            }
        }

        internal fun releaseIfUnused(owner: OpenBubblesBroker) {
            // Allow a replacement activity to attach during configuration changes.
            main.postDelayed({
                if (broker === owner && attached == 0 && !owner.backgroundRunning()) {
                    io.execute { history?.disconnect() }
                    owner.stop()
                }
            }, 2_000)
        }

        // Confined to io, after the worker process has ended. Unsaved rows
        // are dropped, never flushed.
        private fun erase(app: Context) {
            history = null
            refreshRequired = false
            IMessageAlerts.signedOut(app)
            eraseAppleLogin(app.noBackupFilesDir, KeyStore.getInstance("AndroidKeyStore").apply { load(null) })
        }

        // Serialized with ordinary UI requests. No Activity or Flutter engine
        // is retained while the user is away. This path only saves messages.
        private fun persist(app: Context, owner: OpenBubblesBroker, value: String) {
            io.execute {
                try {
                    val store = history ?: LiveHistory(AndroidLiveSnapshots(app)).also { history = it }
                    val state = JSONObject(store.merge("poll", value, false))
                    // A resumed activity may have missed more than the live
                    // worker window. Return the durable snapshot on next poll.
                    refreshRequired = true
                    main.post {
                        owner.observed(state.optBoolean("connected"), state.optBoolean("historyUnavailable"), state.renewingRegistration())
                    }
                } catch (_: Exception) {
                    history?.disconnect()
                    main.post { owner.observed(false, true) }
                }
            }
        }
    }
    private var channel: MethodChannel? = null

    fun register(flutterEngine: FlutterEngine) {
        if (channel == null) attached++
        var first = true // Confined to io. A new Flutter engine needs its own snapshot.
        val app = activity.applicationContext
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger,
            "dev.petalnet.loom/local_imessage").also { endpoint ->
            endpoint.setMethodCallHandler { call, result ->
                if (call.method == "backgroundRunning") {
                    result.success(broker?.backgroundRunning() == true)
                    return@setMethodCallHandler
                }
                if (call.method == "setBackground") {
                    val enabled = call.arguments as? Boolean
                    val owner = broker
                    if (enabled == null || owner == null) result.success(false)
                    else owner.background(enabled).whenComplete { running, error ->
                        result.success(error == null && running == true)
                    }
                    return@setMethodCallHandler
                }
                if (call.method == "hasData") {
                    // Looks at names only. Never starts the worker.
                    io.execute {
                        val found = runCatching { hasAppleData(app.noBackupFilesDir) }
                        activity.runOnUiThread {
                            found.fold(result::success) { result.error("unreadable", null, null) }
                        }
                    }
                    return@setMethodCallHandler
                }
                if (call.method == "repeat") {
                    // What takes the messages in has missed some.
                    io.execute {
                        refreshRequired = true
                        activity.runOnUiThread { result.success(null) }
                    }
                    return@setMethodCallHandler
                }
                if (call.method == "chatKey") {
                    // On the same thread as the erase, so neither gets between
                    // the other's steps.
                    io.execute {
                        val key = runCatching {
                            ChatKey(app.noBackupFilesDir, {
                                KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
                            }).get()
                        }
                        activity.runOnUiThread {
                            key.fold(result::success) { result.error("unreadable", null, null) }
                        }
                    }
                    return@setMethodCallHandler
                }
                if (call.method == "signOut") {
                    // Signing out of Loom covers iMessage. Success means the
                    // worker is gone and nothing of the login is left here.
                    val owner = broker
                    owner?.background(false)
                    (owner?.stop() ?: CompletableFuture.completedFuture(Unit)).whenComplete { _, failure ->
                        if (failure != null) {
                            activity.runOnUiThread { result.error("worker_unavailable", null, null) }
                        } else io.execute {
                            val erased = runCatching { erase(app) }.isSuccess
                            activity.runOnUiThread {
                                if (erased) result.success(true) else result.error("erase_failed", null, null)
                            }
                        }
                    }
                    return@setMethodCallHandler
                }
                val payload = call.arguments as? String
                if (call.method != "request" || payload == null || payload.length > 65536) {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val type = try {
                    JSONObject(payload).getString("type")
                } catch (_: Exception) {
                    result.error("invalid_request", null, null)
                    return@setMethodCallHandler
                }
                val owner = shared(app)
                if (type == "stop") owner.background(false)
                owner.request(payload, 120000L).whenComplete { value, failure ->
                    if (type == "stop" || failure != null) {
                        io.execute { history?.disconnect() }
                        // Release only after the broker observes termination.
                        // Never submit an ambiguous request a second time.
                        owner.stop().whenComplete { _, stopFailure ->
                            activity.runOnUiThread {
                                if (stopFailure != null || failure != null) {
                                    result.error("worker_unavailable", null, null)
                                } else result.success(value)
                            }
                        }
                    } else if (type == "blob" || type == "typing" || type == "read") {
                        // Transfer chunks and control signals are ephemeral, never session snapshots.
                        activity.runOnUiThread { result.success(value) }
                    } else io.execute {
                        try {
                            val store = history ?: LiveHistory(AndroidLiveSnapshots(app)).also { history = it }
                            val state = JSONObject(store.merge(type, value, first || refreshRequired))
                            if (state.optBoolean("historyRestored")) refreshRequired = false
                            val online = state.optBoolean("connected")
                            val unavailable = state.optBoolean("historyUnavailable")
                            val response = state.put("backgroundRunning", owner.backgroundRunning()).toString()
                            first = false
                            activity.runOnUiThread {
                                owner.observed(online, unavailable, state.renewingRegistration())
                                result.success(response)
                            }
                        } catch (_: Exception) {
                            history?.disconnect()
                            activity.runOnUiThread { result.error("worker_unavailable", null, null) }
                        }
                    }
                }
            }
        }
    }

    fun detach() {
        if (channel != null) {
            attached--
            broker?.let { releaseIfUnused(it) }
        }
        channel?.setMethodCallHandler(null)
        channel = null
    }
}
