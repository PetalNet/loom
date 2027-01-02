package dev.petalnet.loom_ui_shell

import android.annotation.SuppressLint
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

/** One alarm for the next deadline. Everything here runs on the main thread.
 * Only the account fingerprint and times leave the encrypted device queue. */
class ScheduledWake : BroadcastReceiver() {
    companion object {
        private const val CHANNEL = "dev.petalnet.loom/scheduled"
        private const val ACTION = "dev.petalnet.loom.SCHEDULED"
        private const val NOTICES = "loom_scheduled"
        private const val ID = 0x4c53454e
        private val main = Handler(Looper.getMainLooper())
        private val screens = mutableMapOf<FlutterEngine, MethodChannel>()
        private var owner: FlutterEngine? = null
        private var account: String? = null
        private var active: ScheduledWake? = null
        private val waiting = mutableMapOf<FlutterEngine, Pair<MethodChannel.Result, () -> Unit>>()

        private fun prefs(app: Context) = app.getSharedPreferences(NOTICES, Context.MODE_PRIVATE)
        private fun alarm(app: Context) = PendingIntent.getBroadcast(
            app, ID, Intent(app, ScheduledWake::class.java).setAction(ACTION), PendingIntent.FLAG_IMMUTABLE,
        )

        @SuppressLint("ScheduleExactAlarm")
        private fun arm(app: Context, at: Long) {
            val alarms = app.getSystemService(AlarmManager::class.java)
            val token = alarm(app)
            if (at <= 0L) {
                alarms.cancel(token)
                return
            }
            if (Build.VERSION.SDK_INT < 31 || alarms.canScheduleExactAlarms()) {
                try {
                    alarms.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, token)
                    return
                } catch (_: SecurityException) {
                    // Permission can be revoked between the check and set.
                }
            }
            alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, token)
        }

        @SuppressLint("MissingPermission")
        private fun alert(app: Context, at: Long) {
            if (at <= 0 || prefs(app).getLong("alert", 0L) == at) return
            val manager = app.getSystemService(NotificationManager::class.java)
            if (!manager.areNotificationsEnabled()) return
            if (Build.VERSION.SDK_INT >= 26) {
                manager.createNotificationChannel(
                    NotificationChannel(NOTICES, "Scheduled messages", NotificationManager.IMPORTANCE_HIGH),
                )
            }
            @Suppress("DEPRECATION")
            val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(app, NOTICES)
                else Notification.Builder(app).setPriority(Notification.PRIORITY_HIGH)
            val open = PendingIntent.getActivity(
                app, ID, Intent(app, MainActivity::class.java).setAction(Intent.ACTION_MAIN),
                PendingIntent.FLAG_IMMUTABLE,
            )
            val notice = builder.setSmallIcon(R.drawable.ic_launcher_monochrome)
                .setContentTitle("Check a scheduled message")
                .setContentText("Loom couldn’t confirm the send. Check the chat before retrying.")
                .setContentIntent(open).setAutoCancel(true)
                .setVisibility(Notification.VISIBILITY_PRIVATE).build()
            manager.notify(NOTICES, ID, notice)
            prefs(app).edit().putLong("alert", at).apply()
        }

        fun register(app: Context, engine: FlutterEngine) {
            val channel = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
            screens[engine] = channel
            channel.setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "attach" -> {
                            val scope = call.arguments as String
                            val attach = {
                                if (screens[engine] !== channel) result.success(false)
                                else {
                                    if (prefs(app).getString("scope", scope) != scope) clear(app)
                                    owner = engine
                                    account = scope
                                    result.success(true)
                                }
                            }
                            if (active?.cold == true) {
                                waiting.put(engine, result to attach)?.first?.success(false)
                            } else attach()
                        }
                        "detach" -> {
                            waiting.remove(engine)?.first?.success(false)
                            if (owner === engine && call.arguments == account) owner = null
                            result.success(null)
                        }
                        "owns" -> result.success(owner === engine && call.arguments == account)
                        "ready" -> result.success(if (owner === engine) account else null)
                        "done" -> {
                            result.success(null)
                            if (owner === engine && active?.cold == true) {
                                main.post { if (owner === engine) active?.finish(call.arguments == true) }
                            }
                        }
                        "arm" -> {
                            if (owner !== engine || call.argument<String>("scope") != account) {
                                result.success(false)
                            } else {
                                val next = call.argument<Number>("at")?.toLong() ?: 0L
                                val issue = call.argument<Number>("issue")?.toLong() ?: 0L
                                val store = prefs(app)
                                val old = store.getLong("at", 0L)
                                if (next != old || next > 0 && active == null) {
                                    check(store.edit().putString("scope", account).putLong("at", next).commit())
                                    if (next == 0L || next > System.currentTimeMillis() || active == null) {
                                        arm(app, next)
                                    }
                                }
                                if (issue > 0L) alert(app, issue)
                                else if (store.contains("alert")) {
                                    app.getSystemService(NotificationManager::class.java).cancel(NOTICES, ID)
                                    store.edit().remove("alert").apply()
                                }
                                result.success(true)
                            }
                        }
                        else -> result.notImplemented()
                    }
                } catch (_: Exception) {
                    result.error("schedule", "Could not update scheduled messages", null)
                }
            }
        }

        fun detach(engine: FlutterEngine) {
            waiting.remove(engine)?.first?.success(false)
            screens.remove(engine)?.setMethodCallHandler(null)
            if (owner === engine) owner = null
        }

        private fun clear(app: Context) {
            prefs(app).edit().clear().commit()
            arm(app, 0L)
            app.getSystemService(NotificationManager::class.java).cancel(NOTICES, ID)
        }

        fun signOut(app: Context) {
            owner = null
            account = null
            waiting.values.forEach { it.first.success(false) }
            waiting.clear()
            runCatching { clear(app) }
            active?.finish(true)
        }
    }

    private lateinit var app: Context
    private lateinit var pending: PendingResult
    private var deadline = 0L
    private var worker: FlutterEngine? = null
    private val cold get() = worker != null
    private val timeout = Runnable { finish(false) }

    override fun onReceive(context: Context, intent: Intent) {
        app = context.applicationContext
        val store = prefs(app)
        deadline = store.getLong("at", 0L)
        val scope = store.getString("scope", null) ?: return
        if (deadline <= 0L || active != null) return
        if (deadline > System.currentTimeMillis()) {
            runCatching { arm(app, deadline) }.onFailure { runCatching { alert(app, deadline) } }
            return
        }
        pending = goAsync()
        active = this
        // Finish within the short broadcast window, even on failed restore.
        main.postDelayed(timeout, 8_000L)
        try {
            val screen = screens[owner]
            if (screen != null) {
                screen.invokeMethod("wake", scope, object : MethodChannel.Result {
                    override fun success(value: Any?) = finish(value == true)
                    override fun error(code: String, message: String?, details: Any?) = finish(false)
                    override fun notImplemented() = finish(false)
                })
            } else {
                val engine = FlutterEngine(app)
                worker = engine
                register(app, engine)
                owner = engine
                account = scope
                engine.dartExecutor.executeDartEntrypoint(
                    DartExecutor.DartEntrypoint.createDefault(), listOf("--loom-scheduled"),
                )
            }
        } catch (_: Exception) {
            finish(false)
        }
    }

    private fun finish(ok: Boolean) {
        if (active !== this) return
        active = null
        main.removeCallbacks(timeout)
        try {
            if (!ok) runCatching { alert(app, deadline) }
            worker?.let {
                detach(it)
                runCatching { it.destroy() }
            }
            val queued = waiting.values.map { it.second }
            waiting.clear()
            queued.forEach { it() }
        } finally {
            pending.finish()
        }
    }
}
