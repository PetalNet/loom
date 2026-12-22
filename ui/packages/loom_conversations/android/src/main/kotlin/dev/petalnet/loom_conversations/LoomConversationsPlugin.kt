package dev.petalnet.loom_conversations

import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import androidx.core.app.Person
import androidx.core.content.LocusIdCompat
import androidx.core.content.pm.ShortcutInfoCompat
import androidx.core.content.pm.ShortcutManagerCompat
import androidx.core.graphics.drawable.IconCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.File
import java.util.concurrent.ConcurrentHashMap

/** A room in a bubble; Flutter opens the intent's path as its route. */
class BubbleActivity : FlutterActivity()

/**
 * Conversation shortcuts and bubbles for Loom's notifications (#123). Every
 * engine registers it, including UnifiedPush's background one that shows
 * pushes. Runs on a background task queue so bitmap decoding, ShortcutManager
 * IPC, and bubble updates never stall Android's main UI thread.
 */
class LoomConversationsPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    companion object {
        private const val MAX_ICON_PX = 128
        private const val MAX_CACHE_ENTRIES = 128
        private val published = ConcurrentHashMap<String, String>()

        fun clearShortcutCache() {
            published.clear()
        }
    }

    private lateinit var channel: MethodChannel
    private lateinit var context: Context

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        val messenger = binding.binaryMessenger
        channel = MethodChannel(
            messenger,
            "loom/conversations",
            StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue(),
        )
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val roomId = call.argument<String>("roomId")!!
        when (call.method) {
            "publish" -> publish(
                roomId,
                call.argument<String>("name")!!,
                call.argument<String>("icon"),
                call.argument<Boolean>("group")!!,
            )
            "bubble" -> bubble(call.argument<Int>("id")!!, roomId)
            else -> return result.notImplemented()
        }
        result.success(null)
    }

    /** The app's route for the room, as Flutter reads it from an intent. */
    private fun roomUri(roomId: String) =
        Uri.Builder().scheme("loom").path("/room/$roomId").build()

    private fun decodeBoundedBitmap(path: String): Bitmap? {
        val file = File(path)
        if (!file.isFile) return null
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(path, bounds)
        val width = bounds.outWidth
        val height = bounds.outHeight
        if (width <= 0 || height <= 0) return null
        var sample = 1
        while (width / (sample * 2) >= MAX_ICON_PX && height / (sample * 2) >= MAX_ICON_PX) {
            sample *= 2
        }
        val opts = BitmapFactory.Options().apply { inSampleSize = sample }
        return BitmapFactory.decodeFile(path, opts)
    }

    private fun publish(roomId: String, name: String, icon: String?, group: Boolean) {
        val stamp = "$name|${icon.orEmpty()}|$group"
        if (published[roomId] == stamp) return

        val launch = context.packageManager.getLaunchIntentForPackage(context.packageName)
            ?: return
        val photo = icon?.let { decodeBoundedBitmap(it) }
        val shortcut = ShortcutInfoCompat.Builder(context, roomId)
            .setShortLabel(name)
            .setLongLived(true)
            .setLocusId(LocusIdCompat(roomId))
            .setIcon(
                if (photo != null) IconCompat.createWithBitmap(photo)
                else IconCompat.createWithResource(context, context.applicationInfo.icon),
            )
            .setIntent(launch.setAction(Intent.ACTION_VIEW).setData(roomUri(roomId)))
        if (!group) shortcut.setPerson(Person.Builder().setKey(roomId).setName(name).build())
        ShortcutManagerCompat.pushDynamicShortcut(context, shortcut.build())
        if (published.size >= MAX_CACHE_ENTRIES) published.clear()
        published[roomId] = stamp
    }

    @Suppress("DEPRECATION")
    private fun bubblesEnabled(notes: NotificationManager): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            return notes.bubblePreference != NotificationManager.BUBBLE_PREFERENCE_NONE
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            return notes.areBubblesAllowed()
        }
        return false
    }

    private fun bubble(id: Int, roomId: String) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return
        val notes = context.getSystemService(NotificationManager::class.java)
        // Skip the second NotificationManager.notify() entirely when Android
        // Bubbles are off for Loom — avoids double SystemUI heads-up work.
        if (!bubblesEnabled(notes)) return
        val showing = notes.activeNotifications
            .firstOrNull { it.id == id && it.tag == null } ?: return
        if (showing.notification.bubbleMetadata != null) return
        val open = PendingIntent.getActivity(
            context,
            id,
            Intent(context, BubbleActivity::class.java)
                .setAction(Intent.ACTION_VIEW)
                .setData(roomUri(roomId)),
            // The system fills in the bubble's launch, so it must be mutable.
            PendingIntent.FLAG_MUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val metadata = Notification.BubbleMetadata.Builder(
            open,
            android.graphics.drawable.Icon.createWithResource(context, context.applicationInfo.icon),
        ).setDesiredHeight(600).build()
        // The plugin that posted the notification can't attach bubble
        // metadata, so it is posted again with it, quietly.
        val notification = Notification.Builder.recoverBuilder(context, showing.notification)
            .setBubbleMetadata(metadata)
            .setOnlyAlertOnce(true)
            .build()
        notes.notify(id, notification)
    }
}
