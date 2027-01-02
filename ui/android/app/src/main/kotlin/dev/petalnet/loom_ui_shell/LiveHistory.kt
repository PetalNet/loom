package dev.petalnet.loom_ui_shell

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import java.io.DataInputStream
import java.io.File
import java.io.FileNotFoundException
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import org.json.JSONArray
import org.json.JSONObject

/** A live IDS manager owns renewal. Poll it instead of starting another
 * restoration or counting its retry delay as a failed worker restart. */
internal fun JSONObject.renewingRegistration(): Boolean =
    !optBoolean("connected") && isNull("errorCode") &&
        optString("lifecycle") in setOf("registering", "recovering", "connecting")

/** A background restore against a dead owner returns its sticky error. Only
 * dispose an idle runtime, never a challenge or a recovering registration. */
internal fun JSONObject.retireForRecovery(): Boolean =
    !optBoolean("connected") && optString("lifecycle") == "offline" &&
        isNull("challengeId") && optString("stage") !in
            setOf("needs_login", "verification", "terms", "needs_hardware") &&
        optString("errorCode") in setOf("runtime_failed", "native_owner_restart_required")

private const val MAX_HISTORY_BYTES = 8 * 1024 * 1024

/** Only the private worker supplies the opaque login generation. Never infer an
 * account from a phone number (which can be reassigned) or a Matrix identity. */
internal interface LiveSnapshots {
    fun read(scope: String): JSONArray
    fun write(scope: String, rows: JSONArray)
    fun clear(scope: String)
}

/** The logins with a snapshot among [names], counting one that was only half
 * written (.new) or half replaced (.bak). */
internal fun liveScopes(names: Array<String>?): Set<String> {
    val name = Regex("^loom-live-([0-9a-f]{32})(\\.bak|\\.new)?$")
    return names.orEmpty().mapNotNull { name.find(it)?.groupValues?.get(1) }.toSet()
}

private fun liveKey(scope: String) = "dev.petalnet.loom.live.v1.$scope"

/** Sign-out: every login's snapshot in [directory] and its key in [keys],
 * whichever scope wrote it. The key goes first, so a snapshot that is gone
 * never leaves one behind. */
internal fun eraseLiveSnapshots(directory: File, keys: KeyStore) {
    for (scope in liveScopes(checkNotNull(directory.list()))) {
        keys.deleteEntry(liveKey(scope))
        for (suffix in listOf("", ".new", ".bak")) {
            val file = File(directory, "loom-live-$scope$suffix")
            check(file.delete() || !file.exists())
        }
    }
}

internal class AndroidLiveSnapshots(context: Context) : LiveSnapshots {
    private val dir = context.noBackupFilesDir
    private fun file(scope: String) = AtomicFile(File(dir, "loom-live-$scope"))
    private fun alias(scope: String) = liveKey(scope)
    private fun store() = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }

    private fun key(scope: String, create: Boolean): SecretKey {
        val name = alias(scope)
        store().getKey(name, null)?.let { return it as SecretKey }
        check(create)
        val gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        gen.init(
            KeyGenParameterSpec.Builder(name, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build()
        )
        return gen.generateKey()
    }

    override fun clear(scope: String) {
        val file = file(scope)
        store().deleteEntry(alias(scope))
        file.delete()
        check(!file.baseFile.exists() && !File(file.baseFile.path + ".bak").exists())
    }

    override fun read(scope: String): JSONArray {
        val file = file(scope)
        val stream = try {
            file.openRead()
        } catch (e: FileNotFoundException) {
            if (file.baseFile.exists() || File(file.baseFile.path + ".bak").exists()) throw e
            return JSONArray()
        }
        val bytes = stream.use {
            check(it.channel.size() in 30L..(MAX_HISTORY_BYTES + 28L))
            it.readBytes()
        }
        val cipher = Cipher.getInstance(TRANSFORM)
        cipher.init(Cipher.DECRYPT_MODE, key(scope, false), GCMParameterSpec(128, bytes, 0, 12))
        cipher.updateAAD(alias(scope).toByteArray())
        val plain = cipher.doFinal(bytes, 12, bytes.size - 12)
        return JSONArray(String(plain, Charsets.UTF_8))
    }

    override fun write(scope: String, rows: JSONArray) {
        val bytes = rows.toString().toByteArray()
        check(bytes.size <= MAX_HISTORY_BYTES)
        val cipher = Cipher.getInstance(TRANSFORM)
        cipher.init(Cipher.ENCRYPT_MODE, key(scope, true))
        cipher.updateAAD(alias(scope).toByteArray())
        val nonce = cipher.iv
        check(nonce.size == 12)
        val encrypted = cipher.doFinal(bytes)
        val file = file(scope)
        val out = file.startWrite()
        try {
            out.write(nonce)
            out.write(encrypted)
            out.fd.sync()
            file.finishWrite(out)
        } catch (e: Exception) {
            file.failWrite(out)
            throw e
        }
        // AtomicFile.finishWrite logs some rename failures rather than
        // throwing. Check that the replacement is the one we just wrote.
        file.openRead().use { stream ->
            check(stream.channel.size() == encrypted.size.toLong() + nonce.size)
            val actual = ByteArray(nonce.size)
            DataInputStream(stream).readFully(actual)
            check(nonce.contentEquals(actual))
        }
    }

    private companion object {
        const val TRANSFORM = "AES/GCM/NoPadding"
    }
}

/** Confined to the channel's serial history executor. A snapshot is display
 * data, never an outbox. Worker operations are not replayed on a storage error. */
internal class LiveHistory(private val disk: LiveSnapshots) {
    private var active: String? = null
    private var handles: Set<String> = emptySet()
    private var saved = linkedMapOf<String, JSONObject>()

    private var dirty = false

    // Only retry local writes. Never submit a send, mutation or receipt here.
    private fun flush() {
        if (dirty) {
            disk.write(checkNotNull(active), JSONArray(saved.values))
            dirty = false
        }
    }

    fun disconnect() {
        try {
            flush()
        } catch (_: Exception) {
            // Never retain plaintext between owners. A failed save leaves the
            // last good snapshot intact and was reported on its poll.
        }
        forget()
    }

    private fun forget() {
        dirty = false
        active = null
        handles = emptySet()
        saved.clear()
    }

    fun merge(type: String, value: String, first: Boolean): String {
        val state = JSONObject(value)
        val cloud = state.optJSONObject("cloudResult")
        // A staged batch is private to the worker and this encrypted store.
        // Never pass the raw projection or its continuation through on failure.
        val batch = cloud?.remove("rows") as? JSONArray
        val applying = type == "cloud.apply" && state.isNull("errorCode")
        fun failBatch(code: String) {
            state.remove("cloudResult")
            state.put("errorCode", code)
        }
        val clear = type == "clearHistory" && state.isNull("errorCode")
        if (!state.optBoolean("connected") || type == "stop") {
            disconnect()
            state.remove("cloudResult")
            if (applying) failBatch("cloud_inactive")
            state.put("messages", JSONArray())
            if (clear) state.put("errorCode", "history_unavailable")
            return state.toString()
        }
        try {
            val scope = state.getString("historyScope")
            require(scope.matches(Regex("[0-9a-f]{32}")))
            if (cloud != null && cloud.optString("scope") != scope) {
                failBatch("cloud_inactive")
            }
            val own = state.getJSONArray("handles").let { list ->
                (0 until list.length()).map { list.getString(it) }.toSet()
            }
            require(own.isNotEmpty())
            val restore = first || scope != active || own != handles || type == "start"
            if (clear) {
                if (scope != active) disconnect()
                disk.clear(scope)
                forget()
            }
            if (scope != active) {
                disconnect()
                val rows = disk.read(scope)
                for (i in 0 until rows.length()) {
                    val row = project(rows.getJSONObject(i))
                    saved[row.getString("id")] = row
                }
                active = scope
            }
            handles = own
            val live = state.getJSONArray("messages")
            val incoming = linkedMapOf<String, JSONObject>()
            val updated = linkedMapOf<String, JSONObject>()
            for (i in 0 until live.length()) {
                val original = live.getJSONObject(i)
                if (!belongs(original, own)) continue
                val row = project(original)
                val id = row.getString("id")
                val previous = saved[id]
                if (previous != null) {
                    // Apple can deliver a message again to a new worker, as if
                    // it was sent just now. It stays where it was.
                    val time = previous.getLong("time")
                    row.put("time", time)
                    original.put("time", time)
                }
                if (previous != null && !previous.optBoolean("restored")) {
                    // A GUID may update only its own route, and a replay must
                    // never resurrect text hidden by a completed unsend.
                    check(previous.getString("sender") == row.getString("sender") &&
                        previous.getString("recipient") == row.getString("recipient"))
                    if (previous.optBoolean("unsent") && !row.optBoolean("unsent")) {
                        incoming[id] = previous
                        continue
                    }
                    if (!row.optBoolean("unsent")) {
                        // Found in recovered history: the worker never knew.
                        val answered = previous.optString("replyTo")
                        if (answered.isNotEmpty() && !row.has("replyTo")) {
                            row.put("replyTo", answered)
                            original.put("replyTo", answered)
                        }
                        if (previous.optBoolean("edited") && !row.optBoolean("edited")) {
                            incoming[id] = previous
                            continue
                        }
                        val receipt = previous.optString("receipt")
                        if (receipt == "read" || (receipt == "delivered" && !row.has("receipt"))) {
                            row.put("receipt", receipt)
                            original.put("receipt", receipt)
                        }
                    }
                }
                incoming[id] = original
                if (previous?.toString() != row.toString()) updated[id] = row
            }
            if (updated.isNotEmpty()) {
                val next = LinkedHashMap(saved).apply { putAll(updated) }
                // Bound the in-memory view even when the filesystem is full.
                // Never evict earlier conversations to accommodate a new row.
                if (next.size > 20000 || JSONArray(next.values).toString().toByteArray().size > MAX_HISTORY_BYTES) {
                    state.put("historyUnavailable", true)
                } else {
                    saved = next
                    dirty = true
                }
            }
            try {
                flush()
            } catch (_: Exception) {
                // The worker window is short. Retain rows for the next poll
                // even if that poll no longer contains these particular IDs.
                state.put("historyUnavailable", true)
            }
            var refresh = restore || clear
            if (applying && state.isNull("errorCode")) {
                try {
                    checkNotNull(cloud)
                    checkNotNull(batch)
                    check(!state.optBoolean("historyUnavailable") && cloud.getBoolean("complete"))
                    if (!applyBatch(scope, own, cloud, batch)) failBatch("cloud_capacity")
                    refresh = refresh || !cloud.has("nextOffset") || !state.isNull("errorCode")
                } catch (_: Exception) {
                    failBatch("cloud_commit")
                    refresh = true
                }
            }
            if (refresh) {
                val merged = (saved + incoming).values.filter { belongs(it, own) }
                    .sortedBy { it.getLong("time") }
                state.put("messages", JSONArray(merged))
                state.put("historyRestored", true)
            } else {
                state.put("messages", JSONArray(incoming.values))
            }
        } catch (_: Exception) {
            disconnect()
            state.put("historyUnavailable", true)
            if (applying) failBatch("cloud_commit")
            if (clear) state.put("errorCode", "history_unavailable")
        }
        return state.toString()
    }

    // Commit one bounded batch, then publish it in memory. Replaying an
    // interrupted request is safe. Existing rows, especially edits and
    // unsends, always win. Only the message a saved reply answers is added to
    // it, as Loom once dropped that. An ambiguous GUID remains in encrypted
    // staging.
    private fun applyBatch(scope: String, own: Set<String>, cloud: JSONObject, rows: JSONArray): Boolean {
        require(scope == active && cloud.getString("scope") == scope && rows.length() <= 512)
        val next = LinkedHashMap(saved)
        var unresolved = cloud.optInt("unresolved")
        var duplicates = 0
        var linked = 0
        for (i in 0 until rows.length()) {
            val original = rows.getJSONObject(i)
            require(original.getBoolean("restored") && !original.getBoolean("actionable"))
            require(belongs(original, own))
            val row = project(original)
            val id = row.getString("id")
            val previous = next[id]
            if (previous == null) {
                next[id] = row
            } else if (previous.getString("sender") == row.getString("sender") &&
                previous.getString("recipient") == row.getString("recipient")) {
                duplicates++
                val answered = row.optString("replyTo")
                if (answered.isNotEmpty() && !previous.has("replyTo") && !previous.optBoolean("unsent")) {
                    next[id] = JSONObject(previous.toString()).put("replyTo", answered)
                    linked++
                }
            } else {
                unresolved++
            }
        }
        val added = next.size - saved.size
        if (added > 0 || linked > 0) {
            val snapshot = JSONArray(next.values)
            // Do not let an import exhaust the storage needed by new live
            // traffic. Reserve 1,000 rows and at least 1 MiB for that traffic.
            if (next.size > 19000 || snapshot.toString().toByteArray().size > MAX_HISTORY_BYTES - 1024 * 1024) return false
            disk.write(scope, snapshot)
            saved = next
        }
        cloud.put("applied", added).put("duplicates", duplicates)
            .put("linked", linked).put("unresolved", unresolved)
        return true
    }

    private fun belongs(row: JSONObject, own: Set<String>): Boolean {
        val sender = row.getString("sender")
        val recipient = row.getString("recipient")
        val mine = row.getBoolean("mine")
        return (if (mine) sender else recipient) in own &&
            own.none { it.equals(if (mine) recipient else sender, ignoreCase = true) }
    }

    // Deliberately whitelist fields, excluding login details, native handles,
    // challenge information, send capabilities and pending operation payloads.
    private fun project(row: JSONObject): JSONObject {
        val id = row.getString("id")
        val text = row.getString("text")
        val mine = row.getBoolean("mine")
        require(id.matches(GUID) && text.length <= 16384)
        val unsent = row.optBoolean("unsent")
        val historical = row.optBoolean("restored")
        val status = when {
            historical -> "historical"
            !mine -> "received"
            row.optString("status") == "submitted" -> "submitted"
            else -> "uncertain"
        }
        val result = JSONObject()
            .put("id", id)
            .put("sender", row.getString("sender"))
            .put("recipient", row.getString("recipient"))
            .put("mine", mine)
            .put("time", row.getLong("time"))
            .put("text", if (unsent) "Message unsent" else text)
            .put("status", status)
            .put("actionable", false)
        if (historical) {
            result.put("restored", true)
            row.optString("replyTo").takeIf { it.matches(GUID) }?.let { result.put("replyTo", it) }
            return result
        }
        if (unsent) return result.put("unsent", true)
        if (row.optBoolean("edited")) {
            result.put("edited", true)
            row.optInt("editCount").takeIf { it > 0 }?.let { result.put("editCount", it) }
        }
        (row.opt("faceTimeInvitation") as? Boolean)?.let { result.put("faceTimeInvitation", it) }
        val receipt = row.optString("receipt")
        if (receipt == "delivered" || receipt == "read") result.put("receipt", receipt)
        row.optString("replyTo").takeIf { it.matches(GUID) }?.let { result.put("replyTo", it) }
        row.optJSONObject("reactions")?.let { reactions ->
            val kept = JSONObject()
            for (from in listOf(row.getString("sender"), row.getString("recipient"))) {
                val reaction = reactions.optString(from)
                if (reaction in REACTIONS) kept.put(from, reaction)
            }
            if (kept.length() > 0) result.put("reactions", kept)
        }
        // The source is an opaque name. Only the worker can turn it into a
        // download, so the snapshot still holds no credentials.
        row.optJSONObject("media")?.let { media ->
            projectMedia(media)?.let { result.put("media", it) }
        }
        row.optJSONArray("attachments")?.let { attachments ->
            val kept = JSONArray()
            val count = minOf(attachments.length(), 128)
            for (i in 0 until count) {
                val item = attachments.optJSONObject(i) ?: continue
                projectMedia(item)?.let { kept.put(it) }
            }
            if (kept.length() > 0) result.put("attachments", kept)
        }
        row.optInt("unavailableAttachments").takeIf { it in 1..128 }?.let {
            result.put("unavailableAttachments", it)
        }
        row.optJSONObject("game")?.let { game ->
            val url = game.opt("url") as? String
            val live = game.opt("isLive") as? Boolean
            val session = game.opt("session") as? String
            if (url != null && url.length in 1..8192 && live != null &&
                (game.isNull("session") || (session != null && session.length <= 128))) {
                result.put("game", JSONObject().put("url", url)
                    .put("isLive", live).put("session", session ?: JSONObject.NULL))
            }
        }
        return result
    }

    private fun projectMedia(media: JSONObject): JSONObject? {
        val source = media.optString("source")
        val filename = media.optString("filename")
        val mimetype = media.optString("mimetype")
        val size = media.optLong("size")
        val caption = media.optString("caption")
        if (!source.matches(MEDIA) || filename.length > 255 || mimetype.length > 255 ||
            size <= 0 || caption.length > 16384) return null
        val kept = JSONObject().put("source", source).put("filename", filename)
            .put("mimetype", mimetype).put("size", size)
            .put("voice", media.optBoolean("voice"))
        if (caption.isNotEmpty()) kept.put("caption", caption)
        return kept
    }

    private companion object {
        val GUID = Regex("[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}")
        val MEDIA = Regex("loom-imessage:[A-Za-z0-9_-]{32}")
        val REACTIONS = setOf("heart", "like", "dislike", "laugh", "emphasize", "question")
    }
}
