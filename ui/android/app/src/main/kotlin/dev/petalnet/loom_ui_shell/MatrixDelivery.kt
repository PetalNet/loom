package dev.petalnet.loom_ui_shell

import android.app.Activity
import android.app.Application
import android.content.Context
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.UserManager
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.CompletableFuture

/**
 * Main-process Flutter engine for background Matrix delivery. The platform
 * stores an opaque account fingerprint only. Dart must verify this against
 * its current account before requesting sync or publishing a notification.
 */
internal class MatrixDelivery private constructor(private val app: Context) {
    private class Screen(val activity: Activity, val channel: MethodChannel) : Application.ActivityLifecycleCallbacks {
        var resumed = false
        override fun onActivityResumed(a: Activity) {
            if (a !== activity) return
            resumed = true
            // Recover a previously enabled connection if Android deferred the
            // boot broadcast. Never request a permission on resume.
            resume(a.applicationContext)
        }
        override fun onActivityPaused(a: Activity) { if (a === activity) resumed = false }
        override fun onActivityDestroyed(a: Activity) { if (a === activity) resumed = false }
        override fun onActivityCreated(a: Activity, state: Bundle?) {}
        override fun onActivityStarted(a: Activity) {}
        override fun onActivityStopped(a: Activity) {}
        override fun onActivitySaveInstanceState(a: Activity, state: Bundle) {}
    }

    companion object : DeliveryConnection {
        private const val CHANNEL = "dev.petalnet.loom/matrix_delivery"
        private val main = Handler(Looper.getMainLooper())
        private val screens = mutableMapOf<FlutterEngine, Screen>()
        private val validScope = Regex("[0-9a-f]{32,64}")
        private var active: MatrixDelivery? = null
        private var pending: CompletableFuture<Boolean>? = null
        // Set when background delivery stopped due to offline startup timeout
        // or transient failure so NetworkMonitor restarts it when connectivity
        // returns.
        private var needsNetworkRecovery = false

        fun needsRecovery(): Boolean = needsNetworkRecovery

        fun onNetworkRestored(app: Context) {
            if (active == null && pending == null && needsNetworkRecovery && enabled(app)) {
                start(app)
            }
        }

        private fun foreground() = screens.values.any { it.resumed && !it.activity.isFinishing }
        private fun preferences(context: Context) =
            context.getSharedPreferences("loom_matrix_delivery", Context.MODE_PRIVATE)
        private fun preference(context: Context) = with(preferences(context)) {
            MatrixDeliveryPreference(
                getString("scope", null)?.takeIf { it.matches(validScope) },
                getBoolean("disabled", false),
                getBoolean("pinned", false),
            )
        }

        private fun save(context: Context, value: MatrixDeliveryPreference) =
            preferences(context).edit().putString("scope", value.scope)
                .putBoolean("disabled", value.disabled).putBoolean("pinned", value.pinned).commit()

        private fun scope(context: Context): String? = runCatching {
            preference(context).takeUnless { it.disabled }?.scope
        }.getOrNull()

        // Android still requires startForeground and its ongoing notification
        // when message alerts are blocked. Alert permission only controls display.
        private fun allowed(context: Context): Boolean = runCatching {
            context.getSystemService(UserManager::class.java).isUserUnlocked && DeliveryService.globalEnabled(context)
        }.getOrDefault(false)

        private fun status(context: Context): Map<String, Any?> {
            val saved = scope(context)
            val current = active
            val running = current != null && !current.closing && current.engine != null &&
                current.account == saved && saved != null
            return mapOf(
                "enabled" to (saved != null),
                "pinned" to preference(context).pinned,
                "disabled" to preference(context).disabled,
                "running" to running,
                "ready" to (running && current.state == "connected"),
                "state" to (current?.state ?: if (pending != null) "starting" else "stopped"),
                "scope" to saved,
                "foregroundStartAllowed" to (foreground() && allowed(context)),
            )
        }

        fun register(activity: Activity, engine: FlutterEngine) {
            detach(engine)
            val app = activity.applicationContext
            val channel = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
            val screen = Screen(activity, channel)
            screens[engine] = screen
            activity.application.registerActivityLifecycleCallbacks(screen)
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "status" -> result.success(status(app))
                    "globalEnabled" -> result.success(DeliveryService.globalEnabled(app))
                    "setGlobalEnabled" -> {
                        val enabled = call.arguments as? Boolean
                        val saved = enabled != null && runCatching {
                            BackgroundDeliveryGate(app.noBackupFilesDir).setEnabled(enabled)
                        }.getOrDefault(false)
                        if (enabled == false && saved) {
                            needsNetworkRecovery = false
                            stopDelivery().whenComplete { _, _ ->
                                NetworkMonitor.maybeStop()
                                result.success(true)
                            }
                        } else {
                            result.success(saved)
                        }
                    }
                    "foregroundStartAllowed" -> result.success(foreground() && allowed(app))
                    "enable", "autoEnable", "autoPush", "battery", "batteryPush" -> {
                        val requested = call.arguments as? String
                        if (requested == null || !requested.matches(validScope) || !foreground() ||
                            !allowed(app) || active?.closing == true) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        val current = preference(app)
                        val next = current.enroll(
                            requested, automatic = call.method.startsWith("auto"),
                            push = call.method.endsWith("Push"), battery = call.method.startsWith("battery"),
                        )
                        if (next == null || (current != next && !save(app, next))) {
                            result.success(false)
                        } else if (next.scope == null) {
                            needsNetworkRecovery = false
                            stopDelivery().whenComplete { _, _ ->
                                NetworkMonitor.maybeStop()
                                result.success(true)
                            }
                        } else {
                            // Keep enrollment on transient start failure so resume
                            // can retry. Concurrent callers join the same start.
                            start(app).whenComplete { success, _ ->
                                result.success(success == true && scope(app) == requested)
                            }
                        }
                    }
                    "disable", "signOut" -> {
                        if (call.method == "signOut") ScheduledWake.signOut(app)
                        needsNetworkRecovery = false
                        val cleared = save(app, preference(app).stop(signOut = call.method == "signOut"))
                        stopDelivery().whenComplete { _, _ ->
                            NetworkMonitor.maybeStop()
                            result.success(cleared)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        }

        fun detach(engine: FlutterEngine) {
            val screen = screens.remove(engine) ?: return
            screen.activity.application.unregisterActivityLifecycleCallbacks(screen)
            screen.channel.setMethodCallHandler(null)
        }

        private fun resume(app: Context) {
            if (enabled(app)) start(app)
        }

        override val key = "matrix"
        override val attached get() = active != null
        override fun enabled(context: Context) = allowed(context) && scope(context) != null

        override fun attach(app: Context, restored: Boolean) {
            if (active != null) return
            val delivery = MatrixDelivery(app)
            active = delivery
            try {
                delivery.launch()
                completeStart(true)
            } catch (_: Exception) {
                completeStart(false)
                delivery.close()
            }
        }

        override fun lost() {
            completeStart(false)
            active?.dispose()
        }

        private fun stopDelivery(): CompletableFuture<Unit> {
            completeStart(false)
            return active?.close() ?: CompletableFuture.completedFuture(Unit)
        }

        private fun completeStart(success: Boolean) {
            val old = pending
            pending = null
            old?.complete(success)
        }

        private fun start(app: Context): CompletableFuture<Boolean> {
            pending?.let { return it }
            active?.let { return CompletableFuture.completedFuture(it.authorized() && it.engine != null) }
            val result = CompletableFuture<Boolean>()
            pending = result
            try {
                DeliveryService.start(app, this)
                main.postDelayed({ if (pending === result) completeStart(false) }, 8_000L)
            } catch (_: Exception) {
                completeStart(false)
            }
            return result
        }
    }

    private val account = scope(app)
    private var state = "starting"
    private var engine: FlutterEngine? = null
    private var channel: MethodChannel? = null
    private var startupTimeout: Runnable? = null
    private var closing = false
    private val closed = CompletableFuture<Unit>()
    private fun authorized() = !closing && account != null && account == scope(app) && allowed(app)
    private val checkAuthorization = object : Runnable {
        override fun run() {
            if (!authorized()) close()
            else main.postDelayed(this, 30_000)
        }
    }

    private fun launch() {
        check(authorized())
        // Default engine creation registers generated plugins in this process.
        val worker = FlutterEngine(app)
        engine = worker
        channel = MethodChannel(worker.dartExecutor.binaryMessenger, CHANNEL).also { endpoint ->
            endpoint.setMethodCallHandler { call, result ->
                if (!authorized()) {
                    result.error("delivery_stopped", "Delivery stopped.", null)
                    main.post { close() }
                } else when (call.method) {
                    "ready" -> result.success(account)
                    "foreground" -> result.success(foreground())
                    "report" -> {
                        val next = call.arguments as? String
                        if (next !in setOf("connected", "offline", "failed", "signedOut")) {
                            result.success(false)
                        } else {
                            if (next == "signedOut" && scope(app) == account) {
                                preferences(app).edit().remove("scope").commit()
                            }
                            result.success(true)
                            if (next == "signedOut") {
                                needsNetworkRecovery = false
                                main.post { close() }
                            } else if (next == "failed") {
                                if (authorized()) {
                                    needsNetworkRecovery = true
                                    NetworkMonitor.ensureStarted(app)
                                }
                                main.post { close() }
                            } else {
                                needsNetworkRecovery = false
                                state = checkNotNull(next)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        }
        NetworkMonitor.attach(app, worker)
        worker.dartExecutor.executeDartEntrypoint(
            DartExecutor.DartEntrypoint.createDefault(), listOf("--loom-matrix-delivery"),
        )
        main.postDelayed(checkAuthorization, 30_000)
        val timeout = Runnable {
            if (engine === worker && state == "starting") {
                if (authorized()) {
                    needsNetworkRecovery = true
                    NetworkMonitor.ensureStarted(app)
                }
                close()
            }
        }
        startupTimeout = timeout
        main.postDelayed(timeout, 90_000)
    }

    private fun close(): CompletableFuture<Unit> {
        if (closing) return closed
        closing = true
        state = "stopping"
        main.removeCallbacks(checkAuthorization)
        startupTimeout?.let { main.removeCallbacks(it) }
        startupTimeout = null
        val endpoint = channel
        if (endpoint == null) finish()
        else {
            main.postDelayed({ finish() }, 8_000)
            try {
                endpoint.invokeMethod("shutdown", null, object : MethodChannel.Result {
                    override fun success(result: Any?) = finish()
                    override fun error(code: String, message: String?, details: Any?) = finish()
                    override fun notImplemented() = finish()
                })
            } catch (_: Exception) { finish() }
        }
        return closed
    }

    private fun finish() {
        if (closed.isDone) return
        dispose()
        DeliveryService.release()
    }

    private fun dispose() {
        closing = true
        main.removeCallbacks(checkAuthorization)
        startupTimeout?.let { main.removeCallbacks(it) }
        startupTimeout = null
        channel?.setMethodCallHandler(null)
        channel = null
        val worker = engine
        engine = null
        if (worker != null) {
            NetworkMonitor.detach(worker)
            runCatching { worker.destroy() }
        }
        if (active === this) active = null
        NetworkMonitor.maybeStop()
        closed.complete(Unit)
    }
}
