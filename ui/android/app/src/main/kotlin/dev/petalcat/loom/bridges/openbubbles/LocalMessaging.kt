package dev.petalcat.loom.bridges.openbubbles

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import dev.petalnet.loom_ui_shell.DeliveryConnection
import dev.petalnet.loom_ui_shell.DeliveryService
import dev.petalnet.loom_ui_shell.LocalIMessageChannel
import dev.petalnet.loom_ui_shell.R
import dev.petalnet.loom_ui_shell.retireForRecovery
import dev.petalcat.loom.openbubbles.IMessageAlerts
import org.json.JSONObject
import java.util.concurrent.CompletableFuture

/**
 * Background iMessage delivery. Foreground lifetime belongs to the broker
 * process. Keeping only the bound child alive would lose its binder owner when
 * the activity process dies. Boot and OS restarts require a registered login
 * with local background delivery enabled.
 */
internal class LocalMessaging private constructor(private val app: Context) {
    companion object : DeliveryConnection {
        private const val PROBLEMS = "loom_sync_problems"
        private const val ID = 0x4c4f4f4d
        private const val TICK = 15_000L
        @Volatile private var active: LocalMessaging? = null
        @Volatile private var owner: OpenBubblesBroker? = null
        private var pending: CompletableFuture<Boolean>? = null
        private val main = Handler(Looper.getMainLooper())

        override val key = "imessage"
        override val attached get() = active != null
        override fun enabled(context: Context) = IMessageAlerts.backgroundEnabled(context)

        override fun attach(app: Context, restored: Boolean) {
            if (active != null) return
            try {
                if (restored && owner == null && enabled(app)) owner = LocalIMessageChannel.shared(app)
                val broker = owner ?: return
                check(enabled(app))
                val messaging = LocalMessaging(app)
                active = messaging
                messaging.notice(broker)
                main.postDelayed(messaging.tick, TICK)
                val waiting = pending
                pending = null
                waiting?.complete(true)
                if (restored && waiting == null) messaging.recover(broker)
            } catch (_: Exception) {
                owner?.let(::stop)
            }
        }

        override fun lost() { owner?.let(::stop) }

        fun running(broker: OpenBubblesBroker): Boolean = owner === broker && active != null

        // Android still requires startForeground when alerts are blocked.
        // POST_NOTIFICATIONS controls message alerts independently of sync.
        fun start(context: Context, broker: OpenBubblesBroker): CompletableFuture<Boolean> {
            if (owner != null && owner !== broker) return CompletableFuture.completedFuture(false)
            if (running(broker)) return CompletableFuture.completedFuture(true)
            pending?.let { return it }
            val result = CompletableFuture<Boolean>()
            owner = broker
            pending = result
            try {
                check(enabled(context))
                DeliveryService.start(context, this)
                main.postDelayed({ if (pending === result) stop(broker) }, 8_000L)
            } catch (_: Exception) {
                stop(broker)
            }
            return result
        }

        fun stop(broker: OpenBubblesBroker) {
            if (owner !== broker) return
            val previous = active
            val waiting = pending
            owner = null
            active = null
            pending = null
            previous?.let {
                main.removeCallbacks(it.tick)
                it.notices.cancel(ID)
            }
            DeliveryService.release()
            waiting?.complete(false)
            LocalIMessageChannel.releaseIfUnused(broker)
        }

        fun refresh(broker: OpenBubblesBroker) {
            if (running(broker)) active?.update(broker)
        }
    }

    private val notices = app.getSystemService(NotificationManager::class.java)
    private var lastProblem: String? = null
    private var restoring = false
    private var attempts = 0
    private var stable = 0

    // No commands from the former worker are retained here. Only this
    // explicitly read-only reconnect and local polling are ever synthesized.
    private fun recover(broker: OpenBubblesBroker) {
        if (restoring || broker.online || broker.renewing || owner !== broker || active !== this) return
        if (!enabled(app)) return stop(broker)
        if (attempts >= 3) return failed(broker)
        val request = broker.restoreBackground() ?: return
        restoring = true
        attempts++
        request.whenComplete { value, error ->
            restoring = false
            if (owner !== broker || active !== this) return@whenComplete
            if (error != null) return@whenComplete
            val reply = runCatching { JSONObject(value) }.getOrNull()
            if (!enabled(app) || reply?.optString("errorCode") == "background_disabled") {
                stop(broker)
                return@whenComplete
            }
            if (reply == null ||
                reply.optString("errorCode") in setOf("background_not_registered",
                    "registration_failed", "hardware_restore_failed") ||
                reply.optString("stage") in setOf("needs_login", "verification", "terms", "needs_hardware") ||
                !reply.isNull("challengeId")) {
                failed(broker)
                return@whenComplete
            }
            if (reply.retireForRecovery()) {
                restoring = true
                broker.retireRuntime().whenComplete retired@{ _, failure ->
                    restoring = false
                    if (owner !== broker || active !== this) return@retired
                    if (failure != null) failed(broker) else recover(broker)
                }
            } else broker.saveBackground(value)
        }
    }

    private val tick = object : Runnable {
        override fun run() {
            val broker = owner ?: return
            if (active !== this@LocalMessaging) return
            if (!enabled(app)) {
                stop(broker)
                return
            }
            if (broker.online) {
                // A brief connected callback must not create a crash loop.
                if (++stable >= 4) attempts = 0
                broker.persistIfIdle()
            } else if (broker.renewing) {
                stable = 0
                broker.persistIfIdle()
            } else {
                stable = 0
                recover(broker)
            }
            if (active === this@LocalMessaging) main.postDelayed(this, TICK)
        }
    }

    private fun failed(broker: OpenBubblesBroker) {
        stop(broker)
        // Explicit stops stay quiet. A failed restoration must remain visible
        // after the service releases its foreground notification.
        if (enabled(app)) runCatching {
            notice(broker, "iMessage disconnected. Open Loom to reconnect.")
        }
    }

    private fun update(broker: OpenBubblesBroker) {
        // Posting again would bring back a notification the user swiped away.
        if (lastProblem == broker.backgroundProblem()) return
        try {
            check(enabled(app))
            notice(broker)
        } catch (_: Exception) {
            stop(broker)
        }
    }

    // Apart from the sync notification and its channel, which the user is
    // invited to hide. The channel appears with the first problem.
    @Suppress("DEPRECATION")
    private fun notice(broker: OpenBubblesBroker, problem: String? = broker.backgroundProblem()) {
        lastProblem = problem
        if (problem == null) {
            // Also one left behind by a process that died.
            notices.cancel(ID)
            return
        }
        if (Build.VERSION.SDK_INT >= 26) {
            notices.createNotificationChannel(
                NotificationChannel(PROBLEMS, "Sync problems", NotificationManager.IMPORTANCE_LOW),
            )
        }
        val open = PendingIntent.getActivity(
            app, ID, checkNotNull(app.packageManager.getLaunchIntentForPackage(app.packageName)),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(app, PROBLEMS)
            else Notification.Builder(app).setPriority(Notification.PRIORITY_LOW)
        notices.notify(ID, builder.setSmallIcon(R.drawable.loom_icon)
            .setContentTitle("iMessage")
            .setContentText(problem)
            // Apart from the messages.
            .setGroup("loom.delivery")
            .setContentIntent(open)
            .setAutoCancel(true)
            .setShowWhen(false)
            .setVisibility(Notification.VISIBILITY_SECRET)
            .setCategory(Notification.CATEGORY_ERROR)
            .build())
    }
}
