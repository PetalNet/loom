package dev.petalnet.loom_conversations

import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.ShortcutManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Shader
import android.graphics.Typeface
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
        private const val SHARE = "dev.petalnet.loom.SHARE_CHAT"
        @Volatile private var ranks = emptyMap<String, Int>()
        private const val MAX_ICON_PX = 128
        private const val MAX_CACHE_ENTRIES = 128
        private val published = ConcurrentHashMap<String, String>()

        fun clearShortcutCache() {
            ranks = emptyMap()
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
        when (call.method) {
            "recent" -> recent(call.argument<List<Map<String, String>>>("rooms").orEmpty())
            "publish" -> publish(
                call.argument<String>("roomId")!!,
                call.argument<String>("name")!!,
                call.argument<String>("icon"),
                call.argument<Boolean>("group")!!,
            )
            "bubble" -> bubble(call.argument<Int>("id")!!, call.argument<String>("roomId")!!)
            "face" -> face(
                File(call.argument<String>("out")!!),
                call.argument<String>("photo"),
                call.argument<String>("initials"),
                call.argument<Number>("color")!!.toInt(),
            )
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

    /**
     * Writes a round avatar: the photo, else the initials, else a person.
     * Not every launcher or notification shade rounds icons itself. Drawn here
     * because a background Flutter engine may have no surface to render with.
     */
    private fun face(out: File, photo: String?, initials: String?, color: Int) {
        val size = MAX_ICON_PX.toFloat()
        val half = size / 2
        val bitmap = Bitmap.createBitmap(MAX_ICON_PX, MAX_ICON_PX, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
        val source = photo?.let { decodeBoundedBitmap(it) }
        if (source != null) {
            val scale = size / minOf(source.width, source.height)
            paint.shader = BitmapShader(source, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP).apply {
                setLocalMatrix(Matrix().apply {
                    setScale(scale, scale)
                    postTranslate((size - source.width * scale) / 2, (size - source.height * scale) / 2)
                })
            }
            canvas.drawCircle(half, half, half, paint)
        } else {
            paint.color = color
            canvas.drawCircle(half, half, half, paint)
            paint.color = Color.rgb(0x11, 0x13, 0x18)
            if (initials != null) {
                paint.textAlign = Paint.Align.CENTER
                paint.textSize = size * .4f
                paint.typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
                canvas.drawText(initials, half, half - (paint.ascent() + paint.descent()) / 2, paint)
            } else {
                canvas.clipPath(Path().apply { addCircle(half, half, half, Path.Direction.CW) })
                canvas.drawCircle(half, size * .4f, size * .17f, paint)
                canvas.drawCircle(half, size * .95f, size * .33f, paint)
            }
        }
        // Another engine may be writing the same face.
        val draft = File.createTempFile("face", null, out.parentFile)
        try {
            draft.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
            check(draft.renameTo(out))
        } finally {
            draft.delete()
        }
    }

    // Reuse the notification shortcut and its avatar. Updating the rank
    // alone must not count as a new message or overwrite the room photo.
    private fun recent(rooms: List<Map<String, String>>) {
        if (Build.VERSION.SDK_INT < 30) return
        val manager = context.getSystemService(ShortcutManager::class.java) ?: return
        val wanted = rooms.take(manager.maxShortcutCountPerActivity)
        val current = manager.dynamicShortcuts.associateBy { it.id }
        ranks = wanted.mapIndexed { rank, room -> room.getValue("id") to rank }.toMap()
        val stale = current.values.filter { it.categories?.contains(SHARE) == true && it.id !in ranks }.map { it.id }
        if (stale.isNotEmpty()) {
            manager.removeDynamicShortcuts(stale)
            manager.removeLongLivedShortcuts(stale)
            stale.forEach { published.remove(it) }
        }
        for (room in wanted.asReversed()) {
            val id = room.getValue("id")
            val name = room.getValue("name")
            val old = current[id]
            val rank = ranks[id] ?: continue
            if (old == null) {
                published.remove(id)
                publish(id, name, null, room["group"] == "true")
            } else if (old.rank != rank || old.shortLabel != name || old.categories?.contains(SHARE) != true) {
                manager.updateShortcuts(listOf(android.content.pm.ShortcutInfo.Builder(context, id)
                    .setShortLabel(name).setCategories(setOf(SHARE)).setRank(rank).build()))
            }
        }
    }

    private fun monogram(name: String, id: String): Bitmap {
        val size = MAX_ICON_PX
        val image = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(image)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        val half = size / 2f
        paint.color = Color.HSVToColor(floatArrayOf((id.hashCode() and 0xffff) % 360f, .48f, .54f))
        canvas.drawCircle(half, half, half, paint)
        paint.color = Color.WHITE
        paint.textAlign = Paint.Align.CENTER
        paint.textSize = size * .5f
        val first = name.substring(0, name.offsetByCodePoints(0, 1))
        canvas.drawText(first, half, half - (paint.ascent() + paint.descent()) / 2, paint)
        return image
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
                else if (name.isNotBlank() && roomId in ranks) IconCompat.createWithBitmap(monogram(name, roomId))
                else IconCompat.createWithResource(context, context.applicationInfo.icon),
            )
            .setIntent(launch.setAction(Intent.ACTION_VIEW).setData(roomUri(roomId)))
        ranks[roomId]?.let { shortcut.setCategories(setOf(SHARE)).setRank(it) }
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
