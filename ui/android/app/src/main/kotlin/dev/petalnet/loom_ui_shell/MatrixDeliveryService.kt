package dev.petalnet.loom_ui_shell

import android.app.Activity
import android.app.Application
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.UserManager
import android.provider.Settings
import android.util.AtomicFile
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.CompletableFuture

// A missing scope means no session has enrolled yet. Only an explicit user
// preference disables automatic enrollment, including after a fresh login.
internal data class MatrixDeliveryPreference(val scope: String?, val disabled: Boolean) {
    fun enroll(requested: String, automatic: Boolean): MatrixDeliveryPreference? {
        if (automatic && disabled) return null
        if (scope != null && scope != requested) return null
        return MatrixDeliveryPreference(requested, false)
    }

    fun stop(signOut: Boolean) = MatrixDeliveryPreference(null, disabled || !signOut)
}

// Only the UI process writes. The OpenBubbles worker and Matrix service read
// the presence of this marker directly, without process-local preference caches.
// Never rewrite an existing marker, so even legacy AtomicFile backups cannot
// briefly expose an enabled state during a repeated disable request.
internal class BackgroundDeliveryGate(private val directory: File) {
    private val marker = File(directory, "background-delivery-disabled")
    fun enabled() = directory.isDirectory && directory.canRead() && !marker.exists()

    fun setEnabled(value: Boolean): Boolean {
        if (!directory.isDirectory || !directory.canRead()) return false
        if (enabled() == value) return true
        val file = AtomicFile(marker)
        if (value) {
            file.delete()
        } else {
            val stream = file.startWrite()
            try {
                stream.write(1)
                file.finishWrite(stream)
            } catch (failure: Exception) {
                file.failWrite(stream)
                throw failure
            }
        }
        return enabled() == value
    }
}

// Android shows every foreground service and lets only the user hide it, by
// turning its channel off. The service keeps running.
internal fun hideNotice(context: Context, channel: String): Intent =
    if (Build.VERSION.SDK_INT >= 26) Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
        .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
        .putExtra(Settings.EXTRA_CHANNEL_ID, channel)
    else checkNotNull(context.packageManager.getLaunchIntentForPackage(context.packageName))

class MatrixDeliveryReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == Intent.ACTION_BOOT_COMPLETED || intent.action == Intent.ACTION_MY_PACKAGE_REPLACED) {
            MatrixDeliveryService.resume(context.applicationContext)
        }
    }
}

/**
 * Main-process Flutter engine for background Matrix delivery. The platform
 * stores an opaque account fingerprint only. Dart must verify this against
 * its current account before requesting sync or publishing a notification.
 */
class MatrixDeliveryService : Service() {
    private class Screen(val activity: Activity, val channel: MethodChannel) : Application.ActivityLifecycleCallbacks {
        var resumed = false
        override fun onActivityResumed(a: Activity) {
            if (a !== activity) return
            resumed = true
            // Recover a previously enabled service if Android deferred the
            // boot broadcast. Never request a permission on resume.
            MatrixDeliveryService.resume(a.applicationContext)
        }
        override fun onActivityPaused(a: Activity) { if (a === activity) resumed = false }
        override fun onActivityDestroyed(a: Activity) { if (a === activity) resumed = false }
        override fun onActivityCreated(a: Activity, state: Bundle?) {}
        override fun onActivityStarted(a: Activity) {}
        override fun onActivityStopped(a: Activity) {}
        override fun onActivitySaveInstanceState(a: Activity, state: Bundle) {}
    }

    companion object {
        private const val CHANNEL = "dev.petalnet.loom/matrix_delivery"
        private const val NOTICES = "loom_matrix_delivery"
        private const val ID = 0x4c4f4f4e
        private val main = Handler(Looper.getMainLooper())
        private val screens = mutableMapOf<FlutterEngine, Screen>()
        private val validScope = Regex("[0-9a-f]{32,64}")
        private var active: MatrixDeliveryService? = null
        private var pending: CompletableFuture<Boolean>? = null

        fun globalEnabled(context: Context): Boolean = runCatching {
            BackgroundDeliveryGate(context.noBackupFilesDir).enabled()
        }.getOrDefault(false)

        private fun foreground() = screens.values.any { it.resumed && !it.activity.isFinishing }
        private fun preferences(context: Context) =
            context.getSharedPreferences("loom_matrix_delivery", Context.MODE_PRIVATE)
        private fun preference(context: Context) = with(preferences(context)) {
            MatrixDeliveryPreference(
                getString("scope", null)?.takeIf { it.matches(validScope) },
                getBoolean("disabled", false),
            )
        }

        private fun save(context: Context, value: MatrixDeliveryPreference) =
            preferences(context).edit().putString("scope", value.scope)
                .putBoolean("disabled", value.disabled).commit()

        private fun scope(context: Context): String? = runCatching {
            preference(context).takeUnless { it.disabled }?.scope
        }.getOrNull()

        // Android still requires startForeground and its ongoing notification
        // when message alerts are blocked. Alert permission only controls display.
        private fun allowed(context: Context): Boolean = runCatching {
            context.getSystemService(UserManager::class.java).isUserUnlocked && globalEnabled(context)
        }.getOrDefault(false)

        private fun status(context: Context): Map<String, Any?> {
            val saved = scope(context)
            val service = active
            val running = service != null && !service.closing && service.engine != null &&
                service.account == saved && saved != null
            return mapOf(
                "enabled" to (saved != null),
                "running" to running,
                "ready" to (running && service.state == "connected"),
                "state" to (service?.state ?: if (pending != null) "starting" else "stopped"),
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
                    "globalEnabled" -> result.success(globalEnabled(app))
                    "setGlobalEnabled" -> {
                        val enabled = call.arguments as? Boolean
                        val saved = enabled != null && runCatching {
                            BackgroundDeliveryGate(app.noBackupFilesDir).setEnabled(enabled)
                        }.getOrDefault(false)
                        if (enabled == false && saved) {
                            stopDelivery().whenComplete { _, _ -> result.success(true) }
                        } else {
                            result.success(saved)
                        }
                    }
                    "foregroundStartAllowed" -> result.success(foreground() && allowed(app))
                    "enable", "autoEnable" -> {
                        val requested = call.arguments as? String
                        if (requested == null || !requested.matches(validScope) || !foreground() ||
                            !allowed(app) || active?.closing == true) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        val current = preference(app)
                        val next = current.enroll(requested, automatic = call.method == "autoEnable")
                        if (next == null || (current != next && !save(app, next))) {
                            result.success(false)
                        } else {
                            // Keep enrollment on transient start failure so resume
                            // can retry. Concurrent callers join the same start.
                            start(app).whenComplete { success, _ ->
                                result.success(success == true && scope(app) == requested)
                            }
                        }
                    }
                    "disable", "signOut" -> {
                        val cleared = save(app, preference(app).stop(signOut = call.method == "signOut"))
                        stopDelivery().whenComplete { _, _ -> result.success(cleared) }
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

        internal fun resume(app: Context) {
            if (allowed(app) && scope(app) != null) start(app)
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
                val intent = Intent(app, MatrixDeliveryService::class.java)
                if (Build.VERSION.SDK_INT >= 26) app.startForegroundService(intent) else app.startService(intent)
                main.postDelayed({ if (pending === result) completeStart(false) }, 8_000L)
            } catch (_: Exception) {
                completeStart(false)
            }
            return result
        }
    }

    private var account: String? = null
    private var state = "starting"
    private var engine: FlutterEngine? = null
    private var channel: MethodChannel? = null
    private var closing = false
    private val closed = CompletableFuture<Unit>()
    private fun authorized() = !closing && account != null && account == scope(this) && allowed(this)
    private val checkAuthorization = object : Runnable {
        override fun run() {
            if (!authorized()) close()
            else main.postDelayed(this, 30_000)
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        try {
            if (Build.VERSION.SDK_INT >= 26) {
                getSystemService(NotificationManager::class.java).createNotificationChannel(
                    NotificationChannel(NOTICES, "Matrix delivery", NotificationManager.IMPORTANCE_LOW)
                        .apply { setShowBadge(false) },
                )
            }
            if (engine == null) account = scope(this)
            check(authorized() && (active == null || active === this))
            val notice = notification()
            if (Build.VERSION.SDK_INT >= 34) {
                startForeground(ID, notice, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
            } else startForeground(ID, notice)
            active = this
            if (engine == null) launch()
            completeStart(true)
            return START_STICKY
        } catch (_: Exception) {
            completeStart(false)
            close()
            return START_NOT_STICKY
        }
    }

    private fun launch() {
        // Default engine creation registers generated plugins in this process.
        val worker = FlutterEngine(applicationContext)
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
                            if (next == "signedOut" && scope(this) == account) {
                                preferences(this).edit().remove("scope").commit()
                            }
                            result.success(true)
                            if (next == "signedOut" || next == "failed") {
                                main.post { close() }
                            } else {
                                // Posting again would bring back a notification
                                // the user swiped away.
                                state = checkNotNull(next)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        }
        worker.dartExecutor.executeDartEntrypoint(
            DartExecutor.DartEntrypoint.createDefault(), listOf("--loom-matrix-delivery"),
        )
        main.postDelayed(checkAuthorization, 30_000)
        main.postDelayed({ if (engine === worker && state == "starting") close() }, 90_000)
    }

    private fun close(): CompletableFuture<Unit> {
        if (closing) return closed
        closing = true
        state = "stopping"
        main.removeCallbacks(checkAuthorization)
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
        disposeEngine()
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
        closed.complete(Unit)
    }

    private fun disposeEngine() {
        main.removeCallbacks(checkAuthorization)
        channel?.setMethodCallHandler(null)
        channel = null
        val worker = engine
        engine = null
        runCatching { worker?.destroy() }
        if (active === this) active = null
    }

    override fun onDestroy() {
        closing = true
        disposeEngine()
        closed.complete(Unit)
        super.onDestroy()
    }

    @Suppress("DEPRECATION")
    private fun notification(): Notification {
        val open = PendingIntent.getActivity(this, ID, hideNotice(this, NOTICES),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, NOTICES)
            else Notification.Builder(this).setPriority(Notification.PRIORITY_LOW)
        if (Build.VERSION.SDK_INT >= 31) builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        return builder.setSmallIcon(R.drawable.loom_icon)
            .setContentTitle("Loom is syncing")
            .setContentText(if (Build.VERSION.SDK_INT >= 26) "Tap to hide this notification" else null)
            // Its own group, or Android bundles it in with the messages.
            .setGroup("loom.delivery")
            .setContentIntent(open).setOngoing(true).setOnlyAlertOnce(true).setShowWhen(false)
            .setVisibility(Notification.VISIBILITY_SECRET).setCategory(Notification.CATEGORY_SERVICE)
            .build()
    }
}
