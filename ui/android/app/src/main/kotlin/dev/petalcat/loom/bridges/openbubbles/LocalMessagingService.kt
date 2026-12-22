package dev.petalcat.loom.bridges.openbubbles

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
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import dev.petalnet.loom_ui_shell.R
import dev.petalnet.loom_ui_shell.hideNotice
import dev.petalnet.loom_ui_shell.LocalIMessageChannel
import dev.petalcat.loom.openbubbles.IMessageAlerts
import org.json.JSONObject
import java.util.concurrent.CompletableFuture

/** No direct boot access or custom broadcast entry point. */
class LocalMessagingReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED &&
            intent.action != Intent.ACTION_MY_PACKAGE_REPLACED) return
        LocalMessagingService.resume(context.applicationContext)
    }
}

/**
 * Foreground lifetime belongs to the broker process. Keeping only the bound
 * child alive would lose its binder owner when the activity process dies.
 * Service intents carry no credentials or payload. Boot and OS restarts
 * require a registered login with local background delivery enabled.
 */
class LocalMessagingService : Service() {
    companion object {
        private const val CHANNEL = "loom_local_messaging"
        private const val ID = 0x4c4f4f4d
        private const val TICK = 15_000L
        @Volatile private var active: LocalMessagingService? = null
        @Volatile private var owner: OpenBubblesBroker? = null
        private var pending: CompletableFuture<Boolean>? = null
        private val main = Handler(Looper.getMainLooper())

        private const val RESUME = "dev.petalnet.loom.RESTORE_LOCAL_MESSAGING"
        internal fun resume(context: Context) {
            if (!IMessageAlerts.backgroundEnabled(context) || active != null || pending != null) return
            try {
                val intent = Intent(context, LocalMessagingService::class.java).setAction(RESUME)
                if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(intent)
                else context.startService(intent)
            } catch (_: Exception) {
                // Android may restrict starts. Resume in-app when the user returns.
            }
        }

        internal fun running(broker: OpenBubblesBroker): Boolean = owner === broker && active != null

        // Android still requires startForeground when alerts are blocked.
        // POST_NOTIFICATIONS controls message alerts independently of sync.
        internal fun start(context: Context, broker: OpenBubblesBroker): CompletableFuture<Boolean> {
            if (owner != null && owner !== broker) return CompletableFuture.completedFuture(false)
            if (running(broker)) return CompletableFuture.completedFuture(true)
            pending?.let { return it }
            val result = CompletableFuture<Boolean>()
            owner = broker
            pending = result
            try {
                check(IMessageAlerts.backgroundEnabled(context))
                val intent = Intent(context, LocalMessagingService::class.java)
                if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(intent)
                else context.startService(intent)
                main.postDelayed({ if (pending === result) stop(broker) }, 8_000L)
            } catch (_: Exception) {
                stop(broker)
            }
            return result
        }

        internal fun stop(broker: OpenBubblesBroker) {
            if (owner !== broker) return
            val previous = active
            val waiting = pending
            owner = null
            active = null
            pending = null
            previous?.let {
                main.removeCallbacks(it.tick)
                it.stopForeground(STOP_FOREGROUND_REMOVE)
                it.stopSelf()
            }
            waiting?.complete(false)
            LocalIMessageChannel.releaseIfUnused(broker)
        }

        internal fun refresh(broker: OpenBubblesBroker) {
            if (running(broker)) active?.update(broker)
        }
    }

    private var lastProblem: String? = null
    private var restoring = false
    private var attempts = 0
    private var stable = 0

    // No commands from the former worker are retained here. Only this
    // explicitly read-only reconnect and local polling are ever synthesized.
    private fun recover(broker: OpenBubblesBroker) {
        if (restoring || broker.online || owner !== broker || active !== this) return
        if (attempts >= 3 || !IMessageAlerts.backgroundEnabled(this)) {
            stop(broker)
            return
        }
        val request = broker.restoreBackground() ?: return
        restoring = true
        attempts++
        request.whenComplete { value, error ->
            restoring = false
            if (owner !== broker || active !== this) return@whenComplete
            if (error != null) return@whenComplete
            val reply = runCatching { JSONObject(value) }.getOrNull()
            if (reply == null || !IMessageAlerts.backgroundEnabled(this) ||
                reply.optString("errorCode") in setOf("background_not_registered",
                    "background_disabled", "hardware_restore_failed") ||
                reply.optString("stage") in setOf("needs_login", "verification", "terms", "needs_hardware") ||
                !reply.isNull("challengeId")) {
                stop(broker)
                return@whenComplete
            }
            broker.saveBackground(value)
        }
    }

    private val tick = object : Runnable {
        override fun run() {
            val broker = owner ?: return
            if (active !== this@LocalMessagingService) return
            if (!IMessageAlerts.backgroundEnabled(this@LocalMessagingService)) {
                stop(broker)
                return
            }
            if (broker.online) {
                // A brief connected callback must not create a crash loop.
                if (++stable >= 4) attempts = 0
                broker.persistIfIdle()
            } else {
                stable = 0
                recover(broker)
            }
            if (active === this@LocalMessagingService) main.postDelayed(this, TICK)
        }
    }

    override fun onBind(intent: Intent): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val automatic = intent == null || intent.action == RESUME
        if (automatic && owner == null && IMessageAlerts.backgroundEnabled(this)) {
            owner = LocalIMessageChannel.shared(applicationContext)
        }
        val broker = owner
        if (broker == null) {
            stopSelfResult(startId)
            return START_NOT_STICKY
        }
        try {
            if (Build.VERSION.SDK_INT >= 26) {
                getSystemService(NotificationManager::class.java).createNotificationChannel(
                    NotificationChannel(CHANNEL, "Local messaging", NotificationManager.IMPORTANCE_LOW)
                        .apply { setShowBadge(false) },
                )
            }
            check(IMessageAlerts.backgroundEnabled(this))
            val notice = notification(broker)
            if (Build.VERSION.SDK_INT >= 34) {
                startForeground(ID, notice, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
            } else {
                startForeground(ID, notice)
            }
            active = this
            main.removeCallbacks(tick)
            main.postDelayed(tick, TICK)
            val waiting = pending
            pending = null
            waiting?.complete(true)
            if (automatic && waiting == null) recover(broker)
            if (active === this) return START_STICKY
        } catch (_: Exception) {
            stop(broker)
            stopSelfResult(startId)
        }
        return START_NOT_STICKY
    }

    @Suppress("DEPRECATION")
    private fun notification(broker: OpenBubblesBroker): Notification {
        val problem = broker.backgroundProblem()
        lastProblem = problem
        val open = PendingIntent.getActivity(
            this, ID,
            if (problem == null) hideNotice(this, CHANNEL)
            else checkNotNull(packageManager.getLaunchIntentForPackage(packageName)),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, CHANNEL)
            else Notification.Builder(this).setPriority(Notification.PRIORITY_LOW)
        if (Build.VERSION.SDK_INT >= 31) builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        return builder.setSmallIcon(R.drawable.loom_icon)
            .setContentTitle("Loom is syncing iMessage")
            .setContentText(problem ?: if (Build.VERSION.SDK_INT >= 26) "Tap to hide this notification" else null)
            // With the Matrix connection's, apart from the messages.
            .setGroup("loom.delivery")
            .setContentIntent(open)
            .setOnlyAlertOnce(true)
            .setOngoing(true)
            .setShowWhen(false)
            .setVisibility(Notification.VISIBILITY_SECRET)
            .setCategory(Notification.CATEGORY_SERVICE)
            .build()
    }

    private fun update(broker: OpenBubblesBroker) {
        // Posting again would bring back a notification the user swiped away.
        if (lastProblem == broker.backgroundProblem()) return
        try {
            check(IMessageAlerts.backgroundEnabled(this))
            getSystemService(NotificationManager::class.java).notify(ID, notification(broker))
        } catch (_: Exception) {
            stop(broker)
        }
    }

    override fun onDestroy() {
        main.removeCallbacks(tick)
        if (active === this) {
            owner?.let { LocalIMessageChannel.releaseIfUnused(it) }
            active = null
            owner = null
        }
        super.onDestroy()
    }
}
