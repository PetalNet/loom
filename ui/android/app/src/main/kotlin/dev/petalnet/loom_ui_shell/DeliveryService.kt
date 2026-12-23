package dev.petalnet.loom_ui_shell

import android.annotation.TargetApi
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
import android.os.IBinder
import android.provider.Settings
import android.util.AtomicFile
import dev.petalcat.loom.bridges.openbubbles.LocalMessaging
import java.io.File

// Only the UI process writes. The OpenBubbles worker and both connections read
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

/** A connection [DeliveryService] keeps alive. Main thread only. */
internal interface DeliveryConnection {
    val key: String

    /** Signed in, not opted out and not paused for the whole device. */
    fun enabled(context: Context): Boolean

    /** Whether this connection needs the service, including while it shuts down. */
    val attached: Boolean

    /**
     * The service is in the foreground. Failures stay inside the connection.
     * [restored] is true after boot, an app update or a sticky restart.
     */
    fun attach(app: Context, restored: Boolean)

    /** Android refused or destroyed the service. */
    fun lost()
}

class DeliveryReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == Intent.ACTION_BOOT_COMPLETED || intent.action == Intent.ACTION_MY_PACKAGE_REPLACED) {
            DeliveryService.resume(context.applicationContext)
        }
    }
}

/**
 * The one foreground service for every background connection, so Android shows
 * one notification. Each connection attaches and releases on its own, and the
 * service stops when none is left. Intents carry no credentials or payload.
 */
class DeliveryService : Service() {
    companion object {
        // Matrix delivery's channel, so a notification hidden there stays hidden.
        private const val NOTICES = "loom_matrix_delivery"
        private const val LOCAL_NOTICES = "loom_local_messaging"
        private const val ID = 0x4c4f4f4e
        private const val RESTORE = "dev.petalnet.loom.RESTORE_DELIVERY"
        private const val KEYS = "connections"
        private val connections get() = listOf<DeliveryConnection>(MatrixDelivery, LocalMessaging)
        private var active: DeliveryService? = null

        fun globalEnabled(context: Context): Boolean = runCatching {
            BackgroundDeliveryGate(context.noBackupFilesDir).enabled()
        }.getOrDefault(false)

        /** Restores every enabled connection after boot or an app update. */
        internal fun resume(app: Context) {
            val enabled = connections.filter { it.enabled(app) }
            if (enabled.isEmpty()) return
            try {
                start(app, enabled, restored = true)
            } catch (_: Exception) {
                // Android may restrict starts. Resume in-app when the user returns.
            }
        }

        /** Attaches [connection], at once if the service runs. Throws if Android refuses. */
        internal fun start(app: Context, connection: DeliveryConnection) =
            start(app, listOf(connection), restored = false)

        // A running service is not started again: startForeground would repost
        // a notification the user swiped away.
        private fun start(app: Context, wanted: List<DeliveryConnection>, restored: Boolean) {
            active?.let { return it.attach(wanted, restored) }
            val intent = Intent(app, DeliveryService::class.java)
                .setAction(if (restored) RESTORE else null)
                .putExtra(KEYS, wanted.map { it.key }.toTypedArray())
            if (Build.VERSION.SDK_INT >= 26) app.startForegroundService(intent) else app.startService(intent)
        }

        /** A connection detached. Stops the service unless another needs it. */
        internal fun release() {
            active?.takeUnless { it.attaching }?.settle()
        }

        private fun preferences(context: Context) =
            context.getSharedPreferences("loom_delivery", Context.MODE_PRIVATE)
    }

    private var started = 0
    private var attaching = false

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        started = startId
        try {
            // Always first. Android crashes an app whose foreground service
            // stops before this, even when no connection needs it anymore.
            val notice = notification()
            if (Build.VERSION.SDK_INT >= 34) {
                startForeground(ID, notice, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
            } else startForeground(ID, notice)
        } catch (_: Exception) {
            active = null
            connections.forEach { it.lost() }
            stopSelf()
            return START_NOT_STICKY
        }
        active = this
        // A sticky restart has no intent. Restore only what ran before, not a
        // connection that had ended or used up its recovery attempts.
        val keys = if (intent == null) preferences(this).getStringSet(KEYS, null).orEmpty()
            else intent.getStringArrayExtra(KEYS).orEmpty().toSet()
        attach(connections.filter { it.key in keys }, restored = intent == null || intent.action == RESTORE)
        return if (active === this) START_STICKY else START_NOT_STICKY
    }

    private fun attach(wanted: List<DeliveryConnection>, restored: Boolean) {
        // One that fails to attach releases before the next has its turn.
        // Never left set, or release() would stop settling and the service
        // would outlive every connection.
        attaching = true
        try {
            wanted.forEach { runCatching { it.attach(applicationContext, restored) } }
        } finally {
            attaching = false
        }
        settle()
    }

    private fun settle() {
        val attached = connections.filter { it.attached }
        preferences(this).edit().putStringSet(KEYS, attached.map { it.key }.toSet()).apply()
        // False while another start is on its way, which settles again.
        if (attached.isEmpty() && stopSelfResult(started)) active = null
    }

    override fun onDestroy() {
        if (active === this) {
            active = null
            connections.forEach { it.lost() }
        }
        super.onDestroy()
    }

    // Keeps the channel the user turned off, if there is one, and removes the
    // other. Creating a channel again never turns it back on.
    @TargetApi(26)
    private fun channel(): String {
        val manager = getSystemService(NotificationManager::class.java)
        fun hidden(id: String) =
            manager.getNotificationChannel(id)?.importance == NotificationManager.IMPORTANCE_NONE
        val (kept, unused) = if (hidden(LOCAL_NOTICES) && !hidden(NOTICES)) LOCAL_NOTICES to NOTICES
            else NOTICES to LOCAL_NOTICES
        manager.createNotificationChannel(
            NotificationChannel(kept, "Background sync", NotificationManager.IMPORTANCE_LOW)
                .apply { setShowBadge(false) },
        )
        // This runs before startForeground, where a throw would crash the app.
        runCatching { manager.deleteNotificationChannel(unused) }
        return kept
    }

    // Android shows every foreground service and lets only the user hide it, by
    // turning its channel off. The service keeps running.
    @Suppress("DEPRECATION")
    private fun notification(): Notification {
        val channel = if (Build.VERSION.SDK_INT >= 26) channel() else null
        val hide = if (channel != null) Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
            .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
            .putExtra(Settings.EXTRA_CHANNEL_ID, channel)
        else checkNotNull(packageManager.getLaunchIntentForPackage(packageName))
        val open = PendingIntent.getActivity(this, ID, hide,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val builder = if (channel != null) Notification.Builder(this, channel)
            else Notification.Builder(this).setPriority(Notification.PRIORITY_LOW)
        if (Build.VERSION.SDK_INT >= 31) builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        return builder.setSmallIcon(R.drawable.loom_icon)
            .setContentTitle("Loom is syncing")
            .setContentText(if (channel != null) "Tap to hide this notification" else null)
            // Its own group, or Android bundles it in with the messages.
            .setGroup("loom.delivery")
            .setContentIntent(open).setOngoing(true).setOnlyAlertOnce(true).setShowWhen(false)
            .setVisibility(Notification.VISIBILITY_SECRET).setCategory(Notification.CATEGORY_SERVICE)
            .build()
    }
}
