package dev.petalcat.loom.openbubbles

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Person
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.BitmapFactory
import android.graphics.drawable.Icon
import android.os.Build
import android.os.SystemClock
import android.os.UserManager
import android.provider.Settings
import android.util.AtomicFile
import dev.petalnet.loom_ui_shell.DeliveryService
import dev.petalnet.loom_ui_shell.MainActivity
import dev.petalnet.loom_ui_shell.R
import io.flutter.plugin.common.MethodCall
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.RandomAccessFile
import java.security.MessageDigest
import java.security.SecureRandom

/** Local incoming messages only: one notification per chat, under the ID the
 * app's own notifications use for the room ([NoticeIds]), so that the app
 * fills this one in while it runs instead of adding a second (#510).
 *
 * No phone numbers, Apple IDs or message text are written to preferences,
 * notification keys or launch intents. The names
 * and pictures of saved contacts are, each under a salted hash of its handle:
 * this runs in the worker's process, which has no address book. */
internal object IMessageAlerts {
    const val ACTION = "dev.petalnet.loom.LOCAL_MESSAGE"
    const val ROOM = "room"
    private const val CHANNEL = "messages"
    private const val LIMIT = 128

    // Same single bridge instance as the private adapter. The registration
    // scope changes independently on every login, including replacements.
    private const val INSTANCE = "4a647738-8024-4208-9114-d81159fc0409"

    fun backgroundEnabled(context: Context): Boolean = try {
        context.getSystemService(UserManager::class.java).isUserUnlocked &&
            run(context, MethodCall("backgroundEnabled", null)) == true
    } catch (_: Exception) {
        false
    }

    // A scope is minted only for a registered login. Imported backup history
    // alone must never launch the worker. Keep a prior explicit off (including
    // 212/213) separate from pausing the connection until the next sign-in.
    internal fun delivery(scope: String?, enabled: Boolean?, paused: Boolean): Boolean =
        scope != null && enabled != false && !paused

    internal fun currentScope(root: File): String? {
        val file = File(root, "local-bridges/openbubbles/$INSTANCE/loom-history-scope")
        return if (file.length() == 32L) file.readText().takeIf {
            it.matches(Regex("[a-f0-9]{32}"))
        } else null
    }

    /** Sign-out, once the worker has ended: takes the messages out of the
     * shade, whatever the settings are, and forgets which chats they were
     * from. */
    fun signedOut(context: Context) {
        // Only salted hashes are left. An unreadable file must not keep the
        // login from being erased.
        runCatching { run(context, MethodCall("alertsSignedOut", null)) }
    }

    // Only UI and worker callers share this file. Serialize both within this
    // process and across processes. Never use a process-local preferences cache.
    @Synchronized
    fun run(context: Context, call: MethodCall): Any? {
        val root = context.noBackupFilesDir
        return RandomAccessFile(File(root, "local-alerts.lock"), "rw").use { lock ->
            lock.channel.lock().use locked@{
                val base = File(root, "local-alerts.json")
                val file = AtomicFile(base)
                val state = if (base.exists() || File(root, "local-alerts.json.bak").exists())
                    JSONObject(String(file.readFully(), Charsets.UTF_8))
                else JSONObject()
                val manager = context.getSystemService(NotificationManager::class.java)
                val now = SystemClock.elapsedRealtime()
                fun persist() {
                    val output = file.startWrite()
                    try {
                        output.write(state.toString().toByteArray())
                        output.fd.sync()
                        file.finishWrite(output)
                    } catch (e: Exception) {
                        file.failWrite(output)
                        throw e
                    }
                }

                fun digest(vararg values: String): String {
                    if (!state.has("salt")) {
                        state.put("salt", hex(ByteArray(32).also { SecureRandom().nextBytes(it) }))
                    }
                    val hash = MessageDigest.getInstance("SHA-256")
                    hash.update(state.getString("salt").toByteArray())
                    hash.update(JSONArray(values.toList()).toString().toByteArray())
                    return hex(hash.digest())
                }

                // The chats that may have a notification up: each one's route,
                // with the notification's ID and the chat's mute key.
                fun shown() = state.optJSONObject("shown") ?: JSONObject().also { state.put("shown", it) }
                fun dismiss(which: (String, JSONObject) -> Boolean = { _, _ -> true }) {
                    val all = shown()
                    for (route in all.keys().asSequence().toList()) {
                        val entry = all.getJSONObject(route)
                        if (!which(route, entry)) continue
                        manager.cancel(entry.getInt("id"))
                        all.remove(route)
                    }
                }

                fun route(): String? {
                    val peer = call.argument<String>("chat")?.takeIf { it.isNotBlank() } ?: return null
                    val local = call.argument<String>("local")?.takeIf { it.isNotBlank() } ?: return null
                    return digest("route", local, peer)
                }

                val people = AtomicFile(File(root, "local-people.json"))
                fun known(handle: String?): Pair<String, String?>? = try {
                    val saved = JSONObject(String(people.readFully(), Charsets.UTF_8))
                        .optJSONObject(digest("person", handleKey(requireNotNull(handle))))
                    saved?.let { it.getString("name") to it.optString("face").ifEmpty { null } }
                } catch (_: Exception) {
                    null // Nothing saved yet: the handle itself is shown.
                }

                fun allowed() = manager.areNotificationsEnabled() &&
                    (Build.VERSION.SDK_INT < 33 ||
                        context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
                            PackageManager.PERMISSION_GRANTED) &&
                    (Build.VERSION.SDK_INT < 26 ||
                        manager.getNotificationChannel(CHANNEL)?.importance != NotificationManager.IMPORTANCE_NONE)

                val registration = currentScope(root)
                fun receive() = delivery(
                    registration,
                    if (state.has("background")) state.optBoolean("background", false) else null,
                    state.optBoolean("paused", false),
                )
                fun effective() = receive() && DeliveryService.globalEnabled(context)
                fun boot() = Settings.Global.getInt(context.contentResolver, Settings.Global.BOOT_COUNT, -1)

                fun settings() = mapOf(
                    "background" to receive(),
                    "globalEnabled" to DeliveryService.globalEnabled(context),
                    "enabled" to state.optBoolean("enabled", true),
                    "preview" to state.optString("preview", "private"),
                    "permission" to allowed(),
                )

                when (call.method) {
                    "backgroundEnabled" -> effective()
                    "alertsSettings" -> settings()
                    "alertsConfigure" -> {
                        val before = settings()
                        for (key in listOf("background", "enabled")) {
                            call.argument<Boolean>(key)?.let { flag -> state.put(key, flag) }
                        }
                        call.argument<Boolean>("background")?.let { flag ->
                            if (flag) requireNotNull(registration)
                            state.remove("paused")
                            state.remove("backgroundScope") // Legacy opt-in marker.
                        }
                        if (call.argument<Boolean>("pause") == true) state.put("paused", true)
                        call.argument<String>("connectedScope")?.let { scope ->
                            require(scope == registration)
                            if (!state.has("paused")) return@locked settings()
                            state.remove("paused")
                        }
                        call.argument<String>("preview")?.let { value ->
                            require(value in setOf("full", "sender", "private"))
                            state.put("preview", value)
                        }
                        call.argument<List<String>>("mutedRooms")?.let { rooms ->
                            val muted = JSONObject()
                            for (room in rooms) {
                                require(room.matches(Regex("[a-f0-9]{64}")))
                                muted.put(digest("mute", room), true)
                            }
                            state.put("mutedRooms", muted)
                            dismiss { _, entry -> muted.has(entry.getString("mute")) }
                        }
                        val after = settings()
                        if (before != after) dismiss()
                        persist()
                        after
                    }
                    "alertsSignedOut" -> {
                        dismiss()
                        state.remove("visible")
                        persist()
                        null
                    }
                    // Every contact with a phone number or email, replacing the last list.
                    "alertsPeople" -> {
                        val next = JSONObject()
                        for (person in requireNotNull(call.argument<List<Map<String, String?>>>("people"))) {
                            val entry = JSONObject().put("name", requireNotNull(person["name"]))
                            person["face"]?.let { entry.put("face", it) }
                            next.put(digest("person", handleKey(requireNotNull(person["handle"]))), entry)
                        }
                        persist() // The salt may be new.
                        val output = people.startWrite()
                        try {
                            output.write(next.toString().toByteArray())
                            people.finishWrite(output)
                        } catch (e: Exception) {
                            people.failWrite(output)
                            throw e
                        }
                        null
                    }
                    "alertsVisible" -> {
                        val foreground = call.argument<Boolean>("foreground") == true
                        val visible = if (foreground) route() else null
                        val currentBoot = boot()
                        val prevVisible = state.optString("visible").ifEmpty { null }
                        val prevSeen = state.optLong("seenAt", -1L)
                        val prevBoot = state.optInt("boot", -1)
                        val sameForeground = foreground == (prevSeen >= 0)
                        if (sameForeground &&
                            visible == prevVisible &&
                            currentBoot == prevBoot &&
                            (!foreground || (now - prevSeen in 0L..10_000L)) &&
                            (visible == null || !shown().has(visible))) {
                            return@locked null
                        }
                        state.put("seenAt", if (foreground) now else -1L)
                        state.put("boot", currentBoot)
                        state.put("visible", visible)
                        if (visible != null) dismiss { route, _ -> route == visible }
                        persist()
                        null
                    }
                    "alertsIncoming" -> {
                        val id = requireNotNull(call.argument<String>("id"))
                        require(id.isNotBlank())
                        val route = requireNotNull(route())
                        val fingerprint = digest("event", route, id)
                        val recent = state.optJSONArray("recent") ?: JSONArray()
                        if ((0 until recent.length()).any { index -> recent.getString(index) == fingerprint })
                            return false
                        if (recent.length() >= LIMIT) recent.remove(0)
                        state.put("recent", recent.put(fingerprint))
                        val boot = boot()
                        val foreground = boot >= 0 && boot == state.optInt("boot", -1) &&
                            foreground(now, state.optLong("seenAt", -1L))
                        val room = requireNotNull(call.argument<String>("room"))
                        val mute = digest("mute", room)
                        val muted = state.optJSONObject("mutedRooms")?.has(mute) == true
                        val notify = !muted && shouldPost(
                            enabled = state.optBoolean("enabled", true),
                            permitted = allowed(),
                            foreground = foreground,
                            visible = route == state.optString("visible"),
                        )
                        val chat = NoticeIds.localRoom(room)
                        val notice = NoticeIds.of(chat)
                        if (notify) {
                            val all = shown()
                            if (all.length() >= LIMIT && !all.has(route)) all.remove(all.keys().next())
                            all.put(route, JSONObject().put("id", notice).put("mute", mute))
                        }
                        persist()
                        if (notify) {
                            val sender = call.argument<String>("sender")
                            val person = known(chat) ?: known(sender)
                            val preview = state.optString("preview", "private")
                            val (title, text) = content(preview, person?.first ?: sender, call.argument("text"))
                            post(context, manager, notice, chat, title, text, person?.second,
                                named = preview != "private")
                        }
                        notify
                    }
                    else -> throw IllegalArgumentException("Unknown local alert operation")
                }
            }
        }
    }

    private fun hex(bytes: ByteArray): String = bytes.joinToString("") {
        (it.toInt() and 255).toString(16).padStart(2, '0')
    }

    /** The form the app's address book keys a handle by (mergeKey in Dart). */
    internal fun handleKey(handle: String): String {
        val key = handle.trim().lowercase()
        return if (key.startsWith("tel:")) "tel:" + key.drop(4).filter { it in '0'..'9' || it == '+' } else key
    }

    internal fun foreground(now: Long, seenAt: Long) = seenAt >= 0 && now - seenAt in 0L..45_000L

    // A message that arrives is announced whether or not the background
    // connection is on: with it off, Loom is running if this is.
    internal fun shouldPost(enabled: Boolean, permitted: Boolean, foreground: Boolean, visible: Boolean) =
        enabled && permitted && !(foreground && visible)

    internal fun content(preview: String, sender: String?, body: String?): Pair<String, String> {
        val title = sender?.trim()?.removePrefix("tel:")?.removePrefix("mailto:")
            ?.takeIf { it.isNotBlank() }?.take(128) ?: "Loom"
        return when (preview) {
            "sender" -> title to "New message"
            "full" -> title to (body?.takeIf { it.isNotBlank() }?.take(512) ?: "New message")
            else -> "Loom" to "New message"
        }
    }

    @Suppress("DEPRECATION")
    private fun post(context: Context, manager: NotificationManager, id: Int, chat: String,
                     title: String, text: String, face: String?, named: Boolean) {
        if (Build.VERSION.SDK_INT >= 26) {
            if (manager.getNotificationChannel(CHANNEL) == null) manager.createNotificationChannel(NotificationChannel(
                CHANNEL, "Messages", NotificationManager.IMPORTANCE_HIGH
            ))
        }
        val open = Intent(context, MainActivity::class.java).apply {
            action = ACTION
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra(ROOM, chat)
        }
        val tap = PendingIntent.getActivity(context, id, open,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        fun builder() = (if (Build.VERSION.SDK_INT >= 26) Notification.Builder(context, CHANNEL)
                         else Notification.Builder(context))
            .setCategory(Notification.CATEGORY_MESSAGE)
            .setSmallIcon(R.drawable.loom_icon)
            .setAutoCancel(true)
            .setContentIntent(tap)
        val redacted = builder().setContentTitle("Loom").setContentText("New message").build()
        val notification = builder().setContentTitle(title).setContentText(text)
            .setVisibility(Notification.VISIBILITY_PRIVATE).setPublicVersion(redacted)
        if (named) {
            // Null when the system has cleared the cache; the name still shows.
            val photo = face?.let { runCatching { BitmapFactory.decodeFile(it) }.getOrNull() }
            if (photo != null) notification.setLargeIcon(photo)
            if (Build.VERSION.SDK_INT >= 28) {
                val sender = Person.Builder().setName(title)
                    .apply { if (photo != null) setIcon(Icon.createWithBitmap(photo)) }.build()
                notification.setStyle(
                    Notification.MessagingStyle(Person.Builder().setName("You").build())
                        .addMessage(text, System.currentTimeMillis(), sender),
                )
            }
        }
        manager.notify(id, notification.build())
    }
}
